# Installs the `strix` client on Windows: copies strix.ps1 (+ a strix.cmd shim
# for cmd.exe and other shells) into ~\.local\bin, adds that folder to your
# user PATH if needed, and writes ~\.config\strix\config. Re-run any time to update.
#
#   .\client\install.ps1 -BoxHost 192.168.100.143 -User cutebird0x0 [-Key ~\.ssh\strixhalo_pc]
#
# The first run needs -BoxHost and -User; later runs keep the saved values.
param([string]$BoxHost, [string]$User, [string]$Key)
$ErrorActionPreference = 'Stop'
$confDir = Join-Path $env:USERPROFILE '.config\strix'
$conf = Join-Path $confDir 'config'
function Get-Saved([string]$name) {
    if (-not (Test-Path $conf)) { return $null }
    $line = Get-Content $conf | Where-Object { $_ -like "$name=*" } | Select-Object -Last 1
    if ($line) { return $line.Substring($name.Length + 1).Trim() } else { return $null }
}
if (-not $BoxHost) { $BoxHost = Get-Saved 'STRIX_HOST' }
if (-not $User)    { $User = Get-Saved 'STRIX_USER' }
if (-not $Key)     { $Key = Get-Saved 'STRIX_KEY' }
if (-not $Key)     { $Key = Join-Path $env:USERPROFILE '.ssh\strixhalo_pc' }
# Windows' ssh.exe doesn't expand ~, so save a full path.
if ($Key.StartsWith('~')) { $Key = Join-Path $env:USERPROFILE $Key.Substring(1).TrimStart('/', '\') }
if (-not ($BoxHost -and $User)) { throw 'First install needs: .\client\install.ps1 -BoxHost <box ip> -User <box user>' }
if (-not (Get-Command ssh -ErrorAction SilentlyContinue)) {
    throw "Missing ssh - enable Windows' OpenSSH Client (Settings > Apps > Optional features)"
}

$bin = Join-Path $env:USERPROFILE '.local\bin'
New-Item -ItemType Directory -Force -Path $bin, $confDir | Out-Null
Copy-Item (Join-Path $PSScriptRoot 'strix.ps1') (Join-Path $bin 'strix.ps1') -Force
Set-Content -Path (Join-Path $bin 'strix.cmd') -Encoding ASCII -Value '@powershell -NoProfile -File "%~dp0strix.ps1" %*'
Set-Content -Path $conf -Encoding ASCII -Value @("STRIX_HOST=$BoxHost", "STRIX_USER=$User", "STRIX_KEY=$Key")
Write-Host "Installed strix into $bin; settings in $conf (box $User@$BoxHost, key $Key)"

$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
if (($userPath -split ';') -notcontains $bin) {
    [Environment]::SetEnvironmentVariable('Path', ($userPath.TrimEnd(';') + ';' + $bin), 'User')
    Write-Host "Added $bin to your user PATH - open a new terminal to use 'strix'."
}

if (-not (Test-Path $Key)) {
    Write-Host ""
    Write-Host "This PC has no SSH key for the box yet. Create one and authorize it (you'll type the box user's password once):"
    Write-Host "    ssh-keygen -t ed25519 -f $Key"
    Write-Host "    type $Key.pub | ssh $User@$BoxHost `"mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys`""
} else {
    $ErrorActionPreference = 'Continue'   # PowerShell 5.1 turns ssh's stderr into errors otherwise
    & ssh -i $Key -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 "$User@$BoxHost" true 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { Write-Host 'SSH to the box works. Try: strix status' }
    else { Write-Host "Couldn't log in to $User@$BoxHost with $Key yet - authorize $Key.pub on the box (see the README)." }
}
if (-not (Get-Command opencode -ErrorAction SilentlyContinue)) { Write-Host "(Optional) install opencode for 'strix code': https://opencode.ai" }
