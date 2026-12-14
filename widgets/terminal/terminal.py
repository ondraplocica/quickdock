#!/usr/bin/env python3
"""The terminal widget's helper. The dock runs it with python3 -I.

  terminal.py run       stdin: the command, to EOF       stdout: its output (stdout and stderr together)
                        exit status: the command's, 128 + N for a signal
  terminal.py history   -> {"ok": true, "items": [command, ...]}   oldest first
  terminal.py add       stdin {"command"} -> {"ok": true}
Errors: {"ok": false, "error": "usage" | "io"}, exit 0.

run: the command never goes in an argv (the journal logs a scope's command line, ps shows it, and it may hold a token):
a bash reads it on stdin, then runs it with stdin from /dev/null, so a command that reads input fails at once instead of
waiting. The command runs in a process group of its own; TERM or INT (the dock's Stop) sends TERM to that whole group,
and KILL 2 s later if any of it is left.
The dock closes its end of the output pipe as soon as the command ends. Anything the command left running in the
background (`firefox &`) holds the pipe this helper reads, never the dock's: when bash has ended and something still
holds it, a forked child keeps reading and drops what comes, until they close it. So such an app never dies of SIGPIPE.
Output that doesn't end in a newline gets one, as the dock reads it by lines.
The same goes for a dock that restarts while the command runs: writes to the dock fail, the output is dropped and the
command runs on (it is in its own systemd scope, Dock.scoped).

history / add: one JSON string per line in $QUICKDOCK_TERMINAL_HISTORY or ~/.local/share/quickdock/terminal-history,
mode 0600, the last HISTORY_MAX. A command that starts with a space is not saved (as bash's ignorespace), nor one equal
to the last.
"""
import fcntl, json, os, select, signal, subprocess, sys, tempfile, time
from typing import NoReturn

HISTORY_MAX = 100
KILL_AFTER = 2.0
# a line longer than this gets a newline: the dock reads by lines, and a stream with none (cat /dev/zero) would
# otherwise pile up in its memory
LINE_BYTES = 4096
RUNNER = 'c=$(cat); exec </dev/null; eval "$c"'


def out(obj) -> NoReturn:
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()
    sys.exit(0)


# ---------------------------------------------------------------- run

