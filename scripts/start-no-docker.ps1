[CmdletBinding()]
param(
    [ValidateSet('Start', 'Stop', 'Status', 'Install')][string]$Action = 'Start',
    [switch]$NoBrowser,
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
$repoRoot = Split-Path -Parent $PSScriptRoot
$dlHelper = Join-Path $PSScriptRoot 'launcher\download_helper.ps1'
if (Test-Path -LiteralPath $dlHelper) { . $dlHelper }
$runtimeDir = Join-Path $repoRoot '.codex-tmp\no-docker-win'
$venvDir = Join-Path $runtimeDir 'venv'
$portablePgDir = Join-Path $runtimeDir 'pgsql'
$portablePgData = Join-Path $runtimeDir 'pgdata'
$pidFile = Join-Path $runtimeDir 'pids.json'
$envFile = Join-Path $repoRoot '.env'

function Invoke-NativeQuiet([string]$Exe, [string[]]$ArgsList) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $Exe @ArgsList 2>&1 | Out-String
        return @{ Code = $LASTEXITCODE; Output = $out.Trim() }
    } catch {
        return @{ Code = 1; Output = $_.Exception.Message }
    } finally {
        $ErrorActionPreference = $prev
    }
}

function Resolve-RealPython {
    # Prefer Python 3.12 -> 3.13 first (all pinned wheels in backend/requirements.txt,
    # including psycopg-binary==3.2.3, ship prebuilt Windows wheels for 3.12/3.13).
    $pyLauncher = Get-Command py -ErrorAction SilentlyContinue
    if ($pyLauncher) {
        foreach ($tag in @('-3.12', '-3.13', '-3')) {
            $res = Invoke-NativeQuiet $pyLauncher.Source @($tag, '-c', 'import sys; print(sys.executable)')
            if ($res.Code -eq 0 -and $res.Output -and (Test-Path -LiteralPath $res.Output)) {
                $verRes = Invoke-NativeQuiet $res.Output @('--version')
                if ($verRes.Output -match '^Python 3\.(12|13)\.') {
                    $pyDir = Split-Path -Parent $res.Output
                    $env:PATH = "$pyDir;$env:PATH"
                    return @{ Exe = $res.Output; Version = $verRes.Output }
                }
            }
        }
    }

    # Also check common Python 3.12 / 3.13 install locations (standard + uv)
    $known = @(
        'C:\Python312\python.exe',
        (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\python.exe'),
        'C:\Python313\python.exe',
        (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python313\python.exe')
    )
    $uvRoot = Join-Path $env:APPDATA 'uv\python'
    if (Test-Path -LiteralPath $uvRoot) {
        $uv312 = Get-ChildItem -LiteralPath $uvRoot -Directory -Filter 'cpython-3.12*' -ErrorAction SilentlyContinue |
            ForEach-Object { Join-Path $_.FullName 'python.exe' }
        $uv313 = Get-ChildItem -LiteralPath $uvRoot -Directory -Filter 'cpython-3.13*' -ErrorAction SilentlyContinue |
            ForEach-Object { Join-Path $_.FullName 'python.exe' }
        $known = @($uv312) + $known + @($uv313)
    }
    foreach ($exe in $known) {
        if ($exe -and (Test-Path -LiteralPath $exe)) {
            $verRes = Invoke-NativeQuiet $exe @('--version')
            if ($verRes.Code -eq 0 -and $verRes.Output -match '^Python 3\.(12|13)\.') {
                $pyDir = Split-Path -Parent $exe
                $env:PATH = "$pyDir;$env:PATH"
                return @{ Exe = $exe; Version = $verRes.Output }
            }
        }
    }

    # Check python in PATH (skip WindowsApps stub; accept 3.12 / 3.13 directly)
    $pyCmd = Get-Command python -ErrorAction SilentlyContinue
    if ($pyCmd -and ($pyCmd.Source -notlike '*\WindowsApps\python.exe')) {
        $res = Invoke-NativeQuiet $pyCmd.Source @('--version')
        if ($res.Code -eq 0 -and $res.Output -match '^Python 3\.(12|13)\.') {
            return @{ Exe = $pyCmd.Source; Version = $res.Output }
        }
    }
    return $null
}

function Resolve-Psql {
    $cmd = Get-Command psql -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $pgRoots = @(
        (Join-Path $env:ProgramFiles 'PostgreSQL'),
        'C:\PostgreSQL'
    )
    foreach ($root in $pgRoots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $found = Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending |
            ForEach-Object { Join-Path $_.FullName 'bin\psql.exe' } |
            Where-Object { Test-Path -LiteralPath $_ } |
            Select-Object -First 1
        if ($found) { return $found }
    }
    return $null
}

function Test-TcpPort([int]$Port) {
    if (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue) {
        return $true
    }
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect('127.0.0.1', $Port, $null, $null)
        if ($iar.AsyncWaitHandle.WaitOne(1200, $false)) {
            $client.EndConnect($iar)
            return $true
        }
        return $false
    } catch {
        return $false
    } finally {
        try { $client.Close() } catch {}
    }
}

function Test-HttpOk([string]$Url, [int]$TimeoutSec = 3) {
    try {
        $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $TimeoutSec
        return ($r.StatusCode -ge 200 -and $r.StatusCode -lt 400)
    } catch {
        return $false
    }
}

function Set-EnvLine([string]$Key, [string]$Value) {
    $lines = if (Test-Path -LiteralPath $envFile) {
        @(Get-Content -LiteralPath $envFile)
    } else {
        @()
    }
    $updated = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "^$([regex]::Escape($Key))=") {
            $lines[$i] = "$Key=$Value"
            $updated = $true
        }
    }
    if (-not $updated) {
        $lines += "$Key=$Value"
    }
    Set-Content -LiteralPath $envFile -Value $lines -Encoding UTF8
}

