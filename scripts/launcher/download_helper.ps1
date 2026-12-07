# Shared 8-thread parallel HTTP Range + resume downloader & tool installer for CampusLoop Windows launchers
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch {}

if (-not ('CampusLoopParallelDownloader' -as [type])) {
    Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Threading;

public static class CampusLoopParallelDownloader
{
    private const string UserAgent = "CampusLoop-Launcher/2.1";

    private static IWebProxy ResolveProxy()
    {
        string raw = Environment.GetEnvironmentVariable("HTTPS_PROXY");
        if (string.IsNullOrWhiteSpace(raw)) raw = Environment.GetEnvironmentVariable("https_proxy");
        if (string.IsNullOrWhiteSpace(raw)) raw = Environment.GetEnvironmentVariable("HTTP_PROXY");
        if (string.IsNullOrWhiteSpace(raw)) raw = Environment.GetEnvironmentVariable("http_proxy");
        if (!string.IsNullOrWhiteSpace(raw))
        {
            try
            {
                return new WebProxy(raw.Trim(), true);
            }
            catch { }
        }
        IWebProxy sys = WebRequest.GetSystemWebProxy();
        if (sys != null) sys.Credentials = CredentialCache.DefaultNetworkCredentials;
        return sys;
    }

    private static HttpWebRequest CreateReq(string url, int timeoutMs, int readTimeoutMs)
    {
        HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
        req.Timeout = timeoutMs;
        req.ReadWriteTimeout = readTimeoutMs;
        req.AllowAutoRedirect = true;
        req.UserAgent = UserAgent;
        req.Proxy = ResolveProxy();
        return req;
    }

    public static bool Download(string name, string[] urls, string destPath, int threads)
    {
        if (urls == null || urls.Length == 0) return false;
        if (threads < 1) threads = 1;
        if (threads > 16) threads = 16;

        ServicePointManager.DefaultConnectionLimit = 32;
        try
        {
            ServicePointManager.SecurityProtocol =
                (SecurityProtocolType)3072 | (SecurityProtocolType)768 | SecurityProtocolType.Tls;
        }
        catch { }

        string destDir = Path.GetDirectoryName(destPath);
        if (!string.IsNullOrEmpty(destDir) && !Directory.Exists(destDir))
        {
            Directory.CreateDirectory(destDir);
        }

        for (int u = 0; u < urls.Length; u++)
        {
            string url = urls[u];
            if (string.IsNullOrWhiteSpace(url)) continue;

            Console.WriteLine();
            Console.WriteLine("  Downloading " + name);
            Console.WriteLine("  Mirror [" + (u + 1) + "/" + urls.Length + "]: " + url);
            Console.WriteLine("  Target : " + destPath);

            long totalSize;
            bool supportsRange;
            string finalUrl;
            if (!ProbeUrl(url, out finalUrl, out totalSize, out supportsRange))
            {
                Console.WriteLine("  [WARN] Mirror unreachable or timed out, trying next mirror...");
                continue;
            }

            bool ok;
            if (supportsRange && totalSize >= 2 * 1024 * 1024 && threads > 1)
            {
                ok = DownloadParallel(finalUrl, destPath, totalSize, threads);
            }
            else
            {
                ok = DownloadSingle(finalUrl, destPath, totalSize, supportsRange);
            }

            if (ok)
            {
                return true;
            }
            Console.WriteLine("  [WARN] Download incomplete on this mirror (partial chunks kept for resume). Trying next mirror...");
        }
        return false;
    }

    private static bool ProbeUrl(string url, out string finalUrl, out long totalSize, out bool supportsRange)
    {
        finalUrl = url;
        totalSize = -1;
        supportsRange = false;

        try
        {
            HttpWebRequest req = CreateReq(url, 10000, 10000);
            req.Method = "GET";
            req.AddRange(0, 0);

            using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
            {
                finalUrl = resp.ResponseUri != null ? resp.ResponseUri.ToString() : url;
                if ((int)resp.StatusCode == 206)
                {
                    supportsRange = true;
                    string cr = resp.Headers["Content-Range"];
                    if (!string.IsNullOrEmpty(cr))
                    {
                        int slash = cr.LastIndexOf('/');
                        if (slash > 0)
                        {
                            long parsed;
                            if (long.TryParse(cr.Substring(slash + 1).Trim(), out parsed))
                            {
                                totalSize = parsed;
                            }
                        }
                    }
                    return true;
                }
                else if ((int)resp.StatusCode >= 200 && (int)resp.StatusCode < 300)
                {
                    totalSize = resp.ContentLength;
                    string ar = resp.Headers["Accept-Ranges"];
                    supportsRange = !string.IsNullOrEmpty(ar) &&
                                    ar.IndexOf("bytes", StringComparison.OrdinalIgnoreCase) >= 0;
                    return true;
                }
            }
        }
        catch
        {
            // Fallback to plain HEAD
            try
            {
                HttpWebRequest req = CreateReq(url, 10000, 10000);
                req.Method = "HEAD";
                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                {
                    finalUrl = resp.ResponseUri != null ? resp.ResponseUri.ToString() : url;
                    totalSize = resp.ContentLength;
                    string ar = resp.Headers["Accept-Ranges"];
                    supportsRange = !string.IsNullOrEmpty(ar) &&
                                    ar.IndexOf("bytes", StringComparison.OrdinalIgnoreCase) >= 0;
                    return true;
                }
            }
            catch
            {
                return false;
            }
        }
        return false;
    }

    private static bool DownloadParallel(string url, string destPath, long totalSize, int threads)
    {
        long chunkSize = (totalSize + threads - 1) / threads;
        long[] starts = new long[threads];
        long[] ends = new long[threads];
        string[] partPaths = new string[threads];
        long initialBytes = 0;

        for (int i = 0; i < threads; i++)
        {
            starts[i] = i * chunkSize;
            ends[i] = Math.Min(totalSize - 1, (i + 1) * chunkSize - 1);
            partPaths[i] = destPath + ".part" + i;
            if (starts[i] > ends[i])
            {
                starts[i] = -1;
                continue;
            }
            if (File.Exists(partPaths[i]))
            {
                long existing = new FileInfo(partPaths[i]).Length;
                long expected = ends[i] - starts[i] + 1;
                if (existing > expected)
                {
                    File.Delete(partPaths[i]);
                }
                else
                {
                    initialBytes += existing;
                }
            }
        }

        long totalDone = initialBytes;
        int failed = 0;
        int doneThreads = 0;
        int activeWorkers = 0;
        for (int i = 0; i < threads; i++) if (starts[i] >= 0) activeWorkers++;

        Stopwatch sw = Stopwatch.StartNew();
        long sessionBytes = 0;

        for (int idx = 0; idx < threads; idx++)
        {
            int i = idx;
            if (starts[i] < 0) continue;

            ThreadPool.QueueUserWorkItem(delegate
            {
                bool chunkOk = false;
                for (int attempt = 1; attempt <= 3 && !chunkOk; attempt++)
                {
                    try
                    {
                        long existing = File.Exists(partPaths[i]) ? new FileInfo(partPaths[i]).Length : 0;
                        long rangeStart = starts[i] + existing;
                        long rangeEnd = ends[i];
                        if (rangeStart > rangeEnd)
                        {
                            chunkOk = true;
                            break;
                        }

                        HttpWebRequest req = CreateReq(url, 20000, 30000);
                        req.Method = "GET";
                        req.AddRange(rangeStart, rangeEnd);

                        using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                        using (Stream inStream = resp.GetResponseStream())
                        using (FileStream fs = new FileStream(partPaths[i], FileMode.Append, FileAccess.Write, FileShare.None))
                        {
                            byte[] buf = new byte[65536];
                            int read;
                            while ((read = inStream.Read(buf, 0, buf.Length)) > 0)
                            {
                                fs.Write(buf, 0, read);
                                Interlocked.Add(ref totalDone, read);
                                Interlocked.Add(ref sessionBytes, read);
                            }
                            fs.Flush();
                        }

                        long finalLen = new FileInfo(partPaths[i]).Length;
                        if (finalLen >= (ends[i] - starts[i] + 1))
                        {
                            chunkOk = true;
                        }
                    }
                    catch
                    {
                        if (attempt < 3) Thread.Sleep(800 * attempt);
                    }
                }

                if (!chunkOk) Interlocked.Increment(ref failed);
                Interlocked.Increment(ref doneThreads);
            });
        }

        while (Volatile.Read(ref doneThreads) < activeWorkers)
        {
            DrawBar(Volatile.Read(ref totalDone), totalSize, Volatile.Read(ref sessionBytes), sw.Elapsed.TotalSeconds, activeWorkers);
            Thread.Sleep(150);
        }
        DrawBar(Volatile.Read(ref totalDone), totalSize, Volatile.Read(ref sessionBytes), sw.Elapsed.TotalSeconds, activeWorkers);
        Console.WriteLine();

        if (Volatile.Read(ref failed) > 0 || Volatile.Read(ref totalDone) < totalSize)
        {
            return false;
        }

        // Merge chunks atomically into destPath
        string mergedTmp = destPath + ".merging";
        try
        {
            using (FileStream outFs = new FileStream(mergedTmp, FileMode.Create, FileAccess.Write, FileShare.None))
            {
                byte[] buf = new byte[262144];
                for (int i = 0; i < threads; i++)
                {
                    if (starts[i] < 0) continue;
                    using (FileStream inFs = new FileStream(partPaths[i], FileMode.Open, FileAccess.Read, FileShare.Read))
                    {
                        int read;
                        while ((read = inFs.Read(buf, 0, buf.Length)) > 0)
                        {
                            outFs.Write(buf, 0, read);
                        }
                    }
                }
                outFs.Flush();
            }

            if (File.Exists(destPath)) File.Delete(destPath);
            File.Move(mergedTmp, destPath);
            for (int i = 0; i < threads; i++)
            {
                if (File.Exists(partPaths[i]))
                {
                    try { File.Delete(partPaths[i]); } catch { }
                }
            }

            double sec = Math.Max(0.05, sw.Elapsed.TotalSeconds);
            double mb = totalSize / (1024.0 * 1024.0);
            Console.WriteLine(string.Format("  [OK] Download complete ({0:F1} MB in {1:F1}s, avg {2:F1} MB/s).", mb, sec, mb / sec));
            return true;
        }
        catch (Exception ex)
        {
            Console.WriteLine("  [WARN] Failed to assemble chunks: " + ex.Message);
            try { if (File.Exists(mergedTmp)) File.Delete(mergedTmp); } catch { }
            return false;
        }
    }

    private static bool DownloadSingle(string url, string destPath, long totalSize, bool supportsRange)
    {
        string partPath = destPath + ".part";
        Stopwatch sw = Stopwatch.StartNew();
        long sessionBytes = 0;

        for (int attempt = 1; attempt <= 3; attempt++)
        {
            try
            {
                long existing = (supportsRange && File.Exists(partPath)) ? new FileInfo(partPath).Length : 0;
                if (totalSize > 0 && existing > totalSize)
                {
                    File.Delete(partPath);
                    existing = 0;
                }

                HttpWebRequest req = CreateReq(url, 20000, 30000);
                req.Method = "GET";
                if (supportsRange && existing > 0) req.AddRange(existing);

                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                using (Stream inStream = resp.GetResponseStream())
                {
                    bool resumed = ((int)resp.StatusCode == 206 && existing > 0);
                    long currentTotal = totalSize > 0 ? totalSize : (resumed ? existing + resp.ContentLength : resp.ContentLength);
                    long done = resumed ? existing : 0;
                    FileMode fm = resumed ? FileMode.Append : FileMode.Create;

                    using (FileStream fs = new FileStream(partPath, fm, FileAccess.Write, FileShare.None))
                    {
                        byte[] buf = new byte[65536];
                        int read;
                        long lastMs = -500;
                        while ((read = inStream.Read(buf, 0, buf.Length)) > 0)
                        {
                            fs.Write(buf, 0, read);
                            done += read;
                            sessionBytes += read;
                            if (sw.ElapsedMilliseconds - lastMs >= 150)
                            {
                                lastMs = sw.ElapsedMilliseconds;
                                DrawBar(done, currentTotal, sessionBytes, sw.Elapsed.TotalSeconds, 1);
                            }
                        }
                        fs.Flush();
                        DrawBar(done, currentTotal, sessionBytes, sw.Elapsed.TotalSeconds, 1);
                    }
                    Console.WriteLine();
                }

                if (File.Exists(destPath)) File.Delete(destPath);
                File.Move(partPath, destPath);
                double sec = Math.Max(0.05, sw.Elapsed.TotalSeconds);
                double mb = new FileInfo(destPath).Length / (1024.0 * 1024.0);
                Console.WriteLine(string.Format("  [OK] Download complete ({0:F1} MB in {1:F1}s, avg {2:F1} MB/s).", mb, sec, mb / sec));
                return true;
            }
            catch
            {
                Console.WriteLine();
                if (attempt < 3)
                {
                    Console.WriteLine("  [RETRY] Connection interrupted, resuming attempt " + (attempt + 1) + "/3...");
                    Thread.Sleep(1000 * attempt);
                }
            }
        }
        return false;
    }

    private static void DrawBar(long done, long total, long sessionBytes, double elapsedSec, int threads)
    {
        double sec = Math.Max(0.05, elapsedSec);
        double speedMB = (sessionBytes / (1024.0 * 1024.0)) / sec;
        double doneMB = done / (1024.0 * 1024.0);
        if (total > 0)
        {
            double totMB = total / (1024.0 * 1024.0);
            double pct = Math.Min(100.0, (done * 100.0) / total);
            int barW = 26;
            int filled = (int)Math.Floor((pct / 100.0) * barW);
            string bar = new string('#', filled) + new string('-', barW - filled);
            long rem = Math.Max(0L, total - done);
            int eta = speedMB > 0.01 ? (int)Math.Ceiling((rem / (1024.0 * 1024.0)) / speedMB) : 0;
            Console.Write(string.Format(
                "\r  [{0}] {1,5:F1}%  {2,5:F1}/{3,5:F1} MB  {4,5:F1} MB/s  [{5}T] ETA {6}s   ",
                bar, pct, doneMB, totMB, speedMB, threads, eta));
        }
        else
        {
            Console.Write(string.Format(
                "\r  Downloaded {0,5:F1} MB  ({1,5:F1} MB/s)  [{2}T]...   ",
                doneMB, speedMB, threads));
        }
    }
}
'@
}

