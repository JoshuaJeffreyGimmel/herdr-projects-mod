# Runs on a Windows computer that holds projects, sent over ssh: prints its project list.
$ProgressPreference = 'SilentlyContinue'
$file = Join-Path $env:USERPROFILE '.herdr-projects\projects.json'
if (-not (Test-Path -LiteralPath $file)) {
    [Console]::Error.WriteLine('No project list there: install the Projects panel on that computer and create a project.')
    exit 1
}
[Console]::Out.WriteLine("@@herdr-projects@@ $([Convert]::ToBase64String([IO.File]::ReadAllBytes($file)))")
