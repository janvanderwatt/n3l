param(
    [string]$HostAlias = "gcc-ebennel-202606a_n3l",
    [string]$RemoteRoot = "/home/www/public",
    [string]$SiteUrl = "https://n3l.lightcat.org"
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $ScriptDir
$PublicDir = Join-Path $RepoRoot "public"

if (-not (Test-Path $PublicDir)) {
    throw "Missing public directory: $PublicDir"
}

$Stamp = Get-Date -Format "yyyyMMddHHmmss"
$Archive = Join-Path ([System.IO.Path]::GetTempPath()) "n3l-site-$Stamp.tar.gz"
$InstallScript = Join-Path ([System.IO.Path]::GetTempPath()) "n3l-install-$Stamp.sh"
$RemoteArchive = "/tmp/n3l-site-$Stamp.tar.gz"
$RemoteInstallScript = "/tmp/n3l-install-$Stamp.sh"

Write-Host "Packaging $PublicDir"
Push-Location $PublicDir
try {
    tar -czf $Archive .
    if ($LASTEXITCODE -ne 0) {
        throw "tar failed with exit code $LASTEXITCODE"
    }
}
finally {
    Pop-Location
}

$RemoteScript = @'
#!/usr/bin/env bash
set -euo pipefail

remote_root="$1"
remote_archive="$2"

sudo mkdir -p "$remote_root"
tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir" "$remote_archive"' EXIT

tar -xzf "$remote_archive" -C "$tmpdir"

sudo find "$remote_root" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
sudo cp -a "$tmpdir/." "$remote_root/"

if id caddy >/dev/null 2>&1; then
  sudo chown -R caddy:caddy "$remote_root"
else
  sudo chown -R root:root "$remote_root"
fi

sudo find "$remote_root" -type d -exec chmod 755 {} \;
sudo find "$remote_root" -type f -exec chmod 644 {} \;

if command -v systemctl >/dev/null 2>&1; then
  sudo systemctl reload caddy || true
fi
'@

[System.IO.File]::WriteAllText($InstallScript, ($RemoteScript -replace "`r`n", "`n"), [System.Text.UTF8Encoding]::new($false))

Write-Host "Uploading to ${HostAlias}:$RemoteArchive"
scp $Archive "${HostAlias}:$RemoteArchive"
if ($LASTEXITCODE -ne 0) {
    throw "scp archive failed with exit code $LASTEXITCODE"
}

Write-Host "Uploading installer to ${HostAlias}:$RemoteInstallScript"
scp $InstallScript "${HostAlias}:$RemoteInstallScript"
if ($LASTEXITCODE -ne 0) {
    throw "scp installer failed with exit code $LASTEXITCODE"
}

Write-Host "Installing on remote host"
ssh $HostAlias "bash '$RemoteInstallScript' '$RemoteRoot' '$RemoteArchive'; rc=`$?; rm -f '$RemoteInstallScript'; exit `$rc"
if ($LASTEXITCODE -ne 0) {
    throw "remote install failed with exit code $LASTEXITCODE"
}

Remove-Item $Archive -Force
Remove-Item $InstallScript -Force

Write-Host "Deploy complete: $SiteUrl"
