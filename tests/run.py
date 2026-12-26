#!/usr/bin/env python3
"""Runs the Python tests (tests/py) and the JavaScript tests (tests/js), side by side on most CPU cores.

    tests/run.py                 everything
    tests/run.py notes History   only the Python tests whose id contains one of the words

Prints the output of what failed and one line per part. Exits 1 if anything failed. The Python tests mostly wait for the
helpers they start, and each has a temp folder of its own, so they run one per process slot.
`python3 -m unittest discover -s tests/py` runs the same tests one after another.
"""
import glob, io, multiprocessing, os, subprocess, sys, time, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
PY = os.path.join(HERE, "py")


def ids(suite):
    for t in suite:
        if isinstance(t, unittest.TestSuite):
            yield from ids(t)
        else:
            yield t.id()


def run(name):
    out = io.StringIO()
    r = unittest.TextTestRunner(stream=out, verbosity=0).run(unittest.defaultTestLoader.loadTestsFromName(name))
    return name, r.wasSuccessful() and r.testsRun == 1, len(r.skipped), out.getvalue()


def main(words):
    start = time.monotonic()
    js = None
    if not words:
        js = subprocess.Popen(["node", "--test", *sorted(glob.glob(os.path.join(HERE, "js", "*.test.mjs")))],
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    sys.path.insert(0, PY)
    # a file that doesn't import turns into one failing test, unittest.loader._FailedTest.<file>: import it again to show why
    names = [n for n in ids(unittest.defaultTestLoader.discover(PY)) if not words or any(w in n for w in words)]
    names = [n.replace("unittest.loader._FailedTest.", "") for n in names]
    names.reverse()   # the slowest ones are in the last file: start them first
    again, skipped = [], 0
    with multiprocessing.get_context("fork").Pool(max(2, os.cpu_count() * 3 // 4)) as pool:
        for name, ok, skip, _ in pool.imap_unordered(run, names):
            skipped += skip
            if not ok:
                again.append(name)
        # A few tests measure time and can fail on a busy machine, so what failed gets one more try, alone
        if js:
            js_out = js.communicate()[0]
        failed = 0
        for name in again:
            _, ok, _, out = pool.apply(run, (name,))
            failed += not ok
            print(f"passed alone, failed among the others: {name}" if ok else out)
    print(f"python: {len(names)} tests, {failed} failed, {skipped} skipped, {time.monotonic() - start:.1f} s")
    if js:
        if js.returncode:
            print(js_out)
        print(f"js: {'failed' if js.returncode else 'ok'}, {time.monotonic() - start:.1f} s")
    return 1 if failed or not names or (js and js.returncode) else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
