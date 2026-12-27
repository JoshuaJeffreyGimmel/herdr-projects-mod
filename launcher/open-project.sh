#!/usr/bin/env bash
# Linux and macOS version of open-project.ps1. Opens a Herdr app window on its own herdr-core
# session and app home, or does nothing new if that window is already open.
# Prints one JSON line: { session, home, coreStarted }, or {"error": "..."} and exits 1.
# coreStarted is false when the core was already running; it then keeps the environment
# it was started with.
#
#   bash open-project.sh my-project [folder]
#
# For a project of another computer, also: user@host there, its session name, its folder.

session=${1:-}
folder=${2:-$HOME}
target=${3:-}
project=${4:-}
remote_folder=${5:-}
. "$(cd "$(dirname "$0")" && pwd)/remote.sh"

fail() {
    jq -cn --arg error "$1" '{error: $error}'
    exit 1
}

valid_name() {
    local LC_ALL=C
    [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,39}$ ]]
}

valid_name "$session" || fail "Not a session name: $session"
# The default session and home belong to the normal Herdr window.
[ "$session" != default ] || fail "'default' is reserved for the normal Herdr window."
[ -d "$folder" ] || fail "Folder not found: $folder"

find_tool() { command -v "$1" || echo "$HOME/.local/bin/$1"; }
app=$(find_tool herdr-app)
[ -x "$app" ] || fail "Herdr app not found: $app"
hc=$(find_tool hc)
[ -x "$hc" ] || fail "herdr-core not found: $hc"

# herdr-core keeps a session's socket in a different place on each system.
session_socket() {
    if [ "$(uname -s)" = Darwin ]; then
        echo "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-core/$1/$1.sock"
    else
        echo "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/herdr-core/$1.sock"
    fi
}

default_home="$HOME/.config/herdr-app"
app_home="$HOME/.herdr-app-$session"
mkdir -p "$app_home/mods" || fail "Cannot create $app_home"

# A new home starts with the user's own settings (including the telemetry choice).
for file in settings.json keys.json programs.json; do
    if [ -f "$default_home/$file" ] && [ ! -e "$app_home/$file" ]; then
        cp "$default_home/$file" "$app_home/$file"
    fi
done

# Someone who finished the welcome in the normal window does not need it again.
if [ ! -e "$app_home/shared.json" ] && [ -f "$default_home/shared.json" ]; then
    keep=$(jq -c 'with_entries(select(.key == "frame.welcomed" or .key == "workspace.panels"))' \
        "$default_home/shared.json" 2>/dev/null)
    if [ -n "$keep" ] && [ "$keep" != '{}' ]; then printf '%s' "$keep" >"$app_home/shared.json"; fi
fi

# The Projects panel itself.
mod="$HOME/.herdr-projects/mod"
link="$app_home/mods/projects"
if [ -d "$mod" ] && [ ! -e "$link" ] && [ ! -L "$link" ]; then ln -s "$mod" "$link"; fi

# HC_* and HERDR_* may point at the caller's session, and CLAUDE* at the agent that ran
# this script: drop them all and set ours.
for variable in $(compgen -e); do
    case $variable in HC_* | HERDR_* | CLAUDE*) unset "$variable" ;; esac
done
export HC_SESSION="$session" HERDR_APP_HOME="$app_home"

