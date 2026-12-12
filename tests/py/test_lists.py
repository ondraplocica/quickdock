"""Tests for widgets/notes/lists.py: the Commands and Shortcuts files of the notes widget.

Run: python3 -m unittest discover -s tests/py -v
Each test runs the helper as the dock does (python3 -I, one JSON line on stdin) in a fresh temp dir that is also HOME,
with XDG_RUNTIME_DIR in it too. All data here is made up.
"""
import fcntl, hashlib, json, os, pty, select, shutil, stat, subprocess, sys, tempfile, time, unittest

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HELPER = os.path.join(REPO, "widgets", "notes", "lists.py")
RC = os.path.join(REPO, "widgets", "notes", "term-rc.sh")

CMDS = ("# Commands\n\n## Forward a port\n\n```sh\nssh -L 9000:localhost:3000 myserver\n```\n\nThen open http://localhost:9000"
        "\n\n## No fence here\n\njust text\n\n## Two lines\n\nabove\n\n~~~bash\ncd /tmp &&\n  ls\n~~~\nbelow\n")
SC = ("- Super + Space: App launcher\n\n## Windows\n\n- Super + Q: Close window\n* `Ctrl+Alt+Del`, Super + M: Task manager\n"
      "- Super + Shift+N: Notes: quick\nnot a shortcut\n## Empty\n")


class Base(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = tmp.name
        self.run_dir = os.path.join(self.home, "run")
        os.mkdir(self.run_dir, 0o700)
        self.env = dict(os.environ, HOME=self.home, XDG_RUNTIME_DIR=self.run_dir)

    def cli(self, *args, stdin=None, env=None):
        """Runs lists.py; stdin: a dict (sent as one JSON line) or None."""
        data = None if stdin is None else json.dumps(stdin) + "\n"
        p = subprocess.run([sys.executable, "-I", HELPER, *args], capture_output=True, text=True, timeout=30,
                           cwd=self.home, env=env or self.env, input=data,
                           stdin=subprocess.DEVNULL if data is None else None)
        self.assertEqual(p.returncode, 0, p.stderr)
        return json.loads(p.stdout)

    def path(self, name):
        return os.path.join(self.home, name)

    def put(self, name, data, mode=None):
        p = self.path(name)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "wb") as f:
            f.write(data if isinstance(data, bytes) else data.encode())
        if mode is not None:
            os.chmod(p, mode)
        return p

    def get(self, name):
        with open(self.path(name), "rb") as f:
            return f.read().decode()

    def read(self, kind, text, name=None):
        name = name or ("c.md" if kind == "commands" else "s.md")
        self.put(name, text)
        o = self.cli("read", kind, self.path(name))
        self.assertTrue(o["ok"], o)
        return o


