#!/usr/bin/env bash
# Lets this computer log in to another one with an ssh key instead of a password. Runs in a
# Herdr terminal, where ssh asks for that computer's password once. ssh reads it itself.
#
#   bash setup-access.sh user@host

target=${1:-}
here=$(cd "$(dirname "$0")" && pwd)
. "$here/remote.sh"

finish() {
    printf '\n%s\n\nPress Enter to close. ' "$1"
    read -r _
    exit
}

valid_target "$target" || finish 'Not a computer name.'
echo "This adds this computer's SSH key to $target."
echo "Afterwards, this computer can log in there and run commands without a password."
echo "Type the password of the account on $target when ssh asks. Ctrl+C cancels."
echo "(On a Linux or macOS computer, a line saying powershell was not found is normal.)"
echo

public=
for type in ed25519 ecdsa rsa; do
    [ -f "$HOME/.ssh/id_$type.pub" ] && { public="$HOME/.ssh/id_$type.pub"; break; }
done
if [ -z "$public" ]; then
    mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
    ssh-keygen -q -t ed25519 -N '' -f "$HOME/.ssh/id_ed25519" || finish 'Could not create a key.'
    public="$HOME/.ssh/id_ed25519.pub"
fi
read -r key_type key_body _ <"$public"
[[ $key_type =~ ^[a-z0-9@.-]+$ && $key_body =~ ^[A-Za-z0-9+/=]+$ ]] || finish "Cannot read $public"
key="$key_type $key_body herdr-projects@$(uname -n | LC_ALL=C tr -cd 'A-Za-z0-9.-')"

unix_script="umask 077
mkdir -p \"\$HOME/.ssh\"
file=\"\$HOME/.ssh/authorized_keys\"
touch \"\$file\"
if ! grep -qF '$key_body' \"\$file\"; then
    [ -z \"\$(tail -c 1 \"\$file\")\" ] || echo >>\"\$file\"
    echo '$key' >>\"\$file\"
fi
echo \"The key is in \$file\""
windows_script="\$key = '$key'
$(cat "$here/win-key.ps1")"

# One command for either system, so that ssh asks once: only Windows has powershell.
ssh -o ConnectTimeout=10 "$target" "powershell -NoProfile -NonInteractive -EncodedCommand $(encode_windows "$windows_script") || echo $(printf '%s' "$unix_script" | base64 | tr -d '\n') | base64 -d | sh"

if ssh -n -o BatchMode=yes -o ConnectTimeout=10 "$target" 'exit 0' >/dev/null 2>&1; then
    finish "Done. Open Projects again and choose 'From another computer'."
fi
finish "$target still does not accept the key. Check the messages above."
