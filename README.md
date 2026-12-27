# herdr-projects-mod

A "Projects" panel for the [Herdr](https://herdr.dev) desktop app on Windows, Linux and macOS.
Each project opens in its own Herdr window, with its own spaces, tabs, terminals, agents and
layout.

**This is not a security boundary.** All projects run as the same user and can read
the same files. It keeps work apart; it does not protect one project from another.

![The Projects panel](preview.png)

For step-by-step instructions with screenshots, see the [guide](GUIDE.md).

## Install

You need the [Herdr desktop app](https://herdr.dev), installed in its default folder and
started at least once.

### Windows

Tested with Herdr app 0.1.21 and herdr-core 0.1.23.

1. Download the source code ZIP from the
   [latest release](https://github.com/JoshuaJeffreyGimmel/herdr-projects-mod/releases/latest)
   and extract it.
2. Open PowerShell in the extracted folder and run:

```powershell
powershell -ExecutionPolicy Bypass -File install.ps1
```

It needs no admin rights. The first run copies your Herdr app home to
`~\.herdr-projects\backup`. To update, do the same with a newer release.

### Linux

Tested on Fedora 44 (KDE, Wayland) with herdr-core 0.1.23. You also need `jq`, `python3`
and `setsid`. Run:

```bash
git clone https://github.com/JoshuaJeffreyGimmel/herdr-projects-mod
cd herdr-projects-mod
bash install.sh
```

It needs no root. The first run copies your Herdr app home to `~/.herdr-projects/backup`. To
update, run `git pull`, then `bash install.sh`.

### macOS

Tested on macOS 26 (Apple silicon) with herdr-core 0.1.23. You also need `jq` and `python3`;
`python3` comes with Apple's Command Line Tools (`xcode-select --install`). Install and
update as on Linux. macOS limits how long project names can be, depending on your user name
(21 characters for a six-letter one); the panel tells you the limit.

## Use

Press `Ctrl+Shift+P` (`Cmd+Shift+P` on macOS) and type "Projects".

- **Click a project** to open its window, or to focus it if it is already open.
- **New project** asks for a name and a folder. Names use letters, digits, `-` and `_`.
- **Remove** takes a project off the list. It never deletes your folder, and running
  terminals keep running. Create a project with the same name to get back to them.

In the list, use the arrow keys and `Enter` to open a project, `N` for a new one and `O` for
one from another computer.

For a shortcut, add this to `global` in `~/.config/herdr-app/keys.json`. Once you edit that
file, Herdr no longer adds new default shortcuts to it.

```json
"ctrl-shift-j": "mod.open:projects"
```

## Projects from another computer

A project on one computer can be opened in a window on another, using Herdr's
[machines](https://herdr.dev) over SSH. Its files, terminals and agents stay where they are.
Nothing is copied or synced.

The computer that **holds** the project needs:

- An SSH server. On Windows that is the optional feature "OpenSSH Server".
- The Herdr app and this panel installed, with the project on its list.

The computer you **work from** needs this panel too. Either one can be Windows, Linux or macOS.

Choose **From another computer** in the panel, type `user@host` (or a `Host` name from your
SSH config), and click **Show projects**. Then click a project. It is added to your list and
opens in its own window. If you already have a project of that name, it gets a number, such
as `my-project-2`.

The first time, the other computer will not accept this one yet. Click **Set up access**: a
terminal opens, and SSH asks for the other computer's password (on Windows, the account
password, not the PIN). It then copies an SSH key over, creating one without a passphrase if
you have none. **Afterwards, this computer can run commands on the other one without a
password.** To undo that, delete the key's line, which ends in `herdr-projects@<computer>`,
from `~/.ssh/authorized_keys` there, or on Windows with an administrator account from
`C:\ProgramData\ssh\administrators_authorized_keys`.

A Windows computer must be signed in for a stopped project to start.

Tested between Windows 11 and Fedora 44, in both directions. Working from macOS was tested only
with stand-ins for SSH and the app window.

What to expect:

- The window shows the project's spaces. A terminal that has no tab there is not shown.
- The connection stays while this computer's session runs, even with the window closed.
  **Remove** ends it. The project and its terminals keep running on the other computer.
- If the project stops over there while you are connected, for example at a restart, the
  connection starts it again. `herdr-app` commands in its new terminals then control that
  computer's normal window.
- On Linux and macOS, a project started from another computer has the environment of an SSH
  login, so its terminals may not be able to open programs on that computer's desktop.

If it does not work:

- **"Permission denied"** or **"Host key verification failed"**: click **Set up access**.
- **"No project list there"**: create a project in the panel on the other computer.
- **It asks to sign in on that computer**: sign in there, or open the project on it first.

How it works: the panel runs `ssh` to read the other computer's project list and to start the
project's session there, with the same environment the panel gives it locally. Then it adds
the computer to the new window's session with `hc machine add <user@host> --session <project>`.
On Windows, the session is started by a scheduled task, which is removed right away, so that
it runs in the signed-in user's session and outlives the SSH connection.

## Where things are

On Linux and macOS, `~` paths are the same, and a project's herdr-core session is in
`~/.local/state/herdr-core/<name>`.

| Windows path | What |
|---|---|
| `~\.herdr-projects\projects.json` | The project list, read by every window |
| `~\.herdr-projects\mod`, `launcher` | The installed mod and scripts |
| `~\.herdr-app-<name>` | A project's app home (settings, layout, window) |
| `~\.herdr-app-<name>\remote.json` | Which computer a remote project belongs to |
| `%LOCALAPPDATA%\herdr-core\<name>` | A project's herdr-core session |

## Good to know

- A new project copies your settings and keys once. Later changes stay in the window where
  you make them.
- Open projects from the panel. If a project's core was started another way, `herdr-app`
  commands inside its terminals control the normal window instead of the project's.
- To end everything a project runs, close its window, then:

  ```powershell
  $env:HC_SESSION = 'my-project'; hc server stop; Remove-Item Env:HC_SESSION
  ```

  On Linux and macOS: `HC_SESSION=my-project hc server stop`

## Uninstall

```powershell
powershell -ExecutionPolicy Bypass -File uninstall.ps1
```

On Linux and macOS: `bash uninstall.sh`

This removes the panel and scripts. Your folders, the project list, the backup, and each
project's app home and session stay.

It also leaves the access you set up for other computers. Remove those projects in the panel
first, to disconnect them, and delete the key lines as described under
[Projects from another computer](#projects-from-another-computer).

## License

[MIT](LICENSE)
