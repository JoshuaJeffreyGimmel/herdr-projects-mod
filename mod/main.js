// Projects: each one opens in its own Herdr window, with its own herdr-core session and
// app home. The list, the state checks and the launching live in scripts
// (~/.herdr-projects/launcher: PowerShell on Windows, bash on Linux and macOS), because exec()
// cannot set environment variables. A project of another computer stays there: its window
// here is connected to it over ssh (`hc machine add`).

import { View, div } from "gpui-kit";
import { v_flex, h_flex, InputState, Input } from "gpui-base";
import { exec, home, appHome, theme, props, closeOverlay, checking, pickFolder, window } from "herdr";

const REFRESH_MS = 5000;
const NAME = /^[A-Za-z0-9][A-Za-z0-9_-]{0,39}$/;

const STATES = {
  open: { label: "window open", color: "ansi2" },
  background: { label: "running", color: "working" },
  stopped: { label: "stopped", color: "dim" },
};

const isWindows = () => !home().startsWith("/");

/** Runs one action of the projects script. Values are separate arguments, never a command string. */
async function projects(action, args = {}) {
  const script = isWindows() ? "projects.ps1" : "projects.sh";
  const r = isWindows()
    ? await exec("powershell.exe", [
      "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
      "-File", `${home()}\\.herdr-projects\\launcher\\${script}`, "-Action", action,
      ...Object.entries(args).flatMap(([key, value]) => [`-${key}`, value]),
    ], { timeout: 60000 })
    // projects.sh takes the name and then the folder, by position.
    : await exec("bash", [`${home()}/.herdr-projects/launcher/${script}`, action, ...Object.values(args)],
      { timeout: 60000 });
  let answer;
  try { answer = JSON.parse(r.stdout); } catch { throw new Error(r.stderr.trim() || `${script} ended with code ${r.code}`); }
  if (answer.error) throw new Error(answer.error);
  return answer;
}

/** A valid project name made from a folder's name. */
const nameFor = (folder) => (folder.split(/[\\/]/).filter(Boolean).pop() ?? "")
  .replace(/[^A-Za-z0-9_-]+/g, "-").replace(/^[-_]+|[-_]+$/g, "").slice(0, 40);

const plural = (n) => `${n} terminal${n === 1 ? "" : "s"}`;

export default class Projects extends View {
  init(_props, cx) {
    this.list = null;
    this.at = 0;
    this.mode = "list"; // "list", "new", "remote" or "remove"
    this.found = null; // Projects of another computer: { target, projects }.
    this.removing = null;
    this.busy = null;
    this.error = null;
    this.loading = false;
    this.handle = cx.focus_handle();

    this.name = InputState.new({ placeholder: "my-project" });
    this.folder = InputState.new({ placeholder: isWindows() ? "C:\\path\\to\\folder" : "/path/to/folder" });
    for (const input of [this.name, this.folder]) {
      input.on("change", (_e, cx) => { this.error = null; cx.notify(); });
      input.on("submit", (_e, cx) => this.create(cx));
      input.on("focus", () => { this.focused = input; });
    }
    this.computer = InputState.new({ placeholder: "user@host" });
    // Projects already listed belong to the computer that was typed then.
    this.computer.on("change", (_e, cx) => { this.error = null; this.found = null; cx.notify(); });
    this.computer.on("submit", (_e, cx) => this.lookUp(cx));

    this.handle.focus();
    if (checking()) return;
    this.load(cx);
    cx.timer.every(REFRESH_MS, (cx) => {
      if (this.mode === "list" && !this.busy && window()?.visible) this.load(cx);
    });
  }

  load(cx) {
    if (this.loading) return;
    this.loading = true;
    cx.spawn(async (cx) => {
      try {
        this.list = (await projects("list")).projects;
        if (this.listError) this.error = this.listError = null;
      } catch (e) {
        this.error = this.listError = String(e?.message ?? e);
      }
      this.loading = false;
      cx.notify();
    });
  }

  closePanel() {
    if (props()?.overlay) closeOverlay(props().overlay);
  }

