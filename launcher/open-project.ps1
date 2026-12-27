<#
Opens a Herdr app window on its own herdr-core session and app home.
Prints one JSON line: { session, home, pid, coreStarted }.
coreStarted is false when the core was already running; it then keeps the environment
it was started with.

  powershell -NoProfile -ExecutionPolicy Bypass -File open-project.ps1 -Session my-project
#>
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[A-Za-z0-9_-]{1,40}$')]
    [string]$Session,

    # Where the window starts.
    [string]$Folder = $env:USERPROFILE
)
$ErrorActionPreference = 'Stop'

# The default session and home belong to the normal Herdr window.
if ($Session -eq 'default') { throw "'default' is reserved for the normal Herdr window." }
# Windows device names cannot be used as folder names.
if ($Session -match '^(con|prn|aux|nul|com[0-9]|lpt[0-9])$') { throw "'$Session' is a reserved Windows name." }
if (-not (Test-Path -LiteralPath $Folder -PathType Container)) { throw "Folder not found: $Folder" }

$exe = Join-Path $env:LOCALAPPDATA 'Programs\herdr-app\herdr-app.exe'
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Herdr app not found: $exe" }
$hc = Join-Path $env:LOCALAPPDATA 'Programs\herdr-core\hc.exe'
if (-not (Test-Path -LiteralPath $hc -PathType Leaf)) { throw "herdr-core not found: $hc" }

$appHome = Join-Path $env:USERPROFILE ".herdr-app-$Session"
$null = New-Item -ItemType Directory -Force -Path $appHome

# A new home starts with the user's own settings (including the telemetry choice).
foreach ($file in 'settings.json', 'keys.json') {
    $source = Join-Path $env:USERPROFILE ".config\herdr-app\$file"
    $target = Join-Path $appHome $file
    if ((Test-Path -LiteralPath $source) -and -not (Test-Path -LiteralPath $target)) {
        Copy-Item -LiteralPath $source -Destination $target
    }
}

# HC_* and HERDR_* may point at the caller's session, and CLAUDE* at the agent that ran
# this script: drop them all, set ours, and put the caller's environment back afterwards.
$saved = @(Get-ChildItem Env: | Where-Object { $_.Name -match '^(HC_|HERDR_|CLAUDE)' })
try {
    $saved | ForEach-Object { Remove-Item -LiteralPath "Env:$($_.Name)" }
    $env:HC_SESSION = $Session
    $env:HERDR_APP_HOME = $appHome

    # A core started by the app does not pass HERDR_APP_HOME to its terminals, so
    # `herdr-app` there would control the default window. `hc server start` uses this
    # environment instead. On Windows, `hc server status` never starts a core.
    # why: with 'Stop', PowerShell 5.1 turns a redirected stderr line into an exception.
    $ErrorActionPreference = 'Continue'
    $null = & $hc server status --json 2>$null
    $coreStarted = $LASTEXITCODE -ne 0
    if ($coreStarted) {
        $output = & $hc server start --json 2>&1
        if ($LASTEXITCODE -ne 0) { throw "Could not start the core for '$Session': $output" }
    }
    $ErrorActionPreference = 'Stop'

    $process = Start-Process -FilePath $exe -WorkingDirectory $Folder -PassThru
} finally {
    Remove-Item Env:HC_SESSION, Env:HERDR_APP_HOME -ErrorAction SilentlyContinue
    $saved | ForEach-Object { Set-Item -LiteralPath "Env:$($_.Name)" -Value $_.Value }
}

[pscustomobject]@{ session = $Session; home = $appHome; pid = $process.Id; coreStarted = $coreStarted } | ConvertTo-Json -Compress
