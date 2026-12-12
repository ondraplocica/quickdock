"""Tests for widgets/notes/notes.py: the local-folder commands, and the Anytype ones against a stub of its API.

Run: python3 -m unittest discover -s tests/py -v
Each test runs the helper as the dock does (python3 -I, one JSON line on stdin) in a fresh temp dir that is also HOME.
"""
import contextlib, errno, fcntl, hashlib, http.server, importlib.util, io, itertools, json, os, shutil, socket, stat, \
    subprocess, sys, tempfile, threading, time, unittest, unittest.mock

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HELPER = os.path.join(REPO, "widgets", "notes", "notes.py")


def md5(data):
    """md5 hex of a str's UTF-8 bytes, or of bytes: the hash notes.py read and commit use."""
    return hashlib.md5(data if isinstance(data, bytes) else data.encode()).hexdigest()


def helper_module():
    """notes.py imported, for tests that need a hook inside a command."""
    spec = importlib.util.spec_from_file_location("notes_helper", HELPER)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def seq(n):
    """A pending file's seq: 13-digit milliseconds, then a 6-digit counter."""
    return "%013d-%06d" % (1765000000000 + n, n)


class NotesFolder(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = tmp.name
        self.d = os.path.join(self.home, "notes")
        os.mkdir(self.d)
        self.p = os.path.join(self.home, "pending")

    # `run` would shadow unittest.TestCase.run, hence `cli`.
    def cli(self, *args, stdin=None):
        """Runs notes.py with HOME = the temp dir; stdin: a dict (sent as one JSON line) or a raw string."""
        data = None if stdin is None else stdin if isinstance(stdin, str) else json.dumps(stdin) + "\n"
        p = subprocess.run([sys.executable, "-I", HELPER, *args], capture_output=True, text=True, timeout=30,
                           cwd=self.home, env=dict(os.environ, HOME=self.home),
                           stdin=subprocess.DEVNULL if data is None else None, input=data)
        self.assertEqual(p.returncode, 0, p.stderr)
        return json.loads(p.stdout)

    def put(self, rel, data, base=None):
        p = os.path.join(base or self.d, rel)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "wb") as f:
            f.write(data if isinstance(data, bytes) else data.encode())
        return p

    def get(self, rel, base=None):
        with open(os.path.join(base or self.d, rel), "rb") as f:
            return f.read().decode()

    def files(self, base=None):
        return sorted(os.listdir(base or self.d))

    def pend(self, title, text, base, n, folder=None, pdir=None, pause=None):
        """Writes a pending save as NoteBuffer does (`pause`: recorded while a rename paused the buffer); returns its
        key."""
        folder = folder or self.d
        pdir = pdir or self.p
        key = md5(folder + "/" + title)
        os.makedirs(pdir, exist_ok=True)
        save = {"folder": folder, "title": title, "text": text, "base": base}
        if pause is not None:
            save["pause"] = pause
        with open(os.path.join(pdir, "%s.%s.json" % (key, seq(n))), "w") as f:
            json.dump(save, f)
        return key

    def rename(self, old, new, pause=None, create=None, pdirs=None):
        """notes.py rename as the store runs it: with the pending folders, and the pause its buffers mark saves with."""
        stdin = {"from": old, "to": new}
        if pause is not None:
            stdin["pause"] = pause
        if create is not None:
            stdin["create"] = create
        return self.cli("rename", self.d, *(pdirs or [self.p]), stdin=stdin)

    def inproc(self, fn, *args, stdin):
        """Runs a command of an imported notes.py (helper_module) in this process, stdin a dict; returns its answer."""
        buf, old = io.StringIO(), sys.stdin
        sys.stdin = io.TextIOWrapper(io.BytesIO((json.dumps(stdin) + "\n").encode()))
        try:
            with contextlib.redirect_stdout(buf), self.assertRaises(SystemExit):
                fn(*args)
        finally:
            sys.stdin = old
        return json.loads(buf.getvalue())

    def pending(self, pdir=None):
        return sorted(n for n in os.listdir(pdir or self.p) if n.endswith(".json"))

    def records(self, pdir=None):
        """The renames recorded in a pending folder (see "A rename" in notes.py)."""
        pdir = pdir or self.p
        return sorted(n for n in os.listdir(pdir) if n.endswith(".moved")) if os.path.isdir(pdir) else []

    def title_by_key(self, prefix, fits):
        """The first title <prefix><n> whose key fits(key)."""
        return next(t for t in ("%s%d" % (prefix, i) for i in itertools.count()) if fits(md5(self.d + "/" + t)))

    def test_list_fields(self):
        self.put("A.md", "# Alpha\n- [ ] one\n- [x] two\n* [ ] three\n[ ] not an item\n")
        r = self.cli("list", self.d)
        self.assertTrue(r["ok"])
        n = r["notes"]
        self.assertEqual([x["title"] for x in n], ["A"])
        self.assertEqual(n[0]["open"], 2)
        self.assertEqual(n[0]["snippet"], "Alpha")
        self.assertIsInstance(n[0]["mtime"], int)
        self.assertEqual(n[0]["mtime"], int(os.stat(os.path.join(self.d, "A.md")).st_mtime))
        # the same list-item rule as checkboxOnLine in notes.js: -, *, +, 1. or 1), any indent
        self.put("B.md", "  + [ ] a\n1. [ ] b\n12) [ ] c\n\t- [ ] d\n-[ ] no space\n- [x] done\n- [X] done\n")
        by = {x["title"]: x for x in self.cli("list", self.d)["notes"]}
        self.assertEqual(by["B"]["open"], 4)
        self.assertEqual(by["B"]["snippet"], "+ [ ] a")

    def test_open_skips_fenced_code(self):
        # the fence rules of inFence in notes.js; tests/js/notes.test.mjs runs a shared table through both
        self.put("Back.md", "- [ ] a\n```sh\n- [ ] code\n```\n- [ ] b\n")
        self.put("Tilde.md", "~~~\n- [ ] code\n```\n- [ ] still code\n~~~\n- [ ] b\n")
        self.put("Open.md", "- [ ] a\n```\n- [ ] code\n\n- [ ] still code\n")
        self.put("Inline.md", "```ls```\n- [ ] a\n")
        by = {x["title"]: x["open"] for x in self.cli("list", self.d)["notes"]}
        self.assertEqual(by, {"Back": 2, "Tilde": 1, "Open": 1, "Inline": 1})
        r = self.cli("search", self.d, stdin={"query": "still"})
        self.assertEqual({x["title"]: x["open"] for x in r["notes"]}, {"Tilde": 1, "Open": 1})

    def test_list_ignores_hidden_subdirs_and_non_md(self):
        self.put(".x.md", "hidden")
        self.put("sub/B.md", "in a subfolder")
        self.put("C.txt", "not markdown")
        self.put(".trash/D.md", "trashed")
        os.mkdir(os.path.join(self.d, "E.md"))
        self.assertEqual(self.cli("list", self.d), {"ok": True, "notes": []})

    def test_list_missing_folder(self):
        new = os.path.join(self.d, "new")
        self.assertEqual(self.cli("list", new), {"ok": True, "notes": []})
        self.assertTrue(os.path.isdir(new))
        self.assertEqual(stat.S_IMODE(os.stat(new).st_mode), 0o700)

    def test_list_bad_utf8_and_big_file(self):
        self.put("bad.md", b"\xff\xfe hi")
        self.put("big.md", b"a" * (3 * 1024 * 1024))
        r = self.cli("list", self.d)
        self.assertTrue(r["ok"])
        by = {x["title"]: x for x in r["notes"]}
        self.assertEqual(sorted(by), ["bad", "big"])
        self.assertEqual(by["bad"]["snippet"], "�� hi")
        self.assertEqual(by["big"]["snippet"], "a" * 80)
        s = self.cli("search", self.d, stdin={"query": "hi"})
        self.assertEqual([x["title"] for x in s["notes"]], ["bad"])

    def test_search_case_insensitive(self):
        self.put("Shopping.md", "eggs\nMilk 2l")
        self.put("Other.md", "nothing here")
        r = self.cli("search", self.d, stdin={"query": "MILK"})
        self.assertTrue(r["ok"])
        self.assertEqual([x["title"] for x in r["notes"]], ["Shopping"])
        self.assertIn("Milk", r["notes"][0]["snippet"])
        self.assertLessEqual(len(r["notes"][0]["snippet"]), 80)
        self.assertEqual(r["notes"][0]["open"], 0)

    def test_search_matches_title(self):
        self.put("Ideas.md", "")
        self.put("Other.md", "x")
        r = self.cli("search", self.d, stdin={"query": "idea"})
        self.assertEqual([x["title"] for x in r["notes"]], ["Ideas"])

    def test_new_sanitizes_and_uniques(self):
        cases = [("a/b", "a-b"), (".env", "env"), ("", "Untitled"), ("x" * 300, "x" * 120), ("a/b", "a-b 2"),
                 ("  . tab\there\x00\\x  ", "tab-here--x"),
                 ("č" * 300, "č" * 100)]           # 120 characters, but at most 200 bytes
        for given, want in cases:
            self.assertEqual(self.cli("new", self.d, stdin={"title": given}), {"ok": True, "title": want}, given)
            self.assertEqual(self.get(want + ".md"), "")
        self.assertEqual(self.files(), sorted(w + ".md" for _, w in cases))
        self.assertEqual(self.files(self.home), ["notes"])

    def test_rename_uniques(self):
        self.put("A.md", "alpha")
        self.put("B.md", "beta")
        self.assertEqual(self.cli("rename", self.d, stdin={"from": "A", "to": "B"}),
                         {"ok": True, "title": "B 2", "created": False})
        self.assertEqual(self.files(), ["B 2.md", "B.md"])
        self.assertEqual(self.get("B 2.md"), "alpha")
        self.assertEqual(self.get("B.md"), "beta")
        # to its own name: nothing moves
        self.assertEqual(self.cli("rename", self.d, stdin={"from": "B", "to": " B "}),
                         {"ok": True, "title": "B", "created": False})
        self.assertEqual(self.files(), ["B 2.md", "B.md"])
        self.assertEqual(self.cli("rename", self.d, stdin={"from": "Z", "to": "Y"}), {"ok": False, "error": "missing"})

    def test_trash_moves_into_dot_trash(self):
        self.put("A.md", "gone soon")
        self.assertEqual(self.cli("trash", self.d, stdin={"title": "A"}), {"ok": True})
        self.assertEqual(self.files(), [".trash"])
        t = os.path.join(self.d, ".trash")
        [name] = self.files(t)
        self.assertRegex(name, r"^A \d{4}-\d\d-\d\d \d{6}\.md$")
        self.assertEqual(self.get(name, t), "gone soon")
        self.assertEqual(self.cli("trash", self.d, stdin={"title": "A"}), {"ok": False, "error": "missing"})

    def test_import_copies_once(self):
        old = self.put("old.md", "hello", base=self.home)
        self.assertEqual(self.cli("import", self.d, old), {"ok": True, "imported": True})
        self.assertEqual(self.files(), ["Scratch.md"])
        self.assertEqual(self.get("Scratch.md"), "hello")
        self.assertEqual(self.get("old.md", self.home), "hello")
        self.assertEqual(self.cli("import", self.d, old), {"ok": True, "imported": False})
        self.assertEqual(self.files(), ["Scratch.md"])

    def test_import_skips_blank_or_existing(self):
        old = self.put("old.md", "  \n", base=self.home)
        self.assertEqual(self.cli("import", self.d, old), {"ok": True, "imported": False})
        self.assertEqual(self.files(), [])
        self.put("old.md", "hello", base=self.home)
        self.put("A.md", "a note")
        self.assertEqual(self.cli("import", self.d, old), {"ok": True, "imported": False})
        self.assertEqual(self.files(), ["A.md"])
        missing = os.path.join(self.home, "nope.md")
        self.assertEqual(self.cli("import", os.path.join(self.home, "n2"), missing), {"ok": True, "imported": False})

    def test_conflict_copies_disk_version(self):
        self.put("A.md", "theirs")
        r = self.cli("conflict", self.d, stdin={"title": "A"})
        self.assertTrue(r["ok"])
        self.assertRegex(r["title"], r"^A \(conflict \d{4}-\d\d-\d\d \d{4}\)$")
        self.assertEqual(self.get(r["title"] + ".md"), "theirs")
        self.assertEqual(self.get("A.md"), "theirs")
        self.assertEqual(self.cli("conflict", self.d, stdin={"title": "Z"}), {"ok": False, "error": "missing"})

    def test_bad_input(self):
        bad = {"ok": False, "error": "bad-input"}
        self.assertEqual(self.cli("new", self.d, stdin="nope"), bad)
        self.assertEqual(self.cli("new", self.d, stdin={"title": 5}), bad)
        self.assertEqual(self.cli("new", self.d, stdin=""), bad)
        self.assertEqual(self.cli("rename", self.d, stdin={"from": "A"}), bad)
        self.assertEqual(self.cli("bogus", self.d), bad)
        self.assertEqual(self.cli("list"), bad)
        self.assertEqual(self.cli("list", "relative/dir"), bad)
        self.assertEqual(self.cli("new", self.d, stdin="[" * 200000), bad)          # RecursionError in json
        self.put("old.md", "hello", base=self.home)                                  # cwd is self.home
        self.assertEqual(self.cli("import", self.d, "old.md"), bad)
        self.assertEqual(self.files(), [])

    def test_paths_stay_in_folder(self):
        self.put("A.md", "alpha")
        r = self.cli("rename", self.d, stdin={"from": "A", "to": "../../etc/x"})
        self.assertTrue(r["ok"])
        self.assertNotIn("/", r["title"])
        self.assertEqual(self.files(), [r["title"] + ".md"])
        self.assertEqual(self.get(r["title"] + ".md"), "alpha")
        self.assertEqual(self.files(self.home), ["notes"])
        # existing-note arguments are names, never paths
        self.put("x.md", "outside", base=self.home)
        for cmd, arg in (("trash", {"title": "../x"}), ("conflict", {"title": "../x"}),
                         ("rename", {"from": "../x", "to": "y"}), ("trash", {"title": ".trash"})):
            self.assertEqual(self.cli(cmd, self.d, stdin=arg), {"ok": False, "error": "bad-input"}, (cmd, arg))
        self.assertEqual(self.files(self.home), ["notes", "x.md"])

    def test_tilde_paths(self):
        # widgetConfig paths may start with ~ (the old `file` default did)
        self.put("old.md", "hello", base=self.home)
        self.assertEqual(self.cli("import", "~/n2", "~/old.md"), {"ok": True, "imported": True})
        self.assertEqual(self.get("Scratch.md", os.path.join(self.home, "n2")), "hello")
        self.assertEqual([x["title"] for x in self.cli("list", "~/n2")["notes"]], ["Scratch"])

    def test_symlinks_are_not_notes(self):
        # a synced folder could hold x.md -> ~/.ssh/id_rsa: never read it, copy it or move it
        secret = self.put("secret.txt", "SECRET", base=self.home)
        os.symlink(secret, os.path.join(self.d, "L.md"))
        self.put("A.md", "a note")
        self.assertEqual([x["title"] for x in self.cli("list", self.d)["notes"]], ["A"])
        self.assertEqual(self.cli("search", self.d, stdin={"query": "SECRET"})["notes"], [])
        for cmd, arg in (("conflict", {"title": "L"}), ("trash", {"title": "L"}), ("rename", {"from": "L", "to": "M"})):
            self.assertEqual(self.cli(cmd, self.d, stdin=arg), {"ok": False, "error": "missing"}, cmd)
        self.assertEqual(self.files(), ["A.md", "L.md"])
        # a .trash that is a link to elsewhere is not used
        elsewhere = os.path.join(self.home, "elsewhere")
        os.mkdir(elsewhere)
        os.symlink(elsewhere, os.path.join(self.d, ".trash"))
        self.assertEqual(self.cli("trash", self.d, stdin={"title": "A"}), {"ok": False, "error": "io"})
        self.assertEqual(self.files(elsewhere), [])
        for root, _, names in os.walk(self.d):
            for n in names:
                p = os.path.join(root, n)
                if not os.path.islink(p):
                    self.assertNotIn("SECRET", self.get(n, root), p)

    def test_list_skips_names_that_are_not_utf8(self):
        # they come back as surrogate escapes, and Qt can't open them by that name
        os.close(os.open(os.path.join(os.fsencode(self.d), b"bad\xff.md"), os.O_WRONLY | os.O_CREAT, 0o600))
        self.put("A.md", "a note")
        self.assertEqual([x["title"] for x in self.cli("list", self.d)["notes"]], ["A"])
        self.assertEqual([x["title"] for x in self.cli("search", self.d, stdin={"query": "bad"})["notes"]], [])

    def test_new_replaces_invisible_characters(self):
        # zero-width and direction-changing characters become -, the emoji joiner U+200D stays
        given = "a​b‌c‎d‏e﻿f‪g‮h⁦i⁩j k l \U0001F469‍\U0001F4BB"
        want = "a-b-c-d-e-f-g-h-i-j-k-l \U0001F469‍\U0001F4BB"
        self.assertEqual(self.cli("new", self.d, stdin={"title": given}), {"ok": True, "title": want})

    def test_rename_skips_titles_the_buffers_hold(self):
        # the other view is on Scratch, never written: the renamed note doesn't take its name
        self.put("A.md", "alpha")
        r = self.cli("rename", self.d, stdin={"from": "A", "to": "Scratch", "taken": ["Scratch", "A"]})
        self.assertEqual(r, {"ok": True, "title": "Scratch 2", "created": False})
        self.assertEqual((self.files(), self.get("Scratch 2.md")), (["Scratch 2.md"], "alpha"))
        # its own title among them is still its own
        self.assertEqual(self.cli("rename", self.d, stdin={"from": "Scratch 2", "to": "Scratch 2", "taken": ["Scratch 2"]}),
                         {"ok": True, "title": "Scratch 2", "created": False})
        # a note never written, renamed (create): the same
        self.assertEqual(self.cli("rename", self.d, stdin={"from": "B", "to": "C", "create": True, "taken": ["C"]}),
                         {"ok": True, "title": "C 2", "created": True})
        for bad in ("C", [1], None):
            self.assertEqual(self.cli("rename", self.d, stdin={"from": "C 2", "to": "D", "taken": bad}),
                             {"ok": False, "error": "bad-input"}, bad)

    def test_rename_never_replaces_a_file_made_after_the_pick(self):
        # A commit of note B (another lock than A's) writes B.md between the pick of "B" and the move. The note goes to
        # "B 2" and the record says so; B.md stays as the commit wrote it.
        mod = helper_module()
        self.put("A.md", "alpha")
        t = md5("pause 1")
        calls = []

        def sneak(path):
            calls.append(os.path.basename(path))
            if len(calls) == 1:
                with open(path, "w") as f:
                    f.write("written just now")
        setattr(mod, "_before_move", sneak)
        r = self.inproc(mod.cmd_rename, self.d, [self.p], stdin={"from": "A", "to": "B", "pause": t})
        self.assertEqual(r, {"ok": True, "title": "B 2", "created": False})
        self.assertEqual(calls, ["B.md", "B 2.md"])
        self.assertEqual(self.files(), ["B 2.md", "B.md"])
        self.assertEqual((self.get("B.md"), self.get("B 2.md")), ("written just now", "alpha"))
        ka = md5(self.d + "/A")
        self.assertEqual(self.records(), [ka + ".moved"])
        with open(os.path.join(self.p, ka + ".moved")) as f:
            self.assertEqual(json.load(f)["to"], "B 2")
        # the same for a note never written (create), which makes the new title as an empty note
        calls.clear()
        r = self.inproc(mod.cmd_rename, self.d, [self.p], stdin={"from": "N", "to": "M", "create": True})
        self.assertEqual(r, {"ok": True, "title": "M 2", "created": True})
        self.assertEqual((self.get("M.md"), self.get("M 2.md")), ("written just now", ""))

    def test_rename_without_hard_links_still_moves(self):
        # a file system that can't link (vfat): the note is renamed, after a check that the new title is free
        mod = helper_module()
        self.put("A.md", "alpha")
        self.put("C.md", "gamma")
        with unittest.mock.patch.object(mod.os, "link", side_effect=OSError(errno.EPERM, "Operation not permitted")):
            r = self.inproc(mod.cmd_rename, self.d, [], stdin={"from": "A", "to": "B"})
            self.assertEqual(r, {"ok": True, "title": "B", "created": False})
            self.assertEqual((self.files(), self.get("B.md")), (["B.md", "C.md"], "alpha"))
            r = self.inproc(mod.cmd_rename, self.d, [], stdin={"from": "B", "to": "C"})
            self.assertEqual(r, {"ok": True, "title": "C 2", "created": False})
        self.assertEqual((self.get("C.md"), self.get("C 2.md")), ("gamma", "alpha"))

    def test_rename_keeps_own_name(self):
        self.put("B.md", "b")
        self.put("B 2.md", "b2")
        self.put("Untitled.md", "u")
        self.put("Untitled 2.md", "u2")
        self.put(" lead.md", "lead")
        for old, new in (("B 2", "B"), ("Untitled 2", ""), (" lead", " lead")):
            self.assertEqual(self.cli("rename", self.d, stdin={"from": old, "to": new}),
                             {"ok": True, "title": old, "created": False}, old)
        self.assertEqual(self.files(), [" lead.md", "B 2.md", "B.md", "Untitled 2.md", "Untitled.md"])

    def test_import_skips_after_trash(self):
        # a trashed Scratch must not come back on the next start
        old = self.put("old.md", "hello", base=self.home)
        self.assertEqual(self.cli("import", self.d, old), {"ok": True, "imported": True})
        self.assertEqual(self.cli("trash", self.d, stdin={"title": "Scratch"}), {"ok": True})
        self.assertEqual(self.cli("import", self.d, old), {"ok": True, "imported": False})
        self.assertEqual(self.files(), [".trash"])

    def test_trash_never_overwrites(self):
        # the time stamp has one-second steps: seed the next few seconds so every trash below collides
        t = os.path.join(self.d, ".trash")
        now = time.time()
        seeded = ["A %s.md" % time.strftime("%Y-%m-%d %H%M%S", time.localtime(now + s)) for s in range(-1, 4)]
        for n in seeded:
            self.put(n, "seeded", base=t)
        self.put("A.md", "first")
        self.assertEqual(self.cli("trash", self.d, stdin={"title": "A"}), {"ok": True})
        self.put("A.md", "second")
        self.assertEqual(self.cli("trash", self.d, stdin={"title": "A"}), {"ok": True})
        self.assertEqual(self.files(), [".trash"])
        self.assertEqual(len(self.files(t)), len(seeded) + 2)
        self.assertEqual(sorted(self.get(n, t) for n in self.files(t)), ["first", "second"] + ["seeded"] * len(seeded))

    def test_conflict_never_overwrites(self):
        self.put("A.md", "theirs")
        a = self.cli("conflict", self.d, stdin={"title": "A"})["title"]
        b = self.cli("conflict", self.d, stdin={"title": "A"})["title"]
        self.assertNotEqual(a, b)
        self.assertEqual((self.get(a + ".md"), self.get(b + ".md")), ("theirs", "theirs"))

    def test_import_and_conflict_copy_big_files(self):
        # blank for more than one read chunk, then text; copied byte for byte
        data = b" \n" * 600000 + "č".encode() * 1500000
        old = self.put("old.md", data, base=self.home)
        self.assertEqual(self.cli("import", self.d, old), {"ok": True, "imported": True})
        with open(os.path.join(self.d, "Scratch.md"), "rb") as f:
            self.assertEqual(f.read(), data)
        c = self.cli("conflict", self.d, stdin={"title": "Scratch"})["title"]
        with open(os.path.join(self.d, c + ".md"), "rb") as f:
            self.assertEqual(f.read(), data)


    # read and commit: NoteBuffer reads and writes the open note only through these

    def test_read_text_and_hash(self):
        self.put("A.md", "héllo 🐎\n")
        self.assertEqual(self.cli("read", self.d, stdin={"title": "A"}),
                         {"ok": True, "text": "héllo 🐎\n", "hash": md5("héllo 🐎\n"), "readonly": False})
        self.put("E.md", "")
        self.assertEqual(self.cli("read", self.d, stdin={"title": "E"}),
                         {"ok": True, "text": "", "hash": md5(""), "readonly": False})

    def test_read_reports_a_read_only_note(self):
        if os.geteuid() == 0:
            self.skipTest("root ignores file modes")
        os.chmod(self.put("A.md", "a"), 0o444)
        self.assertEqual(self.cli("read", self.d, stdin={"title": "A"}),
                         {"ok": True, "text": "a", "hash": md5("a"), "readonly": True})

    def test_read_refuses_what_is_not_a_note(self):
        os.symlink(self.put("secret.txt", "SECRET", base=self.home), os.path.join(self.d, "L.md"))
        os.symlink(os.path.join(self.home, "nowhere"), os.path.join(self.d, "D.md"))
        os.mkdir(os.path.join(self.d, "Dir.md"))
        os.mkfifo(os.path.join(self.d, "F.md"))          # must not hang
        self.put("bad.md", b"\xff\xfe hi")
        for title, err in (("L", "not-a-note"), ("D", "not-a-note"), ("Dir", "not-a-note"), ("F", "not-a-note"),
                           ("bad", "not-utf8"), ("Z", "missing")):
            self.assertEqual(self.cli("read", self.d, stdin={"title": title}), {"ok": False, "error": err}, title)
        # a read never creates the folder
        gone = os.path.join(self.home, "gone")
        self.assertEqual(self.cli("read", gone, stdin={"title": "A"}), {"ok": False, "error": "missing"})
        self.assertFalse(os.path.exists(gone))

    def test_read_bad_input(self):
        self.put("x.md", "outside", base=self.home)
        bad = {"ok": False, "error": "bad-input"}
        for arg in ({"title": "../x"}, {"title": ""}, {"title": ".h"}, {"title": "a/b"}, {"title": 5}, {}):
            self.assertEqual(self.cli("read", self.d, stdin=arg), bad, arg)
        self.assertEqual(self.cli("read", "relative", stdin={"title": "A"}), bad)

    def test_commit_writes_and_removes_the_pending_file(self):
        key = self.pend("A", "hello ž", None, 1)
        self.assertEqual(self.cli("commit", self.p, key), {"ok": True, "hash": md5("hello ž"), "conflict": None})
        self.assertEqual(self.get("A.md"), "hello ž")
        self.assertEqual(stat.S_IMODE(os.stat(os.path.join(self.d, "A.md")).st_mode), 0o600)
        self.assertEqual(self.files(), ["A.md"])                # no temp file left
        self.assertEqual(self.pending(), [])
        self.assertEqual(self.cli("commit", self.p, key), {"ok": True, "hash": None, "conflict": None})

    def test_commit_creates_pendingdir_private(self):
        self.assertEqual(self.cli("commit", self.p), {"ok": True, "failed": 0})
        self.assertEqual(stat.S_IMODE(os.stat(self.p).st_mode), 0o700)

    def test_commit_two_saves_in_order_without_false_conflict(self):
        self.put("A.md", "v0")
        self.pend("A", "v2", md5("v1"), 2)                      # written first: seq decides the order
        key = self.pend("A", "v1", md5("v0"), 1)
        self.assertEqual(self.cli("commit", self.p, key), {"ok": True, "hash": md5("v2"), "conflict": None})
        self.assertEqual(self.get("A.md"), "v2")
        self.assertEqual(self.files(), ["A.md"])
        self.assertEqual(self.pending(), [])

    def test_commit_keeps_their_version_when_base_differs(self):
        self.put("A.md", "theirs")
        key = self.pend("A", "mine", md5("what the buffer read"), 1)
        r = self.cli("commit", self.p, key)
        self.assertTrue(r["ok"])
        self.assertRegex(r["conflict"], r"^A \(conflict \d{4}-\d\d-\d\d \d{4}\)$")
        self.assertEqual(r["hash"], md5("mine"))
        self.assertEqual(self.get("A.md"), "mine")
        self.assertEqual(self.get(r["conflict"] + ".md"), "theirs")
        # a version that isn't UTF-8 is kept byte for byte
        self.put("B.md", b"\xff theirs")
        c = self.cli("commit", self.p, self.pend("B", "mine", md5("x"), 2))["conflict"]
        with open(os.path.join(self.d, c + ".md"), "rb") as f:
            self.assertEqual(f.read(), b"\xff theirs")

    def test_commit_skips_text_already_on_disk(self):
        p = self.put("A.md", "same")
        ino = os.stat(p).st_ino
        key = self.pend("A", "same", md5("something else"), 1)
        self.assertEqual(self.cli("commit", self.p, key), {"ok": True, "hash": md5("same"), "conflict": None})
        self.assertEqual(os.stat(p).st_ino, ino)
        self.assertEqual(self.files(), ["A.md"])
        self.assertEqual(self.pending(), [])

    def test_commit_after_a_crash_between_replace_and_delete(self):
        # a run replaced A.md with v1, then died before deleting that pending file
        self.put("A.md", "v1")
        self.pend("A", "v1", md5("v0"), 1)
        key = self.pend("A", "v2", md5("v1"), 2)
        self.assertEqual(self.cli("commit", self.p, key), {"ok": True, "hash": md5("v2"), "conflict": None})
        self.assertEqual(self.get("A.md"), "v2")
        self.assertEqual(self.files(), ["A.md"])

    def test_commit_never_writes_through_a_link(self):
        os.symlink(self.put("decoy.txt", "DECOY", base=self.home), os.path.join(self.d, "L.md"))
        os.symlink(os.path.join(self.home, "planted.txt"), os.path.join(self.d, "D.md"))
        kl = self.pend("L", "mine", None, 1)
        self.pend("L", "mine 2", md5("mine"), 2)
        kd = self.pend("D", "mine", None, 3)
        self.assertEqual(self.cli("commit", self.p, kl), {"ok": False, "error": "not-a-note", "text": "mine 2"})
        self.assertEqual(self.cli("commit", self.p, kd), {"ok": False, "error": "not-a-note", "text": "mine"})
        self.assertEqual(self.get("decoy.txt", self.home), "DECOY")
        self.assertFalse(os.path.lexists(os.path.join(self.home, "planted.txt")))
        self.assertTrue(os.path.islink(os.path.join(self.d, "L.md")))
        self.assertEqual(len(self.pending()), 3)
        # once L.md is a note again both saves go in, and the note found there is kept as a conflict copy
        os.unlink(os.path.join(self.d, "L.md"))
        self.put("L.md", "a new L")
        r = self.cli("commit", self.p, kl)
        self.assertEqual(self.get("L.md"), "mine 2")
        self.assertEqual(self.get(r["conflict"] + ".md"), "a new L")

    def test_commit_io_keeps_the_pending_file(self):
        if os.geteuid() == 0:
            self.skipTest("root ignores file modes")
        self.put("A.md", "v0")
        key = self.pend("A", "v1", md5("v0"), 1)
        os.chmod(self.d, 0o500)
        try:
            self.assertEqual(self.cli("commit", self.p, key), {"ok": False, "error": "io", "text": "v1"})
            self.assertEqual(len(self.pending()), 1)
        finally:
            os.chmod(self.d, 0o700)
        self.assertEqual(self.get("A.md"), "v0")
        self.assertEqual(self.cli("commit", self.p, key), {"ok": True, "hash": md5("v1"), "conflict": None})
        self.assertEqual(self.get("A.md"), "v1")
        self.assertEqual(self.files(), ["A.md"])

    def test_commit_all_keys(self):
        os.symlink(self.put("decoy.txt", "DECOY", base=self.home), os.path.join(self.d, "L.md"))
        self.pend("A", "a", None, 1)
        self.pend("B", "b", None, 2)
        self.pend("L", "l", None, 3)
        self.assertEqual(self.cli("commit", self.p), {"ok": True, "failed": 1})
        self.assertEqual((self.get("A.md"), self.get("B.md")), ("a", "b"))
        self.assertEqual(len(self.pending()), 1)

    def test_commit_keeps_the_mode_and_creates_the_folder(self):
        p = self.put("A.md", "v0")
        os.chmod(p, 0o644)
        self.cli("commit", self.p, self.pend("A", "v1", md5("v0"), 1))
        self.assertEqual(stat.S_IMODE(os.stat(p).st_mode), 0o644)
        gone = os.path.join(self.home, "gone")
        self.assertTrue(self.cli("commit", self.p, self.pend("N", "n", None, 2, folder=gone))["ok"])
        self.assertEqual(self.get("N.md", gone), "n")
        self.assertEqual(stat.S_IMODE(os.stat(gone).st_mode), 0o700)

    def test_commit_waits_for_the_key_lock(self):
        key = self.pend("A", "a", None, 1)
        fd = os.open(os.path.join(self.p, key + ".lock"), os.O_RDWR | os.O_CREAT, 0o600)
        fcntl.flock(fd, fcntl.LOCK_EX)
        proc = subprocess.Popen([sys.executable, "-I", HELPER, "commit", self.p, key], stdout=subprocess.PIPE,
                                stdin=subprocess.DEVNULL, text=True, env=dict(os.environ, HOME=self.home))
        try:
            time.sleep(0.5)
            self.assertFalse(os.path.exists(os.path.join(self.d, "A.md")))
        finally:
            fcntl.flock(fd, fcntl.LOCK_UN)
            os.close(fd)
        out, _ = proc.communicate(timeout=30)
        self.assertEqual(json.loads(out), {"ok": True, "hash": md5("a"), "conflict": None})
        self.assertEqual(self.get("A.md"), "a")

    def test_commit_sets_bad_pending_files_aside(self):
        # a pending file that isn't JSON, or whose fields don't match its name, is never written anywhere
        self.put("x.md", "outside", base=self.home)
        os.makedirs(self.p)
        ka = md5(self.d + "/A")
        kx = md5(self.d + "/../x")
        for key, n, body in ((kx, 1, {"folder": self.d, "title": "../x", "text": "planted", "base": None}),
                             (ka, 2, "{not json"),
                             (ka, 3, {"folder": self.d, "title": "B", "text": "wrong key", "base": None}),
                             (ka, 4, {"folder": "relative", "title": "A", "text": "x", "base": None}),
                             (ka, 5, {"folder": self.d, "title": "A", "text": 5, "base": None})):
            with open(os.path.join(self.p, "%s.%s.json" % (key, seq(n))), "w") as f:
                f.write(body if isinstance(body, str) else json.dumps(body))
        self.pend("A", "a", None, 6)
        self.assertEqual(self.cli("commit", self.p, kx), {"ok": True, "hash": None, "conflict": None})
        self.assertEqual(self.cli("commit", self.p, ka), {"ok": True, "hash": md5("a"), "conflict": None})
        self.assertEqual(self.get("x.md", self.home), "outside")
        self.assertEqual(self.files(), ["A.md"])
        self.assertEqual(self.pending(), [])
        self.assertEqual(len([n for n in os.listdir(self.p) if n.endswith(".bad")]), 5)

    def test_read_refuses_big_files(self):
        self.put("Big.md", b"x" * (2 * 1024 * 1024 + 1))
        self.put("Fits.md", b"x" * (2 * 1024 * 1024))
        self.assertEqual(self.cli("read", self.d, stdin={"title": "Big"}), {"ok": False, "error": "too-big"})
        self.assertTrue(self.cli("read", self.d, stdin={"title": "Fits"})["ok"])

    def test_commit_refuses_a_read_only_note(self):
        if os.geteuid() == 0:
            self.skipTest("root ignores file modes")
        p = self.put("A.md", "v0")
        os.chmod(p, 0o444)
        key = self.pend("A", "v1", md5("v0"), 1)
        self.assertEqual(self.cli("commit", self.p, key), {"ok": False, "error": "read-only", "text": "v1"})
        self.assertEqual(self.get("A.md"), "v0")
        self.assertEqual(stat.S_IMODE(os.stat(p).st_mode), 0o444)
        self.assertEqual(self.files(), ["A.md"])
        self.assertEqual(len(self.pending()), 1)

    def test_commit_keeps_a_save_for_a_folder_that_is_gone(self):
        # the folder held the note when the buffer read it (base set): maybe a volume that isn't mounted, so wait
        gone = os.path.join(self.home, "gone")
        key = self.pend("N", "n", md5("what was read"), 1, folder=gone)
        self.assertEqual(self.cli("commit", self.p, key), {"ok": False, "error": "missing", "text": "n"})
        self.assertFalse(os.path.exists(gone))
        self.assertEqual(len(self.pending()), 1)

    def test_commit_removes_its_leftover_temp_files(self):
        key = self.pend("A", "a", None, 1)
        other = md5(self.d + "/B")
        self.put(".%s.x1y2z3.tmp" % key, "from a killed run")
        self.put(".%s.x1y2z3.tmp" % other, "another note's")
        self.assertTrue(self.cli("commit", self.p, key)["ok"])
        self.assertEqual(self.files(), [".%s.x1y2z3.tmp" % other, "A.md"])

    def test_commit_rechecks_the_note_before_replacing_it(self):
        # a change that lands between the hash check and the replace is kept as a conflict copy, not overwritten
        mod = helper_module()
        self.put("A.md", "v0")
        key = self.pend("A", "mine", md5("v0"), 1)
        calls = []

        def sneak(path):
            calls.append(path)
            if len(calls) == 1:
                with open(path, "w") as f:
                    f.write("theirs, just now")
        setattr(mod, "_before_replace", sneak)
        r = mod._commit_key([self.p], key)
        self.assertTrue(r["ok"], r)
        self.assertEqual(len(calls), 2)
        self.assertEqual(self.get("A.md"), "mine")
        self.assertEqual(self.get(r["conflict"] + ".md"), "theirs, just now")
        self.assertEqual(len(self.files()), 2)
        self.assertEqual(self.pending(), [])

    def test_commit_more_pending_folders_in_order(self):
        # the second folder holds saves a buffer wrote on destruction while the pending folder couldn't be written;
        # the saves of both go in by seq
        run = os.path.join(self.home, "run")
        self.put("A.md", "v0")
        self.pend("A", "v1", md5("v0"), 1)
        self.pend("A", "v2", md5("v1"), 2, pdir=run)
        key = self.pend("A", "v3", md5("v2"), 3)
        self.pend("B", "b", None, 4, pdir=run)
        self.assertEqual(self.cli("commit", self.p, run, key), {"ok": True, "hash": md5("v3"), "conflict": None})
        self.assertEqual(self.get("A.md"), "v3")
        self.assertEqual(self.files(), ["A.md"])
        self.assertEqual(self.cli("commit", self.p, run), {"ok": True, "failed": 0})
        self.assertEqual(self.get("B.md"), "b")
        self.assertEqual(self.pending(run), [])
        self.assertEqual(stat.S_IMODE(os.stat(run).st_mode), 0o700)

    def test_commit_skips_a_folder_it_cant_write_that_holds_none_of_the_saves(self):
        if os.geteuid() == 0:
            self.skipTest("root ignores file modes")
        run = os.path.join(self.home, "run")
        os.makedirs(self.p)
        key = self.pend("A", "a", None, 1, pdir=run)
        os.chmod(self.p, 0o500)                   # no <key>.lock can be made there
        try:
            self.assertEqual(self.cli("commit", self.p, run, key), {"ok": True, "hash": md5("a"), "conflict": None})
            self.assertEqual(self.get("A.md"), "a")
        finally:
            os.chmod(self.p, 0o700)
        kb = self.pend("B", "b", None, 2)       # a save there, which can't be taken out of it
        os.chmod(self.p, 0o500)
        try:
            self.assertEqual(self.cli("commit", self.p, run, kb), {"ok": False, "error": "io", "text": "b"})
        finally:
            os.chmod(self.p, 0o700)
        # a pending folder that can't be made holds nothing
        os.chmod(self.home, 0o500)
        try:
            self.assertEqual(self.cli("commit", os.path.join(self.home, "none"), run), {"ok": True, "failed": 0})
        finally:
            os.chmod(self.home, 0o700)

    def test_commit_stops_a_note_at_the_first_folder_that_fails(self):
        os.symlink(self.put("decoy.txt", "DECOY", base=self.home), os.path.join(self.d, "L.md"))
        run = os.path.join(self.home, "run")
        self.pend("L", "older", None, 1)
        key = self.pend("L", "newer", md5("older"), 2, pdir=run)
        self.assertEqual(self.cli("commit", self.p, run, key), {"ok": False, "error": "not-a-note", "text": "newer"})
        self.assertEqual((len(self.pending()), len(self.pending(run))), (1, 1))
        self.assertEqual(self.cli("commit", self.p, run), {"ok": True, "failed": 1})

    def stdin_save(self, title, text, base, n, folder=None):
        """A held save as NoteBuffer sends it to commit-stdin: a pending save with its seq."""
        return {"folder": folder or self.d, "title": title, "text": text, "base": base, "seq": seq(n)}

    def test_commit_stdin_goes_after_older_pending_files(self):
        # a save the pending folder wouldn't take, sent on stdin: written in the same locked run, after older saves
        self.put("A.md", "v0")
        key = self.pend("A", "v1", md5("v0"), 1)
        self.assertEqual(self.cli("commit-stdin", self.p, key, stdin=self.stdin_save("A", "v2", md5("v1"), 2)),
                         {"ok": True, "hash": md5("v2"), "conflict": None})
        self.assertEqual(self.get("A.md"), "v2")
        self.assertEqual(self.files(), ["A.md"])
        self.assertEqual(self.pending(), [])

    def test_commit_stdin_never_goes_over_a_newer_pending_save(self):
        # the save on stdin is older than one in the pending folder (another view): seq order, as for pending files,
        # so the newer text stays and the older one is kept as a conflict copy
        self.put("A.md", "v0")
        key = self.pend("A", "theirs, newer", md5("v0"), 3)
        r = self.cli("commit-stdin", self.p, key, stdin=self.stdin_save("A", "mine, older", md5("v0"), 2))
        self.assertTrue(r["ok"], r)
        self.assertEqual(self.get("A.md"), "theirs, newer")
        self.assertEqual(self.get(r["conflict"] + ".md"), "mine, older")
        self.assertEqual(len(self.files()), 2)

    def test_commit_stdin_never_goes_over_a_newer_save_already_written(self):
        # a newer save went in through another run first: the older one on stdin is kept as a conflict copy
        self.put("A.md", "v0")
        key = self.pend("A", "newer", md5("v0"), 3)
        self.assertTrue(self.cli("commit", self.p, key)["ok"])
        r = self.cli("commit-stdin", self.p, key, stdin=self.stdin_save("A", "older", md5("v0"), 2))
        self.assertTrue(r["ok"], r)
        self.assertEqual(self.get("A.md"), "newer")
        self.assertEqual(self.get(r["conflict"] + ".md"), "older")
        # the same text as the note's, or the save written last itself (sent again): nothing to keep
        self.assertEqual(self.cli("commit-stdin", self.p, key, stdin=self.stdin_save("A", "newer", md5("v0"), 1)),
                         {"ok": True, "hash": None, "conflict": None})
        self.assertEqual(self.cli("commit-stdin", self.p, key, stdin=self.stdin_save("A", "newer", md5("v0"), 3)),
                         {"ok": True, "hash": None, "conflict": None})
        self.assertEqual(len(self.files()), 2)
        # another text with that same seq (two buffers in one millisecond) is kept, not dropped
        r = self.cli("commit-stdin", self.p, key, stdin=self.stdin_save("A", "other", md5("v0"), 3))
        self.assertEqual(self.get(r["conflict"] + ".md"), "other")
        self.assertEqual(len(self.files()), 3)
        # a newer one is written as usual
        self.assertEqual(self.cli("commit-stdin", self.p, key, stdin=self.stdin_save("A", "newest", md5("newer"), 4)),
                         {"ok": True, "hash": md5("newest"), "conflict": None})
        self.assertEqual(self.get("A.md"), "newest")

    def test_commit_never_writes_an_older_save_over_a_newer_one(self):
        # a pending save older than one written already (sent on late after a rename, say) is kept as a conflict copy,
        # as one from stdin is, so the note never goes back to it
        self.put("A.md", "v0")
        key = self.pend("A", "newer", md5("v0"), 3)
        self.assertTrue(self.cli("commit", self.p, key)["ok"])
        self.pend("A", "older", md5("v0"), 2)
        r = self.cli("commit", self.p, key)
        self.assertTrue(r["ok"], r)
        self.assertIsNone(r["hash"])
        self.assertEqual(self.get("A.md"), "newer")
        self.assertEqual(self.get(r["conflict"] + ".md"), "older")
        # the same text as the note's, or the save written last itself (a run killed before it removed the file)
        self.pend("A", "newer", md5("v0"), 1)
        self.pend("A", "newer", md5("v0"), 3)
        self.assertEqual(self.cli("commit", self.p, key), {"ok": True, "hash": None, "conflict": None})
        self.assertEqual(len(self.files()), 2)
        self.assertEqual(self.pending(), [])

    def test_commit_writes_a_low_seq_save_made_from_the_note_on_disk(self):
        # the clock went back (a save made while it was ahead left a high seq in the lock file): a new buffer's saves
        # have lower seqs but are made from the note on disk, so they still go in, with no conflict copy
        self.put("A.md", "v0")
        key = self.pend("A", "v1", md5("v0"), 9)
        self.assertTrue(self.cli("commit", self.p, key)["ok"])
        for seq, (text, base) in enumerate([("v2", "v1"), ("v3", "v2")], start=2):
            self.pend("A", text, md5(base), seq)
            self.assertEqual(self.cli("commit", self.p, key), {"ok": True, "hash": md5(text), "conflict": None})
        self.assertEqual(self.get("A.md"), "v3")
        self.assertEqual(self.files(), ["A.md"])
        # one made from an older version still doesn't set the note back
        self.pend("A", "old", md5("v1"), 5)
        r = self.cli("commit", self.p, key)
        self.assertEqual(self.get("A.md"), "v3")
        self.assertEqual(self.get(r["conflict"] + ".md"), "old")

    def test_commit_stdin_waits_for_the_key_lock(self):
        key = md5(self.d + "/A")
        os.makedirs(self.p)
        fd = os.open(os.path.join(self.p, key + ".lock"), os.O_RDWR | os.O_CREAT, 0o600)
        fcntl.flock(fd, fcntl.LOCK_EX)
        proc = subprocess.Popen([sys.executable, "-I", HELPER, "commit-stdin", self.p, key], stdout=subprocess.PIPE,
                                stdin=subprocess.PIPE, text=True, env=dict(os.environ, HOME=self.home))
        assert proc.stdin is not None
        try:
            proc.stdin.write(json.dumps(self.stdin_save("A", "a", None, 1)) + "\n")
            proc.stdin.close()
            time.sleep(0.5)
            self.assertFalse(os.path.exists(os.path.join(self.d, "A.md")))
        finally:
            fcntl.flock(fd, fcntl.LOCK_UN)
            os.close(fd)
        out, _ = proc.communicate(timeout=30)
        self.assertEqual(json.loads(out), {"ok": True, "hash": md5("a"), "conflict": None})

    def test_commit_stdin_locks_in_the_second_folder(self):
        # the pending folder can't take a lock: the runtime folder's lock does; with none at all, nothing is written
        if os.geteuid() == 0:
            self.skipTest("root ignores file modes")
        run = os.path.join(self.home, "run")
        key = md5(self.d + "/A")
        os.makedirs(self.p)
        os.chmod(self.p, 0o500)
        try:
            save = self.stdin_save("A", "a", None, 1)
            self.assertEqual(self.cli("commit-stdin", self.p, key, stdin=save), {"ok": False, "error": "io"})
            self.assertEqual(self.files(), [])
            self.assertEqual(self.cli("commit-stdin", self.p, run, key, stdin=save),
                             {"ok": True, "hash": md5("a"), "conflict": None})
            self.assertTrue(os.path.exists(os.path.join(run, key + ".lock")))
        finally:
            os.chmod(self.p, 0o700)
        self.assertEqual(self.get("A.md"), "a")

    def test_commit_stdin_same_rules_as_commit(self):
        os.symlink(self.put("decoy.txt", "DECOY", base=self.home), os.path.join(self.d, "L.md"))
        kl = md5(self.d + "/L")
        self.assertEqual(self.cli("commit-stdin", self.p, kl, stdin=self.stdin_save("L", "mine", None, 1)),
                         {"ok": False, "error": "not-a-note"})
        self.assertEqual(self.get("decoy.txt", self.home), "DECOY")
        gone = os.path.join(self.home, "gone")
        kg = md5(gone + "/A")
        self.assertEqual(self.cli("commit-stdin", self.p, kg, stdin=self.stdin_save("A", "a", md5("x"), 2, gone)),
                         {"ok": False, "error": "missing"})
        self.put("A.md", "theirs")
        ka = md5(self.d + "/A")
        r = self.cli("commit-stdin", self.p, ka, stdin=self.stdin_save("A", "mine", md5("what I read"), 3))
        self.assertEqual(self.get("A.md"), "mine")
        self.assertEqual(self.get(r["conflict"] + ".md"), "theirs")

    def test_commit_stdin_bad_input(self):
        bad = {"ok": False, "error": "bad-input"}
        key = md5(self.d + "/A")
        save = self.stdin_save("A", "a", None, 1)
        for wrong in (dict(save, title="B"), dict(save, title="../x"), dict(save, text=None), dict(save, seq="1"),
                      {k: v for k, v in save.items() if k != "seq"}, dict(save, base=5)):
            self.assertEqual(self.cli("commit-stdin", self.p, key, stdin=wrong), bad, wrong)
        self.assertEqual(self.cli("commit-stdin", self.p, key, stdin="not json\n"), bad)
        self.assertEqual(self.cli("commit-stdin", self.p, stdin=save), bad)             # no key
        self.assertEqual(self.cli("commit-stdin", self.d, stdin=save), bad)
        self.assertEqual(self.files(), [])

    def test_commit_temp_files_carry_the_key(self):
        # every temp file a commit makes, the conflict copy's too, is .<key>.<random>.tmp, which the next run removes
        mod = helper_module()
        self.put("A.md", "theirs")
        key = self.pend("A", "mine", md5("what I read"), 1)
        made = []
        mkstemp = mod.tempfile.mkstemp

        def spy(*a, **k):
            made.append(k.get("prefix"))
            return mkstemp(*a, **k)
        mod.tempfile.mkstemp = spy
        try:
            r = mod._commit_key([self.p], key)
        finally:
            mod.tempfile.mkstemp = mkstemp
        self.assertTrue(r["ok"] and r["conflict"], r)
        self.assertEqual(made, ["." + key + "."] * 2)

    def test_commit_bad_input(self):
        bad = {"ok": False, "error": "bad-input"}
        self.assertEqual(self.cli("commit", "relative"), bad)
        self.assertEqual(self.cli("commit", self.p, "nothex"), bad)
        self.assertEqual(self.cli("commit", self.p, "../" + "a" * 29), bad)
        self.assertEqual(self.cli("commit", self.p, "a" * 32, "extra"), bad)
        self.assertEqual(self.cli("commit", "a" * 32), bad)
        self.assertEqual(self.cli("commit-stdin", self.p, "a" * 32, "extra", stdin="{}\n"), bad)

    # --- a rename while a buffer holds the note: the buffer is paused, and saves it records meanwhile carry the pause.
    # The store commits the note first, so A.md holds what the buffer had; saves recorded after that (a flush from
    # closing the dropdown, closeAll, destruction) go to the renamed note, whenever they are committed.

    def test_rename_sends_saves_recorded_meanwhile_to_the_new_name(self):
        self.put("A.md", "v1")
        t = md5("pause 1")
        ka = self.pend("A", "v2", md5("v1"), 1, pause=t)           # recorded before the rename
        self.assertEqual(self.rename("A", "B", pause=t), {"ok": True, "title": "B", "created": False})
        self.assertEqual(self.files(), ["B.md"])
        self.pend("A", "v3", md5("v2"), 2, pause=t)                # recorded after the file moved
        # a commit of the old title sends them after the note: in order, each on the base it was recorded on, so no
        # conflict copy, and A.md never comes back
        self.assertEqual(self.cli("commit", self.p, ka), {"ok": True, "hash": None, "conflict": None})
        self.assertEqual(self.files(), ["B.md"])
        self.assertEqual(self.get("B.md"), "v3")
        self.assertEqual(self.pending(), [])

    def test_a_save_sent_on_keeps_the_base_check(self):
        self.put("A.md", "v1")
        t = md5("pause 1")
        self.rename("A", "B", pause=t)
        self.put("B.md", "theirs")                                  # changed elsewhere after the rename
        ka = self.pend("A", "mine", md5("v1"), 1, pause=t)
        self.cli("commit", self.p, ka)
        copies = [f for f in self.files() if f.startswith("B (conflict ")]
        self.assertEqual(len(copies), 1, self.files())
        self.assertEqual((self.get("B.md"), self.get(copies[0])), ("mine", "theirs"))
        self.assertFalse(os.path.exists(os.path.join(self.d, "A.md")))

    def test_saves_of_another_pause_stay_with_the_old_name(self):
        # a note made under the old name later: its saves carry no pause, or another one
        self.put("A.md", "v1")
        self.rename("A", "B", pause=md5("pause 1"))
        self.pend("A", "new a", None, 1)
        ka = self.pend("A", "newer a", md5("new a"), 2, pause=md5("pause 2"))
        self.assertTrue(self.cli("commit", self.p, ka)["ok"])
        self.assertEqual(self.files(), ["A.md", "B.md"])
        self.assertEqual((self.get("A.md"), self.get("B.md")), ("newer a", "v1"))

    def test_a_rename_that_never_moved_the_file_sends_nothing(self):
        # killed after it recorded the rename but before the file moved: A.md is still the file it was, and its saves
        # go into it
        self.put("A.md", "v1")
        t = md5("pause 1")
        self.rename("A", "B", pause=t)
        os.rename(os.path.join(self.d, "B.md"), os.path.join(self.d, "A.md"))
        ka = self.pend("A", "v2", md5("v1"), 1, pause=t)
        self.assertTrue(self.cli("commit", self.p, ka)["ok"])
        self.assertEqual(self.files(), ["A.md"])
        self.assertEqual(self.get("A.md"), "v2")

    def test_a_new_note_under_the_old_name_keeps_its_own_text(self):
        # settle never ran, and a new note took the old name: the saves the rename paused still go to the new name
        self.put("A.md", "v1")
        t = md5("pause 1")
        self.rename("A", "B", pause=t)
        ka = self.pend("A", "v2", md5("v1"), 1, pause=t)
        self.assertEqual(self.cli("new", self.d, stdin={"title": "A"}), {"ok": True, "title": "A"})
        self.put("A.md", "fresh")
        self.assertTrue(self.cli("commit", self.p, ka)["ok"])
        self.assertEqual(self.files(), ["A.md", "B.md"])
        self.assertEqual((self.get("A.md"), self.get("B.md")), ("fresh", "v2"))
        # the same after a rename that made the new name as a new note
        t = md5("pause 2")
        self.rename("C", "D", pause=t, create=True)
        self.put("C.md", "fresh")
        kc = self.pend("C", "typed", None, 2, pause=t)
        self.assertTrue(self.cli("commit", self.p, kc)["ok"])
        self.assertEqual(self.files(), ["A.md", "B.md", "C.md", "D.md"])
        self.assertEqual((self.get("C.md"), self.get("D.md")), ("fresh", "typed"))

    def test_create_onto_the_same_name_records_nothing(self):
        # a name that cleans to the old one: the note is made under it, and as nothing moves, nothing is recorded
        t = md5("pause 1")
        self.assertEqual(self.rename("Scratch", ".Scratch", pause=t, create=True),
                         {"ok": True, "title": "Scratch", "created": True})
        self.assertEqual((self.files(), self.get("Scratch.md")), (["Scratch.md"], ""))
        self.assertEqual(self.records(), [])
        # a save the buffer recorded before it moved along builds on no note: the empty one is no conflict
        ks = self.pend("Scratch", "typed", None, 1, pause=t)
        self.assertEqual(self.cli("commit", self.p, ks), {"ok": True, "hash": md5("typed"), "conflict": None})
        self.assertEqual((self.files(), self.get("Scratch.md")), (["Scratch.md"], "typed"))

    def test_rename_creates_a_note_never_written(self):
        # Scratch before anything was typed: the new name is a new, empty note; what was typed meanwhile goes into it
        # without a conflict copy of the empty file
        t = md5("pause 1")
        self.assertEqual(self.rename("A", "B", pause=t), {"ok": False, "error": "missing"})
        self.assertEqual(self.rename("A", "B", pause=t, create=True), {"ok": True, "title": "B", "created": True})
        self.assertEqual((self.files(), self.get("B.md")), (["B.md"], ""))
        self.assertEqual(stat.S_IMODE(os.stat(os.path.join(self.d, "B.md")).st_mode), 0o600)
        ka = self.pend("A", "typed", None, 1, pause=t)
        self.cli("commit", self.p, ka)
        self.assertEqual((self.files(), self.get("B.md")), (["B.md"], "typed"))

    def test_settle_sends_on_and_drops_the_record(self):
        self.put("A.md", "v1")
        t = md5("pause 1")
        self.rename("A", "B", pause=t)
        ka = self.pend("A", "v2", md5("v1"), 1, pause=t)
        kb = md5(self.d + "/B")
        self.assertEqual(self.cli("settle", self.p, ka, stdin={"pause": t}), {"ok": True})
        # sent on, but not written yet: the buffer, paused until now, commits the new name next
        self.assertEqual([n.split(".")[0] for n in self.pending()], [kb])
        self.assertEqual(self.get("B.md"), "v1")
        self.assertEqual(self.records(), [])
        self.assertEqual(self.cli("commit", self.p, kb), {"ok": True, "hash": md5("v2"), "conflict": None})
        self.assertEqual(self.files(), ["B.md"])
        self.assertEqual(self.cli("settle", self.p, ka, stdin={"pause": "x"}), {"ok": False, "error": "bad-input"})

    def test_commit_of_all_sends_on_first(self):
        # A SIGTERM inside the rename left a save under the old name and a newer one under the new name. The next
        # start's commit of all keys writes them in order, whichever key sorts first.
        self.put("A.md", "v1")
        t = md5("pause 1")
        ka = md5(self.d + "/A")
        new = self.title_by_key("B", lambda k: k < ka)
        self.rename("A", new, pause=t)
        self.pend("A", "v2", md5("v1"), 1, pause=t)
        self.pend(new, "v3", md5("v2"), 2)
        self.assertEqual(self.cli("commit", self.p), {"ok": True, "failed": 0})
        self.assertEqual(self.files(), [new + ".md"])
        self.assertEqual(self.get(new + ".md"), "v3")
        self.assertEqual(self.pending(), [])

    def test_commit_of_all_sends_on_before_it_writes_any_note(self):
        # As above, and the new name has a record of its own, left by a SIGTERM in an older rename of a note by that
        # name. What is sent on to it still goes in before its newer save, whichever key sorts first.
        t0 = md5("pause 0")
        for old, before in (("A", True), ("C", False)):
            ko = md5(self.d + "/" + old)
            new = self.title_by_key(old + "B", (lambda k: k < ko) if before else (lambda k: k > ko))
            self.put(new + ".md", "older note")
            self.rename(new, old + "X", pause=t0)
            self.put(old + ".md", "v1")
            t = md5("pause " + old)
            self.assertEqual(self.rename(old, new, pause=t)["title"], new)
            self.pend(old, old + "v2", md5("v1"), 1, pause=t)
            self.pend(new, old + "v3", md5(old + "v2"), 2, pause=t)
        self.assertEqual(self.cli("commit", self.p), {"ok": True, "failed": 0})
        self.assertEqual(len(self.files()), 4, self.files())
        for old in ("A", "C"):
            new = [f for f in self.files() if f.startswith(old + "B")][0]
            self.assertEqual((self.get(new), self.get(old + "X.md")), (old + "v3", "older note"))
        self.assertEqual(self.pending(), [])

    def test_a_save_sent_on_late_never_sets_the_note_back(self):
        # settle failed and the buffer went on under the new name; the next start sends the paused save on: older
        # than what the note holds, so it becomes a conflict copy
        self.put("A.md", "v1")
        t = md5("pause 1")
        self.rename("A", "B", pause=t)
        self.pend("A", "v2", md5("v1"), 1, pause=t)
        kb = self.pend("B", "v3", md5("v1"), 2)
        self.assertEqual(self.cli("commit", self.p, kb), {"ok": True, "hash": md5("v3"), "conflict": None})
        self.assertEqual(self.cli("commit", self.p), {"ok": True, "failed": 0})
        self.assertEqual(self.get("B.md"), "v3")
        self.assertEqual([self.get(f) for f in self.files() if f.startswith("B (conflict ")], ["v2"])
        self.assertFalse(os.path.exists(os.path.join(self.d, "A.md")))

    def test_the_record_goes_to_every_pending_folder(self):
        # a save in the runtime folder goes on even when the pending folder is gone at the next start
        run = os.path.join(self.home, "run")
        self.put("A.md", "v1")
        t = md5("pause 1")
        ka = md5(self.d + "/A")
        self.rename("A", "B", pause=t, pdirs=[self.p, run])
        self.assertEqual((self.records(), self.records(run)), ([ka + ".moved"], [ka + ".moved"]))
        self.pend("A", "v2", md5("v1"), 1, pdir=run, pause=t)
        shutil.rmtree(self.p)
        self.assertEqual(self.cli("commit", self.p, run), {"ok": True, "failed": 0})
        self.assertEqual((self.files(), self.get("B.md")), (["B.md"], "v2"))
        # settle drops it from both
        kb = md5(self.d + "/B")
        self.rename("B", "C", pause=t, pdirs=[self.p, run])
        self.assertEqual(self.cli("settle", self.p, run, kb, stdin={"pause": t}), {"ok": True})
        self.assertEqual([n for n in self.records() + self.records(run) if n.startswith(kb)], [])

    def test_rename_waits_for_the_key_lock(self):
        # a commit of the note holds its lock: the rename waits, so that commit's write lands before the file moves
        self.put("A.md", "v1")
        ka = md5(self.d + "/A")
        os.makedirs(self.p)
        fd = os.open(os.path.join(self.p, ka + ".lock"), os.O_RDWR | os.O_CREAT, 0o600)
        fcntl.flock(fd, fcntl.LOCK_EX)
        proc = subprocess.Popen([sys.executable, "-I", HELPER, "rename", self.d, self.p], stdout=subprocess.PIPE,
                                stdin=subprocess.PIPE, text=True, env=dict(os.environ, HOME=self.home))
        assert proc.stdin is not None
        try:
            proc.stdin.write(json.dumps({"from": "A", "to": "B", "pause": md5("p")}) + "\n")
            proc.stdin.close()
            time.sleep(0.5)
            self.assertEqual(self.files(), ["A.md"])
        finally:
            fcntl.flock(fd, fcntl.LOCK_UN)
            os.close(fd)
        self.assertEqual(json.loads(proc.communicate(timeout=30)[0]), {"ok": True, "title": "B", "created": False})
        self.assertEqual(self.files(), ["B.md"])

    def test_a_failed_rename_leaves_no_record(self):
        if os.geteuid() == 0:
            self.skipTest("root ignores file modes")
        self.put("A.md", "v1")
        t = md5("pause 1")
        run = os.path.join(self.home, "run")
        os.chmod(self.d, 0o500)
        try:
            self.assertEqual(self.rename("A", "B", pause=t, pdirs=[self.p, run]), {"ok": False, "error": "io"})
        finally:
            os.chmod(self.d, 0o700)
        self.assertEqual((self.records(), self.records(run)), ([], []))
        # the buffer, unpaused, commits under the old name
        ka = self.pend("A", "v2", md5("v1"), 1, pause=t)
        self.cli("commit", self.p, ka)
        self.assertEqual((self.files(), self.get("A.md")), (["A.md"], "v2"))

    def test_rename_bad_input(self):
        bad = {"ok": False, "error": "bad-input"}
        self.put("A.md", "a")
        for wrong in ({"from": "A", "to": "B", "pause": "short"}, {"from": "A", "to": "B", "create": "yes"},
                      {"from": "A", "to": 5}):
            self.assertEqual(self.rename(wrong["from"], wrong["to"], wrong.get("pause"), wrong.get("create")), bad,
                             wrong)
        self.assertEqual(self.cli("rename", self.d, "relative", stdin={"from": "A", "to": "B"}), bad)
        self.assertEqual(self.cli("rename", self.d, self.p, self.p, stdin={"from": "A", "to": "B"}), bad)
        self.assertEqual(self.files(), ["A.md"])
        # a pending save whose pause isn't one is never written anywhere
        ka = self.pend("A", "planted", None, 1, pause="../x")
        self.cli("commit", self.p, ka)
        self.assertEqual(self.get("A.md"), "a")


