"""Tests for widgets/sysstats/sysstats.py against a fake /proc, cgroup tree and systemctl.

Run: python3 -m unittest discover -s tests/py -v
Each test runs the helper as the dock does (python3 -I) with QUICKDOCK_PROC_ROOT, QUICKDOCK_CGROUP_ROOT,
QUICKDOCK_SYSTEMCTL and QUICKDOCK_UID pointing at a temp dir, which is also XDG_RUNTIME_DIR.
"""
import json, os, subprocess, sys, tempfile, time, unittest

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HELPER = os.path.join(REPO, "widgets", "sysstats", "sysstats.py")
MANAGER = "/user.slice/user-1000.slice/user@1000.service"
APPS = MANAGER + "/app.slice"
MIB = 1024 * 1024

# answers `show -p Id -p Description -- <unit>...` from desc.json, records every call in calls.jsonl, exits with the
# number in exit (if there is one)
STUB = r'''#!/usr/bin/env python3
import json, os, sys
d = os.path.dirname(os.path.abspath(__file__))
with open(os.path.join(d, "calls.jsonl"), "a") as f:
    f.write(json.dumps(sys.argv[1:]) + "\n")
code = int(open(os.path.join(d, "exit")).read()) if os.path.exists(os.path.join(d, "exit")) else 0
if "show" in sys.argv:
    desc = json.load(open(os.path.join(d, "desc.json"))) if os.path.exists(os.path.join(d, "desc.json")) else {}
    units = sys.argv[sys.argv.index("--") + 1:]
    print("\n".join("Id=%s\nDescription=%s\n" % (u, desc.get(u, "")) for u in units))
sys.exit(code)
'''


class Fake(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.t = tmp.name
        self.proc = os.path.join(self.t, "proc")
        self.cg = os.path.join(self.t, "cg")
        os.makedirs(self.proc)
        os.makedirs(self.cg + APPS)
        with open(os.path.join(self.proc, "stat"), "w") as f:
            f.write("cpu  1 2 3 4\n" + "".join("cpu%d 1 2 3 4\n" % i for i in range(16)) + "intr 0\n")
        self.meminfo(1000 * 1024, 400 * 1024)
        self.stub = os.path.join(self.t, "systemctl")
        with open(self.stub, "w") as f:
            f.write(STUB)
        os.chmod(self.stub, 0o755)

    def meminfo(self, total_kb, avail_kb):
        with open(os.path.join(self.proc, "meminfo"), "w") as f:
            f.write("MemTotal: %d kB\nMemFree: 1 kB\nMemAvailable: %d kB\nSwapTotal: 0 kB\nSwapFree: 0 kB\n"
                    % (total_kb, avail_kb))

    def unit(self, name, weight=100, parent=APPS):
        d = self.cg + parent + "/" + name
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "cpu.weight"), "w") as f:
            f.write("%d\n" % weight)
        return parent + "/" + name

    def add(self, pid, cgroup, ppid=1, anon=0.0, shmem=0.0, swap=0.0, uid=1000, ticks=0, start=500, comm="app"):
        """A process; sizes in MiB."""
        d = os.path.join(self.proc, str(pid))
        os.makedirs(d, exist_ok=True)
        kb = lambda mib: int(mib * 1024)
        with open(os.path.join(d, "status"), "w") as f:
            f.write("Name:\t%s\nPPid:\t%d\nUid:\t%d\t%d\t%d\t%d\nRssAnon:\t%d kB\nRssShmem:\t%d kB\nVmSwap:\t%d kB\n"
                    % (comm, ppid, uid, uid, uid, uid, kb(anon), kb(shmem), kb(swap)))
        self.ticks(pid, ticks, start, ppid, comm)
        with open(os.path.join(d, "cgroup"), "w") as f:
            f.write("0::%s\n" % cgroup)

    def ticks(self, pid, ticks, start=500, ppid=1, comm="app"):
        rest = ["S", str(ppid)] + ["0"] * 9 + [str(ticks), "0"] + ["0"] * 6 + [str(start)] + ["0"] * 30
        with open(os.path.join(self.proc, str(pid), "stat"), "w") as f:
            f.write("%d (%s) %s\n" % (pid, comm, " ".join(rest)))

    ppid = 0                                          # the dock's pid as the helper sees it (0: no parent to walk)
    desktop = "Hyprland"                               # XDG_CURRENT_DESKTOP

    def helper(self, *args, check=True):
        env = dict(os.environ, QUICKDOCK_PROC_ROOT=self.proc, QUICKDOCK_CGROUP_ROOT=self.cg,
                   QUICKDOCK_SYSTEMCTL=self.stub, QUICKDOCK_UID="1000", XDG_RUNTIME_DIR=self.t,
                   QUICKDOCK_PPID=str(self.ppid), XDG_CURRENT_DESKTOP=self.desktop)
        p = subprocess.run([sys.executable, "-I", HELPER] + list(args), capture_output=True, text=True, env=env,
                           timeout=30)
        self.assertEqual(p.stderr, "")
        out = json.loads(p.stdout)
        if check:
            self.assertTrue(out["ok"], out)
        return out

    def rows(self, *args):
        return {r["id"]: r for r in self.helper("apps", *args)["apps"]}

    def calls(self):
        path = os.path.join(self.t, "calls.jsonl")
        if not os.path.exists(path):
            return []
        with open(path) as f:
            return [json.loads(line) for line in f]

    def desc(self, mapping):
        with open(os.path.join(self.t, "desc.json"), "w") as f:
            json.dump(mapping, f)


