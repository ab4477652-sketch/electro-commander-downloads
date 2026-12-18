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
