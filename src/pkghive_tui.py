#!/usr/bin/env python3
"""PkgHive settings TUI (Textual). Run with: pkghive settings"""

import shutil

from textual.app import App, ComposeResult
from textual.containers import Horizontal, Vertical, VerticalScroll
from textual.widgets import Button, DataTable, Footer, Header, Input, Label, Select, Static, Switch

import pkghive_access
import pkghive_cache
import pkghive_config as config
import pkghive_warm

GB = 1024 ** 3


def _wid(s):
    return f"{s['section']}__{s['key']}"


class SettingsApp(App):
    TITLE = "PkgHive"
    SUB_TITLE = "Settings"
    BINDINGS = [("ctrl+s", "save", "Save"), ("ctrl+r", "reset", "Defaults"),
                ("a", "approve", "Approve key"), ("x", "deny", "Deny or remove key"),
                ("ctrl+q", "quit", "Quit")]

    CSS = """
    Screen { background: $surface; }
    #body { padding: 1 2; }
    .card { height: auto; border: round $primary; padding: 1 2; margin-bottom: 1; background: $panel; }
    .card-title { text-style: bold; color: $accent; margin-bottom: 1; }
    .row { height: auto; margin-bottom: 1; }
    .label { width: 32; padding-top: 1; }
    .field { width: 30; }
    .help { width: 1fr; color: $text-muted; padding: 1 0 0 2; }
    #usage { text-style: bold; }
    #access { height: 9; margin-top: 1; }
    #buttons { height: auto; align-horizontal: right; }
    #buttons Button { margin-left: 2; }
    """

    def __init__(self):
        super().__init__()
        self.values = config.load()
        self.access = pkghive_access.Access()

    def compose(self) -> ComposeResult:
        yield Header()
        with VerticalScroll(id="body"):
            with Vertical(classes="card"):
                yield Label("Package cache", classes="card-title")
                yield Static(id="usage")
            with Vertical(classes="card"):
                yield Label("Dashboard access", classes="card-title")
                yield Static("Dashboards that ask for access appear here. Select a row, then press a to approve it, "
                             "or x to deny a request or remove a key that already has access.")
                yield DataTable(id="access", cursor_type="row")
            for section, title in config.SECTION_TITLES.items():
                with Vertical(classes="card"):
                    yield Label(title, classes="card-title")
                    for s in config.SETTINGS:
                        if s["section"] == section:
                            yield from self._row(s)
            with Horizontal(id="buttons"):
                yield Button("Defaults", id="reset")
                yield Button("Save", id="save", variant="success")
        yield Footer()

    def _row(self, s):
        val = self.values[s["section"]][s["key"]]
        if s["kind"] == "bool":
            field = Switch(value=val, id=_wid(s))
        elif s["kind"] == "choice":
            field = Select(s["choices"], value=val, allow_blank=False, id=_wid(s))
        elif s["kind"] == "text":
            field = Input(value=str(val), id=_wid(s))
        else:
            field = Input(value=str(val), id=_wid(s), type="integer" if s["kind"] == "int" else "number")
        field.add_class("field")
        with Horizontal(classes="row"):
            yield Label(s["label"], classes="label")
            yield field
            yield Label(s["help"], classes="help")

    def on_mount(self):
        self.refresh_usage()
        table = self.query_one("#access", DataTable)
        table.add_columns("State", "Name", "Fingerprint")
        self.refresh_access()
        self.set_interval(3, self.refresh_access)  # new requests show up while this screen is open

    def refresh_access(self):
        table = self.query_one("#access", DataTable)
        listing = self.access.listing()
        rows = [("waiting", r) for r in listing["pending"]] + [("allowed", r) for r in listing["keys"]]
        want = [(r["key"], state) for state, r in rows]
        have = [(k.value, table.get_row(k)[0]) for k in table.rows]
        if want == have:
            return
        cursor = table.cursor_row
        table.clear()
        for state, r in rows:
            table.add_row(state, r["name"], r["fingerprint"], key=r["key"])
        if rows:
            table.move_cursor(row=min(cursor, len(rows) - 1))

    def _selected_key(self):
        table = self.query_one("#access", DataTable)
        if table.row_count == 0:
            return None, None
        row_key = table.coordinate_to_cell_key(table.cursor_coordinate).row_key
        return row_key.value, table.get_row(row_key)[0]

    def _decide(self, op):
        key, state = self._selected_key()
        if key is None:
            self.notify("Nothing selected.", severity="warning")
            return
        try:
            if op == "approve":
                if state != "waiting":
                    self.notify("That key already has access.", severity="warning")
                    return
                self.access.approve(key, by="terminal")
                self.notify("Approved.")
            elif state == "waiting":
                self.access.deny(key)
                self.notify("Denied.")
            else:
                self.access.revoke(key)
                self.notify("Access removed.")
        except pkghive_access.AccessError as e:
            self.notify(str(e), severity="error")
        except OSError as e:
            self.notify(f"Could not write {self.access.path}: {e} (try sudo)", severity="error")
        self.refresh_access()

    def action_approve(self):
        self._decide("approve")

    def action_deny(self):
        self._decide("deny")

    def refresh_usage(self):
        index = pkghive_cache.build_index()
        used = sum(_size(p) for p in index.values())
        limit = self.values["storage"]["max_cache_gb"] * GB
        dirs = pkghive_cache.cache_dirs()
        free = shutil.disk_usage(dirs[0]).free if dirs else 0
        pct = min(100, int(used / limit * 100)) if limit else 0
        filled = pct // 5
        bar = "█" * filled + "░" * (20 - filled)
        self.query_one("#usage", Static).update(
            f"{bar} {pct}%   {used / GB:.2f} / {limit / GB:.1f} GB   "
            f"{len(index)} RPMs   {free / GB:.1f} GB free on disk")

    def _collect(self):
        """Read widgets into a config dict; return (cfg, error_message)."""
        cfg = config.defaults()
        for s in config.SETTINGS:
            w = self.query_one("#" + _wid(s))
            if s["kind"] == "bool":
                val = w.value
            elif s["kind"] == "choice":
                val = w.value
            elif s["kind"] == "text":
                val = w.value.strip()
                if s["key"] == "schedule":
                    try:
                        pkghive_warm.parse(val)
                    except ValueError as e:
                        return None, f"{s['label']}: {e}"
            else:
                try:
                    val = int(w.value) if s["kind"] == "int" else float(w.value)
                except ValueError:
                    return None, f"{s['label']}: enter a number"
                if val < s["min"]:
                    return None, f"{s['label']}: minimum is {s['min']}"
            cfg[s["section"]][s["key"]] = val
        return cfg, None

    def on_input_changed(self, _event):
        cfg, _err = self._collect()
        if cfg:
            self.values = cfg
            self.refresh_usage()

    def action_save(self):
        cfg, err = self._collect()
        if err:
            self.notify(err, severity="error")
            return
        try:
            config.save(cfg)
        except OSError as e:
            self.notify(f"Could not write {config.CONFIG_PATH}: {e} (try sudo)", severity="error")
            return
        self.values = cfg
        self.notify(f"Saved to {config.CONFIG_PATH}")

    def action_reset(self):
        for s in config.SETTINGS:
            w = self.query_one("#" + _wid(s))
            w.value = s["default"] if s["kind"] in ("bool", "choice") else str(s["default"])
        self.notify("Defaults loaded. Press Save to keep them.")

    def on_button_pressed(self, event: Button.Pressed):
        if event.button.id == "save":
            self.action_save()
        elif event.button.id == "reset":
            self.action_reset()


def _size(path):
    try:
        import os
        return os.path.getsize(path)
    except OSError:
        return 0


if __name__ == "__main__":
    SettingsApp().run()
