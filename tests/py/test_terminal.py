"""Tests for widgets/terminal/terminal.py: the runner (run) and the history file (history, add).

Run: python3 -m unittest discover -s tests/py -v
Each test runs the helper as the dock does (python3 -I). The history tests point QUICKDOCK_TERMINAL_HISTORY at a temp dir.
"""
import json, os, shutil, signal, stat, subprocess, sys, tempfile, time, unittest

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HELPER = os.path.join(REPO, "widgets", "terminal", "terminal.py")


def start_run(cmd):
    p = subprocess.Popen([sys.executable, "-I", HELPER, "run"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    assert p.stdin is not None and p.stdout is not None
    p.stdin.write(cmd.encode())
    p.stdin.close()
    return p


def run(cmd):
    return subprocess.run([sys.executable, "-I", HELPER, "run"], input=cmd.encode(), capture_output=True, timeout=10)


def all_cmdlines():
    out = []
    for pid in os.listdir("/proc"):
        if not pid.isdigit():
            continue
        try:
            with open("/proc/%s/cmdline" % pid, "rb") as f:
                out.append(f.read())
        except OSError:
            pass
    return out


def proc_running(text):
    want = text.replace(" ", "\0").encode()
    return any(want in c for c in all_cmdlines())


def wait_for(cond, seconds):
    end = time.time() + seconds
    while time.time() < end:
        if cond():
            return True
        time.sleep(0.05)
    return cond()


class Run(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def test_output_and_exit_code(self):
        r = run("echo out; echo err >&2; exit 3")
        self.assertEqual(r.stdout.decode(), "out\nerr\n")
        self.assertEqual(r.returncode, 3)

    def test_last_line_gets_a_newline(self):
        self.assertEqual(run("printf abc").stdout, b"abc\n")
        self.assertEqual(run("true").stdout, b"")

    def test_stdin_is_closed(self):
        r = run('read x; echo "rc=$?"; cat; echo done')
        self.assertEqual(r.stdout.decode(), "rc=1\ndone\n")

    def test_multiline_command(self):
        r = run("for i in 1 2\ndo echo $i\ndone")
        self.assertEqual(r.stdout.decode(), "1\n2\n")

    def test_signal_status(self):
        r = run("kill -KILL $$")
        self.assertEqual(r.returncode, 137)

    def test_command_not_in_argv(self):
        p = start_run("sleep 2 # QDMARK123")
        self.addCleanup(lambda: p.poll() is None and p.kill())
        time.sleep(0.5)
        hits = [c for c in all_cmdlines() if b"QDMARK123" in c]
        p.terminate()
        p.communicate(timeout=5)
        self.assertEqual(hits, [])

    def test_stop_kills_the_pipeline(self):
        p = start_run("sleep 31 | cat; echo after")
        time.sleep(0.5)
        p.send_signal(signal.SIGTERM)
        out = p.communicate(timeout=5)[0]
        self.assertEqual(p.returncode, 143)
        self.assertNotIn(b"after", out)
        self.assertTrue(wait_for(lambda: not proc_running("sleep 31"), 2))

    def test_stop_kills_ignoring_group(self):
        p = start_run("trap '' TERM; sleep 32")
        time.sleep(0.5)
        t = time.time()
        p.send_signal(signal.SIGTERM)
        p.communicate(timeout=6)
        self.assertLess(time.time() - t, 4)
        self.assertTrue(wait_for(lambda: not proc_running("sleep 32"), 2))

    def test_background_app_outlives_reader(self):
        # the dock stops reading as soon as the command ends; the app keeps writing and must survive
        flag = os.path.join(self.tmp, "survived")
        p = start_run("(sleep 0.5; for i in 1 2 3 4 5; do echo tick; echo tock >&2; sleep 0.1; done; touch %s) &" % flag)
        p.wait(5)
        p.stdout.close()  # type: ignore[union-attr]
        self.assertTrue(wait_for(lambda: os.path.exists(flag), 5))

    def test_reader_gone_while_running(self):
        # the dock restarts while the command runs: the command goes on, its output dropped
        flag = os.path.join(self.tmp, "finished")
        p = start_run("sleep 0.3; for i in $(seq 2000); do echo line$i; done; touch %s" % flag)
        p.stdout.close()  # type: ignore[union-attr]
        self.assertTrue(wait_for(lambda: os.path.exists(flag), 5))
        p.wait(5)
        self.assertEqual(p.returncode, 0)

    def test_long_line_is_chopped(self):
        r = run("head -c 10000 /dev/zero | tr '\\0' a")
        self.assertEqual([len(l) for l in r.stdout.split(b"\n")], [4096, 4096, 1808, 0])

    def test_stop_kills_when_output_closed(self):
        p = start_run("exec >/dev/null 2>&1; trap '' TERM; sleep 33")
        time.sleep(0.5)
        t = time.time()
        p.send_signal(signal.SIGTERM)
        p.communicate(timeout=6)
        self.assertLess(time.time() - t, 4)
        self.assertTrue(wait_for(lambda: not proc_running("sleep 33"), 2))

    def test_flood(self):
        r = run("yes | head -n 200000")
        self.assertEqual(r.returncode, 0)
        self.assertEqual(r.stdout.count(b"y\n"), 200000)


class History(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.path = os.path.join(self.tmp, "sub", "hist")
        self.env = dict(os.environ, QUICKDOCK_TERMINAL_HISTORY=self.path)

    def helper(self, args, stdin=""):
        r = subprocess.run([sys.executable, "-I", HELPER] + args, input=stdin.encode(), capture_output=True,
                           env=self.env, timeout=10)
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(r.stdout)

    def add(self, cmd):
        self.assertEqual(self.helper(["add"], json.dumps({"command": cmd}) + "\n"), {"ok": True})

    def history(self):
        o = self.helper(["history"])
        self.assertTrue(o["ok"])
        return o["items"]

    def test_add_and_read(self):
        self.add("ls")
        self.add("ls")
        self.add(" secret")
        self.add("   ")
        self.add("df -h")
        self.assertEqual(self.history(), ["ls", "df -h"])
        self.assertEqual(stat.S_IMODE(os.stat(self.path).st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(os.stat(os.path.dirname(self.path)).st_mode), 0o700)

    def test_keeps_last_100(self):
        for i in range(105):
            self.add("c%d" % i)
        h = self.history()
        self.assertEqual(len(h), 100)
        self.assertEqual(h[0], "c5")
        self.assertEqual(h[-1], "c104")

    def test_multiline_command_round_trips(self):
        self.add("for i in 1 2\ndo echo $i\ndone")
        self.assertEqual(self.history(), ["for i in 1 2\ndo echo $i\ndone"])

    def test_missing_file_is_empty(self):
        self.assertEqual(self.history(), [])

    def test_bad_lines_are_skipped(self):
        os.makedirs(os.path.dirname(self.path))
        with open(self.path, "w") as f:
            f.write('"ok"\nnot json\n42\n"also"\n')
        self.assertEqual(self.history(), ["ok", "also"])

    def test_bad_input(self):
        self.assertEqual(self.helper(["add"], "nope\n"), {"ok": False, "error": "usage"})
        self.assertEqual(self.helper(["add"], '{"command": 3}\n'), {"ok": False, "error": "usage"})

    def test_unwritable(self):
        os.makedirs(os.path.dirname(self.path))
        os.chmod(os.path.dirname(self.path), 0o500)
        self.addCleanup(os.chmod, os.path.dirname(self.path), 0o700)
        self.assertEqual(self.helper(["add"], '{"command": "ls"}\n'), {"ok": False, "error": "io"})


if __name__ == "__main__":
    unittest.main()