  show(mode, cx) {
    this.mode = mode;
    this.error = null;
    if (mode === "new") {
      this.name.set_value("");
      this.folder.set_value("");
      // The field is on screen only after the next frame.
      cx.timer.after(50, () => this.name.focus());
    } else if (mode === "remote") {
      // The computer of an earlier remote project is the likely one.
      this.computer.set_value(this.list?.find((p) => p.remote)?.remote.target ?? "");
      this.found = null;
      cx.timer.after(50, () => this.computer.focus());
    } else {
      this.handle.focus();
    }
    cx.notify();
  }

  /** Runs one slow step with a message; keeps the panel open and says why if it fails. */
  work(message, cx, step) {
    if (this.busy) return;
    this.busy = message;
    this.error = null;
    cx.notify();
    cx.spawn(async (cx) => {
      try { await step(cx); } catch (e) { this.error = String(e?.message ?? e); }
      this.busy = null;
      cx.notify();
    });
  }

  isCurrent(project) {
    if (!isWindows()) return appHome().replace(/\/+$/, "") === `${home()}/.herdr-app-${project.name}`;
    return appHome().replace(/\//g, "\\").toLowerCase() === `${home()}\\.herdr-app-${project.name}`.replace(/\//g, "\\").toLowerCase();
  }

  open(project, cx) {
    if (!project) return;
    if (this.isCurrent(project)) { this.closePanel(); return; }
    this.work(`Opening ${project.name}…`, cx, async () => {
      await projects("open", { Name: project.name });
      this.closePanel();
    });
  }

  browse(cx) {
    cx.spawn(async (cx) => {
      try {
        const folder = await pickFolder({ prompt: "Use this folder" });
        if (!folder) return;
        this.folder.set_value(folder);
        if (!this.name.value().trim()) this.name.set_value(nameFor(folder));
        this.error = null;
      } catch (e) {
        this.error = String(e?.message ?? e);
      }
      cx.notify();
    });
  }

  lookUp(cx) {
    if (this.mode !== "remote") return;
    const target = this.computer.value().trim();
    if (!target) {
      this.error = "Name the computer.";
      cx.notify();
      return;
    }
    this.work(`Asking ${target}â€¦`, cx, async () => {
      this.found = null;
      const answer = await projects("remote-list", { Target: target });
      this.found = { target, projects: answer.projects };
    });
  }

  /** Opens a terminal where ssh asks for the other computer's password once. */
  setUpAccess(cx) {
    const target = this.computer.value().trim();
    this.work("Opening a terminalâ€¦", cx, async () => {
      await projects("setup-access", { Target: target });
      this.closePanel();
    });
  }

  addRemote(project, cx) {
    const { target } = this.found;
    this.work(`Opening ${project.name} on ${target}â€¦`, cx, async (cx) => {
      const { name } = await projects("add-remote", { Target: target, Project: project.name });
      // From here the project is on the list: a failed launch is shown over it.
      this.mode = "list";
      this.handle.focus();
      this.load(cx);
      await projects("open", { Name: name });
      this.closePanel();
    });
  }

  create(cx) {
    if (this.mode !== "new") return;
    const name = this.name.value().trim();
    const folder = this.folder.value().trim().replace(/^"(.*)"$/, "$1");
    if (!NAME.test(name)) {
      this.error = "Use 1 to 40 letters, digits, - or _ for the name, starting with a letter or digit.";
    } else if (!folder) {
      this.error = "Choose a folder.";
    } else {
      this.work(`Creating ${name}…`, cx, async (cx) => {
        await projects("add", { Name: name, Folder: folder });
        // From here the project exists: a failed launch is shown over the list.
        this.mode = "list";
        this.handle.focus();
        this.load(cx);
        await projects("open", { Name: name });
        this.closePanel();
      });
      return;
    }
    cx.notify();
  }

  remove(cx) {
    const { name } = this.removing;
    this.work(`Removing ${name}…`, cx, async () => {
      await projects("remove", { Name: name });
      this.list = (this.list ?? []).filter((p) => p.name !== name);
      this.mode = "list";
      this.handle.focus();
    });
  }

  key(e, cx) {
    if (e.key === "escape") {
      if (this.mode === "list") this.closePanel();
      else if (!this.busy) this.show("list", cx);
    } else if (this.mode === "remove" && e.key === "enter") {
      this.remove(cx);
    } else if (this.mode === "new" && e.key === "tab") {
      (this.focused === this.name ? this.folder : this.name).focus();
    } else if (this.mode === "list") {
      const count = this.list?.length ?? 0;
      if (e.key === "n") this.show("new", cx);
      else if (e.key === "o") this.show("remote", cx);
      else if (!count) return;
      else if (e.key === "down") this.at = (this.at + 1) % count;
      else if (e.key === "up") this.at = (this.at + count - 1) % count;
      else if (e.key === "enter") this.open(this.list[this.at], cx);
      else return;
    } else return;
    cx.stop_propagation();
    cx.notify();
  }

  button(t, id, label, primary, action) {
    const off = Boolean(this.busy);
    return h_flex().id(id).h(32).px(14).flex_none().items_center().rounded(8).border_1()
      .border_color(primary ? t.solid : t.input).bg(primary ? t.solid : t.raised)
      .text_color(primary ? t.solid_foreground : t.foreground).text_size(12.5).font_medium()
      .when(off, (el) => el.opacity(0.5))
      .when(!off, (el) => el.cursor_pointer().hover((s) => s.opacity(0.88)).on_click((_e, cx) => action(cx)))
      .child(label);
  }

  row(t, project, index) {
    const state = STATES[project.state] ?? STATES.stopped;
    const current = this.isCurrent(project);
    // Of a project on another computer, only its window here is known.
    const away = project.remote && project.state !== "open";
    const status = current ? "this window" : away ? "not connected here"
      : project.state === "background" ? `${plural(project.terminals)} running` : state.label;
    const where = project.remote ? `${project.remote.target}: ${project.folder}` : project.folder;
    return h_flex().id(`project-${project.name}`).px(10).py(7).flex_none().rounded(7).gap(10).items_center().cursor_pointer()
      .when(index === this.at, (el) => el.bg(t.hover))
      .hover((s) => s.bg(t.hover))
      .on_click((_e, cx) => { this.at = index; this.open(project, cx); })
      .child(div().size(8).flex_none().rounded(4).bg(t[away ? "dim" : state.color]))
      .child(v_flex().flex_1().min_w(0)
        .child(div().truncate().font_medium().child(project.name))
        .child(div().truncate().text_size(11).text_color(t.dim).child(where)))
      .child(div().flex_none().text_size(11).text_color(current ? t.accent : t.muted).child(status))
      .child(div().id(`remove-${project.name}`).flex_none().px(7).py(3).rounded(5).text_size(11).text_color(t.dim)
        .hover((s) => s.bg(t.selected).text_color(t.foreground))
        .on_click((_e, cx) => {
          cx.stop_propagation();
          if (this.busy) return;
          this.removing = project;
          this.show("remove", cx);
        })
        .child("Remove"));
  }

  listView(t) {
    const list = this.list;
    return v_flex().gap(12)
      .when(list === null, (el) => el.child(div().py(18).text_color(t.dim).child(this.error ? "The project list could not be read." : "Reading projects…")))
      .when(list?.length === 0, (el) => el.child(div().py(18).text_color(t.muted)
        .child("No projects yet. A project gets its own window, spaces, terminals and agents.")))
      .when(Boolean(list?.length), (el) => el.child(v_flex().id("projects-list").max_h(380).overflow_y_scrollbar().gap(2)
        .children(list.map((project, index) => this.row(t, project, index)))))
      .child(h_flex().gap(8).justify_end()
        .child(this.button(t, "projects-from", "From another computer", false, (cx) => this.show("remote", cx)))
        .child(this.button(t, "projects-new", "New project", true, (cx) => this.show("new", cx))));
  }

  remoteView(t) {
    const found = this.found;
    return v_flex().gap(7)
      .child(div().text_size(11.5).text_color(t.dim).child("Computer (user@host)"))
      .child(h_flex().gap(8).items_center()
        .child(Input.new(this.computer).flex_1().h(36).px(10).rounded(9).border_1().border_color(t.input)
          .bg(t.background).text_size(12.8).text_color(t.foreground))
        .child(this.button(t, "projects-look", "Show projects", true, (cx) => this.lookUp(cx))))
      // ssh refused the key, or does not know the computer yet: a password fixes both.
      .when(/Permission denied \(|Host key verification failed/.test(this.error ?? ""), (el) => el.child(v_flex().gap(8).pt(6)
        .child(div().text_color(t.muted).child("That computer does not accept this one yet. Set up access once, with its password."))
        .child(h_flex().child(this.button(t, "projects-access", "Set up access", true, (cx) => this.setUpAccess(cx))))))
      .when(found?.projects.length === 0, (el) => el.child(div().py(10).text_color(t.muted)
        .child("That computer has no projects yet.")))
      .when(Boolean(found?.projects.length), (el) => el.child(v_flex().id("projects-found").max_h(300).overflow_y_scrollbar().gap(2)
        .children(found.projects.map((project) => h_flex().id(`found-${project.name}`).px(10).py(7).flex_none().rounded(7)
          .cursor_pointer().hover((s) => s.bg(t.hover))
          .on_click((_e, cx) => this.addRemote(project, cx))
          .child(v_flex().flex_1().min_w(0)
            .child(div().truncate().font_medium().child(project.name))
            .child(div().truncate().text_size(11).text_color(t.dim).child(project.folder)))))))
      .child(h_flex().pt(10).justify_end()
        .child(this.button(t, "projects-back", "Cancel", false, (cx) => this.show("list", cx))));
  }

  newView(t) {
    const label = (text) => div().text_size(11.5).text_color(t.dim).child(text);
    const field = (input) => Input.new(input).flex_1().h(36).px(10).rounded(9).border_1().border_color(t.input).bg(t.background)
      .text_size(12.8).text_color(t.foreground);
    return v_flex().gap(7)
      .child(label("Name"))
      .child(h_flex().child(field(this.name)))
      .child(div().h(6))
      .child(label("Folder"))
      .child(h_flex().gap(8).items_center().child(field(this.folder))
        .child(this.button(t, "projects-browse", "Browse…", false, (cx) => this.browse(cx))))
      .child(h_flex().pt(14).gap(8).justify_end()
        .child(this.button(t, "projects-cancel", "Cancel", false, (cx) => this.show("list", cx)))
        .child(this.button(t, "projects-create", "Create and open", true, (cx) => this.create(cx))));
  }

  removeView(t) {
    const project = this.removing;
    return v_flex().gap(10)
      .child(div().text_color(t.muted).child(project.remote
        ? `This takes ${project.name} off the list and disconnects it. On ${project.remote.target}, the project and its terminals stay as they are:`
        : `This takes ${project.name} off the list. Your folder stays as it is:`))
      .child(div().text_size(12).child(project.folder))
      .when(project.terminals > 0, (el) => el.child(div().text_color(t.muted)
        .child(`Nothing is stopped: ${plural(project.terminals)} still running. To return, create a project with the same name.`)))
      .child(h_flex().pt(10).gap(8).justify_end()
        .child(this.button(t, "projects-keep", "Cancel", false, (cx) => this.show("list", cx)))
        .child(this.button(t, "projects-remove", "Remove project", true, (cx) => this.remove(cx))));
  }

  render() {
    const t = theme();
    this.at = Math.max(0, Math.min(this.at, (this.list?.length ?? 0) - 1));
    const title = { list: "Projects", new: "New project", remote: "From another computer",
      remove: `Remove ${this.removing?.name}?` }[this.mode];
    const view = { list: () => this.listView(t), new: () => this.newView(t), remote: () => this.remoteView(t),
      remove: () => this.removeView(t) }[this.mode];
    return v_flex().id("projects").track_focus(this.handle).on_key_down((e, cx) => this.key(e, cx))
      .w_full().min_h(0).p(18).gap(12).bg(t.popover).text_size(13).text_color(t.foreground)
      .child(h_flex().items_center()
        .child(div().flex_1().text_size(15).font_semibold().child(title))
        .child(div().text_size(11).text_color(t.dim).child("Esc")))
      .child(view())
      .when(Boolean(this.busy), (el) => el.child(div().text_size(12).text_color(t.muted).child(this.busy)))
      .when(Boolean(this.error), (el) => el.child(div().text_size(12).text_color(t.blocked).child(this.error)));
  }
}