# With a window already open there is nothing to set up over ssh, only a window to focus.
# macOS has no timeout command.
window_open() {
    python3 - "$app" <<'PY' >/dev/null 2>&1
import subprocess, sys
sys.exit(subprocess.run([sys.argv[1], "status"], capture_output=True, timeout=10).returncode)
PY
}
remote=
has_spaces=
label=
if [ -n "$target" ] && ! window_open; then
    [[ $project =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,39}$ && $project != default ]] || fail "Not a project name: $project"
    remote=$(start_remote_project "$target" "$project") || fail "$remote"
    has_spaces=${remote%% *}
    label=${remote#* }
    # The machine's name in Herdr: lower case, and short enough for a suffix within its 32.
    label=$(printf '%s' "${label%%.*}" | LC_ALL=C tr 'A-Z' 'a-z' | LC_ALL=C tr -cs 'a-z0-9_-' '-')
    label=${label:0:24}
    label=${label#-}
    label=${label%-}
    label=${label:-remote}
fi

# A core started by the app does not pass HERDR_APP_HOME to its terminals, so
# `herdr-app` there would control the default window. `hc server start` uses this
# environment instead. It must come first: here `hc server status` starts a stopped
# core. On a running core it changes nothing.
# Its answer does not say whether it started anything, so look for the socket first.
core_started=true
if [ -S "$(session_socket "$session")" ]; then core_started=false; fi
output=$("$hc" server start --json 2>&1) || fail "Could not start the core for '$session': $output"

# The added machine belongs to this session alone.
machine=
if [ -n "$remote" ]; then
    machine=$("$hc" machine ls --json 2>/dev/null </dev/null |
        jq -r --arg target "$target" --arg project "$project" \
            'first(.machines[] | select(.target == $target and .session == $project)).name // ""')
    if [ -z "$machine" ]; then
        # Herdr refuses a name that is taken (this computer's own, too) or looks like an id.
        for machine in "$label" "$label-remote"; do
            added=yes
            output=$("$hc" machine add "$target" --session "$project" --name "$machine" --json 2>&1 </dev/null) && break
            added=
        done
        [ -n "$added" ] || fail "Could not add $target: $output"
    fi
fi

# With a window already open on this home, the new process focuses it and exits.
# why setsid: the window must outlive this script and whatever ran it.
# why cd on its own line: `cd && app &` would leave a shell behind that holds the caller's
# output open until the window closes.
cd -- "$folder" || fail "Cannot open folder: $folder"
if command -v setsid >/dev/null 2>&1; then
    setsid nohup "$app" >/dev/null 2>&1 </dev/null &
else
    # macOS has no setsid; `set -m` gives the window its own process group.
    set -m
    nohup "$app" >/dev/null 2>&1 </dev/null &
    set +m
fi

# A project without terminals gets a space in its folder.
# why both checks: a window that just opened lists no spaces until its layout is read.
live=$("$hc" server status --json 2>/dev/null | jq -r '.live')
ready=0
problem='it did not answer in time'
deadline=$((SECONDS + 15))
[ -z "$machine" ] || deadline=$((SECONDS + 30))
while [ "$ready" = 0 ] && [ "$SECONDS" -lt "$deadline" ]; do
    if output=$("$app" ls 2>&1); then
        ready=1
        # A remote project's window needs no space of its own computer.
        if [ -z "$target" ] && [ "$live" = 0 ] && [ "$(jq '.spaces | length' <<<"$output")" = 0 ]; then
            # Refused until the new window has read its layout, so try again.
            output=$("$app" do space.new --name "$session" --folder "$folder" 2>&1) || ready=0
        fi
    fi
    if [ "$ready" = 1 ] && [ -n "$machine" ]; then
        # Show the project's first space, or make one when it has none yet. Its spaces
        # arrive a moment after the window, once the connection is up.
        space=$(jq -r --arg machine "$machine" 'first(.spaces[] | select(.machine == $machine)).id // ""' <<<"$output")
        if [ -n "$space" ]; then
            output=$("$app" do space.select --id "$space" 2>&1) || ready=0
        elif [ "$has_spaces" = yes ]; then
            ready=0
            output='the spaces of the other computer did not arrive'
        else
            output=$("$app" do space.new --machine "$machine" --name "$project" --folder "$remote_folder" 2>&1) || ready=0
        fi
    fi
    if [ "$ready" = 0 ]; then
        problem=$output
        sleep 0.25
    fi
done
[ "$ready" = 1 ] || fail "The window for '$session' is not ready: $problem"

jq -cn --arg session "$session" --arg home "$app_home" --argjson started "$core_started" \
    '{session: $session, home: $home, coreStarted: $started}'
