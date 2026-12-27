# Runs on a Windows computer that holds projects, sent over ssh with $name set before it.
# Starts the project's core and prints whether it has spaces, and the computer's name.
$ProgressPreference = 'SilentlyContinue'
$ErrorActionPreference = 'Stop'
$hc = Join-Path $env:LOCALAPPDATA 'Programs\herdr-core\hc.exe'
if (-not (Test-Path -LiteralPath $hc)) { [Console]::Error.WriteLine('herdr-core is not installed there.'); exit 1 }
$appHome = Join-Path $env:USERPROFILE ".herdr-app-$name"
$null = New-Item -ItemType Directory -Force -Path (Join-Path $appHome 'mods')
Get-ChildItem Env: | Where-Object { $_.Name -match '^(HC_|HERDR_)' } | ForEach-Object { Remove-Item "Env:$($_.Name)" }
$env:HC_SESSION = $name

function Test-Core {
    # why: with 'Stop', PowerShell 5.1 turns a redirected stderr line into an exception.
    $ErrorActionPreference = 'Continue'
    $null = & $hc server status --json 2>$null
    $LASTEXITCODE -eq 0
}

if (-not (Test-Core)) {
    # why a task: a program started by ssh ends with the ssh connection, and has no desktop.
    # A task runs in the signed-in user's session. It is removed as soon as the core is up.
    $start = "`$env:HC_SESSION = '$name'; `$env:HERDR_APP_HOME = '$($appHome.Replace("'", "''"))'; " +
        "& '$($hc.Replace("'", "''"))' server start"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($start))
    $task = "herdr-projects-start-$name"
    $action = New-ScheduledTaskAction -Execute 'conhost.exe' `
        -Argument "--headless powershell.exe -NoProfile -NonInteractive -EncodedCommand $encoded"
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    $null = Register-ScheduledTask -TaskName $task -Action $action -Principal $principal -Settings $settings -Force
    try {
        Start-ScheduledTask -TaskName $task
        $deadline = (Get-Date).AddSeconds(20)
        while (-not (Test-Core)) {
            if ((Get-Date) -gt $deadline) {
                [Console]::Error.WriteLine('The project did not start there. Sign in on that computer, or open the project on it first.')
                exit 1
            }
            Start-Sleep -Milliseconds 500
        }
    } finally {
        Unregister-ScheduledTask -TaskName $task -Confirm:$false
    }
}

$docs = Join-Path $env:LOCALAPPDATA "herdr-core\$name\docs.json"
$spaces = if ((Test-Path -LiteralPath $docs) -and ([IO.File]::ReadAllText($docs) -match '"spaces":\[\{')) { 'yes' } else { 'no' }
[Console]::Out.WriteLine("@@herdr-projects@@ $spaces $env:COMPUTERNAME")