function Load-DotEnv {
    if (-not (Test-Path -LiteralPath $envFile)) { return }
    foreach ($line in (Get-Content -LiteralPath $envFile -Encoding UTF8)) {
        $t = $line.Trim()
        if (-not $t -or $t.StartsWith('#')) { continue }
        $idx = $t.IndexOf('=')
        if ($idx -le 0) { continue }
        $k = $t.Substring(0, $idx).Trim()
        $raw = $t.Substring($idx + 1).Trim()
        # Strip inline `# ...` comments on unquoted values (matches python-dotenv / pydantic-settings)
        if ($raw.StartsWith('"') -and $raw.Length -ge 2) {
            $endQ = $raw.IndexOf('"', 1)
            $v = if ($endQ -gt 0) { $raw.Substring(1, $endQ - 1) } else { $raw.Trim('"') }
        } elseif ($raw.StartsWith("'") -and $raw.Length -ge 2) {
            $endQ = $raw.IndexOf("'", 1)
            $v = if ($endQ -gt 0) { $raw.Substring(1, $endQ - 1) } else { $raw.Trim("'") }
        } else {
            $hashIdx = $raw.IndexOf(' #')
            if ($hashIdx -lt 0) { $hashIdx = $raw.IndexOf("`t#") }
            $v = if ($hashIdx -ge 0) { $raw.Substring(0, $hashIdx).Trim() } else { $raw }
        }
        [Environment]::SetEnvironmentVariable($k, $v, 'Process')
    }
}

function Stop-NoDockerStack {
    param([switch]$KeepPortablePg)
    Write-Host '[STOP] Stopping Windows No-Docker services (API, Frontend, Local Redis shim)...' -ForegroundColor Yellow
    if (Test-Path -LiteralPath $pidFile) {
        try {
            $pids = Get-Content -LiteralPath $pidFile -Raw | ConvertFrom-Json
            foreach ($prop in $pids.PSObject.Properties) {
                $pId = [int]$prop.Value
                if ($pId -gt 0) {
                    Stop-Process -Id $pId -Force -ErrorAction SilentlyContinue
                    Write-Host "      Stopped $($prop.Name) (PID $pId)" -ForegroundColor Gray
                }
            }
        } catch {}
        Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
    }
    # Gracefully stop Portable PostgreSQL if running (preserves pgdata!)
    if (-not $KeepPortablePg) {
        $pgCtl = Join-Path $portablePgDir 'bin\pg_ctl.exe'
        if ((Test-Path -LiteralPath $pgCtl) -and (Test-Path -LiteralPath (Join-Path $portablePgData 'postmaster.pid'))) {
            $null = Invoke-NativeQuiet $pgCtl @('-D', $portablePgData, '-m', 'fast', 'stop')
            Write-Host '      Stopped Portable PostgreSQL 16 (data preserved in .codex-tmp\no-docker-win\pgdata).' -ForegroundColor Gray
        }
    }
    # Also clean any lingering CampusLoop vite/serve.py/shims on 5174, 8001, 6379, 9000
    foreach ($port in @(5174, 8001, 6379, 9000)) {
        $conns = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
        foreach ($c in $conns) {
            $proc = Get-CimInstance Win32_Process -Filter "ProcessId=$($c.OwningProcess)" -ErrorAction SilentlyContinue
            if ($proc -and $proc.CommandLine -and (
                $proc.CommandLine.Contains('vite.js') -or
                $proc.CommandLine.Contains('serve.py') -or
                $proc.CommandLine.Contains('local_redis_shim.py') -or
                $proc.CommandLine.Contains('local_media_shim.py')
            )) {
                Stop-Process -Id $c.OwningProcess -Force -ErrorAction SilentlyContinue
                Write-Host "      Cleaned CampusLoop process on port $port (PID $($c.OwningProcess))" -ForegroundColor Gray
            }
        }
    }
    Write-Host '[DONE] No-Docker services stopped. Local PostgreSQL data is preserved.' -ForegroundColor Green
}

