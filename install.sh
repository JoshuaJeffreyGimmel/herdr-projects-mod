#!/usr/bin/env bash
# Installs or updates the Projects mod for the current Linux or macOS user. Needs no root.
# Backs up the Herdr app home first, the first time only.
set -eu

fail() {
    echo "$1" >&2
    exit 1
}

case $(uname -s) in
    Linux | Darwin) ;;
    *) fail 'This script is for Linux and macOS. On Windows, run install.ps1.' ;;
esac
for tool in jq python3; do
    command -v "$tool" >/dev/null 2>&1 || fail "Install '$tool' first, then run this again."
done

source_dir=$(cd "$(dirname "$0")" && pwd)
root="$HOME/.herdr-projects"
app_home="$HOME/.config/herdr-app"
[ -d "$app_home/mods" ] ||
    fail "Herdr app home not found: $app_home. Start the Herdr app once, then run this again."
link="$app_home/mods/projects"
if [ -e "$link" ] && [ ! -L "$link" ]; then fail "Another mod already uses this folder: $link"; fi

backup="$root/backup/herdr-app"
if [ ! -e "$backup" ]; then
    # A copy under a temporary name, so an interrupted backup is never taken for a finished one.
    partial="$backup.partial"
    mkdir -p "$partial"
    # *.sock is the running window's socket, which cannot be copied.
    tar -C "$app_home" --exclude='*.sock' -cf - . | tar -C "$partial" -xf -
    mv "$partial" "$backup"
    echo "Backed up $app_home to $backup"
fi

for part in launcher mod; do
    mkdir -p "$root/$part"
    cp -f "$source_dir/$part"/* "$root/$part/"
done
[ -L "$link" ] || ln -s "$root/mod" "$link"

shortcut=Ctrl+Shift+P
[ "$(uname -s)" = Darwin ] && shortcut=Cmd+Shift+P
echo "Installed. In Herdr, press $shortcut and type 'Projects'."