class Apps(Fake):
    def test_scope_rows_and_sizes(self):
        u = self.unit("app-org.example.Editor-77.scope")
        self.add(10, u, anon=300, shmem=20, swap=5)
        r = self.rows()["app-org.example.Editor-77.scope"]
        self.assertEqual(r["ram"], 320 * MIB)
        self.assertEqual(r["swap"], 5 * MIB)
        self.assertEqual(r["desktop"], "org.example.Editor")
        self.assertEqual(r["units"], ["app-org.example.Editor-77.scope"])
        self.assertEqual(r["scopes"], ["app-org.example.Editor-77.scope"])
        self.assertEqual((r["close"], r["lower"], r["lowered"]), (True, True, False))

    def test_renderers_follow_their_parent(self):
        u = self.unit("app-Chat-5.scope")
        self.add(20, u, anon=100)
        self.add(21, "/user.slice/user-1000.slice/session-3.scope", ppid=20, anon=200)
        self.add(22, "/user.slice/user-1000.slice/session-3.scope", ppid=21, anon=50)
        self.add(23, "/user.slice/user-1000.slice/session-3.scope", ppid=1, anon=70)
        out = self.helper("apps")
        self.assertEqual([r["id"] for r in out["apps"]], ["app-Chat-5.scope"])
        self.assertEqual(out["apps"][0]["ram"], 350 * MIB)

    def test_run_scope_merges_into_the_app_its_main_process_moved_to(self):
        a = self.unit("app-org.chromium.Chromium-30.scope")
        r = self.unit("run-p30-i29.scope")
        self.add(30, a, ppid=1, anon=100)
        self.add(31, r, ppid=30, anon=400)
        self.add(32, r, ppid=1, anon=10)
        self.desc({"run-p30-i29.scope": "[systemd-run] /usr/local/bin/browser --flag"})
        out = self.helper("apps")
        self.assertEqual(len(out["apps"]), 1)
        row = out["apps"][0]
        self.assertEqual(row["id"], "app-org.chromium.Chromium-30.scope")
        self.assertEqual(sorted(row["units"]), ["app-org.chromium.Chromium-30.scope", "run-p30-i29.scope"])
        self.assertEqual(sorted(row["scopes"]), ["app-org.chromium.Chromium-30.scope", "run-p30-i29.scope"])
        self.assertEqual(row["exec"], "/usr/local/bin/browser")
        self.assertEqual(row["ram"], 510 * MIB)

    def test_run_scope_on_its_own(self):
        r = self.unit("run-p40-i39.scope")
        self.add(40, r, anon=60, comm="tool")
        self.desc({"run-p40-i39.scope": "[systemd-run] /opt/tool/bin/tool"})
        row = self.rows()["run-p40-i39.scope"]
        self.assertEqual((row["exec"], row["name"], row["desktop"]), ("/opt/tool/bin/tool", "tool", ""))
        self.assertTrue(row["close"])

    def test_tmpfs_isnt_charged(self):
        u = self.unit("app-Writer-6.scope")
        with open(os.path.join(self.cg + u, "memory.stat"), "w") as f:
            f.write("anon 10\nshmem %d\n" % (2048 * MIB))
        self.add(60, u, anon=100, shmem=10)
        self.assertEqual(self.rows()["app-Writer-6.scope"]["ram"], 110 * MIB)

    def test_services_get_no_buttons(self):
        self.add(70, self.unit("syncer.service"), anon=50)
        row = self.rows()["syncer.service"]
        self.assertEqual((row["name"], row["scopes"], row["close"], row["lower"]), ("syncer.service", [], False, False))

    def test_slices_get_no_buttons_and_count_their_scopes(self):
        s = self.unit("app-launcher.slice")
        inner = self.unit("app-launcher-agents-1.scope", parent=s)
        self.add(80, inner, anon=90)
        row = self.rows()["app-launcher.slice"]
        self.assertEqual((row["ram"], row["desktop"], row["close"], row["lower"]), (90 * MIB, "launcher", False, False))

    def test_flatpak_scope_desktop_id(self):
        self.add(90, self.unit("app-flatpak-app.example.Browser-123.scope"), anon=5)
        row = self.rows()["app-flatpak-app.example.Browser-123.scope"]
        self.assertEqual((row["desktop"], row["name"]), ("app.example.Browser", "Browser"))

    def test_launcher_prefixes_and_random_suffixes(self):
        # app[-<launcher>]-<id>-<random>.scope: a known launcher goes (or the desktop's own name), the random part
        # need not be a number, and an id with a bare "-" stays whole
        self.add(96, self.unit("app-Hyprland-firefox-a1b2c3d4.scope"), anon=5)
        self.add(97, self.unit("app-gnome-org.gnome.Nautilus-4242.scope"), anon=5)
        self.add(98, self.unit("app-ghostty-surface-transient-4242.scope"), anon=5)
        self.add(99, self.unit("app-google-chrome-1234.scope"), anon=5)
        rows = self.rows()
        r = rows["app-Hyprland-firefox-a1b2c3d4.scope"]
        self.assertEqual((r["desktop"], r["name"], r["close"], r["lower"]), ("firefox", "firefox", True, True))
        self.assertEqual(rows["app-gnome-org.gnome.Nautilus-4242.scope"]["desktop"], "org.gnome.Nautilus")
        self.assertEqual(rows["app-ghostty-surface-transient-4242.scope"]["desktop"], "ghostty-surface-transient")
        self.assertEqual(rows["app-google-chrome-1234.scope"]["desktop"], "google-chrome")
        self.assertEqual(self.helper("close", "--", "app-Hyprland-firefox-a1b2c3d4.scope"), {"ok": True})

    def test_the_desktop_own_name_is_a_launcher(self):
        self.desktop = "niri"
        self.add(94, self.unit("app-niri-foot-77.scope"), anon=5)
        self.assertEqual(self.rows()["app-niri-foot-77.scope"]["desktop"], "foot")

    def test_escaped_unit_names(self):
        self.add(95, self.unit("app-my\\x2dtool-12.scope"), anon=5)
        self.assertEqual(self.rows()["app-my\\x2dtool-12.scope"]["desktop"], "my-tool")

    def test_same_desktop_entry_merges(self):
        self.add(100, self.unit("app-org.example.Code-1.scope"), anon=10)
        self.add(101, self.unit("app-org.example.Code-2.scope"), anon=20)
        out = self.helper("apps")
        self.assertEqual(len(out["apps"]), 1)
        self.assertEqual(out["apps"][0]["ram"], 30 * MIB)
        self.assertEqual(len(out["apps"][0]["scopes"]), 2)

    def test_self_unit_gets_no_buttons(self):
        u = self.unit("app-ghostty-9.scope")
        self.add(110, u, anon=5)
        row = self.rows("--self", u)["app-ghostty-9.scope"]
        self.assertEqual((row["close"], row["lower"]), (False, False))

    def test_the_dock_parents_count_as_self(self):
        # a dock started from a terminal: Close on the terminal would end the dock too. The helper's parent is the
        # dock (pid 4001 here).
        term, shell = self.unit("app-com.example.Term-5.scope"), self.unit("app-com.example.Term-6.scope")
        self.add(4000, term, anon=50)
        self.add(4001, shell, ppid=4000, anon=5)
        self.ppid = 4001
        row = self.rows()["app-com.example.Term-5.scope"]
        self.assertEqual((row["close"], row["lower"]), (False, False))
        self.assertEqual(self.helper("close", "--", "app-com.example.Term-5.scope", check=False),
                         {"ok": False, "error": "refused"})
        self.assertEqual(self.calls(), [])

    def test_lowered_by_someone_else(self):
        u = self.unit("app-Busy-3.scope", weight=10)
        self.add(120, u, anon=5)
        row = self.rows()["app-Busy-3.scope"]
        self.assertEqual((row["lower"], row["lowered"]), (False, False))
        os.makedirs(os.path.join(self.t, "quickdock"), exist_ok=True)
        with open(os.path.join(self.t, "quickdock", "sysstats-lowered.json"), "w") as f:
            json.dump(["app-Busy-3.scope"], f)
        row = self.rows()["app-Busy-3.scope"]
        self.assertEqual((row["lower"], row["lowered"]), (False, True))

    def test_other_users_processes_are_skipped(self):
        self.add(130, self.unit("app-Mine-1.scope"), anon=5)
        self.add(131, self.unit("app-Mine-1.scope"), anon=500, uid=0)
        self.assertEqual(self.rows()["app-Mine-1.scope"]["ram"], 5 * MIB)

    def test_cpu_share_from_the_previous_call(self):
        u = self.unit("app-Busy-4.scope")
        self.add(140, u, anon=5, ticks=1000, start=777)
        self.assertEqual(self.rows()["app-Busy-4.scope"]["cpu"], 0)
        path = os.path.join(self.t, "quickdock", "sysstats-cpu.json")
        with open(path) as f:
            state = json.load(f)
        state["time"] = time.time() - 1.0
        with open(path, "w") as f:
            json.dump(state, f)
        tck = os.sysconf("SC_CLK_TCK")
        self.ticks(140, 1000 + 2 * tck, start=777)          # two CPUs' worth over 1 s, of 16
        self.assertAlmostEqual(self.rows()["app-Busy-4.scope"]["cpu"], 12.5, delta=1.0)

    def test_an_old_reading_counts_as_none(self):
        # the dropdown was closed for a while: the share since then isn't what the app does now
        u = self.unit("app-Busy-6.scope")
        self.add(145, u, anon=5, ticks=1000, start=777)
        self.helper("apps")
        path = os.path.join(self.t, "quickdock", "sysstats-cpu.json")
        with open(path) as f:
            state = json.load(f)
        state["time"] = time.time() - 60
        with open(path, "w") as f:
            json.dump(state, f)
        self.ticks(145, 1000 + 60 * os.sysconf("SC_CLK_TCK"), start=777)
        self.assertEqual(self.rows()["app-Busy-6.scope"]["cpu"], 0)

    def test_a_cpu_file_of_the_wrong_shape_is_ignored(self):
        self.add(146, self.unit("app-Busy-7.scope"), anon=5)
        os.makedirs(os.path.join(self.t, "quickdock"), exist_ok=True)
        for bad in ('{"time": "x"}', '{"procs": []}', '[]', '{"time": 1, "procs": {"146:500": "x"}}', "null"):
            with open(os.path.join(self.t, "quickdock", "sysstats-cpu.json"), "w") as f:
                f.write(bad)
            self.assertEqual(self.rows()["app-Busy-7.scope"]["cpu"], 0, bad)

    def test_a_new_process_with_a_reused_pid_starts_at_zero(self):
        u = self.unit("app-Busy-5.scope")
        self.add(150, u, anon=5, ticks=10, start=100)
        self.helper("apps")
        self.ticks(150, 5000, start=900)
        self.assertEqual(self.rows()["app-Busy-5.scope"]["cpu"], 0)

    def test_other_is_used_minus_rows(self):
        self.meminfo(1000 * 1024, 400 * 1024)
        self.add(160, self.unit("app-Big-1.scope"), anon=450)
        self.assertEqual(self.helper("apps")["other"]["ram"], 150 * MIB)
        self.add(161, self.unit("app-Big-1.scope"), anon=500)
        self.assertEqual(self.helper("apps")["other"]["ram"], 0)

    def test_rows_sorted_by_ram(self):
        self.add(170, self.unit("app-Small-1.scope"), anon=5)
        self.add(171, self.unit("app-Large-1.scope"), anon=50)
        self.assertEqual([r["id"] for r in self.helper("apps")["apps"]], ["app-Large-1.scope", "app-Small-1.scope"])

    def test_vanished_process_is_skipped(self):
        u = self.unit("app-Gone-1.scope")
        self.add(180, u, anon=5)
        os.makedirs(os.path.join(self.proc, "181"))              # listed, but its files are already gone
        self.add(182, u, anon=7)
        os.unlink(os.path.join(self.proc, "182", "cgroup"))      # exited between two reads
        self.assertEqual(self.rows()["app-Gone-1.scope"]["ram"], 5 * MIB)

    def test_kernel_threads_and_zombies_count_as_nothing(self):
        u = self.unit("app-Odd-1.scope")
        self.add(190, u, anon=40)
        with open(os.path.join(self.proc, "190", "status"), "w") as f:
            f.write("Name:\tzombie\nPPid:\t1\nUid:\t1000\t1000\t1000\t1000\n")   # no Rss lines
        self.add(191, u, anon=3)
        self.assertEqual(self.rows()["app-Odd-1.scope"]["ram"], 3 * MIB)

    def test_no_app_slice(self):
        os.rmdir(self.cg + APPS)
        self.add(210, APPS + "/app-Lost-1.scope", anon=5)
        out = self.helper("apps")
        self.assertEqual(out["apps"], [])
        self.assertEqual(out["other"]["ram"], 600 * MIB)


