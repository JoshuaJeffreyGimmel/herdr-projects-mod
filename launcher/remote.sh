# Reaches another computer over ssh. Sourced by projects.sh, open-project.sh and
# setup-access.sh. ssh must log in with a key here: nothing can answer a password or host
# key question. setup-access.sh sets the key up.
# Each function prints its result, or prints why it failed and returns 1.
remote_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# A target starting with '-' would be read by ssh as an option.
valid_target() {
    local LC_ALL=C
    [[ $1 =~ ^([A-Za-z0-9_][A-Za-z0-9._-]*@)?[A-Za-z0-9][A-Za-z0-9._-]*$ ]]
}

# A PowerShell script as the argument of powershell -EncodedCommand.
encode_windows() {
    # why no comments: cmd.exe on the other side takes at most 8191 characters.
    printf '%s' "$1" | python3 -c 'import base64, sys
lines = sys.stdin.buffer.read().decode("utf-8").splitlines()
code = "\n".join(l for l in lines if l and not l.lstrip().startswith("#"))
print(base64.b64encode(code.encode("utf-16-le")).decode())'
}

# Runs the bash script there ($2), or on Windows the PowerShell one ($3), and prints what
# follows the '@@herdr-projects@@' line marker.
run_remote() {
    local target=$1 encoded command output code answer
    valid_target "$target" || { echo 'Give the computer as user@host, or as a Host name from your ssh config.'; return 1; }
    encoded=$(printf '%s' "$2" | base64 | tr -d '\n')
    # why the login shell: ssh's own PATH often lacks the folders where hc and agents are.
    for command in "powershell -NoProfile -NonInteractive -EncodedCommand $(encode_windows "$3")" \
        "exec \$SHELL -l -c 'echo $encoded | base64 -d | bash'"; do
        output=$(ssh -n -o BatchMode=yes -o ConnectTimeout=10 "$target" "$command" 2>&1)
        code=$?
        answer=$(grep -o '@@herdr-projects@@ .*' <<<"$output" | tail -n 1 | tr -d '\r')
        if [ "$code" = 0 ] && [ -n "$answer" ]; then
            echo "${answer#@@herdr-projects@@ }"
            return 0
        fi
        # 127 is "command not found": no powershell, so this is Linux or macOS. Any other
        # failure is real. why Windows first: it has no exit code of its own for that.
        [ "$code" = 127 ] || break
    done
    echo "Could not use $target: $output"
    return 1
}

# The projects of that computer's own list, without those it opens from elsewhere, as JSON.
remote_projects() {
    local encoded
    encoded=$(run_remote "$1" 'file="$HOME/.herdr-projects/projects.json"
[ -f "$file" ] || { echo "No project list there: install the Projects panel on that computer and create a project." >&2; exit 1; }
echo "@@herdr-projects@@ $(base64 < "$file" | tr -d "\n")"' "$(cat "$remote_dir/win-list.ps1")") || { echo "$encoded"; return 1; }
    printf '%s' "$encoded" |
        python3 -c 'import base64, sys; sys.stdout.write(base64.b64decode(sys.stdin.read()).decode("utf-8-sig"))' |
        jq -ce '[.projects[] | select((.name | test("^[A-Za-z0-9][A-Za-z0-9_-]{0,39}$")) and .name != "default" and .remote == null)]' 2>/dev/null ||
        { echo "The project list on $1 could not be read."; return 1; }
}

# Starts the project's core there, so that `herdr-app` in its terminals means the project's
# window. A core started by the connection alone would not have HERDR_APP_HOME.
# Prints "yes" or "no" (the project already has spaces) and that computer's name.
# The caller checks the project name: it becomes part of the script.
start_remote_project() {
    run_remote "$1" "name=$2
"'for variable in $(compgen -e); do
    case $variable in HC_* | HERDR_* | CLAUDE*) unset "$variable" ;; esac
done
hc=$(command -v hc || echo "$HOME/.local/bin/hc")
[ -x "$hc" ] || { echo "herdr-core is not installed there." >&2; exit 1; }
app_home="$HOME/.herdr-app-$name"
mkdir -p "$app_home/mods" || exit 1
output=$(HC_SESSION="$name" HERDR_APP_HOME="$app_home" "$hc" server start --json 2>&1) || { echo "$output" >&2; exit 1; }
spaces=no
grep -q "\"spaces\":\[{" "${XDG_STATE_HOME:-$HOME/.local/state}/herdr-core/$name/docs.json" 2>/dev/null && spaces=yes
echo "@@herdr-projects@@ $spaces $(uname -n)"' "\$name = '$2'
$(cat "$remote_dir/win-start.ps1")"
}
