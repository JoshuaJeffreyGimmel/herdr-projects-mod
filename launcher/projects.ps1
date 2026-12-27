<#
Manages the project list that every Herdr window reads: ~\.herdr-projects\projects.json.
Prints one JSON line on success; on failure prints {"error": "..."} and exits 1.

  projects.ps1 -Action list
  projects.ps1 -Action add    -Name my-project -Folder C:\code\my-project
  projects.ps1 -Action open   -Name my-project
  projects.ps1 -Action remove -Name my-project
  projects.ps1 -Action remote-list -Target me@other
  projects.ps1 -Action add-remote  -Target me@other -Project my-project
  projects.ps1 -Action setup-access -Target me@other
#>
param(
    [Parameter(Mandatory)][ValidateSet('list', 'add', 'open', 'remove', 'remote-list', 'add-remote', 'setup-access')][string]$Action,
    [string]$Name,
    [string]$Folder,
    # Another computer (user@host) and a project of its list.
    [string]$Target,
    [string]$Project
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'remote.ps1')

$root = Join-Path $env:USERPROFILE '.herdr-projects'
$listFile = Join-Path $root 'projects.json'
$utf8 = New-Object Text.UTF8Encoding $false
$hc = Join-Path $env:LOCALAPPDATA 'Programs\herdr-core\hc.exe'
$app = Join-Path $env:LOCALAPPDATA 'Programs\herdr-app\herdr-app.exe'

# why: PowerShell 5.1 writes piped output in the OEM code page, which breaks folder names
# such as "Bücher".
function Write-JsonLine($value) {
    $bytes = $utf8.GetBytes((ConvertTo-Json -InputObject $value -Compress -Depth 5) + "`n")
    $out = [Console]::OpenStandardOutput()
    $out.Write($bytes, 0, $bytes.Length)
    $out.Flush()
}

function Get-Projects {
    if (-not (Test-Path -LiteralPath $listFile)) { return }
    # A damaged file must stop here: treating it as empty would overwrite the list.
    try { $data = [IO.File]::ReadAllText($listFile, $utf8) | ConvertFrom-Json }
    catch { throw "Cannot read ${listFile}: $($_.Exception.Message)" }
    if ($null -eq $data -or $null -eq $data.PSObject.Properties['projects']) { throw "Not a project list: $listFile" }
    $data.projects
}

function Save-Projects($projects) {
    $null = New-Item -ItemType Directory -Force -Path $root
    $json = ConvertTo-Json -InputObject @{ version = 1; projects = @($projects) } -Depth 5
    $temp = "$listFile.$PID.tmp"
    [IO.File]::WriteAllText($temp, $json, $utf8)
    if (Test-Path -LiteralPath $listFile) { [IO.File]::Replace($temp, $listFile, [NullString]::Value) }
    else { [IO.File]::Move($temp, $listFile) }
}

# Two windows can change the list at the same moment.
function Invoke-Locked([scriptblock]$body) {
    $mutex = New-Object Threading.Mutex $false, 'Local\herdr-projects-list'
    try { $held = $mutex.WaitOne(10000) } catch [Threading.AbandonedMutexException] { $held = $true }
    if (-not $held) { throw 'Another window is changing the project list. Try again.' }
    try { & $body } finally { $mutex.ReleaseMutex(); $mutex.Dispose() }
}

function Get-Project([string]$name) {
    $found = @(Get-Projects) | Where-Object { $_.name -eq $name } | Select-Object -First 1
    if (-not $found) { throw "No project named '$name'." }
    $found
}

# state: "open" (has a window), "background" (terminals run without a window) or "stopped".
function Get-State([string]$name) {
    $env:HC_SESSION = $name
    $env:HERDR_APP_HOME = Join-Path $env:USERPROFILE ".herdr-app-$name"
    # why: with 'Stop', PowerShell 5.1 turns a redirected stderr line into an exception.
    $ErrorActionPreference = 'Continue'
    # On Windows this never starts a stopped core.
    $status = & $hc server status --json 2>$null
    $live = 0
    $running = $LASTEXITCODE -eq 0
    if ($running) { $live = [int]($status | ConvertFrom-Json).live }
    # why the pipe: herdr-app.exe is a GUI program, so PowerShell waits for it and sets
    # $LASTEXITCODE only when its output is piped.
    & $app status 2>&1 | Out-Null
    $state = if ($LASTEXITCODE -eq 0) { 'open' } elseif ($running) { 'background' } else { 'stopped' }
    [pscustomobject]@{ state = $state; terminals = $live }
}

# The name a project from another computer gets here: its own, or with a number when that is
# taken. The file in the app home lets a removed entry come back under the same name.
function Get-FreeName([string]$target, [string]$project) {
    $taken = @(Get-Projects) | ForEach-Object { $_.name }
    foreach ($suffix in @('') + (2..9 | ForEach-Object { "-$_" })) {
        $candidate = $project.Substring(0, [Math]::Min($project.Length, 40 - $suffix.Length)) + $suffix
        if ($candidate -match '^(default|con|prn|aux|nul|com[0-9]|lpt[0-9])$' -or $taken -contains $candidate) { continue }
        $appHome = Join-Path $env:USERPROFILE ".herdr-app-$candidate"
        if (-not (Test-Path -LiteralPath $appHome)) { return $candidate }
        $marker = Join-Path $appHome 'remote.json'
        if (Test-Path -LiteralPath $marker) {
            $owner = try { [IO.File]::ReadAllText($marker, $utf8) | ConvertFrom-Json } catch { $null }
            if ($owner.target -eq $target -and $owner.project -eq $project) { return $candidate }
        }
    }
    throw "Too many projects named '$project'."
}

