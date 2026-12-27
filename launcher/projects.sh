#!/usr/bin/env bash
# Linux version of projects.ps1. Manages ~/.herdr-projects/projects.json.
# Prints one JSON line on success; on failure prints {"error": "..."} and exits 1.
#
#   projects.sh list
#   projects.sh add    my-project /home/me/code/my-project
#   projects.sh open   my-project
#   projects.sh remove my-project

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
    flock -w 10 9 || fail 'Another window is changing the project list. Try again.'
}

has_project() { jq -e --arg name "$1" 'any(.[]; .name == $name)' <<<"$projects" >/dev/null; }

# Whether a core is listening for this session. Never ask `hc` first: on Linux even
# `hc server status` starts a stopped core.
core_running() {
    python3 - "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/herdr-core/$1.sock" <<'PY' 2>/dev/null
import socket, sys
s = socket.socket(socket.AF_UNIX)
s.settimeout(2)
s.connect(sys.argv[1])
PY
}

# state: "open" (has a window), "background" (terminals run without a window) or "stopped".
project_row() {
    local live=0 state=stopped
    if core_running "$1"; then
        state=background
        live=$(HC_SESSION="$1" "$hc" server status --json 2>/dev/null | jq -r '.live // 0')
    fi
    if HERDR_APP_HOME="$HOME/.herdr-app-$1" timeout 10 "$app" status >/dev/null 2>&1; then
        state=open
    fi
    jq -cn --arg name "$1" --arg folder "$2" --arg state "$state" --argjson terminals "${live:-0}" \
        '{name: $name, folder: $folder, state: $state, terminals: $terminals}'
}

valid_name() {
    local LC_ALL=C
    [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,39}$ ]]
}

case $action in
    list | add | open | remove) ;;
    *) fail "Unknown action: $action" ;;
esac
if [ "$action" != list ] && ! valid_name "$name"; then
    fail 'Use 1 to 40 letters, digits, - or _ for the name, starting with a letter or digit.'
fi

case $action in
    list)
        load_projects
        jq -c '.[] | [.name, .folder]' <<<"$projects" |
            while IFS= read -r row; do
                project_row "$(jq -r '.[0]' <<<"$row")" "$(jq -r '.[1]' <<<"$row")"
            done | jq -cs '{projects: .}'
        ;;
    add)
        [ "$name" != default ] || fail "'$name' is reserved. Choose another name."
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
        folder=$(jq -r --arg name "$name" 'first(.[] | select(.name == $name)).folder' <<<"$projects")
        exec bash "$here/open-project.sh" "$name" "$folder"
        ;;
    remove)
        # Only the list entry goes. The project folder, the app home and running
        # terminals all stay.
        lock
        load_projects
        has_project "$name" || fail "No project named '$name'."
        save_projects "$(jq -c --arg name "$name" 'map(select(.name != $name))' <<<"$projects")"
        jq -cn --arg name "$name" '{removed: $name}'
        ;;
esac