class Read(Base):
    def test_commands_parse(self):
        o = self.read("commands", CMDS)
        self.assertEqual([i["name"] for i in o["items"]], ["Forward a port", "Two lines"])
        first, second = o["items"]
        self.assertEqual(first["command"], "ssh -L 9000:localhost:3000 myserver")
        self.assertEqual(first["explanation"], "Then open http://localhost:9000")
        self.assertEqual(second["command"], "cd /tmp &&\n  ls")
        self.assertEqual(second["explanation"], "above\n\nbelow")
        self.assertEqual(first["at"], 2)
        self.assertEqual(first["raw"], "## Forward a port\n\n```sh\nssh -L 9000:localhost:3000 myserver\n```\n\n"
                                       "Then open http://localhost:9000\n\n")
        self.assertEqual(o["sections"], [])
        self.assertEqual(o["hash"], hashlib.md5(CMDS.encode()).hexdigest())

    def test_heading_inside_fence_is_not_an_item(self):
        o = self.read("commands", "## A\n\n````\n```\n## not a heading\n```\n````\n\n## B\n\n```\nb\n```\n")
        self.assertEqual([i["name"] for i in o["items"]], ["A", "B"])
        self.assertEqual(o["items"][0]["command"], "```\n## not a heading\n```")

    def test_unclosed_fence_runs_to_the_end(self):
        # "```sh" can't close a fence, so the fence opened in A swallows B's heading
        o = self.read("commands", "## A\n\n```\nx\n## B\n\n```sh\ny\n")
        self.assertEqual([i["name"] for i in o["items"]], ["A"])
        self.assertEqual(o["items"][0]["command"], "x\n## B\n\n```sh\ny")

    def test_explanation_escapes_read_back(self):
        o = self.read("commands", "## A\n\n```sh\nx\n```\n\n\\## x\n\\```\n  \\~~~ y\n\\- not escaped\n")
        self.assertEqual(o["items"][0]["explanation"], "## x\n```\n  ~~~ y\n\\- not escaped")

    def test_indented_fence_content(self):
        o = self.read("commands", "## A\n\n  ```\n  a\n    b\n c\n  ```\n")
        self.assertEqual(o["items"][0]["command"], "a\n  b\nc")

    def test_crlf_bom_no_final_newline(self):
        o = self.read("commands", "\ufeff## A\r\n\r\n```\r\nx\r\n```")
        self.assertEqual([(i["name"], i["command"], i["at"]) for i in o["items"]], [("A", "x", 0)])
        self.assertEqual(o["items"][0]["raw"], "## A\r\n\r\n```\r\nx\r\n```")

    def test_empty_heading_and_closing_text(self):
        o = self.read("commands", "##\n\n```\nx\n```\n## B ##\n\n```\ny\n```\n### Sub\n")
        self.assertEqual([(i["name"], i["explanation"]) for i in o["items"]], [("", ""), ("B ##", "### Sub")])

    def test_shortcuts_parse(self):
        o = self.read("shortcuts", SC)
        self.assertEqual(o["sections"], ["", "Windows", "Empty"])
        items = o["items"]
        self.assertEqual(len(items), 4)
        self.assertEqual((items[0]["section"], items[0]["keys"], items[0]["combos"], items[0]["action"], items[0]["at"]),
                         ("", "Super + Space", [["Super", "Space"]], "App launcher", 0))
        tm = items[2]
        self.assertEqual((tm["section"], tm["combos"], tm["action"]),
                         ("Windows", [["Ctrl", "Alt", "Del"], ["Super", "M"]], "Task manager"))
        self.assertEqual(tm["keys"], "Ctrl+Alt+Del, Super + M")
        self.assertEqual(tm["raw"], "* `Ctrl+Alt+Del`, Super + M: Task manager\n")
        self.assertEqual(items[3]["combos"], [["Super", "Shift", "N"]])
        self.assertEqual(items[3]["action"], "Notes: quick")

    def test_shortcuts_sections_without_loose_items(self):
        o = self.read("shortcuts", "Intro text\n\n## A\n\n- K: a\n")
        self.assertEqual(o["sections"], ["A"])

    def test_shortcuts_skip_incomplete_lines(self):
        o = self.read("shortcuts", "- no colon here\n- : no keys\n- Super + K:\n- Super + K:  \n-Super: x\n- ok: yes\n")
        self.assertEqual([i["keys"] for i in o["items"]], ["ok"])

    def test_missing_file_is_empty(self):
        o = self.cli("read", "commands", self.path("nope/c.md"))
        self.assertEqual(o, {"ok": True, "hash": None, "items": [], "sections": []})

    def test_refuses_link_dir_big_and_bad_utf8(self):
        real = self.put("real.md", "## A\n\n```\nx\n```\n")
        os.symlink(real, self.path("link.md"))
        os.mkdir(self.path("dir.md"))
        self.put("big.md", b"#" * 1048577)
        self.put("bad.md", b"## A\n\xff\n")
        for name, err in (("link.md", "not-a-file"), ("dir.md", "not-a-file"), ("big.md", "too-big"),
                          ("bad.md", "not-utf8")):
            self.assertEqual(self.cli("read", "commands", self.path(name)), {"ok": False, "error": err}, name)

    def test_exactly_one_megabyte_is_read(self):
        self.put("one.md", b"x" * 1048576)
        self.assertTrue(self.cli("read", "commands", self.path("one.md"))["ok"])

    def test_bad_kind(self):
        self.assertEqual(self.cli("read", "notes", self.path("c.md")), {"ok": False, "error": "usage"})