# Ends this computer's connection of a removed remote project. The project over there and
# its terminals keep running.
function Disconnect-Remote($entry) {
    $env:HC_SESSION = $entry.name
    $ErrorActionPreference = 'Continue'
    # Without a running core there is no connection to end.
    $json = & $hc machine ls --json 2>$null
    if ($LASTEXITCODE -ne 0) { return }
    foreach ($machine in @(($json | ConvertFrom-Json).machines)) {
        if ($machine.target -eq $entry.remote.target -and $machine.session -eq $entry.remote.project) {
            $null = & $hc machine rm $machine.name 2>&1
        }
    }
}

try {
    foreach ($variable in 'HC_SOCKET', 'HC_TERMINAL_ID', 'HC_TERMINAL_SOCKET', 'HC_SCOPE') {
        Remove-Item "Env:$variable" -ErrorAction SilentlyContinue
    }
    if ($Action -in 'add', 'open', 'remove' -and $Name -notmatch '\A[A-Za-z0-9][A-Za-z0-9_-]{0,39}\z') {
        throw 'Use 1 to 40 letters, digits, - or _ for the name, starting with a letter or digit.'
    }

    switch ($Action) {
        'list' {
            $rows = foreach ($entry in @(Get-Projects)) {
                $state = Get-State $entry.name
                [pscustomobject]@{ name = $entry.name; folder = $entry.folder; state = $state.state; terminals = $state.terminals; remote = $entry.remote }
            }
            Write-JsonLine @{ projects = @($rows) }
        }
        'add' {
            if ($Name -match '^(default|con|prn|aux|nul|com[0-9]|lpt[0-9])$') { throw "'$Name' is reserved. Choose another name." }
            if (-not [IO.Path]::IsPathRooted($Folder)) { throw 'Give the full path of a folder.' }
            if (-not (Test-Path -LiteralPath $Folder -PathType Container)) { throw "Folder not found: $Folder" }
            $full = (Get-Item -LiteralPath $Folder -Force).FullName
            if ($full.Length -gt 3) { $full = $full.TrimEnd('\') }
            Invoke-Locked {
                $projects = @(Get-Projects)
                if ($projects | Where-Object { $_.name -eq $Name }) { throw "There is already a project named '$Name'." }
                Save-Projects ($projects + [pscustomobject]@{ name = $Name; folder = $full })
            }
            Write-JsonLine @{ name = $Name; folder = $full }
        }
        'open' {
            $entry = Get-Project $Name
            # A remote project's folder is on the other computer.
            $where = if ($entry.remote) {
                @{ Target = $entry.remote.target; Project = $entry.remote.project; RemoteFolder = $entry.folder }
            } else { @{ Folder = $entry.folder } }
            $result = & (Join-Path $PSScriptRoot 'open-project.ps1') -Session $entry.name @where
            Write-JsonLine ($result | ConvertFrom-Json)
        }
        'setup-access' {
            Assert-Target $Target
            $argv = ConvertTo-Json -Compress @('powershell.exe', '-NoProfile', '-ExecutionPolicy', 'Bypass',
                '-File', (Join-Path $PSScriptRoot 'setup-access.ps1'), '-Target', $Target)
            $ErrorActionPreference = 'Continue'
            # why the replace: PowerShell 5.1 drops the quotes of an argument otherwise.
            $output = & $app do space.new --name ssh-access --argv $argv.Replace('"', '\"') 2>&1 | ForEach-Object { "$_" }
            if ($LASTEXITCODE -ne 0) { throw "Could not open a terminal: $output" }
            Write-JsonLine @{ started = $true }
        }
        'remote-list' {
            $rows = @(Get-RemoteProjects $Target | ForEach-Object { @{ name = $_.name; folder = $_.folder } })
            Write-JsonLine @{ projects = $rows }
        }
        'add-remote' {
            $found = Get-RemoteProjects $Target | Where-Object { $_.name -eq $Project } | Select-Object -First 1
            if (-not $found) { throw "No project named '$Project' on $Target." }
            $added = Invoke-Locked {
                $projects = @(Get-Projects)
                $same = $projects | Where-Object { $_.remote.target -eq $Target -and $_.remote.project -eq $found.name } |
                    Select-Object -First 1
                if ($same) { return $same.name }
                $free = Get-FreeName $Target $found.name
                $appHome = Join-Path $env:USERPROFILE ".herdr-app-$free"
                $null = New-Item -ItemType Directory -Force -Path $appHome
                $remote = [pscustomobject]@{ target = $Target; project = $found.name }
                [IO.File]::WriteAllText((Join-Path $appHome 'remote.json'), (ConvertTo-Json $remote -Compress), $utf8)
                Save-Projects ($projects + [pscustomobject]@{ name = $free; folder = $found.folder; remote = $remote })
                $free
            }
            Write-JsonLine @{ name = $added }
        }
        'remove' {
            # Only the list entry goes. The project folder, the app home and running
            # terminals all stay.
            $entry = Get-Project $Name
            if ($entry.remote) { Disconnect-Remote $entry }
            Invoke-Locked {
                $null = Get-Project $Name
                Save-Projects @(@(Get-Projects) | Where-Object { $_.name -ne $Name })
            }
            Write-JsonLine @{ removed = $Name }
        }
    }
} catch {
    Write-JsonLine @{ error = $_.Exception.Message }
    exit 1
}
