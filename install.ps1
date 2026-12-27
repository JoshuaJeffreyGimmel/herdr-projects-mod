<#
Installs or updates the Projects mod for the current Windows user. Needs no admin rights.
Backs up the Herdr app home first, the first time only.
#>
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:USERPROFILE '.herdr-projects'
$appHome = Join-Path $env:USERPROFILE '.config\herdr-app'
if (-not (Test-Path -LiteralPath (Join-Path $appHome 'mods') -PathType Container)) {
    throw "Herdr app home not found: $appHome. Start the Herdr app once, then run this again."
}
$link = Join-Path $appHome 'mods\projects'
$item = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
if ($item -and $item.LinkType -ne 'Junction') { throw "Another mod already uses this folder: $link" }

$backup = Join-Path $root 'backup\herdr-app'
if (-not (Test-Path -LiteralPath $backup)) {
    # A copy under a temporary name, so an interrupted backup is never taken for a finished one.
    $partial = "$backup.partial"
    # *.sock is the running window's socket, which cannot be copied.
    $null = robocopy $appHome $partial /E /XJ /XF *.sock /R:1 /W:1
    if ($LASTEXITCODE -ge 8) { throw "Could not back up $appHome (robocopy code $LASTEXITCODE)." }
    Rename-Item -LiteralPath $partial -NewName 'herdr-app'
    "Backed up $appHome to $backup"
}

foreach ($part in 'launcher', 'mod') {
    $target = Join-Path $root $part
    $null = New-Item -ItemType Directory -Force -Path $target
    Copy-Item -Path (Join-Path $PSScriptRoot "$part\*") -Destination $target -Force
}
if (-not $item) { $null = New-Item -ItemType Junction -Path $link -Target (Join-Path $root 'mod') }

"Installed. In Herdr, press Ctrl+Shift+P and type 'Projects'."
exit 0
