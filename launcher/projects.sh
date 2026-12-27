#!/usr/bin/env bash
# Linux and macOS version of projects.ps1; works with bash 3.2. Manages ~/.herdr-projects/projects.json.
# Prints one JSON line on success; on failure prints {"error": "..."} and exits 1.
#
#   projects.sh list
#   projects.sh add    my-project /home/me/code/my-project
#   projects.sh open   my-project
#   projects.sh remove my-project
#   projects.sh remote-list me@other
#   projects.sh add-remote  me@other my-project
#   projects.sh setup-access me@other

action=${1:-}
name=${2:-}
folder=${3:-}
root="$HOME/.herdr-projects"
list_file="$root/projects.json"
here=$(cd "$(dirname "$0")" && pwd)

command -v jq >/dev/null 2>&1 || { echo '{"error":"jq is not installed."}'; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo '{"error":"python3 is not installed."}'; exit 1; }

fail() {
    jq -cn --arg error "$1" '{error: $error}'
    exit 1
}

find_tool() { command -v "$1" || echo "$HOME/.local/bin/$1"; }
hc=$(find_tool hc)
app=$(find_tool herdr-app)
. "$here/remote.sh"

unset HC_SOCKET HC_TERMINAL_ID HC_TERMINAL_SOCKET HC_SCOPE

# Prints the list as a JSON array. A damaged file must stop here: treating it as empty
# would overwrite the list.
read_projects() {
    if [ ! -e "$list_file" ]; then echo '[]'; return; fi
    jq -ce 'if (.projects | type) == "array" then .projects else error("no list") end' \
        "$list_file" 2>/dev/null
}

load_projects() {
    projects=$(read_projects) || fail "Cannot read the project list: $list_file"
}

save_projects() {
    mkdir -p "$root" || fail "Cannot create $root"
    temp="$list_file.$$.tmp"
    jq -n --argjson projects "$1" '{version: 1, projects: $projects}' >"$temp" &&
        mv -f "$temp" "$list_file" || fail "Cannot write $list_file"
}

# Two windows can change the list at the same moment. The lock ends with the script.
lock() {
    mkdir -p "$root" || fail "Cannot create $root"
    exec 9>"$root/projects.lock"
    # why python: macOS has no flock command. The lock stays with descriptor 9.
    python3 - <<'PY' || fail 'Another window is changing the project list. Try again.'
import fcntl, sys, time
for attempt in range(100):
    try:
        fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)
        sys.exit(0)
    except OSError:
        time.sleep(0.1)
sys.exit(1)
PY
}

has_project() { jq -e --arg name "$1" 'any(.[]; .name == $name)' <<<"$projects" >/dev/null; }

# herdr-core keeps a session's socket in a different place on each system.
session_socket() {
    if [ "$(uname -s)" = Darwin ]; then
        echo "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-core/$1/$1.sock"
    else
        echo "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/herdr-core/$1.sock"
    fi
}

# Whether a core is listening for this session. Never ask `hc` first: here even
# `hc server status` starts a stopped core.
core_running() {
    python3 - "$(session_socket "$1")" <<'PY' 2>/dev/null
import os, socket, sys
# why chdir: a socket path may be only about 100 characters long.
os.chdir(os.path.dirname(sys.argv[1]))
s = socket.socket(socket.AF_UNIX)
s.settimeout(2)
s.connect(os.path.basename(sys.argv[1]))
PY
}

# Whether a window is open on this app home. macOS has no timeout command.
window_open() {
    HERDR_APP_HOME="$1" python3 - "$app" <<'PY' >/dev/null 2>&1
import subprocess, sys
sys.exit(subprocess.run([sys.argv[1], "status"], capture_output=True, timeout=10).returncode)
PY
}

# state: "open" (has a window), "background" (terminals run without a window) or "stopped".
project_row() {
    local live=0 state=stopped
    if core_running "$1"; then
        state=background
        live=$(HC_SESSION="$1" "$hc" server status --json 2>/dev/null | jq -r '.live // 0')
    fi
    if window_open "$HOME/.herdr-app-$1"; then
        state=open
    fi
    jq -cn --arg name "$1" --arg folder "$2" --arg state "$state" --argjson terminals "${live:-0}" \
        --argjson remote "$3" \
        '{name: $name, folder: $folder, state: $state, terminals: $terminals, remote: $remote}'
}

# The name a project from another computer gets here: its own, or with a number when that is
# taken. The file in the app home lets a removed entry come back under the same name.
free_name() {
    local target=$1 project=$2 suffix candidate app_home
    for suffix in '' -2 -3 -4 -5 -6 -7 -8 -9; do
        candidate="${project:0:$((40 - ${#suffix}))}$suffix"
        [ "$candidate" != default ] || continue
        has_project "$candidate" && continue
        app_home="$HOME/.herdr-app-$candidate"
        if [ ! -e "$app_home" ] || jq -e --arg target "$target" --arg project "$project" \
            '.target == $target and .project == $project' "$app_home/remote.json" >/dev/null 2>&1; then
            echo "$candidate"
            return
        fi
    done
    return 1
}

