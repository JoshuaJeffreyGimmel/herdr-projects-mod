#!/usr/bin/env bash
# Removes the Projects mod from every Herdr app home, and its installed scripts.
# Keeps your project folders, the project list, each project's app home and session, and
# the backup. Running terminals are not touched.
set -eu

root="$HOME/.herdr-projects"
for app_home in "$HOME/.config/herdr-app" "$HOME"/.herdr-app-*; do
    link="$app_home/mods/projects"
    if [ -L "$link" ] && [ "$(readlink "$link")" = "$root/mod" ]; then
        rm "$link"
        echo "Removed $link"
    fi
done
rm -rf "$root/launcher" "$root/mod"
echo "Uninstalled. Kept: $root (project list and backup) and the project homes $HOME/.herdr-app-*"
