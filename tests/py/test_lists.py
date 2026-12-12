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


if __name__ == "__main__":
    unittest.main()