function Ensure-PortablePostgres([string]$PythonExe) {
    $pgBin = Join-Path $portablePgDir 'bin'
    $initdb = Join-Path $pgBin 'initdb.exe'
    $pgCtl = Join-Path $pgBin 'pg_ctl.exe'
    $postgresExe = Join-Path $pgBin 'postgres.exe'

    if (-not (Test-Path -LiteralPath $postgresExe)) {
        $dlDir = Join-Path $repoRoot '.codex-tmp\downloads'
        $jarPath = Join-Path $dlDir 'embedded-postgres-16.6.0-win64.jar'
        $pgUrls = @(
            'https://maven.aliyun.com/repository/public/io/zonky/test/postgres/embedded-postgres-binaries-windows-amd64/16.6.0/embedded-postgres-binaries-windows-amd64-16.6.0.jar',
            'https://mirrors.huaweicloud.com/repository/maven/io/zonky/test/postgres/embedded-postgres-binaries-windows-amd64/16.6.0/embedded-postgres-binaries-windows-amd64-16.6.0.jar',
            'https://repo1.maven.org/maven2/io/zonky/test/postgres/embedded-postgres-binaries-windows-amd64/16.6.0/embedded-postgres-binaries-windows-amd64-16.6.0.jar'
        )
        if (-not ((Test-Path -LiteralPath $jarPath) -and ((Get-Item -LiteralPath $jarPath).Length -gt 15MB))) {
            Write-Host '      [FAST-PG] Downloading Portable PostgreSQL 16.6 (21.7 MB from Aliyun/Huawei China CDN, 8 threads)...' -ForegroundColor Cyan
            $ok = Download-WithProgressBar -Name 'Portable PostgreSQL 16.6 (21.7 MB · Zero-Install)' -Urls $pgUrls -DestPath $jarPath -Threads 8
            if (-not $ok) {
                throw 'Failed to download Portable PostgreSQL 16.6 from all mirrors. Check internet connection and retry (partial chunks are preserved for resume).'
            }
        } else {
            Write-Host "      [CACHE] Reusing cached Portable PostgreSQL 16.6 ($jarPath)." -ForegroundColor Cyan
        }

        Write-Host '      [EXTRACT] Unpacking Portable PostgreSQL 16.6 into .codex-tmp\no-docker-win\pgsql...' -ForegroundColor Cyan
        New-Item -ItemType Directory -Force -Path $portablePgDir | Out-Null
        $pgHelper = Join-Path $repoRoot 'scripts\launcher\portable_pg_helper.py'
        & $PythonExe $pgHelper 'extract' $jarPath $portablePgDir | Out-Host
        if ($LASTEXITCODE -ne 0 -or (-not (Test-Path -LiteralPath $postgresExe))) {
            throw 'Failed to extract Portable PostgreSQL 16.6.'
        }
        Write-Host '      [OK] Portable PostgreSQL 16.6 unpacked (zero UAC, zero password/Stack Builder popups!).' -ForegroundColor Green
    }

    # Ensure current user's own Windows SID has explicit full control on pgsql/pgdata so PostgreSQL's
    # CreateRestrictedToken() (which strips BUILTIN\Administrators) can still read share/postgres.bki
    # and write pgdata on Windows Administrator accounts.
    $aclStamp = Join-Path $portablePgDir '.acl_ready'
    $userSid = $null
    try { $userSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value } catch {}
    if ($userSid -and (-not (Test-Path -LiteralPath $aclStamp))) {
        $null = Invoke-NativeQuiet 'icacls' @($runtimeDir, '/grant', "*${userSid}:(OI)(CI)F", '/C', '/Q')
        $null = Invoke-NativeQuiet 'icacls' @($portablePgDir, '/grant', "*${userSid}:(OI)(CI)F", '/T', '/C', '/Q')
        Set-Content -LiteralPath $aclStamp -Value $userSid -Encoding UTF8
    }

    if (-not (Test-Path -LiteralPath (Join-Path $portablePgData 'PG_VERSION'))) {
        Write-Host '      [INITDB] Initializing project-local PostgreSQL data folder...' -ForegroundColor Cyan
        if (Test-Path -LiteralPath $portablePgData) {
            Remove-Item -LiteralPath $portablePgData -Recurse -Force -ErrorAction SilentlyContinue
        }
        New-Item -ItemType Directory -Force -Path $portablePgData | Out-Null
        if ($userSid) {
            $null = Invoke-NativeQuiet 'icacls' @($portablePgData, '/grant', "*${userSid}:(OI)(CI)F", '/T', '/C', '/Q')
        }
        $res = Invoke-NativeQuiet $initdb @('-D', $portablePgData, '-U', 'campusloop', '--auth=trust', '--encoding=UTF8', '--no-locale')
        if ($res.Code -ne 0) {
            throw "Portable PostgreSQL initdb failed: $($res.Output)"
        }
    }

    $pidMeta = Join-Path $portablePgData 'postmaster.pid'
    if (Test-Path -LiteralPath $pidMeta) {
        $lines = @(Get-Content -LiteralPath $pidMeta -ErrorAction SilentlyContinue)
        if ($lines.Count -ge 4 -and $lines[3] -match '^\d+$') {
            $existingPort = [int]$lines[3]
            if (Test-TcpPort $existingPort) {
                Write-Host "      [OK] Portable PostgreSQL 16.6 already running on 127.0.0.1:$existingPort" -ForegroundColor Green
                return $existingPort
            }
        }
        $null = Invoke-NativeQuiet $pgCtl @('-D', $portablePgData, '-m', 'immediate', 'stop')
        if ($lines.Count -ge 1 -and $lines[0] -match '^\d+$') {
            $staleProc = Get-Process -Id ([int]$lines[0]) -ErrorAction SilentlyContinue
            if (-not $staleProc -and (Test-Path -LiteralPath $pidMeta)) {
                Remove-Item -LiteralPath $pidMeta -Force -ErrorAction SilentlyContinue
            }
        }
    }
    # Choose port 5432 if free, else 15433 so it never conflicts with another local PG
    $pgPort = if (Test-TcpPort 5432) { 15433 } else { 5432 }

    $pgLog = Join-Path $runtimeDir 'portable-pg.log'
    $pgHelper = Join-Path $repoRoot 'scripts\launcher\portable_pg_helper.py'
    Write-Host "      [START] Starting Portable PostgreSQL 16.6 on 127.0.0.1:$pgPort..." -ForegroundColor Cyan
    # Start detached via Python portable_pg_helper.py so pg_ctl drops Admin privileges cleanly
    # and inherited handles never block PowerShell!
    & $PythonExe $pgHelper 'start' $pgCtl $portablePgData $pgLog "$pgPort" | Out-Host
    if ($LASTEXITCODE -ne 0) {
        throw "Portable PostgreSQL pg_ctl start failed (exit $LASTEXITCODE). Inspect $pgLog"
    }

    $deadline = (Get-Date).AddSeconds(15)
    while ((Get-Date) -lt $deadline) {
        if (Test-TcpPort $pgPort) {
            Write-Host "      [OK] Portable PostgreSQL 16.6 ready on 127.0.0.1:$pgPort" -ForegroundColor Green
            return $pgPort
        }
        Start-Sleep -Milliseconds 250
    }
    throw "Portable PostgreSQL did not start on port $pgPort. Inspect $pgLog"
}

function Get-FastNpmRegistry {
    if ($env:NPM_CONFIG_REGISTRY) { return $env:NPM_CONFIG_REGISTRY }
    try {
        $null = Invoke-WebRequest -Uri 'https://registry.npmmirror.com/-/ping' -UseBasicParsing -TimeoutSec 2
        return 'https://registry.npmmirror.com'
    } catch {
        return 'https://registry.npmjs.org'
    }
}

function Get-FastPipArgs {
    if ($env:PIP_INDEX_URL) { return @('-i', $env:PIP_INDEX_URL) }
    $mirrors = @(
        @{ Url = 'https://mirrors.aliyun.com/pypi/simple/'; Host = 'mirrors.aliyun.com' },
        @{ Url = 'https://mirrors.cloud.tencent.com/pypi/simple/'; Host = 'mirrors.cloud.tencent.com' },
        @{ Url = 'https://pypi.mirrors.ustc.edu.cn/simple/'; Host = 'pypi.mirrors.ustc.edu.cn' },
        @{ Url = 'https://pypi.tuna.tsinghua.edu.cn/simple/'; Host = 'pypi.tuna.tsinghua.edu.cn' }
    )
    foreach ($m in $mirrors) {
        try {
            $null = Invoke-WebRequest -Uri $m.Url -Method Head -UseBasicParsing -TimeoutSec 2
            return @('-i', $m.Url, '--trusted-host', $m.Host)
        } catch {}
    }
    return @()
}