function Download-WithProgressBar {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string[]]$Urls,
        [Parameter(Mandatory = $true)][string]$DestPath,
        [int]$Threads = 8
    )
    return [CampusLoopParallelDownloader]::Download($Name, $Urls, $DestPath, $Threads)
}

function Install-MissingToolWithProgress {
    param(
        [Parameter(Mandatory = $true)][hashtable]$Item,
        [Parameter(Mandatory = $true)][string]$DownloadDir
    )

    $urls = @()
    if ($Item.DirectUrls) { $urls += @($Item.DirectUrls) }
    elseif ($Item.DirectUrl) { $urls += @($Item.DirectUrl) }
    $fileName = $Item.FileName

    if ($urls.Count -gt 0 -and $fileName) {
        $dest = Join-Path $DownloadDir $fileName
        $ok = $false
        if ((Test-Path -LiteralPath $dest) -and ((Get-Item -LiteralPath $dest).Length -gt 1MB)) {
            Write-Host "  [CACHE] Reusing downloaded installer: $dest" -ForegroundColor Cyan
            $ok = $true
        } else {
            $ok = Download-WithProgressBar -Name $Item.Name -Urls $urls -DestPath $dest -Threads 8
        }

        if ($ok) {
            if ($Item.InstallTip) {
                Write-Host ''
                Write-Host '  +-----------------------------------------------------------------------+' -ForegroundColor Yellow
                Write-Host '  |  Installer Popup Guide / 安装弹窗操作提示                              |' -ForegroundColor Yellow
                Write-Host '  +-----------------------------------------------------------------------+' -ForegroundColor Yellow
                foreach ($tipLine in @($Item.InstallTip)) {
                    Write-Host "  |  $tipLine" -ForegroundColor White
                }
                Write-Host '  +-----------------------------------------------------------------------+' -ForegroundColor Yellow
                Write-Host ''
            }
            Write-Host "  [INSTALL] Launching $($Item.Name) installer..." -ForegroundColor Cyan
            if ($dest.EndsWith('.msi')) {
                $p = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/i', "`"$dest`"", '/qb!') -PassThru -Wait
            } elseif ($Item.InstallerArgs) {
                $p = Start-Process -FilePath $dest -ArgumentList $Item.InstallerArgs -PassThru -Wait
            } else {
                $p = Start-Process -FilePath $dest -PassThru -Wait
            }
            Write-Host "  [DONE] $($Item.Name) installer finished (exit code $($p.ExitCode))." -ForegroundColor Green
            return
        }
    }

    if ($Item.WingetId -and (Get-Command winget -ErrorAction SilentlyContinue)) {
        Write-Host "  [FALLBACK] Installing $($Item.Name) via winget ($($Item.WingetId))..." -ForegroundColor Cyan
        & winget install -e --source winget --id $Item.WingetId --accept-package-agreements --accept-source-agreements
        return
    }

    if ($Item.Url -like 'http*') {
        Write-Host "  [BROWSER] Opening $($Item.Url) ..." -ForegroundColor Cyan
        Start-Process $Item.Url
    }
}
