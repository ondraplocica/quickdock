"""Tests for widgets/claude/usage-scan.py against a made-up projects folder.

Run: python3 -m unittest discover -s tests/py -v
Each test runs the helper as the dock does (python3 -I), with XDG_CACHE_HOME pointing at a temp dir.
"""
import json, os, resource, subprocess, sys, tempfile, unittest

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HELPER = os.path.join(REPO, "widgets", "claude", "usage-scan.py")
DAY = "2026-12-24"


def turn(tokens, session="s1", pad=0):
    return json.dumps({"type": "assistant", "timestamp": DAY + "T10:00:00Z", "sessionId": session, "pad": "x" * pad,
                       "message": {"model": "claude-opus-5-5", "usage": {"input_tokens": tokens, "output_tokens": 0}}}) + "\n"


class Scan(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.projects = os.path.join(tmp.name, "projects")
        self.cache = os.path.join(tmp.name, "cache")
        os.makedirs(os.path.join(self.projects, "p"))
        self.log = os.path.join(self.projects, "p", "a.jsonl")

    def add(self, text):
        with open(self.log, "a") as f: f.write(text)

    def scan(self, limit=None):
        cap = (lambda: resource.setrlimit(resource.RLIMIT_AS, (limit, limit))) if limit else None
        r = subprocess.run([sys.executable, "-I", HELPER, self.projects, "2026-12-21", "2026-12-01", DAY, DAY, ""],
                           env={**os.environ, "XDG_CACHE_HOME": self.cache}, capture_output=True, text=True, preexec_fn=cap)
        self.assertEqual(r.returncode, 0, r.stderr[-400:])
        return dict(l.split("=", 1) for l in r.stdout.splitlines())

    def test_counts_turns_and_only_reads_what_was_added(self):
        self.add(turn(5) + '{"type":"user"}\n' + "not json\n" + turn(7, "s2"))
        o = self.scan()
        self.assertEqual((o["WEEK_TOKENS"], o["WEEK_MESSAGES"], o["WEEK_SESSIONS"]), ("12", "2", "2"))
        self.add(turn(8))
        o = self.scan()
        self.assertEqual((o["WEEK_TOKENS"], o["WEEK_MESSAGES"]), ("20", "3"))
        self.assertEqual(self.scan()["WEEK_TOKENS"], "20")

    def test_a_half_written_last_line_waits(self):
        line = turn(9)
        self.add(turn(1) + line[:40])
        self.assertEqual(self.scan()["WEEK_TOKENS"], "1")
        self.add(line[40:])
        self.assertEqual(self.scan()["WEEK_TOKENS"], "10")

    def test_a_log_larger_than_the_memory_it_may_use(self):
        chunk = turn(1, pad=1 << 20)
        for _ in range(400): self.add(chunk)                              # 400 MB
        self.assertEqual(self.scan(limit=200 << 20)["WEEK_TOKENS"], "400")


if __name__ == "__main__":
    unittest.main()