function Offer-NoDockerWindowsInstall([array]$MissingItems) {
    Write-Host ''
    Write-Host '=========================================================================' -ForegroundColor Red
    Write-Host '  Missing Tools for No-Docker Mode / 无 Docker 模式缺少运行环境' -ForegroundColor Red
    Write-Host '=========================================================================' -ForegroundColor Red
    foreach ($m in $MissingItems) {
        Write-Host ("  [MISSING] {0,-18} -> {1}" -f $m.Name, $m.Url) -ForegroundColor Yellow
        if ($m.MirrorUrl) {
            Write-Host ("            Fast CN Mirror   -> {0}" -f $m.MirrorUrl) -ForegroundColor Cyan
        }
    }
    Write-Host ''
    if ($NoPause) {
        throw 'Missing prerequisites for No-Docker mode (see URLs above).'
    }
    Write-Host 'Choose how to install / 请选择安装方式:' -ForegroundColor Cyan
    Write-Host '  [1] Auto-download (China CDN + 8-thread resume + progress bar) & install (推荐，国内镜像8线程断点续传)' -ForegroundColor Green
    Write-Host '  [2] Open fast China mirror / official download pages in browser (打开浏览器手动下载)' -ForegroundColor White
    Write-Host '  [3] Cancel (取消)' -ForegroundColor Gray
    $choice = Read-Host 'Enter 1, 2, or 3'

    if ($choice -eq '1') {
        $dlDir = Join-Path $repoRoot '.codex-tmp\downloads'
        foreach ($m in $MissingItems) {
            Install-MissingToolWithProgress -Item $m -DownloadDir $dlDir
        }
        Write-Host '[INFO] Tools installed. Please reopen CampusLoop_Launcher.exe and click Start Without Docker again.' -ForegroundColor Green
        throw 'Installation complete — please reopen the launcher so PATH updates take effect.'
    }
    elseif ($choice -eq '2') {
        foreach ($m in $MissingItems) {
            $u = if ($m.MirrorUrl) { $m.MirrorUrl } else { $m.Url }
            if ($u -like 'http*') { Start-Process $u }
        }
        throw 'Download pages opened in browser. After installing, click Start Without Docker again.'
    }
    throw 'Please install/start the tools above (or use Docker mode), then retry.'
}

function Assert-NoDockerPrereqs {
    Write-Host '[1/6] Checking Windows No-Docker prerequisites (Python 3.12+, Node 20+, Portable PG 16.6)...' -ForegroundColor Cyan
    $missing = @()

    $py = Resolve-RealPython
    if (-not $py) {
        $missing += @{
            Name = 'Python 3.12.8 (26 MB)'
            WingetId = 'Python.Python.3.12'
            Url = 'https://www.python.org/downloads/'
            MirrorUrl = 'https://npmmirror.com/mirrors/python/3.12.8/'
            DirectUrls = @(
                'https://npmmirror.com/mirrors/python/3.12.8/python-3.12.8-amd64.exe',
                'https://mirrors.huaweicloud.com/python/3.12.8/python-3.12.8-amd64.exe',
                'https://www.python.org/ftp/python/3.12.8/python-3.12.8-amd64.exe'
            )
            FileName = 'python-3.12.8-amd64.exe'
            InstallerArgs = @('/passive', 'InstallAllUsers=1', 'PrependPath=1', 'Include_pip=1')
            InstallTip = @(
                '1) If Windows UAC pops up, click "Yes" (若弹出系统授权提示，请点“是”).',
                '2) Python 3.12 will install automatically with a progress bar and add PATH.'
            )
        }
    } else {
        Write-Host "      [OK] $($py.Version)" -ForegroundColor Green
    }

    $node = Get-Command node -ErrorAction SilentlyContinue
    if (-not $node) {
        $missing += @{
            Name = 'Node.js 20.18.3 LTS (25 MB)'
            WingetId = 'OpenJS.NodeJS.LTS'
            Url = 'https://nodejs.org/'
            MirrorUrl = 'https://npmmirror.com/mirrors/node/latest-v20.x/'
            DirectUrls = @(
                'https://npmmirror.com/mirrors/node/v20.18.3/node-v20.18.3-x64.msi',
                'https://mirrors.tuna.tsinghua.edu.cn/nodejs-release/v20.18.3/node-v20.18.3-x64.msi',
                'https://nodejs.org/dist/v20.18.3/node-v20.18.3-x64.msi'
            )
            FileName = 'node-v20.18.3-x64.msi'
            InstallTip = @(
                '1) If Windows UAC pops up, click "Yes" (若弹出系统授权提示，请点“是”).',
                '2) Node.js 20 LTS will install automatically with a progress bar.'
            )
        }
    } else {
        $nv = (Invoke-NativeQuiet 'node' @('--version')).Output
        Write-Host "      [OK] Node.js $nv" -ForegroundColor Green
    }

    # PostgreSQL 16: prefer zero-install Portable PG 16.6 (21.7 MB from Aliyun/Huawei China CDN,
    # zero UAC, zero password/Stack Builder popups), unless a system PG on 5432 is ALREADY configured
    # and reachable for user/db "campusloop".
    $psql = Resolve-Psql
    $usePortablePg = $true
    $portableBin = Join-Path $portablePgDir 'bin\postgres.exe'
    if (Test-Path -LiteralPath $portableBin) {
        Write-Host '      [OK] Portable PostgreSQL 16.6 unpacked (zero-install, project-local).' -ForegroundColor Green
    } elseif ($psql -and (Test-TcpPort 5432)) {
        $prevPass = $env:PGPASSWORD
        $prevTo = $env:PGCONNECT_TIMEOUT
        try {
            $env:PGPASSWORD = 'campusloop'
            $env:PGCONNECT_TIMEOUT = '2'
            $probe = Invoke-NativeQuiet $psql @('-w', '-h', '127.0.0.1', '-p', '5432', '-U', 'campusloop', '-d', 'campusloop', '-c', 'SELECT 1;')
            if ($probe.Code -eq 0) {
                $usePortablePg = $false
                Write-Host '      [OK] Existing local PostgreSQL reachable on 127.0.0.1:5432 (user/db campusloop).' -ForegroundColor Green
            }
        } finally {
            $env:PGPASSWORD = $prevPass
            $env:PGCONNECT_TIMEOUT = $prevTo
        }
        if ($usePortablePg) {
            Write-Host '      [AUTO] Portable PostgreSQL 16.6 (21.7 MB · China CDN · zero popups) will be used automatically.' -ForegroundColor Cyan
        }
    } else {
        Write-Host '      [AUTO] Portable PostgreSQL 16.6 (21.7 MB · China CDN · zero popups) will be set up in step [4/6].' -ForegroundColor Cyan
    }

    if ($missing.Count -gt 0) {
        Offer-NoDockerWindowsInstall $missing
    }
    return @{ Python = $py.Exe; Psql = $psql; UsePortablePg = $usePortablePg }
}

