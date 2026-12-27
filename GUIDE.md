# Using the Projects panel

Each project opens in its own Herdr window, with its own spaces, tabs, terminals and agents.
This keeps work apart, but it is not a security boundary.

**Before you start:** the computer you work from needs the new panel, or you will not see
**From another computer**. The latest GitHub release does not have it yet. On your Windows PC,
open PowerShell in this repo's folder and run
`powershell -ExecutionPolicy Bypass -File install.ps1`.

## Open the panel

1. Press `Ctrl+Shift+P` (`Cmd+Shift+P` on macOS).
2. Type `Projects` and choose it.

`Esc` goes back, or closes the panel from the list.

![The Projects panel with three example projects](images/projects-list.png)

## Projects on this computer

### Create a project

1. Click **New project** (or press `N`).
2. Click **Browse…** and pick the folder, or type its path.
3. Check the **Name**. Use letters, digits, `-` and `_`.
4. Click **Create and open**.

![The New project form](images/new-project.png)

The new project starts with a copy of your settings and keys. Later changes stay in the window
where you make them.

### Open or switch projects

1. Open the panel.
2. Click a project (or use the arrow keys and `Enter`).

If its window is already open, you are taken to it.

### Remove a project

1. Click **Remove** on the project's row.
2. Click **Remove project**.

![The Remove confirmation](images/remove-project.png)

This only takes it off the list. Your folder stays, and running terminals keep running.
To get back to them, create a project with the same name.

There is no rename.

## Projects on another computer

The project stays on the other computer. Its files, terminals and agents run there, and you see
them in a window here. Nothing is copied.

### Prepare the other computer (once)

1. Turn on its SSH server. On Windows, add the optional feature **OpenSSH Server** and check
   that its service is running.
2. Install Herdr and the Projects panel there.
3. Create at least one project there.
4. If it runs Windows, stay signed in, so a stopped project can start.

### Open one of its projects

1. Open the panel and click **From another computer** (or press `O`).
2. Type `user@host`, or a `Host` name from your SSH config.
3. Click **Show projects**.
4. Click the project.

![Projects found on another computer](images/other-computer.png)

It is added to your list and opens in its own window. If you already have a project with that
name, it gets a number, such as `my-project-2`.

### Set up access (first time only)

If **Set up access** appears after step 3:

![The Set up access button after a refused login](images/set-up-access.png)

1. Click **Set up access**. A terminal opens.
2. If SSH asks whether to continue connecting, check it is the right computer and type `yes`.
3. Type the password of the account **on the other computer**. On Windows this is the account
   password, not the PIN. Nothing shows as you type.
4. Wait for **Done**, then press `Enter`.
5. Open the panel, choose **From another computer** and click **Show projects** again.

After this, this computer can log in there and run commands **without a password**.
To undo it, delete the line ending in `herdr-projects@<this computer>` from
`~/.ssh/authorized_keys` on the other computer. For a Windows administrator account, the file
is `C:\ProgramData\ssh\administrators_authorized_keys`.

### Open it again, or disconnect

- **Open again:** click it in your list. **not connected here** means its window is not open on
  this computer.
- **Close the window:** the connection stays while this computer's session keeps running.
- **Disconnect:** click **Remove**, then **Remove project**. The project and its terminals keep
  running on the other computer.

### What to expect

- A terminal that has no tab on the other computer is not shown.
- On Linux and macOS, terminals of a project started this way may not be able to open programs
  on that computer's desktop.

## Adding a computer by hand (optional)

You do not need this if you use **From another computer**.

Herdr's own "add machine" screen shows only the other computer's normal window, not a project
you pick. To show a chosen project:

1. Make sure SSH access works without a password (see **Set up access**).
2. Open the window where the project should appear.
3. In a Herdr terminal in that window, run:

   ```
   hc machine add user@host --session my-project --name my-machine
   ```

   Use a lowercase name.

To manage it, run these in the same window. They only affect that window's machines.

| Command | What it does |
|---|---|
| `hc machine ls` | List the machines |
| `hc machine rename old-name new-name` | Rename one |
| `hc machine rm name` | Forget one (its terminals keep running) |
| `hc machine login name` | Log in or reconnect when it asks |
| `hc machine update name` | Copy this computer's `hc` there and restart it (terminals keep running) |

## If something goes wrong

| What you see | What to do |
|---|---|
| **Permission denied** or **Host key verification failed** | Click **Set up access** |
| **No project list there** | Create a project in the panel on the other computer |
| It asks you to sign in on that computer | Sign in there, or open the project there first |

## What has been tested

- Windows to Fedora, and Fedora to Windows (including password setup): working.
- Working from macOS: tested only with stand-ins, not a real setup.
