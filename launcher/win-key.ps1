# Runs on a Windows computer, sent over ssh with $key set before it: lets that key log in.
$ProgressPreference = 'SilentlyContinue'
$ErrorActionPreference = 'Stop'
# why: Windows' ssh server reads an administrator's keys from one shared file only. whoami
# lists that group even when it is not elevated, which over ssh it is.
$admin = [bool]((whoami /groups) -match 'S-1-5-32-544')
$file = if ($admin) { Join-Path $env:ProgramData 'ssh\administrators_authorized_keys' }
    else { Join-Path $env:USERPROFILE '.ssh\authorized_keys' }
$new = -not (Test-Path -LiteralPath $file)
if ($new) { $null = New-Item -ItemType Directory -Force -Path (Split-Path $file) }
$text = if ($new) { '' } else { [IO.File]::ReadAllText($file) }
if (-not $text.Contains(($key -split ' ')[1])) {
    $gap = if ($text -and -not $text.EndsWith("`n")) { "`r`n" } else { '' }
    [IO.File]::AppendAllText($file, "$gap$key`r`n")
}
# The server ignores the shared file when others may write it.
if ($new -and $admin) { $null = icacls $file /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' }
[Console]::Out.WriteLine("The key is in $file")