function Initialize-NoDockerEnv($Tools) {
    New-Item -ItemType Directory -Force -Path $runtimeDir | Out-Null
    $venvPy = Join-Path $venvDir 'Scripts\python.exe'
    $venvAlembic = Join-Path $venvDir 'Scripts\alembic.exe'
    $depsStamp = Join-Path $venvDir '.deps_ready'
    $vitePath = Join-Path $repoRoot 'frontend\node_modules\vite\bin\vite.js'

    $needVenv = -not (Test-Path -LiteralPath $depsStamp)
    $needNpm = -not (Test-Path -LiteralPath $vitePath)
    $npmBgProc = $null
    $npmRegUsed = ''
    $npmOutLog = Join-Path $runtimeDir 'npm-ci.log'
    $npmErrLog = Join-Path $runtimeDir 'npm-ci-err.log'

    # When BOTH backend venv & frontend node_modules need first-time install, run npm ci in parallel!
    if ($needVenv -and $needNpm) {
        $npmRegUsed = Get-FastNpmRegistry
        $npmCmd = (Get-Command npm.cmd -ErrorAction SilentlyContinue)
        if (-not $npmCmd) { $npmCmd = (Get-Command npm -ErrorAction SilentlyContinue) }
        if ($npmCmd) {
            Write-Host "[2/6+3/6] Parallel first-time setup: running frontend npm ci ($npmRegUsed) in background while installing Python packages..." -ForegroundColor Cyan
            $npmBgProc = Start-Process -FilePath $npmCmd.Source -WorkingDirectory (Join-Path $repoRoot 'frontend') -WindowStyle Hidden -PassThru `
                -ArgumentList @('ci', "--registry=$npmRegUsed", '--loglevel=info') `
                -RedirectStandardOutput $npmOutLog `
                -RedirectStandardError $npmErrLog
        }
    }

    Write-Host '[2/6] Preparing Python virtual environment & backend runtime packages...' -ForegroundColor Cyan
    if ($needVenv) {
        if (Test-Path -LiteralPath $venvDir) {
            Remove-Item -LiteralPath $venvDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        & $Tools.Python -m venv $venvDir | Out-Host
        if ($LASTEXITCODE -ne 0) { throw 'Failed to create Python venv.' }

        # Build runtime-only requirements (skip dev-only ruff/pytest to save ~15 MB download; keep httpx!)
        $reqSrc = Join-Path $repoRoot 'backend\requirements.txt'
        $reqRuntime = Join-Path $runtimeDir 'requirements-runtime.txt'
        $runtimeLines = @(Get-Content -LiteralPath $reqSrc | Where-Object { $_ -notmatch '^\s*(ruff|pytest)\b' })
        Set-Content -LiteralPath $reqRuntime -Value $runtimeLines -Encoding UTF8

        $pipMirror = Get-FastPipArgs
        if ($pipMirror.Count -gt 0) {
            Write-Host "      [MIRROR] Using fast PyPI mirror: $($pipMirror[1])" -ForegroundColor Cyan
        }
        $prev = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        & $venvPy -m pip install --progress-bar on @pipMirror -r $reqRuntime | Out-Host
        $pipCode = $LASTEXITCODE
        if ($pipCode -ne 0 -and $pipMirror.Count -gt 0) {
            Write-Host '      [RETRY] Primary mirror failed, retrying with official PyPI...' -ForegroundColor Yellow
            & $venvPy -m pip install --progress-bar on -r $reqRuntime | Out-Host
            $pipCode = $LASTEXITCODE
        }
        $ErrorActionPreference = $prev
        if ($pipCode -ne 0) { throw 'pip install failed for backend runtime requirements.' }
        Set-Content -LiteralPath $depsStamp -Value (Get-Date -Format 'o') -Encoding UTF8
    } else {
        Write-Host '      [OK] Python venv already installed.' -ForegroundColor Green
    }

    Write-Host '[3/6] Checking frontend packages (frontend/node_modules)...' -ForegroundColor Cyan
    if ($npmBgProc) {
        if (-not $npmBgProc.HasExited) {
            Write-Host '      [WAIT] Waiting for parallel frontend npm ci to finish...' -ForegroundColor Cyan
            $npmBgProc.WaitForExit()
        }
        if ($npmBgProc.ExitCode -eq 0 -and (Test-Path -LiteralPath $vitePath)) {
            Write-Host '      [OK] Parallel frontend npm ci finished.' -ForegroundColor Green
        } else {
            Write-Host '      [RETRY] Parallel npm ci mirror failed; retrying foreground with official npm registry...' -ForegroundColor Yellow
            Push-Location (Join-Path $repoRoot 'frontend')
            try {
                $prev = $ErrorActionPreference
                $ErrorActionPreference = 'Continue'
                & npm ci --registry='https://registry.npmjs.org' --loglevel=info | Out-Host
                $npmCode = $LASTEXITCODE
                $ErrorActionPreference = $prev
                if ($npmCode -ne 0) { throw "npm ci failed in frontend/. Inspect $npmErrLog" }
            } finally { Pop-Location }
        }
    } elseif ($needNpm) {
        $reg = Get-FastNpmRegistry
        Write-Host "      [MIRROR] Installing frontend packages via $reg ..." -ForegroundColor Cyan
        Push-Location (Join-Path $repoRoot 'frontend')
        try {
            $prev = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            & npm ci --registry="$reg" --loglevel=info | Out-Host
            $npmCode = $LASTEXITCODE
            if ($npmCode -ne 0 -and $reg -ne 'https://registry.npmjs.org') {
                Write-Host '      [RETRY] Mirror failed, retrying with official npm registry...' -ForegroundColor Yellow
                & npm ci --registry='https://registry.npmjs.org' --loglevel=info | Out-Host
                $npmCode = $LASTEXITCODE
            }
            $ErrorActionPreference = $prev
            if ($npmCode -ne 0) { throw 'npm ci failed in frontend/.' }
        } finally { Pop-Location }
    } else {
        Write-Host '      [OK] Frontend packages ready.' -ForegroundColor Green
    }

    Write-Host '[4/6] Initializing local PostgreSQL database & .env secrets...' -ForegroundColor Cyan
    if (-not (Test-Path -LiteralPath $envFile)) {
        Copy-Item -LiteralPath (Join-Path $repoRoot '.env.example') -Destination $envFile
    }
    & $venvPy (Join-Path $repoRoot 'backend\scripts\init_local.py') | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'init_local.py failed.' }

    $pgPort = 5432
    if ($Tools.UsePortablePg) {
        $pgPort = [int](@(Ensure-PortablePostgres $Tools.Python)[-1])
        # Ensure database "campusloop" exists via venv psycopg (zero psql.exe dependency)
        $pgHelper = Join-Path $repoRoot 'scripts\launcher\portable_pg_helper.py'
        $dbRes = Invoke-NativeQuiet $venvPy @($pgHelper, 'ensure-db', "$pgPort")
        if ($dbRes.Code -ne 0) {
            if ($dbRes.Output -match 'timed out|timeout expired') {
                throw "Portable PostgreSQL is listening on 127.0.0.1:$pgPort, but local TCP connection timed out. Check local security software/firewall or VPN TUN mode, allow postgres.exe / 127.0.0.1, or use Docker mode."
            }
            throw "Failed to initialize Portable PostgreSQL database on 127.0.0.1:${pgPort}: $($dbRes.Output)"
        }
        Write-Host "      [OK] Portable PostgreSQL database 'campusloop' ready on 127.0.0.1:$pgPort." -ForegroundColor Green
    }
    elseif ($Tools.Psql) {
        $prevPgPass = $env:PGPASSWORD
        $prevPgTimeout = $env:PGCONNECT_TIMEOUT
        try {
            $env:PGCONNECT_TIMEOUT = '4'
            $env:PGPASSWORD = 'campusloop'
            $testUser = Invoke-NativeQuiet $Tools.Psql @('-w', '-h', '127.0.0.1', '-p', '5432', '-U', 'campusloop', '-d', 'campusloop', '-c', 'SELECT 1;')
            if ($testUser.Code -eq 0) {
                Write-Host '      [OK] Local PostgreSQL user & database "campusloop" already ready.' -ForegroundColor Green
            } elseif ($testUser.Output -match 'timed out|timeout expired') {
                throw 'Local PostgreSQL is listening on 5432, but TCP connection to 127.0.0.1:5432 timed out. If you use a VPN/TUN proxy (e.g. Clash/Mihomo TUN mode) or firewall, pause TUN mode or bypass 127.0.0.1, then retry.'
            } else {
                $superOk = $false
                foreach ($cand in @('campusloop', 'postgres', '')) {
                    $env:PGPASSWORD = $cand
                    $chk = Invoke-NativeQuiet $Tools.Psql @('-w', '-h', '127.0.0.1', '-p', '5432', '-U', 'postgres', '-d', 'postgres', '-c', 'SELECT 1;')
                    if ($chk.Code -eq 0) { $superOk = $true; break }
                }
                if (-not $superOk -and (-not $NoPause)) {
                    Write-Host ''
                    Write-Host '  [INPUT] Local PostgreSQL superuser "postgres" requires the password you set during install.' -ForegroundColor Yellow
                    Write-Host '          请输入你安装 PostgreSQL 时设置的管理员密码（默认建议为 campusloop）:' -ForegroundColor Yellow
                    $entered = Read-Host '  PostgreSQL postgres password'
                    $env:PGPASSWORD = $entered
                    $chk = Invoke-NativeQuiet $Tools.Psql @('-w', '-h', '127.0.0.1', '-p', '5432', '-U', 'postgres', '-d', 'postgres', '-c', 'SELECT 1;')
                    $superOk = ($chk.Code -eq 0)
                }
                if ($superOk) {
                    $null = Invoke-NativeQuiet $Tools.Psql @('-w', '-h', '127.0.0.1', '-p', '5432', '-U', 'postgres', '-d', 'postgres', '-c', "CREATE USER campusloop WITH PASSWORD 'campusloop';")
                    $null = Invoke-NativeQuiet $Tools.Psql @('-w', '-h', '127.0.0.1', '-p', '5432', '-U', 'postgres', '-d', 'postgres', '-c', "ALTER USER campusloop WITH PASSWORD 'campusloop';")
                    $null = Invoke-NativeQuiet $Tools.Psql @('-w', '-h', '127.0.0.1', '-p', '5432', '-U', 'postgres', '-d', 'postgres', '-c', 'CREATE DATABASE campusloop OWNER campusloop;')
                    Write-Host '      [OK] Created/verified PostgreSQL user & database "campusloop".' -ForegroundColor Green
                } else {
                    Write-Warning 'Could not authenticate as local PostgreSQL superuser "postgres". Will still attempt Alembic using .env DATABASE_URL.'
                }
            }
        } finally {
            $env:PGPASSWORD = $prevPgPass
            $env:PGCONNECT_TIMEOUT = $prevPgTimeout
        }
    }

    Set-EnvLine 'DATABASE_URL' "postgresql+psycopg://campusloop:campusloop@127.0.0.1:$pgPort/campusloop"
    Set-EnvLine 'REDIS_URL' 'redis://127.0.0.1:6379/0'
    Set-EnvLine 'MINIO_ENDPOINT' '127.0.0.1:9000'
    Set-EnvLine 'S3_PUBLIC_BASE_URL' 'http://127.0.0.1:9000/campusloop-public'
    Set-EnvLine 'VITE_API_BASE_URL' 'http://127.0.0.1:8001'
    Set-EnvLine 'CORS_ORIGINS' 'http://127.0.0.1:5174,http://localhost:5174,http://localhost:5173'

    Load-DotEnv
    Push-Location (Join-Path $repoRoot 'backend')
    try {
        $prev = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        & $venvAlembic upgrade head | Out-Host
        $alembicCode = $LASTEXITCODE
        $ErrorActionPreference = $prev
        if ($alembicCode -ne 0) {
            throw "Alembic migration failed against 127.0.0.1:$pgPort. Inspect .codex-tmp\no-docker-win\portable-pg.log or update DATABASE_URL in .env."
        }
        $env:PYTHONPATH = "$(Join-Path $repoRoot 'backend');$repoRoot"
        $prev = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        & $venvPy (Join-Path $repoRoot 'backend\scripts\seed.py') --if-empty --skip-media | Out-Host
        $seedCode = $LASTEXITCODE
        $ErrorActionPreference = $prev
        if ($seedCode -ne 0) { throw 'Demo seeding failed.' }
    } finally { Pop-Location }
    Write-Host '      [OK] Migrations (0001-0013) & 3-role demo seed complete.' -ForegroundColor Green
    return $venvPy
}

Write-Host ''
Write-Host '=========================================================================' -ForegroundColor Magenta
Write-Host '  CampusLoop Windows NO-DOCKER Mode  |  JC2001 Group 5' -ForegroundColor White
Write-Host '=========================================================================' -ForegroundColor Magenta
Write-Host "  Project : $repoRoot" -ForegroundColor Gray
Write-Host "  Action  : $Action" -ForegroundColor Gray
Write-Host ''

$exitCode = 0
try {
    if ($Action -eq 'Stop') {
        Stop-NoDockerStack
    }
    elseif ($Action -eq 'Status') {
        $pgPortUp = if (Test-TcpPort 5432) { 5432 } elseif (Test-TcpPort 15433) { 15433 } else { 0 }
        $pgOk = ($pgPortUp -gt 0)
        $rdOk = Test-TcpPort 6379
        $mdOk = Test-HttpOk 'http://127.0.0.1:9000/minio/health/live'
        $apiOk = Test-HttpOk 'http://127.0.0.1:8001/ready'
        $uiOk = Test-HttpOk 'http://127.0.0.1:5174/market'
        $pgLabel = if ($pgOk) { "PostgreSQL (:$pgPortUp)" } else { 'PostgreSQL (:5432)' }
        Write-Host ("  {0,-19}: {1}" -f $pgLabel, $(if ($pgOk) { 'ONLINE' } else { 'OFFLINE' })) -ForegroundColor $(if ($pgOk) { 'Green' } else { 'DarkGray' })
        Write-Host ("  Redis/Shim (:6379) : {0}" -f $(if ($rdOk) { 'ONLINE' } else { 'OFFLINE' })) -ForegroundColor $(if ($rdOk) { 'Green' } else { 'DarkGray' })
        Write-Host ("  Media Shim (:9000) : {0}" -f $(if ($mdOk) { 'ONLINE' } else { 'OFFLINE' })) -ForegroundColor $(if ($mdOk) { 'Green' } else { 'DarkGray' })
        Write-Host ("  Backend API (:8001): {0}" -f $(if ($apiOk) { 'HEALTHY' } else { 'OFFLINE' })) -ForegroundColor $(if ($apiOk) { 'Green' } else { 'DarkGray' })
        Write-Host ("  Frontend UI (:5174): {0}" -f $(if ($uiOk) { 'HEALTHY' } else { 'OFFLINE' })) -ForegroundColor $(if ($uiOk) { 'Green' } else { 'DarkGray' })
    }
    elseif ($Action -eq 'Install') {
        $tools = Assert-NoDockerPrereqs
        $null = Initialize-NoDockerEnv $tools
        Write-Host '[DONE] No-Docker installation finished. Run Start to launch CampusLoop.' -ForegroundColor Green
    }
    else {
        $tools = Assert-NoDockerPrereqs

        # Clean any stale No-Docker API/Vite/Redis/Media processes BEFORE starting Portable PG & API
        Stop-NoDockerStack -KeepPortablePg
        $port8001 = Get-NetTCPConnection -LocalPort 8001 -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($port8001) {
            $p8001 = Get-CimInstance Win32_Process -Filter "ProcessId=$($port8001.OwningProcess)" -ErrorAction SilentlyContinue
            if ($p8001 -and $p8001.Name -like '*docker*') {
                throw 'Port 8001 is currently used by CampusLoop Docker containers. Click "Stop Safely" first to switch to No-Docker mode (or open http://127.0.0.1:5174/ to use Docker mode).'
            }
            throw "Port 8001 is occupied by $($p8001.Name) (PID $($port8001.OwningProcess)). Close it and retry."
        }

        $venvPy = [string](@(Initialize-NoDockerEnv $tools)[-1])
        New-Item -ItemType Directory -Force -Path $runtimeDir | Out-Null
        $pids = @{}

        Write-Host '[5/6] Launching Local Redis shim (:6379), Local Media shim (:9000), API (:8001) & UI (:5174)...' -ForegroundColor Cyan
        if (-not (Test-TcpPort 6379)) {
            $redisScript = Join-Path $repoRoot 'scripts\launcher\local_redis_shim.py'
            $shim = Start-Process -FilePath $venvPy -WindowStyle Hidden -PassThru `
                -ArgumentList @(('"' + $redisScript + '"'), '--host', '127.0.0.1', '--port', '6379') `
                -RedirectStandardOutput (Join-Path $runtimeDir 'redis-shim.log') `
                -RedirectStandardError (Join-Path $runtimeDir 'redis-shim-err.log')
            $pids['redis_shim'] = $shim.Id
            Start-Sleep -Milliseconds 500
            Write-Host "      [OK] Built-in local Redis rate-limit server started (PID $($shim.Id))." -ForegroundColor Green
        } else {
            Write-Host '      [OK] Using existing local Redis server on 127.0.0.1:6379.' -ForegroundColor Green
        }

        if (-not (Test-TcpPort 9000)) {
            $mediaScript = Join-Path $repoRoot 'scripts\launcher\local_media_shim.py'
            $mediaDir = Join-Path $runtimeDir 'media'
            $mShim = Start-Process -FilePath $venvPy -WindowStyle Hidden -PassThru `
                -ArgumentList @(('"' + $mediaScript + '"'), '--host', '127.0.0.1', '--port', '9000', '--storage-dir', ('"' + $mediaDir + '"')) `
                -RedirectStandardOutput (Join-Path $runtimeDir 'media-shim.log') `
                -RedirectStandardError (Join-Path $runtimeDir 'media-shim-err.log')
            $pids['media_shim'] = $mShim.Id
            Start-Sleep -Milliseconds 400
            Write-Host "      [OK] Built-in local S3/Media server started on :9000 (PID $($mShim.Id)) — 381 seed images + live uploads ready!" -ForegroundColor Green
        } else {
            Write-Host '      [OK] Using existing local media/MinIO service on 127.0.0.1:9000.' -ForegroundColor Green
        }

        Load-DotEnv
        $env:PYTHONPATH = "$(Join-Path $repoRoot 'backend');$repoRoot"
        $env:API_HOST = '127.0.0.1'
        $env:API_PORT = '8001'
        $env:MATCHING_WORKER_INPROCESS = 'true'
        $env:BASELINE_INPROCESS = 'true'

        $serveScript = Join-Path $repoRoot 'backend\scripts\serve.py'
        $apiProc = Start-Process -FilePath $venvPy -WorkingDirectory (Join-Path $repoRoot 'backend') -WindowStyle Hidden -PassThru `
            -ArgumentList @(('"' + $serveScript + '"')) `
            -RedirectStandardOutput (Join-Path $runtimeDir 'api.log') `
            -RedirectStandardError (Join-Path $runtimeDir 'api-err.log')
        $pids['api'] = $apiProc.Id
        Write-Host "      [OK] Backend API + in-process M7/M8 + Worker started (PID $($apiProc.Id))." -ForegroundColor Green

        $vitePath = Join-Path $repoRoot 'frontend\node_modules\vite\bin\vite.js'
        $env:VITE_API_BASE_URL = 'http://127.0.0.1:8001'
        $uiProc = Start-Process -FilePath (Get-Command node).Source -WorkingDirectory (Join-Path $repoRoot 'frontend') -WindowStyle Hidden -PassThru `
            -ArgumentList @(('"' + $vitePath + '"'), '--host', '127.0.0.1', '--port', '5174', '--strictPort') `
            -RedirectStandardOutput (Join-Path $runtimeDir 'vite.log') `
            -RedirectStandardError (Join-Path $runtimeDir 'vite-err.log')
        $pids['vite'] = $uiProc.Id
        Write-Host "      [OK] React Frontend UI started (PID $($uiProc.Id))." -ForegroundColor Green

        $pids | ConvertTo-Json | Set-Content -LiteralPath $pidFile -Encoding UTF8

        Write-Host '[6/6] Waiting for live health checks (/ready, /market & media :9000)...' -ForegroundColor Cyan
        $deadline = (Get-Date).AddSeconds(35)
        $apiOk = $false; $uiOk = $false; $mediaOk = $false
        while ((Get-Date) -lt $deadline) {
            if (-not $apiOk)   { $apiOk   = Test-HttpOk 'http://127.0.0.1:8001/ready' 2 }
            if (-not $uiOk)    { $uiOk    = Test-HttpOk 'http://127.0.0.1:5174/market' 2 }
            if (-not $mediaOk) { $mediaOk = Test-HttpOk 'http://127.0.0.1:9000/minio/health/live' 2 }
            if ($apiOk -and $uiOk -and $mediaOk) { break }
            Start-Sleep -Milliseconds 600
        }
        if (-not $apiOk) { throw "Backend API did not become ready. Check $runtimeDir\api-err.log" }
        if (-not $uiOk)  { throw "Frontend UI did not become ready. Check $runtimeDir\vite-err.log" }

        Write-Host ''
        Write-Host '=========================================================================' -ForegroundColor Green
        Write-Host '  CampusLoop is READY (Windows No-Docker Mode)!' -ForegroundColor Green
        Write-Host '=========================================================================' -ForegroundColor Green
        Write-Host '  Homepage      : http://127.0.0.1:5174/' -ForegroundColor White
        Write-Host '  Marketplace   : http://127.0.0.1:5174/market' -ForegroundColor Gray
        Write-Host '  Admin Console : http://127.0.0.1:5174/admin' -ForegroundColor White
        Write-Host '  API Docs      : http://127.0.0.1:8001/docs' -ForegroundColor White
        Write-Host '  Media Service : http://127.0.0.1:9000 (built-in S3 shim: 381 seed photos + uploads)' -ForegroundColor Gray
        Write-Host '  Note          : Full marketplace, 381 product images, image uploads, chat,' -ForegroundColor DarkYellow
        Write-Host '                  offers, meetups, reviews, wanted matching & admin console ready!' -ForegroundColor DarkYellow
        Write-Host ''
        Write-Host '  Demo Accounts:' -ForegroundColor Cyan
        Write-Host '    Seller (Xiao Lin)  : demo.seller@example.invalid  /  CampusDemo@2026' -ForegroundColor Gray
        Write-Host '    Buyer  (Xiao Zhou) : demo.buyer@example.invalid   /  CampusDemo@2026' -ForegroundColor Gray
        Write-Host '    Admin  (Fresh DB)  : admin.demo@example.com       /  Demo@12345' -ForegroundColor Gray
        Write-Host '=========================================================================' -ForegroundColor Green

        if (-not $NoBrowser) {
            Start-Process 'http://127.0.0.1:5174/'
        }
    }
}
catch {
    $exitCode = 1
    Write-Host ''
    Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ''
}

if (-not $NoPause) {
    Write-Host ''
    $null = Read-Host 'Press Enter to close this window'
}
exit $exitCode
