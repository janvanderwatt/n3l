param(
    [string]$HostAlias = "gcc-ebennel-202606a_n3l",
    [string]$EnvFile = "ops\n3l-linode-ddns.env",
    [switch]$NoStart
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $ScriptDir
$RequiredFiles = @{
    "ops\linode-ddns-update.sh"      = "linode-ddns-update.sh"
    "ops\n3l-linode-ddns.service"    = "n3l-linode-ddns.service"
    "ops\n3l-linode-ddns.timer"      = "n3l-linode-ddns.timer"
    $EnvFile                         = "n3l-linode-ddns.env"
}

foreach ($relativePath in $RequiredFiles.Keys) {
    $path = Join-Path $RepoRoot $relativePath
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Missing required file: $path"
    }
}

$resolvedEnvFile = Join-Path $RepoRoot $EnvFile
$envContent = Get-Content -Raw -LiteralPath $resolvedEnvFile
if ($envContent -match "your-linode-api-token" -or $envContent -notmatch "(?m)^LINODE_TOKEN=.+") {
    throw "Set a real LINODE_TOKEN in $resolvedEnvFile before bootstrapping."
}

$Stamp = Get-Date -Format "yyyyMMddHHmmss"
$RemoteTmp = "/tmp/n3l-linode-ddns-bootstrap-$Stamp"

function Invoke-Native {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Description,
        [Parameter(Mandatory = $true)]
        [scriptblock]$Command
    )

    Write-Host $Description
    & $Command
    if ($LASTEXITCODE -ne 0) {
        throw "$Description failed with exit code $LASTEXITCODE"
    }
}

function Invoke-RemoteScript {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Description,
        [Parameter(Mandatory = $true)]
        [string]$Script
    )

    Write-Host $Description

    $processInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $processInfo.FileName = "ssh"
    $processInfo.Arguments = "$HostAlias ""bash -s"""
    $processInfo.RedirectStandardInput = $true
    $processInfo.RedirectStandardOutput = $true
    $processInfo.RedirectStandardError = $true
    $processInfo.UseShellExecute = $false

    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $processInfo

    [void]$process.Start()
    $process.StandardInput.NewLine = "`n"
    $process.StandardInput.Write($Script.Replace("`r`n", "`n").Replace("`r", "`n"))
    $process.StandardInput.Close()

    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()

    if ($stdout) {
        Write-Host $stdout.TrimEnd()
    }
    if ($stderr) {
        Write-Error $stderr.TrimEnd() -ErrorAction Continue
    }
    if ($process.ExitCode -ne 0) {
        throw "$Description failed with exit code $($process.ExitCode)"
    }
}

Invoke-Native "Creating remote staging directory" {
    ssh $HostAlias "mkdir -p '$RemoteTmp'"
}

try {
    foreach ($entry in $RequiredFiles.GetEnumerator()) {
        $source = Join-Path $RepoRoot $entry.Key
        $dest = $entry.Value
        Invoke-Native "Uploading $dest" {
            scp $source "${HostAlias}:$RemoteTmp/$dest"
        }
    }

    $startCommands = if ($NoStart) {
        @"
sudo systemctl daemon-reload
sudo systemctl disable --now n3l-linode-ddns.timer >/dev/null 2>&1 || true
echo 'Installed n3l-linode-ddns.service and n3l-linode-ddns.timer. Timer left disabled because -NoStart was used.'
"@
    }
    else {
        @"
sudo systemctl daemon-reload
sudo systemctl enable --now n3l-linode-ddns.timer
if ! sudo systemctl start n3l-linode-ddns.service; then
  echo 'n3l-linode-ddns.service failed. Recent status and journal follow.' >&2
  sudo systemctl status n3l-linode-ddns.service --no-pager || true
  sudo journalctl -u n3l-linode-ddns.service -n 80 --no-pager || true
  exit 1
fi
sudo systemctl status n3l-linode-ddns.service --no-pager || true
"@
    }

    $remoteInstall = @"
set -euo pipefail

if ! command -v curl >/dev/null 2>&1; then
  echo 'Missing required dependency: curl' >&2
  exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
  echo 'Missing required dependency: jq' >&2
  exit 1
fi

sudo systemctl disable --now n3l-dyn-ddns.timer >/dev/null 2>&1 || true
sudo systemctl disable --now n3l-noip-ddns.timer >/dev/null 2>&1 || true
sudo rm -f /etc/systemd/system/n3l-dyn-ddns.service /etc/systemd/system/n3l-dyn-ddns.timer /usr/local/sbin/n3l-dyn-ddns-update
sudo rm -f /etc/systemd/system/n3l-noip-ddns.service /etc/systemd/system/n3l-noip-ddns.timer /usr/local/sbin/n3l-noip-ddns-update

sudo install -o root -g root -m 0755 '$RemoteTmp/linode-ddns-update.sh' /usr/local/sbin/n3l-linode-ddns-update
sudo install -o root -g root -m 0644 '$RemoteTmp/n3l-linode-ddns.service' /etc/systemd/system/n3l-linode-ddns.service
sudo install -o root -g root -m 0644 '$RemoteTmp/n3l-linode-ddns.timer' /etc/systemd/system/n3l-linode-ddns.timer
sudo install -o root -g root -m 0600 '$RemoteTmp/n3l-linode-ddns.env' /etc/n3l-linode-ddns.env

$startCommands
"@

    Invoke-RemoteScript "Installing and enabling Linode DDNS service" $remoteInstall
}
finally {
    ssh $HostAlias "rm -rf '$RemoteTmp'" | Out-Null
}

Write-Host "Bootstrap complete for $HostAlias"
