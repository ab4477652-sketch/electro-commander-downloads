# Electro Commander Windows installer (Python baseline)
$ErrorActionPreference = "Stop"
$Version = "0.2.0"
$Archive = "ecs-agent-$Version.tar.gz"
$Sha256 = "766bf33bc95ea8dce330392ae65563c852fd2ed16b2acf405f605e645639a179"
$Url = "https://github.com/ab4477652-sketch/electro-commander-downloads/releases/download/v$Version/$Archive"
$InstallDir = Join-Path $env:LOCALAPPDATA "ElectroCommander"
$StateDir = Join-Path $env:APPDATA "ElectroCommander"
$BinDir = Join-Path $env:LOCALAPPDATA "Programs\ElectroCommander\bin"
$Server = if ($env:ECS_SERVER_URL) { $env:ECS_SERVER_URL } else { "wss://electro-commander.onrender.com/ws/device" }

# Prefer a verified native runtime package when the v0.3.0 release manifest exists.
$RuntimeVersion = if ($env:ECS_AGENT_VERSION) { $env:ECS_AGENT_VERSION } else { "0.3.0" }
$RuntimeBaseUrl = if ($env:ECS_RELEASE_BASE_URL) { $env:ECS_RELEASE_BASE_URL } else { "https://github.com/ab4477652-sketch/electro-commander-downloads/releases/download/v$RuntimeVersion" }
$RuntimeTemp = Join-Path $env:TEMP ("ecs-runtime-" + [guid]::NewGuid().ToString())
New-Item -ItemType Directory -Force -Path $RuntimeTemp | Out-Null
$ManifestPath = Join-Path $RuntimeTemp "runtime-manifest.json"
$ManifestAvailable = $false
try { Invoke-WebRequest -Uri "$RuntimeBaseUrl/runtime-manifest.json" -OutFile $ManifestPath; $ManifestAvailable = $true } catch { }
if ($ManifestAvailable) {
  try {
    $Manifest = Get-Content -Raw $ManifestPath | ConvertFrom-Json
    $Arch = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" }
    $RequestedRuntime = if ($env:ECS_RUNTIME) { $env:ECS_RUNTIME.ToLowerInvariant() } else { "auto" }
    if ($RequestedRuntime -eq "auto") { $Candidates = @("go", "rust", "dotnet", "node", "python") }
    else {
      if (@("go", "rust", "dotnet", "node", "python") -notcontains $RequestedRuntime) { throw "Unsupported ECS_RUNTIME '$RequestedRuntime' on Windows." }
      $Candidates = @($RequestedRuntime)
    }
    $SelectedPackage = $null
    foreach ($Runtime in $Candidates) {
      $Target = switch ($Runtime) {
        "go" { if ($Arch -eq "x64") { "windows-amd64" } else { "windows-arm64" } }
        "rust" { if ($Arch -eq "x64") { "windows-x64" } else { "" } }
        "dotnet" { if ($Arch -eq "x64") { "win-x64" } else { "win-arm64" } }
        "node" { "any" }
        "python" { "any" }
      }
      if ($Target) {
        $SelectedPackage = $Manifest.packages | Where-Object { $_.runtime -eq $Runtime -and $_.target -eq $Target } | Select-Object -First 1
        if ($SelectedPackage) { break }
      }
    }
    if (-not $SelectedPackage) { throw "No compatible runtime package for Windows $Arch and ECS_RUNTIME=$RequestedRuntime." }
    $Runtime = $SelectedPackage.runtime
    $RuntimeDir = Join-Path $InstallDir "runtime-$Runtime-$RuntimeVersion"
    $PackagePath = Join-Path $RuntimeTemp $SelectedPackage.asset
    Invoke-WebRequest -Uri "$RuntimeBaseUrl/$($SelectedPackage.asset)" -OutFile $PackagePath
    $ActualHash = (Get-FileHash -Algorithm SHA256 $PackagePath).Hash.ToLowerInvariant()
    if ($ActualHash -ne $SelectedPackage.sha256) { throw "Runtime package checksum verification failed." }
    if (Test-Path $RuntimeDir) { Remove-Item -Recurse -Force $RuntimeDir }
    New-Item -ItemType Directory -Force -Path $RuntimeDir | Out-Null
    & tar.exe -xzf $PackagePath -C $RuntimeDir
    if ($LASTEXITCODE -ne 0) { throw "Could not extract runtime package." }

    $LaunchLine = $null
    if ($Runtime -in @("go", "rust", "dotnet")) {
      $EcsExe = Join-Path $RuntimeDir "ecs.exe"
      if (-not (Test-Path $EcsExe)) { throw "Runtime package is missing ecs.exe." }
      $LaunchLine = "`"$EcsExe`" %*"
    } elseif ($Runtime -eq "node") {
      $NodeOk = $false
      if (Get-Command node -ErrorAction SilentlyContinue) {
        & node -e "process.exit(Number(process.versions.node.split('.')[0]) >= 20 ? 0 : 1)" 2>$null
        $NodeOk = ($LASTEXITCODE -eq 0)
      }
      if (-not $NodeOk -and (Get-Command winget -ErrorAction SilentlyContinue)) {
        winget install --id OpenJS.NodeJS.LTS --exact --scope user --silent --accept-package-agreements --accept-source-agreements
        $env:PATH = "$env:ProgramFiles\nodejs;$env:PATH"
        if (Get-Command node -ErrorAction SilentlyContinue) { & node -e "process.exit(Number(process.versions.node.split('.')[0]) >= 20 ? 0 : 1)" 2>$null; $NodeOk = ($LASTEXITCODE -eq 0) }
      }
      if (-not $NodeOk) { throw "Node.js 20+ is required for ECS_RUNTIME=node. Install it or use ECS_RUNTIME=auto." }
      $LaunchLine = "node `"$(Join-Path $RuntimeDir 'src\cli.mjs')`" %*"
    } elseif ($Runtime -eq "python") {
      $PythonVersion = $null
      foreach ($V in @("3.12", "3.11")) {
        & py -$V -c "import sys; raise SystemExit(0 if sys.version_info >= (3,11) else 1)" 2>$null
        if ($LASTEXITCODE -eq 0) { $PythonVersion = $V; break }
      }
      if (-not $PythonVersion -and (Get-Command winget -ErrorAction SilentlyContinue)) {
        winget install --id Python.Python.3.12 --exact --scope user --silent --accept-package-agreements --accept-source-agreements
        $PythonVersion = "3.12"
      }
      if (-not $PythonVersion) { throw "Python 3.11+ is required for ECS_RUNTIME=python." }
      $Venv = Join-Path $InstallDir "venv-runtime-$RuntimeVersion"
      & py -$PythonVersion -m venv $Venv
      if ($LASTEXITCODE -ne 0) { throw "Could not create Python virtual environment." }
      & (Join-Path $Venv "Scripts\python.exe") -m pip install --disable-pip-version-check --upgrade pip
      $Wheel = Get-ChildItem -Path $RuntimeDir -Filter "*.whl" | Select-Object -First 1
      if (-not $Wheel) { throw "Python runtime package archive did not contain a wheel." }
      & (Join-Path $Venv "Scripts\pip.exe") install $Wheel.FullName
      if ($LASTEXITCODE -ne 0) { throw "Could not install Python runtime package." }
      $EcsExe = Join-Path $Venv "Scripts\ecs.exe"
      $LaunchLine = "`"$EcsExe`" %*"
    }

    New-Item -ItemType Directory -Force -Path $StateDir,$BinDir | Out-Null
    $CommandPath = Join-Path $BinDir "ecs.cmd"
    @"
@echo off
set "ECS_CONFIG_DIR=$StateDir"
set "ECS_SERVER_URL=$Server"
$LaunchLine
"@ | Set-Content -Encoding ASCII $CommandPath
    $UserPath = [Environment]::GetEnvironmentVariable("Path", "User")
    if (($UserPath -split ';') -notcontains $BinDir) { [Environment]::SetEnvironmentVariable("Path", (($UserPath.TrimEnd(';') + ";" + $BinDir).Trim(';')), "User") }
    $env:PATH = "$BinDir;$env:PATH"
    $env:ECS_CONFIG_DIR = $StateDir; $env:ECS_SERVER_URL = $Server
    $env:ECS_INTERACTIVE_SETUP = "1"; $env:ECS_PAIR_ONLY = "1"
    & $CommandPath
    if ($LASTEXITCODE -ne 0) { throw "ECS pairing setup failed." }
    if (-not (Test-Path (Join-Path $StateDir "registration.json"))) { throw "Pairing did not create a registration file." }
    Write-Host "Electro Commander installed using runtime: $Runtime ($($SelectedPackage.target))."
    Write-Host "Global command: ecs (open a new terminal if PATH was updated)."
    Remove-Item -Recurse -Force $RuntimeTemp -ErrorAction SilentlyContinue
    exit 0
  } catch {
    Remove-Item -Recurse -Force $RuntimeTemp -ErrorAction SilentlyContinue
    throw
  }
}
Remove-Item -Recurse -Force $RuntimeTemp -ErrorAction SilentlyContinue
Write-Host "Runtime release manifest not available; using the compatible Python 0.2.0 installer."

$UseLauncher = $false
if (Get-Command py -ErrorAction SilentlyContinue) {
  & py -3.11 -c "import sys; raise SystemExit(0 if sys.version_info >= (3,11) else 1)" 2>$null
  if ($LASTEXITCODE -eq 0) { $UseLauncher = $true }
}
if (-not $UseLauncher) {
  if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
    if (Get-Command winget -ErrorAction SilentlyContinue) {
      winget install --id Python.Python.3.12 --exact --scope user --silent --accept-package-agreements --accept-source-agreements
    }
  }
  & python -c "import sys; raise SystemExit(0 if sys.version_info >= (3,11) else 1)" 2>$null
  if ($LASTEXITCODE -ne 0) { throw "Python 3.11+ is required. Install it and rerun." }
}

$Temp = Join-Path $env:TEMP ("ecs-" + [guid]::NewGuid().ToString())
New-Item -ItemType Directory -Force -Path $Temp,$InstallDir,$StateDir,$BinDir | Out-Null
try {
  $Package = Join-Path $Temp $Archive
  Invoke-WebRequest -Uri $Url -OutFile $Package
  $Actual = (Get-FileHash -Algorithm SHA256 $Package).Hash.ToLowerInvariant()
  if ($Actual -ne $Sha256) { throw "Agent archive checksum verification failed." }
  & tar.exe -xzf $Package -C $Temp
  $AgentDir = Join-Path $InstallDir "agent"
  if (Test-Path $AgentDir) { Remove-Item -Recurse -Force $AgentDir }
  Copy-Item -Recurse (Join-Path $Temp "agent") $AgentDir
  $Venv = Join-Path $InstallDir "venv"
  if ($UseLauncher) { & py -3.11 -m venv $Venv } else { & python -m venv $Venv }
  $EcsExe = Join-Path $Venv "Scripts\ecs.exe"
  & (Join-Path $Venv "Scripts\python.exe") -m pip install --disable-pip-version-check --upgrade pip
  & (Join-Path $Venv "Scripts\pip.exe") install $AgentDir
  if ($LASTEXITCODE -ne 0) { throw "ECS agent installation failed." }

  $CommandPath = Join-Path $BinDir "ecs.cmd"
  @"
@echo off
set "ECS_CONFIG_DIR=$StateDir"
set "ECS_SERVER_URL=$Server"
"$EcsExe" %*
"@ | Set-Content -Encoding ASCII $CommandPath

  $UserPath = [Environment]::GetEnvironmentVariable("Path","User")
  if (($UserPath -split ';') -notcontains $BinDir) {
    [Environment]::SetEnvironmentVariable("Path", (($UserPath.TrimEnd(';') + ";" + $BinDir).Trim(';')), "User")
  }
  $env:PATH = "$BinDir;$env:PATH"
  $env:ECS_CONFIG_DIR = $StateDir
  $env:ECS_SERVER_URL = $Server
  $env:ECS_INTERACTIVE_SETUP = "1"
  $env:ECS_PAIR_ONLY = "1"
  & $EcsExe
  if ($LASTEXITCODE -ne 0) { throw "ECS pairing setup failed." }
  Write-Host "Installed. Open a new terminal to use 'ecs' globally. Run 'ecs' to connect."
}
finally {
  Remove-Item -Recurse -Force $Temp -ErrorAction SilentlyContinue
}