class Edit(Base):
    def ok(self, op, kind, req, name=None):
        name = name or ("c.md" if kind == "commands" else "s.md")
        o = self.cli(op, kind, self.path(name), stdin=req)
        self.assertEqual(o, {"ok": True})

    def err(self, op, kind, req, error, name=None):
        name = name or ("c.md" if kind == "commands" else "s.md")
        self.assertEqual(self.cli(op, kind, self.path(name), stdin=req), {"ok": False, "error": error})

    def item(self, kind, i, name=None):
        name = name or ("c.md" if kind == "commands" else "s.md")
        return self.cli("read", kind, self.path(name))["items"][i]

    def test_add_command_goes_first_after_preamble(self):
        self.put("c.md", "# Commands\n\n## Old\n\n```sh\nold\n```\n")
        self.ok("add", "commands", {"item": {"name": "New", "command": "echo hi", "explanation": "says hi"}})
        self.assertEqual(self.get("c.md"),
                         "# Commands\n\n## New\n\n```sh\necho hi\n```\n\nsays hi\n\n## Old\n\n```sh\nold\n```\n")

    def test_add_command_placement(self):
        self.put("c.md", "## Old\n\n```sh\nold\n```\n")
        self.ok("add", "commands", {"item": {"name": "N", "command": "x", "explanation": ""}})
        self.assertEqual(self.get("c.md"), "## N\n\n```sh\nx\n```\n\n## Old\n\n```sh\nold\n```\n")
        self.put("c.md", "# Commands\n## Old\n")
        self.ok("add", "commands", {"item": {"name": "N", "command": "x", "explanation": ""}})
        self.assertEqual(self.get("c.md"), "# Commands\n\n## N\n\n```sh\nx\n```\n\n## Old\n")
        self.put("c.md", "# Commands")
        self.ok("add", "commands", {"item": {"name": "N", "command": "x", "explanation": ""}})
        self.assertEqual(self.get("c.md"), "# Commands\n\n## N\n\n```sh\nx\n```\n")

    def test_add_creates_file_and_folder_private(self):
        self.ok("add", "commands", {"item": {"name": "A", "command": "x", "explanation": ""}}, name="new/dir/c.md")
        self.assertEqual(self.get("new/dir/c.md"), "## A\n\n```sh\nx\n```\n")
        for p, mode in (("new", 0o700), ("new/dir", 0o700), ("new/dir/c.md", 0o600)):
            self.assertEqual(stat.S_IMODE(os.stat(self.path(p)).st_mode), mode, p)

    def test_update_touches_only_that_item(self):
        head = "# My list\nSome intro   \n## First\n~~~bash\none\n~~~\nhand note\n\n"
        self.put("c.md", head + "## Second  \n\n```sh\ntwo\n```\n\n* stray bullet\n")
        second = self.item("commands", 1)
        self.ok("update", "commands", {"raw": second["raw"], "at": second["at"],
                                       "item": {"name": "Second", "command": "two!", "explanation": "* stray bullet"}})
        self.assertEqual(self.get("c.md"), head + "## Second\n\n```sh\ntwo!\n```\n\n* stray bullet\n")

    def test_update_keeps_the_spacing_after_an_item(self):
        tail = "## B\n\n```sh\nb\n```\n"
        self.put("c.md", "## A\n```\na\n```\n\n\n" + tail)
        a = self.item("commands", 0)
        self.ok("update", "commands", {"raw": a["raw"], "at": a["at"], "item": {"name": "A", "command": "a2", "explanation": ""}})
        self.assertEqual(self.get("c.md"), "## A\n\n```sh\na2\n```\n\n\n" + tail)

    def test_update_rewrites_hand_item_in_widget_form(self):
        self.put("c.md", "## T\n\nabove\n\n~~~bash\nx\n~~~\nbelow\n")
        t = self.item("commands", 0)
        self.ok("update", "commands", {"raw": t["raw"], "at": t["at"],
                                       "item": {"name": "T2", "command": t["command"], "explanation": t["explanation"]}})
        self.assertEqual(self.get("c.md"), "## T2\n\n```sh\nx\n```\n\nabove\n\nbelow\n")

    def test_nothing_changed_writes_nothing(self):
        self.put("c.md", "## A\n\n```sh\nx\n```\n")
        ino = os.stat(self.path("c.md")).st_ino
        a = self.item("commands", 0)
        self.ok("update", "commands", {"raw": a["raw"], "at": a["at"], "item": {"name": "A", "command": "x", "explanation": ""}})
        self.assertEqual(os.stat(self.path("c.md")).st_ino, ino)

    def test_delete_command(self):
        self.put("c.md", "# L\n\n## A\n\n```sh\na\n```\n\n## B\n\n```sh\nb\n```\n\n## C\n\n```sh\nc\n```\n")
        b = self.item("commands", 1)
        self.ok("delete", "commands", {"raw": b["raw"], "at": b["at"]})
        self.assertEqual(self.get("c.md"), "# L\n\n## A\n\n```sh\na\n```\n\n## C\n\n```sh\nc\n```\n")

    def test_changed_when_item_differs(self):
        self.put("c.md", "## A\n\n```sh\na\n```\n")
        a = self.item("commands", 0)
        self.put("c.md", "## A\n\n```sh\na -v\n```\n")
        self.err("update", "commands", {"raw": a["raw"], "at": a["at"], "item": {"name": "A", "command": "z", "explanation": ""}},
                 "changed")
        self.err("delete", "commands", {"raw": a["raw"], "at": a["at"]}, "changed")
        self.assertEqual(self.get("c.md"), "## A\n\n```sh\na -v\n```\n")
        os.unlink(self.path("c.md"))
        self.err("delete", "commands", {"raw": a["raw"], "at": a["at"]}, "changed")
        self.assertFalse(os.path.exists(self.path("c.md")))

    def test_identical_items_nearest_at_wins(self):
        x = "## A\n\n```sh\nx\n```\n\n"
        self.put("c.md", x + "## B\n\n```sh\nb\n```\n\n" + x + "## C\n\n```sh\nc\n```\n")
        self.ok("update", "commands", {"raw": x, "at": 11, "item": {"name": "A", "command": "y", "explanation": ""}})
        self.assertEqual(self.get("c.md"), x + "## B\n\n```sh\nb\n```\n\n## A\n\n```sh\ny\n```\n\n## C\n\n```sh\nc\n```\n")

    def test_markdown_lookalikes_round_trip(self):
        it = {"name": "## sneaky", "command": "```\n## in\n```", "explanation": "## x\n```\n~~~\n- a: b\n  # indented"}
        self.put("c.md", "## Z\n\n```sh\nz\n```\n")
        self.ok("add", "commands", {"item": it})
        items = self.cli("read", "commands", self.path("c.md"))["items"]
        self.assertEqual([(i["name"], i["command"], i["explanation"]) for i in items],
                         [(it["name"], it["command"], it["explanation"]), ("Z", "z", "")])
        self.assertIn("\n````sh\n", self.get("c.md"))

    def test_escape_only_what_would_end_the_explanation(self):
        # "# x" and "### x" are no "## " heading; a backslash typed before "## " stays
        expl = "# run as root\n### Details\n\\## literal\n\\x\n  ## indented"
        self.ok("add", "commands", {"item": {"name": "A", "command": "a", "explanation": expl}})
        self.assertEqual(self.get("c.md"),
                         "## A\n\n```sh\na\n```\n\n# run as root\n### Details\n\\\\## literal\n\\x\n  \\## indented\n")
        self.assertEqual(self.item("commands", 0)["explanation"], expl)

    def test_edit_hidden_by_an_unclosed_fence_writes_nothing(self):
        # the file ends inside a fence: what goes at its end would be fence content, not an item
        sc = "## Windows\n\n- Super + Q: Close\n\n```\nstray\n"
        self.put("s.md", sc)
        self.err("add", "shortcuts", {"item": {"keys": "Super + B", "action": "Browser", "section": "Media"}}, "hidden")
        q = self.item("shortcuts", 0)
        self.err("update", "shortcuts", {"raw": q["raw"], "at": q["at"],
                 "item": {"keys": "Super + Q", "action": "Close", "section": "Media"}}, "hidden")
        self.assertEqual(self.get("s.md"), sc)
        cmds = "# Commands\n\nNotes:\n```\nscratch\n"
        self.put("c.md", cmds)
        self.err("add", "commands", {"item": {"name": "A", "command": "a", "explanation": ""}}, "hidden")
        self.assertEqual(self.get("c.md"), cmds)

    def test_blank_fields(self):
        self.err("add", "commands", {"item": {"name": "A", "command": "  \n ", "explanation": ""}}, "bad-item")
        self.ok("add", "commands", {"item": {"name": "a\nb", "command": "x\n\n", "explanation": "\n\nwhy\n\n"}})
        self.assertEqual(self.get("c.md"), "## a b\n\n```sh\nx\n```\n\nwhy\n")
        long = "y" * 100
        self.ok("add", "commands", {"item": {"name": "  ", "command": "\n\n  first line  \nsecond", "explanation": ""}})
        self.ok("add", "commands", {"item": {"name": "", "command": long, "explanation": ""}})
        names = [i["name"] for i in self.cli("read", "commands", self.path("c.md"))["items"]]
        self.assertEqual(names, ["y" * 80, "first line", "a b"])

    def test_crlf_and_bom_kept(self):
        self.put("c.md", "﻿# T\r\n\r\n## A\r\n\r\n```sh\r\na\r\n```\r\n")
        self.ok("add", "commands", {"item": {"name": "B", "command": "b\nc", "explanation": "e"}})
        self.assertEqual(self.get("c.md"), "﻿# T\r\n\r\n## B\r\n\r\n```sh\r\nb\r\nc\r\n```\r\n\r\ne\r\n\r\n"
                                           "## A\r\n\r\n```sh\r\na\r\n```\r\n")

    def test_shortcut_add_update_move_delete(self):
        self.put("s.md", "## Windows\n\n- Super + Q: Close\n\n## Apps\n\n- Super + T: Terminal\n")
        self.ok("add", "shortcuts", {"item": {"section": "Windows", "keys": "Super + W", "action": "Group"}})
        self.assertEqual(self.get("s.md"), "## Windows\n\n- Super + Q: Close\n- Super + W: Group\n\n## Apps\n\n"
                                           "- Super + T: Terminal\n")
        self.ok("add", "shortcuts", {"item": {"section": "Media", "keys": "XF86AudioPlay", "action": "Play"}})
        self.assertTrue(self.get("s.md").endswith("- Super + T: Terminal\n\n## Media\n\n- XF86AudioPlay: Play\n"))
        close = self.item("shortcuts", 0)
        self.ok("update", "shortcuts", {"raw": close["raw"], "at": close["at"],
                                        "item": {"section": "Apps", "keys": "Super + Q", "action": "Close"}})
        self.assertEqual(self.get("s.md"), "## Windows\n\n- Super + W: Group\n\n## Apps\n\n- Super + T: Terminal\n"
                                           "- Super + Q: Close\n\n## Media\n\n- XF86AudioPlay: Play\n")
        for _ in range(2):
            it = [i for i in self.cli("read", "shortcuts", self.path("s.md"))["items"] if i["section"] == "Apps"][0]
            self.ok("delete", "shortcuts", {"raw": it["raw"], "at": it["at"]})
        o = self.cli("read", "shortcuts", self.path("s.md"))
        self.assertEqual(o["sections"], ["Windows", "Apps", "Media"])
        self.assertEqual(self.get("s.md"), "## Windows\n\n- Super + W: Group\n\n## Apps\n\n\n## Media\n\n- XF86AudioPlay: Play\n")

    def test_shortcut_update_in_place(self):
        self.put("s.md", "## W\r\n\r\n* `Ctrl+Q`: Quit\r\n- Super + K: Keep\r\n")
        q = self.item("shortcuts", 0)
        self.ok("update", "shortcuts", {"raw": q["raw"], "at": q["at"], "item": {"section": "W", "keys": q["keys"], "action": "Quit all"}})
        self.assertEqual(self.get("s.md"), "## W\r\n\r\n- Ctrl+Q: Quit all\r\n- Super + K: Keep\r\n")

    def test_shortcut_loose_and_empty_sections(self):
        self.put("s.md", "## A\n\n- K: a\n")
        self.ok("add", "shortcuts", {"item": {"section": "", "keys": "L", "action": "b"}})
        self.assertEqual(self.get("s.md"), "- L: b\n\n## A\n\n- K: a\n")
        self.ok("add", "shortcuts", {"item": {"section": "", "keys": "M", "action": "c"}})
        self.assertEqual(self.get("s.md"), "- L: b\n- M: c\n\n## A\n\n- K: a\n")
        self.put("s.md", "intro")
        self.ok("add", "shortcuts", {"item": {"section": "", "keys": "L", "action": "b"}})
        self.assertEqual(self.get("s.md"), "intro\n\n- L: b\n")
        self.put("s.md", "## Empty\n## Next\n\n- K: a\n")
        self.ok("add", "shortcuts", {"item": {"section": "Empty", "keys": "L", "action": "b"}})
        self.assertEqual(self.get("s.md"), "## Empty\n\n- L: b\n\n## Next\n\n- K: a\n")
        self.put("s.md", "## Empty\n")
        self.ok("add", "shortcuts", {"item": {"section": "Empty", "keys": "L", "action": "b"}})
        self.assertEqual(self.get("s.md"), "## Empty\n\n- L: b\n")
        os.unlink(self.path("s.md"))
        self.ok("add", "shortcuts", {"item": {"section": "New", "keys": "L", "action": "b"}})
        self.assertEqual(self.get("s.md"), "## New\n\n- L: b\n")

    def test_shortcut_bad_items(self):
        self.put("s.md", "## A\n")
        for keys, action in (("Super + : x", "a"), ("", "a"), ("K", "  "), ("+", "a"), ("Super +", "a")):
            self.err("add", "shortcuts", {"item": {"section": "A", "keys": keys, "action": action}}, "bad-item")
        self.ok("add", "shortcuts", {"item": {"section": "A", "keys": " `Ctrl+Alt+Del`,  Super + M ", "action": "Task\nmanager: x"}})
        self.assertEqual(self.get("s.md"), "## A\n\n- Ctrl+Alt+Del,  Super + M: Task manager: x\n")
        it = self.item("shortcuts", 0)
        self.assertEqual((it["combos"], it["action"]), ([["Ctrl", "Alt", "Del"], ["Super", "M"]], "Task manager: x"))

    def test_read_only_and_mode_kept(self):
        self.put("c.md", "## A\n\n```sh\na\n```\n", mode=0o444)
        self.err("add", "commands", {"item": {"name": "B", "command": "b", "explanation": ""}}, "read-only")
        os.chmod(self.path("c.md"), 0o640)
        self.ok("add", "commands", {"item": {"name": "B", "command": "b", "explanation": ""}})
        self.assertEqual(stat.S_IMODE(os.stat(self.path("c.md")).st_mode), 0o640)

    def test_refuses_link_and_big_on_write(self):
        real = self.put("real.md", "## A\n\n```\nx\n```\n")
        os.symlink(real, self.path("c.md"))
        self.err("add", "commands", {"item": {"name": "B", "command": "b", "explanation": ""}}, "not-a-file")
        self.assertEqual(self.get("real.md"), "## A\n\n```\nx\n```\n")
        self.put("big.md", "x" * 1048570)
        self.err("add", "commands", {"item": {"name": "B", "command": "b", "explanation": ""}}, "too-big", name="big.md")

    def test_lock_serialises(self):
        self.put("c.md", "## A\n\n```sh\na\n```\n")
        d = os.path.join(self.run_dir, "quickdock", "lists")
        os.makedirs(d, 0o700)
        key = hashlib.md5(self.path("c.md").encode()).hexdigest()
        with open(os.path.join(d, key + ".lock"), "w") as lk:
            fcntl.flock(lk, fcntl.LOCK_EX)
            p = subprocess.Popen([sys.executable, "-I", HELPER, "add", "commands", self.path("c.md")], env=self.env,
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
            assert p.stdin is not None
            p.stdin.write(json.dumps({"item": {"name": "B", "command": "b", "explanation": ""}}) + "\n")
            p.stdin.close()
            time.sleep(0.5)
            self.assertIsNone(p.poll())
            self.assertEqual(self.get("c.md"), "## A\n\n```sh\na\n```\n")
        out, _ = p.communicate(timeout=10)
        self.assertEqual(json.loads(out), {"ok": True})
        self.assertTrue(self.get("c.md").startswith("## B\n"))


class Stage(Base):
    def stub_path(self, *progs):
        d = os.path.join(self.home, "bin-" + "-".join(progs or ("none",)))
        os.makedirs(d, exist_ok=True)
        for prog in progs:
            self.put(os.path.join(d, prog), "#!/bin/sh\n", mode=0o755)
        return dict(self.env, PATH=d)

    def stage(self, command, terminal="", env=None):
        return self.cli("stage", stdin={"command": command, "terminal": terminal}, env=env)

    def test_stage_private_file_and_argv(self):
        o = self.stage("echo 'hi' $HOME", env=self.stub_path("foot"))
        self.assertTrue(o["ok"], o)
        path = o["argv"][-1]
        self.assertEqual(o["argv"], ["foot", "bash", "--rcfile", RC, "-i", "-s", path])
        self.assertEqual(os.path.dirname(path), os.path.join(self.run_dir, "quickdock", "commands"))
        self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(os.stat(os.path.dirname(path)).st_mode), 0o700)
        with open(path) as f:
            self.assertEqual(f.read(), "echo 'hi' $HOME")

    def test_stage_terminal_option_and_detection(self):
        env = self.stub_path("foot", "kitty")
        self.assertEqual(self.stage("x", "foot --app-id x", env=env)["argv"][:3], ["foot", "--app-id", "x"])
        self.assertEqual(self.stage("x", "", env=env)["argv"][:2], ["kitty", "bash"])
        self.assertEqual(self.stage("x", "  ", env=self.stub_path("ghostty"))["argv"][:3], ["ghostty", "-e", "bash"])
        self.assertEqual(self.stage("x", "", env=self.stub_path()), {"ok": False, "error": "no-terminal"})
        self.assertEqual(self.stage("x", "nosuch -e", env=env), {"ok": False, "error": "no-terminal"})
        self.assertEqual(self.stage("x", "foot 'unclosed", env=env), {"ok": False, "error": "no-terminal"})
        self.assertEqual(self.stage("  \n", "", env=env), {"ok": False, "error": "bad-item"})

    def test_stage_removes_old_files(self):
        d = os.path.join(self.run_dir, "quickdock", "commands")
        old, recent = self.put(os.path.join(d, "cmd-old"), "x"), self.put(os.path.join(d, "cmd-recent"), "y")
        now = time.time()
        os.utime(old, (now - 61, now - 61))
        os.utime(recent, (now - 10, now - 10))
        self.assertTrue(self.stage("z", env=self.stub_path("foot"))["ok"])
        self.assertFalse(os.path.exists(old))
        self.assertTrue(os.path.exists(recent))

    def test_stage_without_runtime_dir(self):
        env = self.stub_path("foot")
        del env["XDG_RUNTIME_DIR"]
        path = self.stage("x", env=env)["argv"][-1]
        self.assertEqual(os.path.dirname(path), os.path.join(self.home, ".local", "state", "quickdock", "commands"))


