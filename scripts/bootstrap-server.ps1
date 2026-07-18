param(
    [string]$HostAlias = "gcc-ebennel-202606a_n3l",
    [string]$EnvFile = "ops\n3l-porkbun-ddns.env",
    [switch]$NoStart
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $ScriptDir
$RequiredFiles = @{
    "ops\porkbun-ddns-update.sh"      = "porkbun-ddns-update.sh"
    "ops\n3l-porkbun-ddns.service"    = "n3l-porkbun-ddns.service"
    "ops\n3l-porkbun-ddns.timer"      = "n3l-porkbun-ddns.timer"
    $EnvFile                           = "n3l-porkbun-ddns.env"
}

foreach ($relativePath in $RequiredFiles.Keys) {
    $path = Join-Path $RepoRoot $relativePath
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Missing required file: $path"
    }
}

$resolvedEnvFile = Join-Path $RepoRoot $EnvFile
$envContent = Get-Content -Raw -LiteralPath $resolvedEnvFile
if (
    $envContent -match "your-porkbun-api-key" -or
    $envContent -match "your-porkbun-secret-api-key" -or
    $envContent -notmatch "(?m)^PORKBUN_API_KEY=.+" -or
    $envContent -notmatch "(?m)^PORKBUN_SECRET_API_KEY=.+" -or
    $envContent -notmatch "(?m)^PORKBUN_DOMAIN=.+"
) {
    throw "Set real PORKBUN_API_KEY, PORKBUN_SECRET_API_KEY, and PORKBUN_DOMAIN values in $resolvedEnvFile before bootstrapping."
}

$Stamp = Get-Date -Format "yyyyMMddHHmmss"
$RemoteTmp = "/tmp/n3l-porkbun-ddns-bootstrap-$Stamp"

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
sudo systemctl disable --now n3l-porkbun-ddns.timer >/dev/null 2>&1 || true
echo 'Installed n3l-porkbun-ddns.service and n3l-porkbun-ddns.timer. Timer left disabled because -NoStart was used.'
"@
    }
    else {
        @"
sudo systemctl daemon-reload
sudo systemctl enable --now n3l-porkbun-ddns.timer
if ! sudo systemctl start n3l-porkbun-ddns.service; then
    echo 'n3l-porkbun-ddns.service failed. Recent status and journal follow.' >&2
    sudo systemctl status n3l-porkbun-ddns.service --no-pager || true
    sudo journalctl -u n3l-porkbun-ddns.service -n 80 --no-pager || true
  exit 1
fi
sudo systemctl status n3l-porkbun-ddns.service --no-pager || true
"@
    }

    $remoteInstall = @"
set -euo pipefail

if ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
    sudo apt-get update
    sudo apt-get install -y curl jq
fi

if ! command -v curl >/dev/null 2>&1; then
    echo 'Missing required dependency after install attempt: curl' >&2
    exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
    echo 'Missing required dependency after install attempt: jq' >&2
    exit 1
fi

sudo systemctl disable --now n3l-linode-ddns.timer >/dev/null 2>&1 || true
sudo systemctl disable --now n3l-dyn-ddns.timer >/dev/null 2>&1 || true
sudo systemctl disable --now n3l-noip-ddns.timer >/dev/null 2>&1 || true
sudo rm -f /etc/systemd/system/n3l-linode-ddns.service /etc/systemd/system/n3l-linode-ddns.timer /usr/local/sbin/n3l-linode-ddns-update
sudo rm -f /etc/systemd/system/n3l-dyn-ddns.service /etc/systemd/system/n3l-dyn-ddns.timer /usr/local/sbin/n3l-dyn-ddns-update
sudo rm -f /etc/systemd/system/n3l-noip-ddns.service /etc/systemd/system/n3l-noip-ddns.timer /usr/local/sbin/n3l-noip-ddns-update

sudo install -o root -g root -m 0755 '$RemoteTmp/porkbun-ddns-update.sh' /usr/local/sbin/n3l-porkbun-ddns-update
sudo install -o root -g root -m 0644 '$RemoteTmp/n3l-porkbun-ddns.service' /etc/systemd/system/n3l-porkbun-ddns.service
sudo install -o root -g root -m 0644 '$RemoteTmp/n3l-porkbun-ddns.timer' /etc/systemd/system/n3l-porkbun-ddns.timer
sudo install -o root -g root -m 0600 '$RemoteTmp/n3l-porkbun-ddns.env' /etc/n3l-porkbun-ddns.env

$startCommands
"@

        Invoke-RemoteScript "Installing and enabling Porkbun DDNS service" $remoteInstall
}
finally {
    ssh $HostAlias "rm -rf '$RemoteTmp'" | Out-Null
}

Write-Host "Bootstrap complete for $HostAlias"
