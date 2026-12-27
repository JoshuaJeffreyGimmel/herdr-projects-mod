<#
Reaches a Linux or macOS computer over ssh. Dot-sourced by projects.ps1 and open-project.ps1.
ssh must log in with a key: nothing here can answer a password or host key question.
#>
$RemoteNamePattern = '\A[A-Za-z0-9][A-Za-z0-9_-]{0,39}\z'

# A target starting with '-' would be read by ssh as an option.
function Assert-Target([string]$target) {
    if ($target -notmatch '\A([A-Za-z0-9_][A-Za-z0-9._-]*@)?[A-Za-z0-9][A-Za-z0-9._-]*\z') {
        throw 'Give the computer as user@host, or as a Host name from your ssh config.'
    }
}

# Runs a bash script there and returns what follows the '@@herdr-projects@@' line marker.
function Invoke-Remote([string]$target, [string]$script) {
    Assert-Target $target
    $bytes = [Text.Encoding]::UTF8.GetBytes($script.Replace("`r", ''))
    # why base64: no quoting survives PowerShell, ssh and the far shell. why the login shell:
    # ssh's own PATH often lacks the folders where hc and agents are.
    $command = "exec `$SHELL -l -c 'echo $([Convert]::ToBase64String($bytes)) | base64 -d | bash'"
    # why: with 'Stop', PowerShell 5.1 turns a redirected stderr line into an exception.
    $ErrorActionPreference = 'Continue'
    $output = @(& ssh -n -o BatchMode=yes -o ConnectTimeout=10 $target $command 2>&1 | ForEach-Object { "$_" })
    $code = $LASTEXITCODE
    $answer = $output | Where-Object { $_.StartsWith('@@herdr-projects@@ ') } | Select-Object -Last 1
    if ($code -ne 0 -or -not $answer) {
        throw "Could not use $target (it must run Linux or macOS and accept your ssh key): $($output -join ' ')"
    }
    $answer.Substring(19)
}

# The projects of that computer's own list, without those it opens from elsewhere.
function Get-RemoteProjects([string]$target) {
    $encoded = Invoke-Remote $target @'
file="$HOME/.herdr-projects/projects.json"
[ -f "$file" ] || { echo 'No project list there: install the Projects panel on that computer and create a project.' >&2; exit 1; }
echo "@@herdr-projects@@ $(base64 < "$file" | tr -d '\n')"
'@
    try { $data = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($encoded)) | ConvertFrom-Json }
    catch { throw "The project list on $target could not be read." }
    @($data.projects) | Where-Object { $_.name -match $RemoteNamePattern -and $_.name -ne 'default' -and -not $_.remote }
}

# Starts the project's core there, so that `herdr-app` in its terminals means the project's
# window. A core started by the connection alone would not have HERDR_APP_HOME.
# Returns that computer's name and whether the project already has spaces.
function Start-RemoteProject([string]$target, [string]$project) {
    if ($project -notmatch $RemoteNamePattern -or $project -eq 'default') { throw "Not a project name: $project" }
    $script = @'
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
    $spaces, $computer = (Invoke-Remote $target "name=$project`n$script") -split ' ', 2
    # The machine's name in Herdr: lower case, and short enough for a suffix within its 32.
    $label = (("$computer" -split '\.')[0].ToLowerInvariant() -replace '[^a-z0-9_-]+', '-').Trim('-', '_')
    if ($label.Length -gt 24) { $label = $label.Substring(0, 24).TrimEnd('-', '_') }
    if (-not $label) { $label = 'remote' }
    [pscustomobject]@{ label = $label; hasSpaces = $spaces -eq 'yes' }
}
