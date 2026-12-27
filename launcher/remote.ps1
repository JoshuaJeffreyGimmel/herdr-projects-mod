<#
Reaches another computer over ssh. Dot-sourced by projects.ps1, open-project.ps1 and
setup-access.ps1. ssh must log in with a key here: nothing can answer a password or host
key question. setup-access.ps1 sets the key up.
#>
$RemoteNamePattern = '\A[A-Za-z0-9][A-Za-z0-9_-]{0,39}\z'

# A target starting with '-' would be read by ssh as an option.
function Assert-Target([string]$target) {
    if ($target -notmatch '\A([A-Za-z0-9_][A-Za-z0-9._-]*@)?[A-Za-z0-9][A-Za-z0-9._-]*\z') {
        throw 'Give the computer as user@host, or as a Host name from your ssh config.'
    }
}

# A PowerShell script as the argument of powershell -EncodedCommand.
function ConvertTo-Encoded([string]$script) {
    # why no comments: cmd.exe on the other side takes at most 8191 characters.
    $code = $script.Replace("`r", '') -split "`n" | Where-Object { $_ -and $_ -notmatch '^\s*#' }
    [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes(($code -join "`n")))
}

# Runs the bash script there, or on Windows the PowerShell one, and returns what follows the
# '@@herdr-projects@@' line marker.
function Invoke-Remote([string]$target, [string]$script, [string]$windowsScript) {
    Assert-Target $target
    $bytes = [Text.Encoding]::UTF8.GetBytes($script.Replace("`r", ''))
    # why base64: no quoting survives PowerShell, ssh and the far shell. why the login shell:
    # ssh's own PATH often lacks the folders where hc and agents are.
    $commands = "powershell -NoProfile -NonInteractive -EncodedCommand $(ConvertTo-Encoded $windowsScript)",
        "exec `$SHELL -l -c 'echo $([Convert]::ToBase64String($bytes)) | base64 -d | bash'"
    # why: with 'Stop', PowerShell 5.1 turns a redirected stderr line into an exception.
    $ErrorActionPreference = 'Continue'
    foreach ($command in $commands) {
        $output = @(& ssh -n -o BatchMode=yes -o ConnectTimeout=10 $target $command 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        $answer = $output | Where-Object { $_.Contains('@@herdr-projects@@ ') } | Select-Object -Last 1
        if ($code -eq 0 -and $answer) { return ($answer -split '@@herdr-projects@@ ')[-1].TrimEnd() }
        # 127 is "command not found": no powershell, so this is Linux or macOS. Any other
        # failure is real. why Windows first: it has no exit code of its own for that.
        if ($code -ne 127) { break }
    }
    throw "Could not use ${target}: $($output -join ' ')"
}

# The projects of that computer's own list, without those it opens from elsewhere.
function Get-RemoteProjects([string]$target) {
    $unix = @'
file="$HOME/.herdr-projects/projects.json"
[ -f "$file" ] || { echo 'No project list there: install the Projects panel on that computer and create a project.' >&2; exit 1; }
echo "@@herdr-projects@@ $(base64 < "$file" | tr -d '\n')"
'@
    $windows = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'win-list.ps1'))
    $encoded = Invoke-Remote $target $unix $windows
    try {
        $json = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($encoded)).TrimStart([char]0xFEFF)
        $data = $json | ConvertFrom-Json
    } catch { throw "The project list on $target could not be read." }
    @($data.projects) | Where-Object { $_.name -match $RemoteNamePattern -and $_.name -ne 'default' -and -not $_.remote }
}

# Starts the project's core there, so that `herdr-app` in its terminals means the project's
# window. A core started by the connection alone would not have HERDR_APP_HOME.
# Returns that computer's name and whether the project already has spaces.
function Start-RemoteProject([string]$target, [string]$project) {
    if ($project -notmatch $RemoteNamePattern -or $project -eq 'default') { throw "Not a project name: $project" }
    $unix = @'
for variable in $(compgen -e); do
    case $variable in HC_* | HERDR_* | CLAUDE*) unset "$variable" ;; esac
done
hc=$(command -v hc || echo "$HOME/.local/bin/hc")
[ -x "$hc" ] || { echo 'herdr-core is not installed there.' >&2; exit 1; }
app_home="$HOME/.herdr-app-$name"
mkdir -p "$app_home/mods" || exit 1
output=$(HC_SESSION="$name" HERDR_APP_HOME="$app_home" "$hc" server start --json 2>&1) || { echo "$output" >&2; exit 1; }
spaces=no
grep -q '"spaces":\[{' "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-core/$name/docs.json" 2>/dev/null && spaces=yes
echo "@@herdr-projects@@ $spaces $(uname -n)"
'@
    $windows = "`$name = '$project'`n" + [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'win-start.ps1'))
    $spaces, $computer = (Invoke-Remote $target "name=$project`n$unix" $windows) -split ' ', 2
    # The machine's name in Herdr: lower case, and short enough for a suffix within its 32.
    $label = (("$computer" -split '\.')[0].ToLowerInvariant() -replace '[^a-z0-9_-]+', '-').Trim('-', '_')
    if ($label.Length -gt 24) { $label = $label.Substring(0, 24).TrimEnd('-', '_') }
    if (-not $label) { $label = 'remote' }
    [pscustomobject]@{ label = $label; hasSpaces = $spaces -eq 'yes' }
}
