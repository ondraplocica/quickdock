# Terminal: a command line in a dropdown

## Why

The user wants to run short one-off commands (`ip a`, `df -h`, `systemctl --user status …`) from the bar without
opening a terminal window. Saved commands already live in the Notes widget's Commands view; this is for whatever they
type on the spot.

## Goals

- A `terminal` tile (an icon) opens a dropdown with the cursor in an input line. Enter runs the command; its output
  shows underneath.
- The dropdown grows with the output up to a height cap, then scrolls. It keeps the last 1,000 lines.
- ↑ / ↓ step through earlier commands. Ctrl+C or Stop ends the running command and everything it started.
- A Terminal button opens the typed command, unrun, in a real terminal, for what needs one (`sudo`, `vim`, `ssh`).
- `quickshell ipc -p <dock> call dock toggle terminal` opens it, for a Hyprland key.

## Non-goals

- A terminal emulator: no TTY, no full-screen or interactive programs, no colours, no tab completion.
- A `cd` that carries over to the next command. Every command starts in `$HOME`.

## Anti-goals (fail even if it works)

- A typed command shows up in the journal, in `ps`, or in any argv (it may hold a token).
- A command waits forever for keyboard input.
- Stop leaves part of a pipeline running.
- An app started from it (`firefox &`) dies when the dock restarts.

## Approaches

1. Launch a real terminal (Ghostty or Kitty) as a dropdown, the way the Proton Pass dropdown works. Full terminal, but
   a separate app and window. The user picked the in-dock version instead.
2. **Chosen:** run each command in a `Process` from the dock and show its output in the dropdown. It opens instantly
   and matches the dock; it can't run interactive programs, and the Terminal button covers those.

## Design

- **Files:** `widgets/terminal/{manifest.json, Widget.qml, terminal.js, terminal.py}`.
- **Running:** `Process` with `command: Dock.scoped(["python3", "-I", "<dir>/terminal.py", "run"])`,
  `workingDirectory` `$HOME`, environment `TERM=dumb`, `NO_COLOR=1`. The command goes on stdin, which then closes.
  `terminal.py run` reads it and starts `bash -c 'c=$(cat); exec </dev/null; eval "$c"'` in a new process group, the
  command on that bash's stdin, its stdout and stderr on one pipe. It copies the pipe to its own stdout until bash
  exits, then copies what is left and exits with bash's status (128 + N for a signal). If anything the command started
  in the background (`firefox &`) still holds the pipe, a forked child keeps reading and dropping it until they close
  it: when the dock stops reading, such an app is never killed by SIGPIPE. A write to the dock that fails (the dock
  restarted) switches to dropping, and the command runs on. On TERM or INT it sends TERM to the whole group, then KILL
  after 2 s if any of it is left. Stop sets the `Process` to not running, which sends TERM.
  My call: a Python runner instead of a bash script. A bash wrapper (tried by hand) passes exit codes and stops a
  pipeline, but the dock closes its end of the pipe when the command ends, and a background app would then die on its
  next write.
- **Shell:** plain `bash -c` semantics, not a login shell. My call: on this machine `bash -l` sources `~/.bashrc`,
  which prints a `bind` warning into every output and starts fzf, zoxide, starship and atuin on each run. The dock's
  environment already carries the session's PATH. Aliases from `~/.bashrc` don't apply (`ls` is plain `ls`).
- **Output:** read line by line. `terminal.js` strips ANSI escape codes, cuts lines longer than 4,000 characters and
  keeps the last 1,000 lines. Output text is selectable. Font: `monospace`.
- **Status:** a non-zero exit shows `exit N` in `Theme.bad`. Stop shows `Stopped`. Success shows nothing.
- **While running:** Enter does nothing until the command ends or is stopped. Closing the dropdown leaves it running;
  the output is there when it reopens. The tile is tinted with `Theme.accent` while a command runs.
- **Keys:** Enter runs, ↑ / ↓ history, Ctrl+C stops, Ctrl+L clears the output, Esc closes.
- **History:** `terminal.py history` reads and `terminal.py add` (command as JSON on stdin) writes
  `~/.local/share/quickdock/terminal-history`, mode 0600. It keeps the last 100, drops a repeat of the previous entry,
  and doesn't save commands that start with a space.
- **Terminal button:** reuses the Notes helper: `python3 -I <Dock.repoDir>/widgets/notes/lists.py stage` with
  `{command, terminal}` on stdin, then `Dock.launch(argv, $HOME)`, and the dropdown closes so its focus grab doesn't
  keep the keys from the terminal. Errors: `No terminal found`, `Couldn't open a terminal`. My call: calling Notes'
  helper by path is simpler than moving the staging code into `scripts/`.
- **Option:** `terminal` (string, placeholder `ghostty -e`), as in Notes.
- **Size:** 560 wide. The input row only while there is no output; then input plus output up to 360 px of output.

## Left to the builder

Exact paddings and colours within `Theme`, and the layout of the Stop / Terminal buttons in the input row.

## Testing

Node tests for `terminal.js`, pytest for `terminal.py`, and a VM script (`tests/vm/terminal.sh`) that opens the
dropdown, runs a command, checks the output and a Stop, and takes screenshots. Never on the desktop.
