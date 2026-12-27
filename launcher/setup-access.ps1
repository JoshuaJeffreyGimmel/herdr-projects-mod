<#
Lets this computer log in to another one with an ssh key instead of a password. Runs in a
Herdr terminal, where ssh asks for that computer's password once. ssh reads it itself.

  powershell -NoProfile -ExecutionPolicy Bypass -File setup-access.ps1 -Target user@host
#>
param([Parameter(Mandatory)][string]$Target)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'remote.ps1')

function Complete($message) {
    Write-Host "`n$message`n"
    $null = Read-Host 'Press Enter to close'
    exit
}

try { Assert-Target $Target } catch { Complete $_.Exception.Message }
Write-Host "This adds this computer's SSH key to $Target."
Write-Host 'Afterwards, this computer can log in there and run commands without a password.'
Write-Host "Type the password of the account on $Target when ssh asks. Ctrl+C cancels."
Write-Host "(On a Linux or macOS computer, a line saying powershell was not found is normal.)`n"

$sshDir = Join-Path $env:USERPROFILE '.ssh'
$public = 'ed25519', 'ecdsa', 'rsa' | ForEach-Object { Join-Path $sshDir "id_$_.pub" } |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $public) {
    $null = New-Item -ItemType Directory -Force -Path $sshDir
    # why '""': PowerShell 5.1 drops an empty argument.
    & ssh-keygen -q -t ed25519 -N '""' -f (Join-Path $sshDir 'id_ed25519')
    if ($LASTEXITCODE -ne 0) { Complete 'Could not create a key.' }
    $public = Join-Path $sshDir 'id_ed25519.pub'
}
$type, $body = (([IO.File]::ReadAllText($public)).Trim() -split ' ')[0, 1]
if ($type -notmatch '\A[a-z0-9@.-]+\z' -or $body -notmatch '\A[A-Za-z0-9+/=]+\z') { Complete "Cannot read $public" }
$key = "$type $body herdr-projects@$($env:COMPUTERNAME -replace '[^A-Za-z0-9.-]', '')"

$unix = @"
umask 077
mkdir -p "`$HOME/.ssh"
file="`$HOME/.ssh/authorized_keys"
touch "`$file"
if ! grep -qF '$body' "`$file"; then
    [ -z "`$(tail -c 1 "`$file")" ] || echo >>"`$file"
    echo '$key' >>"`$file"
fi
echo "The key is in `$file"
"@
$windows = "`$key = '$key'`n" + [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'win-key.ps1'))
$unix64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($unix.Replace("`r", '')))

# One command for either system, so that ssh asks once: only Windows has powershell.
$ErrorActionPreference = 'Continue'
& ssh -o ConnectTimeout=10 $Target "powershell -NoProfile -NonInteractive -EncodedCommand $(ConvertTo-Encoded $windows) || echo $unix64 | base64 -d | sh"
& ssh -n -o BatchMode=yes -o ConnectTimeout=10 $Target 'exit 0' 2>&1 | Out-Null
if ($LASTEXITCODE -eq 0) { Complete "Done. Open Projects again and choose 'From another computer'." }
Complete "$Target still does not accept the key. Check the messages above."