class Actions(Fake):
    def record(self):
        path = os.path.join(self.t, "quickdock", "sysstats-lowered.json")
        return json.load(open(path)) if os.path.exists(path) else []

    def test_close_stops_the_scopes(self):
        self.unit("app-Chat-5.scope")
        self.unit("run-p5-i4.scope")
        self.assertEqual(self.helper("close", "--", "app-Chat-5.scope", "run-p5-i4.scope"), {"ok": True})
        self.assertEqual(self.calls(), [["--user", "stop", "--no-block", "--", "app-Chat-5.scope", "run-p5-i4.scope"]])

    def test_close_refuses_services_slices_and_session(self):
        self.unit("syncer.service")
        self.unit("app-launcher.slice")
        self.unit("app-Ok-1.scope")
        for bad in ("syncer.service", "app-launcher.slice", "session-3.scope", "../x", "app-a/../../x-1.scope", "",
                    "app-*-1.scope", "run-*.scope", "app-Ok-1.scope\n", "app-Ok-[12].scope"):
            self.assertEqual(self.helper("close", "--", "app-Ok-1.scope", bad, check=False),
                             {"ok": False, "error": "refused"}, bad)
        self.assertEqual(self.helper("close", check=False), {"ok": False, "error": "refused"})
        self.assertEqual(self.calls(), [])

    def test_close_refuses_the_dock_own_scope(self):
        u = self.unit("app-ghostty-9.scope")
        self.assertEqual(self.helper("close", "--self", u, "--", "app-ghostty-9.scope", check=False),
                         {"ok": False, "error": "refused"})
        self.assertEqual(self.calls(), [])

    def test_close_of_a_unit_that_just_went_is_ok(self):
        self.unit("app-Here-1.scope")
        self.assertEqual(self.helper("close", "--", "app-Gone-1.scope"), {"ok": True})
        self.assertEqual(self.calls(), [])
        self.assertEqual(self.helper("close", "--", "app-Gone-1.scope", "app-Here-1.scope"), {"ok": True})
        self.assertEqual(self.calls(), [["--user", "stop", "--no-block", "--", "app-Here-1.scope"]])

    def test_lower_and_restore(self):
        u = self.unit("app-Busy-3.scope")
        self.add(10, u, anon=5)
        self.assertEqual(self.helper("lower", "--", "app-Busy-3.scope"), {"ok": True})
        self.assertEqual(self.calls(), [["--user", "set-property", "--runtime", "--", "app-Busy-3.scope", "CPUWeight=10"]])
        self.assertEqual(self.record(), ["app-Busy-3.scope"])
        row = self.rows()["app-Busy-3.scope"]
        self.assertEqual((row["lower"], row["lowered"]), (False, True))
        self.assertEqual(self.helper("restore", "--", "app-Busy-3.scope"), {"ok": True})
        self.assertEqual(self.calls()[-1], ["--user", "set-property", "--runtime", "--", "app-Busy-3.scope", "CPUWeight="])
        self.assertEqual(self.record(), [])

    def test_lower_refuses_a_scope_someone_else_lowered(self):
        self.unit("app-Busy-4.scope", weight=10)
        self.assertEqual(self.helper("lower", "--", "app-Busy-4.scope", check=False), {"ok": False, "error": "refused"})
        self.assertEqual(self.calls(), [])

    def test_restore_skips_a_second_instance_it_never_lowered(self):
        self.unit("app-Busy-8-1.scope")
        self.helper("lower", "--", "app-Busy-8-1.scope")
        self.unit("app-Busy-8-2.scope")              # started later, merged into the same row
        self.assertEqual(self.helper("restore", "--", "app-Busy-8-1.scope", "app-Busy-8-2.scope"), {"ok": True})
        self.assertEqual(self.calls()[-1], ["--user", "set-property", "--runtime", "--", "app-Busy-8-1.scope",
                                            "CPUWeight="])
        self.assertEqual(len(self.calls()), 2)
        self.assertEqual(self.record(), [])

    def test_restore_only_what_the_record_lists(self):
        self.unit("app-Busy-5.scope", weight=10)
        self.assertEqual(self.helper("restore", "--", "app-Busy-5.scope", check=False), {"ok": False, "error": "refused"})
        self.assertEqual(self.calls(), [])

    def test_systemctl_failure(self):
        self.unit("app-Stuck-1.scope")
        with open(os.path.join(self.t, "exit"), "w") as f:
            f.write("1")
        self.assertEqual(self.helper("close", "--", "app-Stuck-1.scope", check=False), {"ok": False, "error": "failed"})
        self.assertEqual(self.helper("lower", "--", "app-Stuck-1.scope", check=False), {"ok": False, "error": "failed"})
        self.assertEqual(self.record(), [])

    def test_records_of_gone_scopes_are_dropped(self):
        self.unit("app-Busy-6.scope")
        self.helper("lower", "--", "app-Busy-6.scope")
        os.unlink(os.path.join(self.cg + APPS, "app-Busy-6.scope", "cpu.weight"))
        os.rmdir(os.path.join(self.cg + APPS, "app-Busy-6.scope"))
        self.helper("apps")
        self.assertEqual(self.record(), [])


if __name__ == "__main__":
    unittest.main()