@unittest.skipUnless(shutil.which("bash"), "needs bash")
class TermRc(Base):
    """term-rc.sh in a pseudo-terminal that answers the status report request as a terminal does."""

    def session(self, command, marker):
        """Starts bash with the command staged; returns (output before Enter, marker made before Enter, after Enter)."""
        path = os.path.join(self.home, "staged")
        with open(path, "w") as f:
            f.write(command)
        os.chmod(path, 0o600)
        env = {"HOME": self.home, "PATH": os.environ.get("PATH", "/usr/bin:/bin"), "TERM": "xterm"}
        pid, fd = pty.fork()
        if pid == 0:
            os.chdir(self.home)
            os.execvpe("bash", ["bash", "--rcfile", RC, "-i", "-s", path], env)
        out, before, ran_before, sent, t0 = b"", b"", None, False, time.time()
        try:
            while time.time() - t0 < 8:
                r, _, _ = select.select([fd], [], [], 0.05)
                if r:
                    try:
                        chunk = os.read(fd, 65536)
                    except OSError:
                        break
                    out += chunk
                    if b"\x1b[5n" in chunk:
                        os.write(fd, b"\x1b[0n")
                if not sent and time.time() - t0 > 1.5:
                    ran_before = os.path.exists(os.path.join(self.home, marker))
                    before = out
                    os.write(fd, b"\r")
                    sent = True
                if sent and os.path.exists(os.path.join(self.home, marker)):
                    break
        finally:
            os.kill(pid, 9)
            os.waitpid(pid, 0)
            os.close(fd)
        self.assertFalse(os.path.exists(path), "the staged file stays")
        return before.decode(errors="replace"), ran_before, os.path.exists(os.path.join(self.home, marker))

    def check(self, command, marker):
        before, ran_before, ran_after = self.session(command, marker)
        self.assertFalse(ran_before, "ran without Enter")
        self.assertIn(command.strip().split("\n")[0][:30], before)
        self.assertTrue(ran_after, "didn't run after Enter")

    def test_staged_file_goes_before_bashrc(self):
        # a ~/.bashrc that hands over to another program never comes back to term-rc.sh
        with open(os.path.join(self.home, ".bashrc"), "w") as f:
            f.write("exec sleep 3\n")
        path = os.path.join(self.home, "staged")
        with open(path, "w") as f:
            f.write("echo secret")
        env = {"HOME": self.home, "PATH": os.environ.get("PATH", "/usr/bin:/bin"), "TERM": "xterm"}
        pid, fd = pty.fork()
        if pid == 0:
            os.execvpe("bash", ["bash", "--rcfile", RC, "-i", "-s", path], env)
        try:
            t0 = time.time()
            while os.path.exists(path) and time.time() - t0 < 2:
                time.sleep(0.05)
            self.assertFalse(os.path.exists(path), "the staged file stays")
        finally:
            os.kill(pid, 9)
            os.waitpid(pid, 0)
            os.close(fd)

    def test_one_line(self):
        self.check('touch M1; echo "it ran $((1+1))"', "M1")

    def test_several_lines(self):
        self.check("touch M2 &&\n  echo two", "M2")

    def test_awkward_text_arrives_exactly(self):
        self.check("printf '%s\\n' \"a\\\"b\" '$HOME' \"tab\there\" 'back\\slash' > out3; touch M3", "M3")
        with open(os.path.join(self.home, "out3")) as f:
            self.assertEqual(f.read(), 'a"b\n$HOME\ntab\there\nback\\slash\n')

    def test_long_command_and_trailing_newline(self):
        self.check("echo " + "x" * 5000 + " > out4; touch M4\n", "M4")
        with open(os.path.join(self.home, "out4")) as f:
            self.assertEqual(f.read(), "x" * 5000 + "\n")


if __name__ == "__main__":
    unittest.main()
