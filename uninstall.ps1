<#
Removes the Projects mod from every Herdr app home, and its installed scripts.
Keeps your project folders, the project list, each project's app home and session, and
the backup. Running terminals are not touched.
#>
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:USERPROFILE '.herdr-projects'
$target = Join-Path $root 'mod'

$homes = @(Join-Path $env:USERPROFILE '.config\herdr-app')
$homes += @(Get-ChildItem -LiteralPath $env:USERPROFILE -Directory -Force -Filter '.herdr-app-*' | ForEach-Object FullName)
foreach ($appHome in $homes) {
    $link = Join-Path $appHome 'mods\projects'
    $item = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
    if ($item -and $item.LinkType -eq 'Junction' -and @($item.Target)[0] -eq $target) {
        # Deletes the junction itself. Remove-Item -Recurse could follow it.
        [IO.Directory]::Delete($link, $false)
        "Removed $link"
    }
}
foreach ($part in 'launcher', 'mod') {
    $folder = Join-Path $root $part
    if (Test-Path -LiteralPath $folder) { Remove-Item -LiteralPath $folder -Recurse -Force }
}
"Uninstalled. Kept: $root (project list and backup) and the project homes $env:USERPROFILE\.herdr-app-*"