KEY = "k1-test-key-7f3a9c"          # distinctive, so a test can see that it never shows up in an answer


class StubAnytype(http.server.BaseHTTPRequestHandler):
    """Anytype's local API as a stub: records each request in server.seen and answers from server.answers, a dict
    (method, path) -> (status, body dict, delay s, extra headers); anything else gets 404."""

    def _serve(self):
        srv = self.server
        assert isinstance(srv, StubServer)
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b""
        srv.seen.append({"method": self.command, "path": self.path, "headers": dict(self.headers.items()),
                         "body": json.loads(raw) if raw else None})
        status, body, delay, extra = srv.answers.get((self.command, self.path), (404, {}, 0, {}))
        if delay:
            time.sleep(delay)
        data = json.dumps(body).encode()
        try:
            self.send_response(status)
            for k, v in extra.items():
                self.send_header(k, v)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        except OSError:              # the helper gave up waiting
            pass

    do_GET = do_POST = do_PATCH = do_DELETE = do_PUT = _serve

    def log_message(self, format, *args):
        pass


class StubServer(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self):
        super().__init__(("127.0.0.1", 0), StubAnytype)
        self.seen: list = []
        self.answers: dict = {}


class Anytype(unittest.TestCase):
    """The at-* commands against a stub of Anytype's local API (see the spec's Constraints for what the real one
    returns)."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = tmp.name
        self.srv = StubServer()
        threading.Thread(target=self.srv.serve_forever, daemon=True).start()
        self.addCleanup(self.srv.server_close)
        self.addCleanup(self.srv.shutdown)
        self.url = "http://127.0.0.1:%d" % self.srv.server_address[1]
        self.set_key(KEY)

    def set_key(self, token, raw=None):
        """Writes the credential file as accounts.py cred-set does; token None removes it."""
        d = os.path.join(self.home, ".config", "quickdock", "credentials")
        os.makedirs(d, mode=0o700, exist_ok=True)
        p = os.path.join(d, "anytype.json")
        if token is None and raw is None:
            if os.path.exists(p):
                os.remove(p)
            return
        with open(p, "w") as f:
            f.write(raw if raw is not None else json.dumps({"_kind": "token", "token": token}))
        os.chmod(p, 0o600)

    def answer(self, method, path, status=200, body=None, delay=0, headers=None):
        self.srv.answers[(method, path)] = (status, body if body is not None else {}, delay, headers or {})

    def cli(self, *args, stdin=None, env=None, url=None):
        """Runs notes.py as the dock does, against the stub; also checks the key shows up nowhere in its output."""
        data = None if stdin is None else json.dumps(stdin) + "\n"
        e = dict(os.environ, HOME=self.home, QUICKDOCK_ANYTYPE_URL=url or self.url, QUICKDOCK_ANYTYPE_TIMEOUT="2")
        e.update(env or {})
        p = subprocess.run([sys.executable, "-I", HELPER, *args], capture_output=True, text=True, timeout=30,
                           cwd=self.home, env=e, stdin=subprocess.DEVNULL if data is None else None, input=data)
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertNotIn(KEY, p.stdout + p.stderr)
        return json.loads(p.stdout)

    def closed_port(self):
        s = socket.socket()
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
        s.close()
        return "http://127.0.0.1:%d" % port

    def test_status_states(self):
        self.answer("GET", "/v1/spaces", 200, {"data": [], "pagination": {}})
        self.assertEqual(self.cli("at-status"), {"ok": True, "state": "ok"})
        self.assertEqual(self.cli("at-status", url=self.closed_port()), {"ok": True, "state": "not-running"})
        self.answer("GET", "/v1/spaces", 401, {"object": "error", "status": 401, "code": "unauthorized"})
        self.assertEqual(self.cli("at-status"), {"ok": True, "state": "bad-key"})
        self.answer("GET", "/v1/spaces", 403, {"status": 403, "code": "v1_not_available_for_scoped_keys"})
        self.assertEqual(self.cli("at-status"), {"ok": True, "state": "bad-key"})
        n = len(self.srv.seen)
        for token, raw in ((None, None), ("", None), ("   ", None), (None, "{not json"), (None, '{"_kind": "token"}'),
                           (None, '["k1"]')):
            self.set_key(token, raw)
            self.assertEqual(self.cli("at-status"), {"ok": True, "state": "no-key"}, (token, raw))
        self.assertEqual(len(self.srv.seen), n, "no key, no request")
        # the other commands say so as an error
        self.set_key(None)
        self.assertEqual(self.cli("at-search", stdin={"query": "x"}), {"ok": False, "error": "no-key"})

    def test_headers(self):
        self.answer("GET", "/v1/spaces", 200, {"data": []})
        self.cli("at-spaces")
        h = {k.lower(): v for k, v in self.srv.seen[0]["headers"].items()}
        self.assertEqual((h["anytype-version"], h["authorization"]), ("2025-11-08", "Bearer " + KEY))
        # spaces around the stored key are not part of it
        self.set_key("  %s \n" % KEY)
        self.cli("at-spaces")
        self.assertEqual(self.srv.seen[1]["headers"]["Authorization"], "Bearer " + KEY)

    def test_spaces(self):
        self.answer("GET", "/v1/spaces", 200, {"data": [{"id": "s1", "name": "Home", "object": "space"},
                                                        {"id": "s2", "name": "", "icon": None},
                                                        {"id": 5, "name": "bad"}, "junk"],
                                               "pagination": {"total": 2, "offset": 0, "limit": 100,
                                                              "has_more": False}})
        self.assertEqual(self.cli("at-spaces"), {"ok": True, "spaces": [{"id": "s1", "name": "Home"},
                                                                         {"id": "s2", "name": ""}]})
        self.assertEqual(self.srv.seen[0]["method"], "GET")

    def test_search_request_and_mapping(self):
        self.answer("POST", "/v1/search?limit=20", 200, {"data": [
            {"id": "o1", "space_id": "s1", "name": "Trip plan", "type": {"name": "Page", "key": "page"},
             "snippet": "Day 1", "markdown": "never used"},
            {"id": "o2", "space_id": "s2", "name": "", "type": None, "snippet": "Spike\na\n\n  b"},
            {"id": "o3", "space_id": "s1", "name": "Old", "type": {"name": "Page"}, "snippet": "", "archived": True},
            {"id": None, "space_id": "s1", "name": "no id"}, "junk"]})
        r = self.cli("at-search", stdin={"query": "trip"})
        self.assertEqual(r, {"ok": True, "results": [
            {"id": "o1", "space": "s1", "name": "Trip plan", "type": "Page", "snippet": "Day 1"},
            {"id": "o2", "space": "s2", "name": "", "type": "", "snippet": "Spike a b"}]})
        req = self.srv.seen[0]
        self.assertEqual((req["method"], req["path"]), ("POST", "/v1/search?limit=20"))
        self.assertEqual(req["body"], {"query": "trip", "sort": {"property_key": "last_modified_date",
                                                                 "direction": "desc"}})
        h = {k.lower(): v for k, v in req["headers"].items()}
        self.assertEqual((h["anytype-version"], h["authorization"], h["content-type"]),
                         ("2025-11-08", "Bearer " + KEY, "application/json"))
        for bad in ({}, {"query": 5}, {"query": None}):
            self.assertEqual(self.cli("at-search", stdin=bad), {"ok": False, "error": "bad-input"}, bad)

    def test_get_markdown(self):
        # what Anytype 0.57.7 sends: no title in the Markdown, three spaces at the end of every line
        md = "# Day 1   \n- [ ] a   \n  - [x] b   \n\n```   \ncode  x   \n```   \n"
        self.answer("GET", "/v1/spaces/s1/objects/o1", 200, {"object": {"id": "o1", "name": "Trip plan",
                                                                         "markdown": md}})
        self.assertEqual(self.cli("at-get", stdin={"space": "s1", "id": "o1"}),
                         {"ok": True, "name": "Trip plan",
                          "markdown": "# Day 1\n- [ ] a\n  - [x] b\n\n```\ncode  x\n```\n"})
        self.assertEqual(self.srv.seen[0]["method"], "GET")
        # Anytype's own ids pass as they are (a space id has a dot)
        sp, ob = "bafyreia2b3c4d5e6f7g.2xr7ra6s5vld3", "bafyreih7k2m-x_9"
        self.answer("GET", "/v1/spaces/%s/objects/%s" % (sp, ob), 200, {"object": {"name": "", "markdown": ""}})
        self.assertEqual(self.cli("at-get", stdin={"space": sp, "id": ob}), {"ok": True, "name": "", "markdown": ""})
        # an unknown object: 500, not 404
        self.answer("GET", "/v1/spaces/s1/objects/nope", 500, {"code": "internal_server_error"})
        self.assertEqual(self.cli("at-get", stdin={"space": "s1", "id": "nope"}), {"ok": False, "error": "http-500"})
        self.answer("GET", "/v1/spaces/s1/objects/o2", 200, {"object": {"id": "o2", "name": "x"}})
        self.assertEqual(self.cli("at-get", stdin={"space": "s1", "id": "o2"}), {"ok": False, "error": "bad-answer"})
        for bad in ({"space": "s1"}, {"space": "", "id": "o1"}, {"space": "s1", "id": 3}):
            self.assertEqual(self.cli("at-get", stdin=bad), {"ok": False, "error": "bad-input"}, bad)

    def test_get_too_big(self):
        # a page the editor won't take: the same limit as a note on disk
        big = "x" * (helper_module().READ_MAX + 1)
        self.answer("GET", "/v1/spaces/s1/objects/o1", 200, {"object": {"name": "Big", "markdown": big}})
        self.assertEqual(self.cli("at-get", stdin={"space": "s1", "id": "o1"}), {"ok": False, "error": "too-big"})
        # counted in bytes: two-byte letters over the limit too
        self.answer("GET", "/v1/spaces/s1/objects/o2", 200,
                    {"object": {"name": "Big", "markdown": "é" * (helper_module().READ_MAX // 2 + 1)}})
        self.assertEqual(self.cli("at-get", stdin={"space": "s1", "id": "o2"}), {"ok": False, "error": "too-big"})
        ok = "x" * helper_module().READ_MAX
        self.answer("GET", "/v1/spaces/s1/objects/o3", 200, {"object": {"name": "Max", "markdown": ok}})
        self.assertEqual(self.cli("at-get", stdin={"space": "s1", "id": "o3"})["markdown"], ok)

    def test_ids_are_checked(self):
        # an id is letters, digits, ".", "_" and "-" only, and never "." or "..": anything else is refused before a
        # request, so no id can be more of the path than one segment
        self.answer("POST", "/v1/spaces/s1/objects", 201, {"object": {"id": "o9"}})
        for bad in ("../x", "a/b", "a?b", "a#b", "a%2Fb", ".", "..", "a b", "a\nb", "é", "x" * 201, "", None, 5):
            for cmd, stdin in (("at-get", {"space": bad, "id": "o1"}), ("at-get", {"space": "s1", "id": bad}),
                               ("at-create", {"space": bad, "name": "T", "body": "x"})):
                self.assertEqual(self.cli(cmd, stdin=stdin), {"ok": False, "error": "bad-input"}, (cmd, bad))
        self.assertEqual(self.srv.seen, [])
        self.assertEqual(self.cli("at-create", stdin={"space": "a.b_c-D9" + "x" * 192, "name": "T", "body": "x"}),
                         {"ok": False, "error": "http-404"})

    def test_base_url(self):
        # Anytype 0.57.7 listens on 127.0.0.1 only; the helper names that address, so the key never goes where a
        # resolver points "localhost"
        self.assertEqual(helper_module().AT_URL, "http://127.0.0.1:31009")

    def test_create_page(self):
        self.answer("POST", "/v1/spaces/s1/objects", 201, {"object": {"id": "o9", "name": "T", "markdown": ""}})
        self.assertEqual(self.cli("at-create", stdin={"space": "s1", "name": "T", "body": "# x"}),
                         {"ok": True, "id": "o9"})
        req = self.srv.seen[0]
        self.assertEqual((req["method"], req["path"]), ("POST", "/v1/spaces/s1/objects"))
        self.assertEqual(req["body"], {"type_key": "page", "name": "T", "body": "# x"})
        # Anytype shows the name as the title: a first line that repeats it as a heading goes
        for body, sent in (("# T\n\n- [ ] a\n", "- [ ] a\n"), ("# T\n- [ ] a", "- [ ] a"), ("#   T  \nx", "x"),
                           ("# T", ""), ("# T\n\n\n", ""), ("## T\nx", "## T\nx"), ("# T 2\nx", "# T 2\nx"),
                           ("x\n# T\n", "x\n# T\n"), ("#T\nx", "#T\nx"), ("# T\r\n\r\nx\r\n", "x\r\n"),
                           ("# T \r\nx", "x")):
            self.cli("at-create", stdin={"space": "s1", "name": "T", "body": body})
            self.assertEqual(self.srv.seen[-1]["body"]["body"], sent, body)
        for bad in ({"space": "s1", "name": "T"}, {"space": "s1", "body": "x"}, {"name": "T", "body": "x"},
                    {"space": "", "name": "T", "body": "x"}):
            self.assertEqual(self.cli("at-create", stdin=bad), {"ok": False, "error": "bad-input"}, bad)

    def test_rate_limit(self):
        self.answer("POST", "/v1/spaces/s1/objects", 429, {"code": "rate_limit_exceeded"},
                    headers={"Ratelimit-Limit": "1", "Ratelimit-Remaining": "0", "Ratelimit-Reset": "1"})
        self.assertEqual(self.cli("at-create", stdin={"space": "s1", "name": "T", "body": "x"}),
                         {"ok": False, "error": "rate-limit"})
        self.assertEqual(len(self.srv.seen), 1, "no retry")

    def test_errors(self):
        self.answer("POST", "/v1/search?limit=20", 401, {"code": "unauthorized"})
        self.assertEqual(self.cli("at-search", stdin={"query": "x"}), {"ok": False, "error": "bad-key"})
        self.answer("POST", "/v1/search?limit=20", 403, {"code": "v1_not_available_for_scoped_keys"})
        self.assertEqual(self.cli("at-search", stdin={"query": "x"}), {"ok": False, "error": "bad-key"})
        self.answer("POST", "/v1/search?limit=20", 400, {"code": "bad_request"})
        self.assertEqual(self.cli("at-search", stdin={"query": "x"}), {"ok": False, "error": "http-400"})
        self.answer("POST", "/v1/search?limit=20", 200, {"no": "data"})
        self.assertEqual(self.cli("at-search", stdin={"query": "x"}), {"ok": False, "error": "bad-answer"})
        self.assertEqual(self.cli("at-search", stdin={"query": "x"}, url=self.closed_port()),
                         {"ok": False, "error": "not-running"})
        self.assertEqual(self.cli("at-bogus"), {"ok": False, "error": "bad-input"})

    def test_timeout(self):
        self.answer("GET", "/v1/spaces", 200, {"data": []}, delay=2)
        t = time.monotonic()
        self.assertEqual(self.cli("at-spaces", env={"QUICKDOCK_ANYTYPE_TIMEOUT": "1"}),
                         {"ok": False, "error": "timeout"})
        self.assertLess(time.monotonic() - t, 1.8)

    def test_never_writes_existing(self):
        self.answer("GET", "/v1/spaces", 200, {"data": [{"id": "s1", "name": "Home"}]})
        self.answer("POST", "/v1/search?limit=20", 200, {"data": []})
        self.answer("GET", "/v1/spaces/s1/objects/o1", 200, {"object": {"name": "A", "markdown": "a"}})
        self.answer("POST", "/v1/spaces/s1/objects", 201, {"object": {"id": "o9"}})
        self.cli("at-status")
        self.cli("at-spaces")
        self.cli("at-search", stdin={"query": "a"})
        self.cli("at-get", stdin={"space": "s1", "id": "o1"})
        self.cli("at-create", stdin={"space": "s1", "name": "A", "body": "a"})
        self.assertEqual([(r["method"], r["path"]) for r in self.srv.seen],
                         [("GET", "/v1/spaces"), ("GET", "/v1/spaces"), ("POST", "/v1/search?limit=20"),
                          ("GET", "/v1/spaces/s1/objects/o1"), ("POST", "/v1/spaces/s1/objects")])

    def test_key_stays_with_anytype(self):
        # no proxy from the environment ever sees it: the closed port would make every request fail
        self.answer("GET", "/v1/spaces", 200, {"data": []})
        proxy = self.closed_port()
        self.assertEqual(self.cli("at-status", env={"http_proxy": proxy, "HTTP_PROXY": proxy, "all_proxy": proxy,
                                                    "no_proxy": "", "NO_PROXY": ""}),
                         {"ok": True, "state": "ok"})
        # a redirect is not followed, so the key never goes elsewhere
        self.answer("POST", "/v1/search?limit=20", 302, {}, headers={"Location": self.url + "/elsewhere"})
        self.assertEqual(self.cli("at-search", stdin={"query": "x"}), {"ok": False, "error": "http-302"})
        self.assertNotIn("/elsewhere", [r["path"] for r in self.srv.seen])
        # a key that can't be a header value is rejected before any request, and not shown
        n = len(self.srv.seen)
        self.set_key(KEY + "\r\nX-Evil: 1")
        self.assertEqual(self.cli("at-status"), {"ok": True, "state": "bad-key"})
        self.assertEqual(self.cli("at-spaces"), {"ok": False, "error": "bad-key"})
        self.set_key(KEY + "é")
        self.assertEqual(self.cli("at-status"), {"ok": True, "state": "bad-key"})
        self.assertEqual(len(self.srv.seen), n)


if __name__ == "__main__":
    unittest.main()