# macOS allows 103 bytes for a socket path, and herdr-core's longest one holds the name
# twice. The limit depends on how long the home folder's path is.
check_length() {
    [ "$(uname -s)" = Darwin ] || return 0
    local rest="${XDG_STATE_HOME:-$HOME/.local/state}/herdr-core//.holder.00000000.sock"
    local limit=$(((103 - ${#rest}) / 2))
    [ "${#1}" -le "$limit" ] || fail "On this Mac, use at most $limit characters for the name."
}

# Ends this computer's connection of a removed remote project. The project over there and
# its terminals keep running.
disconnect_remote() {
    local machine
    # Without a running core there is no connection to end.
    core_running "$1" || return 0
    HC_SESSION="$1" "$hc" machine ls --json 2>/dev/null </dev/null |
        jq -r --arg target "$2" --arg project "$3" \
            '.machines[] | select(.target == $target and .session == $project) | .name' |
        while IFS= read -r machine; do
            HC_SESSION="$1" "$hc" machine rm "$machine" >/dev/null 2>&1 </dev/null
        done
}

valid_name() {
    local LC_ALL=C
    [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,39}$ ]]
}

case $action in
    list | add | open | remove | remote-list | add-remote | setup-access) ;;
    *) fail "Unknown action: $action" ;;
esac
case $action in add | open | remove) needs_name=1 ;; *) needs_name= ;; esac
if [ -n "$needs_name" ] && ! valid_name "$name"; then
    fail 'Use 1 to 40 letters, digits, - or _ for the name, starting with a letter or digit.'
fi

case $action in
    list)
        load_projects
        jq -c '.[] | [.name, .folder, .remote]' <<<"$projects" |
            while IFS= read -r row; do
                project_row "$(jq -r '.[0]' <<<"$row")" "$(jq -r '.[1]' <<<"$row")" "$(jq -c '.[2]' <<<"$row")"
            done | jq -cs '{projects: .}'
        ;;
    add)
        [ "$name" != default ] || fail "'$name' is reserved. Choose another name."
        check_length "$name"
        case $folder in /*) ;; *) fail 'Give the full path of a folder.' ;; esac
        [ -d "$folder" ] || fail "Folder not found: $folder"
        full=$(cd -- "$folder" && pwd) || fail "Cannot open folder: $folder"
        lock
        load_projects
        ! has_project "$name" || fail "There is already a project named '$name'."
        save_projects "$(jq -c --arg name "$name" --arg folder "$full" \
            '. + [{name: $name, folder: $folder}]' <<<"$projects")"
        jq -cn --arg name "$name" --arg folder "$full" '{name: $name, folder: $folder}'
        ;;
    open)
        load_projects
        has_project "$name" || fail "No project named '$name'."
        entry=$(jq -c --arg name "$name" 'first(.[] | select(.name == $name))' <<<"$projects")
        folder=$(jq -r '.folder' <<<"$entry")
        target=$(jq -r '.remote.target // ""' <<<"$entry")
        # A remote project's folder is on the other computer.
        if [ -n "$target" ]; then
            exec bash "$here/open-project.sh" "$name" "$HOME" "$target" "$(jq -r '.remote.project' <<<"$entry")" "$folder"
        fi
        exec bash "$here/open-project.sh" "$name" "$folder"
        ;;
    setup-access)
        valid_target "$name" || fail 'Give the computer as user@host, or as a Host name from your ssh config.'
        argv=$(jq -cn --arg script "$here/setup-access.sh" --arg target "$name" '["bash", $script, $target]')
        output=$("$app" do space.new --name ssh-access --argv "$argv" 2>&1) || fail "Could not open a terminal: $output"
        echo '{"started":true}'
        ;;
    remote-list)
        target=$name
        found=$(remote_projects "$target") || fail "$found"
        jq -c '{projects: map({name, folder})}' <<<"$found"
        ;;
    add-remote)
        target=$name
        project=$folder
        found=$(remote_projects "$target") || fail "$found"
        found=$(jq -ce --arg project "$project" 'first(.[] | select(.name == $project))' <<<"$found") ||
            fail "No project named '$project' on $target."
        lock
        load_projects
        added=$(jq -r --arg target "$target" --arg project "$project" \
            'first(.[] | select(.remote.target == $target and .remote.project == $project)).name // ""' <<<"$projects")
        if [ -z "$added" ]; then
            added=$(free_name "$target" "$project") || fail "Too many projects named '$project'."
            check_length "$added"
            remote=$(jq -cn --arg target "$target" --arg project "$project" '{target: $target, project: $project}')
            mkdir -p "$HOME/.herdr-app-$added" && echo "$remote" >"$HOME/.herdr-app-$added/remote.json" ||
                fail "Cannot create the app home for '$added'."
            save_projects "$(jq -c --arg name "$added" --arg folder "$(jq -r '.folder' <<<"$found")" \
                --argjson remote "$remote" '. + [{name: $name, folder: $folder, remote: $remote}]' <<<"$projects")"
        fi
        jq -cn --arg name "$added" '{name: $name}'
        ;;
    remove)
        # Only the list entry goes. The project folder, the app home and running
        # terminals all stay.
        load_projects
        has_project "$name" || fail "No project named '$name'."
        target=$(jq -r --arg name "$name" 'first(.[] | select(.name == $name)).remote.target // ""' <<<"$projects")
        if [ -n "$target" ]; then
            disconnect_remote "$name" "$target" \
                "$(jq -r --arg name "$name" 'first(.[] | select(.name == $name)).remote.project' <<<"$projects")"
        fi
        lock
        load_projects
        has_project "$name" || fail "No project named '$name'."
        save_projects "$(jq -c --arg name "$name" 'map(select(.name != $name))' <<<"$projects")"
        jq -cn --arg name "$name" '{removed: $name}'
        ;;
esac