def cmd_run():
    command = sys.stdin.buffer.read()
    r, w = os.pipe()
    try:
        child = subprocess.Popen(["bash", "-c", RUNNER], stdin=subprocess.PIPE, stdout=w, stderr=w, process_group=0)
    except OSError as e:
        os.write(2, ("terminal: %s\n" % e).encode())
        sys.exit(127)
    os.close(w)
    pgid = child.pid
    # last: the last byte forwarded, so the output can end in a newline (the dock reads it by lines)
    # run: bytes since the last newline
    state = {"kill_at": None, "dropping": False, "last": b"\n", "run": 0}

    def group_alive():
        try:
            os.killpg(pgid, 0)
            return True
        except OSError:
            return False

    def stop(*_):
        if state["kill_at"] is None:
            state["kill_at"] = time.monotonic() + KILL_AFTER
        try:
            os.killpg(pgid, signal.SIGTERM)
        except OSError:
            pass

    def kill_if_due():
        if state["kill_at"] is not None and time.monotonic() >= state["kill_at"] and group_alive():
            try:
                os.killpg(pgid, signal.SIGKILL)
            except OSError:
                pass

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    try:
        assert child.stdin is not None
        child.stdin.write(command)
        child.stdin.close()
    except OSError:
        pass

    def chop(data):
        parts = data.split(b"\n")
        res = []
        for i, p in enumerate(parts):
            while state["run"] + len(p) > LINE_BYTES:
                take = LINE_BYTES - state["run"]
                res.append(p[:take] + b"\n")
                p = p[take:]
                state["run"] = 0
            res.append(p)
            state["run"] += len(p)
            if i < len(parts) - 1:
                res.append(b"\n")
                state["run"] = 0
        return b"".join(res)

    def forward(data):
        if state["dropping"]:
            return
        data = chop(data)
        if not data:
            return
        state["last"] = data[-1:]
        try:
            view = memoryview(data)
            while view:
                n = os.write(1, view)
                view = view[n:]
        except OSError:
            # the dock is gone (restarted): keep the command running, drop its output
            state["dropping"] = True

    eof = False
    while child.poll() is None:
        kill_if_due()
        ready, _, _ = select.select([r], [], [], 0.1)
        if ready:
            data = os.read(r, 65536)
            if data:
                forward(data)
            else:
                eof = True
                break
    # the pipe can close before bash ends (exec >/dev/null): Stop's KILL must still come
    while child.poll() is None:
        kill_if_due()
        time.sleep(0.05)
    status = child.returncode

    # bash has ended: what it wrote is in the pipe now; a background app may still hold it
    fcntl.fcntl(r, fcntl.F_SETFL, fcntl.fcntl(r, fcntl.F_GETFL) | os.O_NONBLOCK)
    end = time.monotonic() + 0.2
    while not eof and time.monotonic() < end:
        try:
            data = os.read(r, 65536)
        except BlockingIOError:
            break
        if not data:
            eof = True
            break
        forward(data)

    # Stop: the rest of the group gets KILL too, if it outlives the TERM
    while state["kill_at"] is not None and group_alive():
        kill_if_due()
        if time.monotonic() >= state["kill_at"]:
            break
        time.sleep(0.05)

    if state["last"] != b"\n":
        forward(b"\n")
    if not eof:
        if os.fork() == 0:
            # the reader that stays: it doesn't hold the dock's pipe, and ends when the last writer closes
            try:
                os.close(1)
                os.close(2)
                fcntl.fcntl(r, fcntl.F_SETFL, fcntl.fcntl(r, fcntl.F_GETFL) & ~os.O_NONBLOCK)
                while os.read(r, 65536):
                    pass
            finally:
                os._exit(0)
    sys.exit(128 - status if status < 0 else status)


# ---------------------------------------------------------------- history

def history_path():
    p = os.environ.get("QUICKDOCK_TERMINAL_HISTORY", "")
    return p if p else os.path.join(os.path.expanduser("~"), ".local", "share", "quickdock", "terminal-history")


def read_history(path):
    items = []
    try:
        with open(path, encoding="utf-8") as f:
            for line in f:
                try:
                    v = json.loads(line)
                except ValueError:
                    continue
                if isinstance(v, str):
                    items.append(v)
    except FileNotFoundError:
        pass
    return items


def cmd_history():
    try:
        out({"ok": True, "items": read_history(history_path())[-HISTORY_MAX:]})
    except (OSError, UnicodeDecodeError):
        out({"ok": False, "error": "io"})


def cmd_add():
    try:
        req = json.loads(sys.stdin.readline() or "null")
    except ValueError:
        out({"ok": False, "error": "usage"})
    command = req.get("command") if isinstance(req, dict) else None
    if not isinstance(command, str):
        out({"ok": False, "error": "usage"})
    if command.strip() == "" or command[0].isspace():
        out({"ok": True})
    path = history_path()
    try:
        folder = os.path.dirname(path)
        if not os.path.isdir(folder):
            os.makedirs(folder, mode=0o700)
        items = read_history(path)
        if items and items[-1] == command:
            out({"ok": True})
        items = (items + [command])[-HISTORY_MAX:]
        fd, tmp = tempfile.mkstemp(dir=folder, prefix=".terminal-history-")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                f.write("".join(json.dumps(i) + "\n" for i in items))
            os.replace(tmp, path)
        except BaseException:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
    except (OSError, UnicodeDecodeError):
        out({"ok": False, "error": "io"})
    out({"ok": True})


def main():
    cmds = {"run": cmd_run, "history": cmd_history, "add": cmd_add}
    if len(sys.argv) != 2 or sys.argv[1] not in cmds:
        out({"ok": False, "error": "usage"})
    cmds[sys.argv[1]]()


if __name__ == "__main__":
    main()
