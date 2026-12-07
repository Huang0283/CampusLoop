[CmdletBinding()]
param(
    [ValidateSet('Start', 'Stop', 'Status', 'Rebuild', 'Logs')][string]$Action = 'Start',
    [switch]$NoBrowser,
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$startScript = Join-Path $repoRoot 'scripts\start-local.ps1'
$dlHelper = Join-Path $PSScriptRoot 'download_helper.ps1'
if (Test-Path -LiteralPath $dlHelper) { . $dlHelper }
$composeArgs = @(
    'compose', '--project-directory', $repoRoot, '-p', 'campusloop-local',
    '-f', (Join-Path $repoRoot 'docker-compose.yml'),
    '-f', (Join-Path $repoRoot 'compose.local.yml')
)

function Write-Banner {
    Write-Host ''
    Write-Host '=========================================================================' -ForegroundColor Cyan
    Write-Host '  CampusLoop One-Click Launcher  |  JC2001 Group 5' -ForegroundColor White
    Write-Host '=========================================================================' -ForegroundColor Cyan
    Write-Host "  Project : $repoRoot" -ForegroundColor Gray
    Write-Host "  Action  : $Action" -ForegroundColor Gray
    Write-Host ''
}

function Write-Step([string]$Tag, [string]$Message) {
    Write-Host "[$Tag] $Message" -ForegroundColor Cyan
}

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

function Test-DockerReady {
    $res = Invoke-NativeQuiet 'docker' @('info', '--format', '{{.ServerVersion}}')
    return ($res.Code -eq 0)
}

function Resolve-RealPython {
    # Prefer Python 3.12 -> 3.13 first (compatible with all pinned wheels), skipping WindowsApps stub.
    $pyLauncher = Get-Command py -ErrorAction SilentlyContinue
    if ($pyLauncher) {
        foreach ($tag in @('-3.12', '-3.13', '-3')) {
            $res = Invoke-NativeQuiet $pyLauncher.Source @($tag, '-c', 'import sys; print(sys.executable)')
            if ($res.Code -eq 0 -and $res.Output -and (Test-Path -LiteralPath $res.Output)) {
                $verRes = Invoke-NativeQuiet $res.Output @('--version')
                if ($verRes.Code -eq 0 -and $verRes.Output -match '^Python 3\.') {
                    $pyDir = Split-Path -Parent $res.Output
                    $env:PATH = "$pyDir;$env:PATH"
                    return @{ Exe = $res.Output; Version = $verRes.Output }
                }
            }
        }
    }

    $pyCmd = Get-Command python -ErrorAction SilentlyContinue
    if ($pyCmd -and ($pyCmd.Source -notlike '*\WindowsApps\python.exe')) {
        $res = Invoke-NativeQuiet $pyCmd.Source @('--version')
        if ($res.Code -eq 0 -and $res.Output -match '^Python 3\.') {
            return @{ Exe = $pyCmd.Source; Version = $res.Output }
        }
    }
    return $null
}

function Refresh-ProcessPath {
    $m = [Environment]::GetEnvironmentVariable('PATH', 'Machine')
    $u = [Environment]::GetEnvironmentVariable('PATH', 'User')
    $env:PATH = "$m;$u"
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

function Offer-WindowsInstall([array]$MissingItems) {
    Write-Host ''
    Write-Host '=========================================================================' -ForegroundColor Red
    Write-Host '  Missing Required Software / 缺少运行环境' -ForegroundColor Red
    Write-Host '=========================================================================' -ForegroundColor Red
    foreach ($m in $MissingItems) {
        Write-Host ("  [MISSING] {0,-18} -> {1}" -f $m.Name, $m.Url) -ForegroundColor Yellow
        if ($m.MirrorUrl) {
            Write-Host ("            Fast CN Mirror   -> {0}" -f $m.MirrorUrl) -ForegroundColor Cyan
        }
    }
    Write-Host ''

    if ($NoPause) {
        throw 'Missing prerequisites (see official download URLs above).'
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
        Refresh-ProcessPath
        Write-Host ''
        Write-Host '[INFO] Installation finished! Please restart CampusLoop_Launcher.exe (and open Docker Desktop if newly installed).' -ForegroundColor Green
        throw 'Tools installed — please reopen CampusLoop_Launcher.exe so Windows picks up the new PATH.'
    }
    elseif ($choice -eq '2') {
        foreach ($m in $MissingItems) {
            $targetUrl = if ($m.MirrorUrl) { $m.MirrorUrl } else { $m.Url }
            Write-Host "Opening $targetUrl ..." -ForegroundColor Cyan
            Start-Process $targetUrl
        }
        throw 'Download pages opened in your browser. Install the tools, then click Start again.'
    }
    throw 'Please install the missing tools above (or click "Start Without Docker" which auto-bundles 21.7 MB Portable PostgreSQL 16), then retry.'
}

function Assert-Prerequisites {
    Write-Step '1/6' 'Checking required tools (Docker, Node.js, Python)...'
    $missing = @()

    $dockerCmd = Get-Command docker -ErrorAction SilentlyContinue
    if (-not $dockerCmd) {
        $missing += @{
            Name = 'Docker Desktop (576 MB)'
            WingetId = 'Docker.DockerDesktop'
            Url = 'https://www.docker.com/products/docker-desktop/'
            MirrorUrl = ''
            DirectUrl = 'https://desktop.docker.com/win/main/amd64/Docker%20Desktop%20Installer.exe'
            FileName = 'DockerDesktopInstaller.exe'
            InstallTip = @(
                '1) If Windows UAC pops up, click "Yes" (若弹出系统授权提示，请点“是”).',
                '2) Keep "Use WSL 2 instead of Hyper-V" checked and click OK.',
                '3) After install finishes, click "Close and log out" (or reboot if asked), then open Docker Desktop.'
            )
        }
    } else {
        $dRes = Invoke-NativeQuiet 'docker' @('--version')
        Write-Host "      [OK] $($dRes.Output)" -ForegroundColor Green
    }

    $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
    if (-not $nodeCmd) {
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
        $nRes = Invoke-NativeQuiet 'node' @('--version')
        $nVer = $nRes.Output
        Write-Host "      [OK] Node.js $nVer" -ForegroundColor Green
        if ($nVer -match '^v(\d+)\.' -and ([int]$Matches[1] -lt 18)) {
            Write-Warning "Node.js 20+ is recommended (detected $nVer)."
        }
    }

    $pyInfo = Resolve-RealPython
    if (-not $pyInfo) {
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
        Write-Host "      [OK] $($pyInfo.Version) ($($pyInfo.Exe))" -ForegroundColor Green
    }

    if ($missing.Count -gt 0) {
        Offer-WindowsInstall $missing
    }
}

function Ensure-DockerRunning {
    Write-Step '2/6' 'Checking Docker engine health...'
    if (Test-DockerReady) {
        Write-Host '      [OK] Docker engine is running.' -ForegroundColor Green
        return
    }

    $candidates = @(
        (Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Docker\Docker Desktop.exe')
    )
    $dockerExe = $candidates | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1
    if ($dockerExe) {
        Write-Host '      [WAIT] Docker Desktop is stopped. Launching Docker Desktop automatically...' -ForegroundColor Yellow
        Start-Process -FilePath $dockerExe
        $maxSec = 180
        $started = Get-Date
        while (((Get-Date) - $started).TotalSeconds -lt $maxSec) {
            Start-Sleep -Seconds 3
            if (Test-DockerReady) {
                Write-Host '      [OK] Docker Desktop is now ready.' -ForegroundColor Green
                return
            }
            $elapsed = [int]((Get-Date) - $started).TotalSeconds
            Write-Host "      [${elapsed}s/${maxSec}s] Waiting for Docker engine..." -ForegroundColor DarkGray
        }
        throw "Docker Desktop did not finish starting within ${maxSec}s. Once Docker shows 'Engine running', click Start again."
    }
    throw 'Docker engine is not running. Please open Docker Desktop first, then click Start again.'
}

function Test-HttpEndpoint([string]$Url, [int]$TimeoutSec = 3) {
    try {
        $resp = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $TimeoutSec
        return @{ Ok = ($resp.StatusCode -ge 200 -and $resp.StatusCode -lt 400); Code = $resp.StatusCode; Body = $resp.Content }
    } catch {
        return @{ Ok = $false; Code = 0; Body = '' }
    }
}

function Cleanup-OrphanOwnFrontend {
    Write-Step '3/6' 'Checking local ports (:5174 UI / :18789 Semantic)...'
    $vitePath = Join-Path $repoRoot 'frontend\node_modules\vite\bin\vite.js'

    # 1) Port 5174: reclaim ANY stale CampusLoop Vite (even from another extracted folder like Temp\wincompress)
    $listeners = Get-NetTCPConnection -LocalPort 5174 -State Listen -ErrorAction SilentlyContinue
    if (-not $listeners) {
        Write-Host '      [OK] Port 5174 is available.' -ForegroundColor Green
    } else {
        $recordFile = Join-Path $repoRoot '.codex-tmp\local-runtime\frontend.json'
        $trackedPid = $null
        if (Test-Path -LiteralPath $recordFile) {
            try { $trackedPid = (Get-Content -LiteralPath $recordFile -Raw | ConvertFrom-Json).pid } catch {}
        }

        foreach ($conn in $listeners) {
            $owningPid = $conn.OwningProcess
            $proc = Get-CimInstance Win32_Process -Filter "ProcessId=$owningPid" -ErrorAction SilentlyContinue
            $cmd = if ($proc -and $proc.CommandLine) { $proc.CommandLine } else { '' }
            if ($trackedPid -and ($owningPid -eq $trackedPid) -and $cmd.Contains($vitePath)) {
                Write-Host "      [OK] Owned CampusLoop frontend is already running (PID $owningPid)." -ForegroundColor Green
                continue
            }
            if ($cmd -match 'vite[\\/]bin[\\/]vite\.js' -and $cmd -match '--port\s+5174') {
                Write-Host "      [CLEAN] Stopping stale CampusLoop frontend from another run/folder (PID $owningPid)..." -ForegroundColor Yellow
                Stop-Process -Id $owningPid -Force -ErrorAction SilentlyContinue
                Start-Sleep -Milliseconds 500
            } elseif ($proc) {
                throw "Port 5174 is occupied by a non-CampusLoop program: $($proc.Name) (PID $owningPid). Please close it and click Start again."
            }
        }
    }

    # 2) Port 18789: reclaim stale CampusLoop catalog_semantic_server from another folder (avoids warning)
    $semListeners = Get-NetTCPConnection -LocalPort 18789 -State Listen -ErrorAction SilentlyContinue
    foreach ($sc in $semListeners) {
        $sp = Get-CimInstance Win32_Process -Filter "ProcessId=$($sc.OwningProcess)" -ErrorAction SilentlyContinue
        $scmd = if ($sp -and $sp.CommandLine) { $sp.CommandLine } else { '' }
        if ($scmd -match 'catalog_semantic_server' -and (-not $scmd.Contains($repoRoot))) {
            Write-Host "      [CLEAN] Stopping stale CampusLoop semantic helper from another folder (PID $($sc.OwningProcess))..." -ForegroundColor Yellow
            Stop-Process -Id $sc.OwningProcess -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 300
        }
    }
}

function Ensure-FrontendDeps {
    Write-Step '4/6' 'Checking frontend dependencies (frontend/node_modules)...'
    $vitePath = Join-Path $repoRoot 'frontend\node_modules\vite\bin\vite.js'
    if (Test-Path -LiteralPath $vitePath) {
        Write-Host '      [OK] Frontend packages are ready.' -ForegroundColor Green
        return
    }
    $reg = Get-FastNpmRegistry
    Write-Host "      [SETUP] First-time launch: installing frontend packages via $reg ..." -ForegroundColor Yellow
    Push-Location (Join-Path $repoRoot 'frontend')
    try {
        $prev = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        & npm ci --registry="$reg" --loglevel=info
        $code = $LASTEXITCODE
        if ($code -ne 0 -and $reg -ne 'https://registry.npmjs.org') {
            Write-Host '      [RETRY] Mirror failed, retrying with official npm registry...' -ForegroundColor Yellow
            & npm ci --registry='https://registry.npmjs.org' --loglevel=info
            $code = $LASTEXITCODE
        }
        $ErrorActionPreference = $prev
        if ($code -ne 0) {
            throw 'npm ci failed in frontend/. Check internet access or Node.js version (20+).'
        }
    } finally {
        Pop-Location
    }
    Write-Host '      [OK] Frontend packages installed successfully.' -ForegroundColor Green
}

function Show-HealthDashboard {
    Write-Step '6/6' 'Verifying live health across all backend, database & frontend services...'
    Write-Host ''

    $ready = Test-HttpEndpoint 'http://127.0.0.1:8001/ready' 5
    $dbOk = $false
    $redisOk = $false
    if ($ready.Ok -and $ready.Body) {
        try {
            $json = $ready.Body | ConvertFrom-Json
            $dbOk = ($json.data.dependencies.database -eq 'ok')
            $redisOk = ($json.data.dependencies.redis -eq 'ok')
        } catch {}
    }

    $minio = Test-HttpEndpoint 'http://127.0.0.1:19000/minio/health/live' 3
    $worker = Test-HttpEndpoint 'http://127.0.0.1:8002/healthz' 3
    $ui = Test-HttpEndpoint 'http://127.0.0.1:5174/market' 4
    $sem = Test-HttpEndpoint 'http://127.0.0.1:18789/health' 2
    $trans = Test-HttpEndpoint 'http://127.0.0.1:18790/health' 2

    $checks = @(
        @{ Name = 'PostgreSQL 16 (DB)';       Ok = $dbOk;       Detail = 'campusloop-local-db / 13 migrations' },
        @{ Name = 'Redis 7 (Rate/Health)';    Ok = $redisOk;    Detail = '127.0.0.1:16379' },
        @{ Name = 'MinIO S3 Storage';         Ok = $minio.Ok;   Detail = '127.0.0.1:19000 (public & private buckets)' },
        @{ Name = 'FastAPI Backend API';      Ok = $ready.Ok;   Detail = 'http://127.0.0.1:8001/ready' },
        @{ Name = 'Async Matching Worker';    Ok = $worker.Ok;  Detail = 'http://127.0.0.1:8002/healthz' },
        @{ Name = 'React Frontend Web UI';    Ok = $ui.Ok;      Detail = 'http://127.0.0.1:5174/' }
    )

    $allCoreOk = $true
    $downBadge = if ($Action -eq 'Status') { '[OFFLINE]' } else { '[FAILED ]' }
    $downColor = if ($Action -eq 'Status') { 'DarkGray' } else { 'Red' }
    foreach ($c in $checks) {
        $badge = if ($c.Ok) { '[HEALTHY]' } else { $downBadge }
        $color = if ($c.Ok) { 'Green' } else { $downColor }
        if (-not $c.Ok) { $allCoreOk = $false }
        Write-Host ("  {0}  {1,-24}  {2}" -f $badge, $c.Name, $c.Detail) -ForegroundColor $color
    }

    $semTag = if ($sem.Ok) { '[ONLINE ]' } else { '[FALLBK ]' }
    $semTxt = if ($sem.Ok) { '127.0.0.1:18789 (Hybrid BGE + RRF active)' } else { 'Optional model offline -> M7 keyword search active' }
    Write-Host ("  {0}  {1,-24}  {2}" -f $semTag, 'Semantic Search (Opt.)', $semTxt) -ForegroundColor $(if ($sem.Ok) { 'Green' } else { 'DarkYellow' })

    $trTag = if ($trans.Ok) { '[ONLINE ]' } else { '[FALLBK ]' }
    $trTxt = if ($trans.Ok) { '127.0.0.1:18790 (HY-MT1.5 live translation)' } else { 'Optional model offline -> original catalog text active' }
    Write-Host ("  {0}  {1,-24}  {2}" -f $trTag, 'Catalog Translator (Opt.)', $trTxt) -ForegroundColor $(if ($trans.Ok) { 'Green' } else { 'DarkYellow' })

    Write-Host ''
    return $allCoreOk
}

Write-Banner
$exitCode = 0
try {
    if (-not (Test-Path -LiteralPath $startScript)) {
        throw "Could not find startup script at $startScript"
    }

    if ($Action -eq 'Stop') {
        Write-Host '[STOP] Stopping CampusLoop services safely (all database & media volumes preserved)...' -ForegroundColor Yellow
        if (Test-DockerReady) {
            & $startScript -Action Stop
        }
        $noDockerScript = Join-Path $repoRoot 'scripts\start-no-docker.ps1'
        if (Test-Path -LiteralPath $noDockerScript) {
            & $noDockerScript -Action Stop -NoPause
        }
        # Also clean any lingering CampusLoop Vite / semantic server from another folder
        foreach ($port in @(5174, 18789)) {
            $conns = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
            foreach ($c in $conns) {
                $proc = Get-CimInstance Win32_Process -Filter "ProcessId=$($c.OwningProcess)" -ErrorAction SilentlyContinue
                $cmd = if ($proc -and $proc.CommandLine) { $proc.CommandLine } else { '' }
                if (($cmd -match 'vite[\\/]bin[\\/]vite\.js' -and $cmd -match '--port\s+5174') -or ($cmd -match 'catalog_semantic_server')) {
                    Stop-Process -Id $c.OwningProcess -Force -ErrorAction SilentlyContinue
                    Write-Host "      Stopped lingering CampusLoop process on port $port (PID $($c.OwningProcess))" -ForegroundColor Gray
                }
            }
        }
        Write-Host ''
        Write-Host '[DONE] CampusLoop stopped safely. Accounts, listings, and images are preserved.' -ForegroundColor Green
    }
    elseif ($Action -eq 'Status') {
        if (Test-DockerReady) {
            & docker @composeArgs ps
            Write-Host ''
        } else {
            Write-Host '[INFO] Docker engine is currently stopped.' -ForegroundColor Yellow
            Write-Host ''
        }
        $null = Show-HealthDashboard
    }
    elseif ($Action -eq 'Logs') {
        Write-Host '=== Docker Containers Status ===' -ForegroundColor Cyan
        if (Test-DockerReady) {
            & docker @composeArgs ps
            Write-Host ''
            Write-Host '=== Recent API & Worker Logs (last 40 lines) ===' -ForegroundColor Cyan
            & docker @composeArgs logs --tail=40 api worker
        } else {
            Write-Host 'Docker engine is not running.' -ForegroundColor Yellow
        }
        $feErr = Join-Path $repoRoot '.codex-tmp\local-runtime\frontend-error.log'
        if (Test-Path -LiteralPath $feErr) {
            Write-Host ''
            Write-Host '=== Frontend Error Log ===' -ForegroundColor Cyan
            Get-Content -LiteralPath $feErr -Tail 30
        }
    }
    else {
        Assert-Prerequisites
        Ensure-DockerRunning

        # Fast path: if already running and healthy on Start (not Rebuild), skip redundant work!
        if ($Action -eq 'Start') {
            $preReady = Test-HttpEndpoint 'http://127.0.0.1:8001/ready' 2
            $preUi = Test-HttpEndpoint 'http://127.0.0.1:5174/market' 2
            if ($preReady.Ok -and $preUi.Ok) {
                Write-Host '[FAST-PATH] CampusLoop is ALREADY running! Running full health verification...' -ForegroundColor Green
                Write-Host ''
                $healthy = Show-HealthDashboard
                if ($healthy) {
                    Write-Host '  Homepage    : http://127.0.0.1:5174/' -ForegroundColor White
                    Write-Host '  Marketplace : http://127.0.0.1:5174/market' -ForegroundColor Gray
                    if (-not $NoBrowser) { Start-Process 'http://127.0.0.1:5174/' }
                    if (-not $NoPause) {
                        Write-Host ''
                        $null = Read-Host 'Press Enter to close this window'
                    }
                    exit 0
                }
            }
        }

        Cleanup-OrphanOwnFrontend
        Ensure-FrontendDeps

        Write-Step '5/6' 'Starting PostgreSQL, Redis, MinIO, Backend API, Worker & React Frontend...'
        $params = @{ Action = 'Start'; NoBrowser = $true }
        if ($Action -eq 'Rebuild') { $params['Rebuild'] = $true }
        & $startScript @params

        Write-Host ''
        $allHealthy = Show-HealthDashboard
        if (-not $allHealthy) {
            throw 'One or more core services did not report healthy. Click "View Logs" in the launcher to inspect details.'
        }

        Write-Host '=========================================================================' -ForegroundColor Green
        Write-Host '  ALL 6 CORE SERVICES ARE HEALTHY — CampusLoop is READY!' -ForegroundColor Green
        Write-Host '=========================================================================' -ForegroundColor Green
        Write-Host '  Homepage      : http://127.0.0.1:5174/' -ForegroundColor White
        Write-Host '  Marketplace   : http://127.0.0.1:5174/market' -ForegroundColor Gray
        Write-Host '  Admin Console : http://127.0.0.1:5174/admin' -ForegroundColor White
        Write-Host '  API Docs      : http://127.0.0.1:8001/docs' -ForegroundColor White
        Write-Host ''
        Write-Host '  Demo Accounts (auto-seeded in this single environment):' -ForegroundColor Cyan
        Write-Host '    Seller (Xiao Lin)  : demo.seller@example.invalid  /  CampusDemo@2026' -ForegroundColor Gray
        Write-Host '    Buyer  (Xiao Zhou) : demo.buyer@example.invalid   /  CampusDemo@2026' -ForegroundColor Gray
        Write-Host '    Admin  (Fresh DB)  : admin.demo@example.com       /  Demo@12345' -ForegroundColor Gray
        Write-Host '  Tip: Use Normal + Incognito windows to test Buyer & Seller side by side.' -ForegroundColor DarkYellow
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
    if ($exitCode -eq 0 -and ($Action -eq 'Start' -or $Action -eq 'Rebuild')) {
        Write-Host 'CampusLoop will keep running in the background after you close this log window.' -ForegroundColor DarkGray
    }
    $null = Read-Host 'Press Enter to close this window'
}
exit $exitCode
