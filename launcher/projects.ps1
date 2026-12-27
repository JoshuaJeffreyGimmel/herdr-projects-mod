<#
Manages the project list that every Herdr window reads: ~\.herdr-projects\projects.json.
Prints one JSON line on success; on failure prints {"error": "..."} and exits 1.

  projects.ps1 -Action list
  projects.ps1 -Action add    -Name my-project -Folder C:\code\my-project
  projects.ps1 -Action open   -Name my-project
  projects.ps1 -Action remove -Name my-project
#>
param(
    [Parameter(Mandatory)][ValidateSet('list', 'add', 'open', 'remove')][string]$Action,
    [string]$Name,
    [string]$Folder
)
$ErrorActionPreference = 'Stop'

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

try {
    foreach ($variable in 'HC_SOCKET', 'HC_TERMINAL_ID', 'HC_TERMINAL_SOCKET', 'HC_SCOPE') {
        Remove-Item "Env:$variable" -ErrorAction SilentlyContinue
    }
    if ($Action -ne 'list' -and $Name -notmatch '\A[A-Za-z0-9][A-Za-z0-9_-]{0,39}\z') {
        throw 'Use 1 to 40 letters, digits, - or _ for the name, starting with a letter or digit.'
    }

    switch ($Action) {
        'list' {
            $rows = foreach ($project in @(Get-Projects)) {
                $state = Get-State $project.name
                [pscustomobject]@{ name = $project.name; folder = $project.folder; state = $state.state; terminals = $state.terminals }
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
            $project = Get-Project $Name
            $result = & (Join-Path $PSScriptRoot 'open-project.ps1') -Session $project.name -Folder $project.folder
            Write-JsonLine ($result | ConvertFrom-Json)
        }
        'remove' {
            # Only the list entry goes. The project folder, the app home and running
            # terminals all stay.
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
