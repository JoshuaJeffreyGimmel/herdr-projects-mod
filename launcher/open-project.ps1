<#
Opens a Herdr app window on its own herdr-core session and app home, or focuses the
window if it is already open.
Prints one JSON line: { session, home, pid, coreStarted }.
coreStarted is false when the core was already running; it then keeps the environment
it was started with.

  powershell -NoProfile -ExecutionPolicy Bypass -File open-project.ps1 -Session my-project
#>
param(
    [Parameter(Mandatory)]
    [ValidatePattern('\A[A-Za-z0-9][A-Za-z0-9_-]{0,39}\z')]
    [string]$Session,

    # Where the window, and a new project's first space, start.
    [string]$Folder = $env:USERPROFILE,

    # For a project of another computer: user@host there, its session name, and its folder.
    [string]$Target,
    [string]$Project,
    [string]$RemoteFolder
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'remote.ps1')

# The default session and home belong to the normal Herdr window.
if ($Session -eq 'default') { throw "'default' is reserved for the normal Herdr window." }
# Windows device names cannot be used as folder names.
if ($Session -match '^(con|prn|aux|nul|com[0-9]|lpt[0-9])$') { throw "'$Session' is a reserved Windows name." }
if (-not (Test-Path -LiteralPath $Folder -PathType Container)) { throw "Folder not found: $Folder" }

$exe = Join-Path $env:LOCALAPPDATA 'Programs\herdr-app\herdr-app.exe'
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Herdr app not found: $exe" }
$hc = Join-Path $env:LOCALAPPDATA 'Programs\herdr-core\hc.exe'
if (-not (Test-Path -LiteralPath $hc -PathType Leaf)) { throw "herdr-core not found: $hc" }

$defaultHome = Join-Path $env:USERPROFILE '.config\herdr-app'
$appHome = Join-Path $env:USERPROFILE ".herdr-app-$Session"
$null = New-Item -ItemType Directory -Force -Path (Join-Path $appHome 'mods')

# A new home starts with the user's own settings (including the telemetry choice).
foreach ($file in 'settings.json', 'keys.json', 'programs.json') {
    $source = Join-Path $defaultHome $file
    $copy = Join-Path $appHome $file
    if ((Test-Path -LiteralPath $source) -and -not (Test-Path -LiteralPath $copy)) {
        Copy-Item -LiteralPath $source -Destination $copy
    }
}

# Someone who finished the welcome in the normal window does not need it again.
$sharedFile = Join-Path $appHome 'shared.json'
if (-not (Test-Path -LiteralPath $sharedFile)) {
    $shared = try { [IO.File]::ReadAllText((Join-Path $defaultHome 'shared.json')) | ConvertFrom-Json } catch { $null }
    $keep = [ordered]@{}
    foreach ($key in 'frame.welcomed', 'workspace.panels') {
        if ($shared -and $shared.PSObject.Properties[$key]) { $keep[$key] = $shared.$key }
    }
    if ($keep.Count) { [IO.File]::WriteAllText($sharedFile, (ConvertTo-Json -InputObject $keep -Compress -Depth 5)) }
}

# The Projects panel itself. A junction needs no admin rights.
$mod = Join-Path $env:USERPROFILE '.herdr-projects\mod'
$link = Join-Path $appHome 'mods\projects'
if ((Test-Path -LiteralPath $mod) -and -not (Test-Path -LiteralPath $link)) {
    $null = New-Item -ItemType Junction -Path $link -Target $mod
}

# HC_* and HERDR_* may point at the caller's session, and CLAUDE* at the agent that ran
# this script: drop them all, set ours, and put the caller's environment back afterwards.
$saved = @(Get-ChildItem Env: | Where-Object { $_.Name -match '^(HC_|HERDR_|CLAUDE)' })
try {
    $saved | ForEach-Object { Remove-Item -LiteralPath "Env:$($_.Name)" }
    $env:HC_SESSION = $Session
    $env:HERDR_APP_HOME = $appHome

    # With a window already open there is nothing to set up over ssh, only a window to focus.
    $remote = $null
    if ($Target) {
        $ErrorActionPreference = 'Continue'
        & $exe status 2>&1 | Out-Null
        $isOpen = $LASTEXITCODE -eq 0
        $ErrorActionPreference = 'Stop'
        if (-not $isOpen) { $remote = Start-RemoteProject $Target $Project }
    }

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

    # The added machine belongs to this session alone.
    $machine = $null
    if ($remote) {
        $known = & $hc machine ls --json 2>$null | ConvertFrom-Json
        $machine = @($known.machines) | Where-Object { $_.target -eq $Target -and $_.session -eq $Project } |
            Select-Object -First 1 -ExpandProperty name
        if (-not $machine) {
            # Herdr refuses a name that is taken (this computer's own, too) or looks like an id.
            foreach ($machine in $remote.label, "$($remote.label)-remote") {
                $output = $null | & $hc machine add $Target --session $Project --name $machine --json 2>&1
                if ($LASTEXITCODE -eq 0) { break }
            }
            if ($LASTEXITCODE -ne 0) { throw "Could not add ${Target}: $output" }
        }
    }

    # With a window already open on this home, the new process focuses it and exits.
    $process = Start-Process -FilePath $exe -WorkingDirectory $Folder -PassThru -ErrorAction Stop

    # A project without terminals gets a space in its folder.
    # why both checks: a window that just opened lists no spaces until its layout is read.
    $output = & $hc server status --json 2>$null
    # A remote project's window needs no space of its own computer.
    $empty = -not $Target -and $LASTEXITCODE -eq 0 -and ($output | ConvertFrom-Json).live -eq 0
    # why the pipes: herdr-app.exe is a GUI program, so PowerShell waits for it and sets
    # $LASTEXITCODE only when its output is piped.
    $ready = $false
    $problem = 'it did not answer in time'
    $deadline = (Get-Date).AddSeconds($(if ($remote) { 30 } else { 15 }))
    while (-not $ready -and (Get-Date) -lt $deadline) {
        $output = & $exe ls 2>&1 | ForEach-Object { "$_" }
        $ready = $LASTEXITCODE -eq 0
        if ($ready -and $empty -and @(($output -join "`n" | ConvertFrom-Json).spaces).Count -eq 0) {
            # Refused until the new window has read its layout, so try again.
            $output = & $exe do space.new --name $Session --folder $Folder 2>&1 | ForEach-Object { "$_" }
            $ready = $LASTEXITCODE -eq 0
        }
        if ($ready -and $machine) {
            # Show the project's first space, or make one when it has none yet. Its spaces
            # arrive a moment after the window, once the connection is up.
            $space = @(($output -join "`n" | ConvertFrom-Json).spaces) | Where-Object { $_.machine -eq $machine } |
                Select-Object -First 1
            if ($space) {
                $output = & $exe do space.select --id $space.id 2>&1 | ForEach-Object { "$_" }
                $ready = $LASTEXITCODE -eq 0
            } elseif ($remote.hasSpaces) {
                $ready = $false
                $output = 'the spaces of the other computer did not arrive'
            } else {
                $output = & $exe do space.new --machine $machine --name $Project --folder $RemoteFolder 2>&1 |
                    ForEach-Object { "$_" }
                $ready = $LASTEXITCODE -eq 0
            }
        }
        if (-not $ready) { $problem = "$output"; Start-Sleep -Milliseconds 250 }
    }
    if (-not $ready) { throw "The window for '$Session' is not ready: $problem" }
} finally {
    Remove-Item Env:HC_SESSION, Env:HERDR_APP_HOME -ErrorAction SilentlyContinue
    $saved | ForEach-Object { Set-Item -LiteralPath "Env:$($_.Name)" -Value $_.Value }
}

[pscustomobject]@{ session = $Session; home = $appHome; pid = $process.Id; coreStarted = $coreStarted } | ConvertTo-Json -Compress
