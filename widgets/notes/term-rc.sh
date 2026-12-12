# The notes widget's Terminal button runs: <terminal> bash --rcfile <this file> -i -s <file>
# <file> (mode 0600, made by `lists.py stage`) holds the command. It is read and removed here, so the command never
# shows in a command line (the journal logs a scope's command line, ps shows it).
# The command is typed in at the first prompt, not run. The shell sends the terminal a status report request (\e[5n);
# the terminal answers \e[0n as if it were typed, which readline reads once the first prompt is up. A bind -x on that
# answer puts the command on the line and then removes itself. Enter runs it like any typed command, with the aliases
# and functions of ~/.bashrc, and the shell stays open afterwards.
# The file goes first: a ~/.bashrc that hands over to another program (exec tmux) never comes back here.
__qd_cmd=
if [ -n "${1-}" ] && [ -f "$1" ]; then
    __qd_cmd=$(<"$1")
    rm -f -- "$1"
fi
[ -f ~/.bashrc ] && . ~/.bashrc
if [ -n "$__qd_cmd" ]; then
    __qd_put() {
        READLINE_LINE=$__qd_cmd
        READLINE_POINT=${#READLINE_LINE}
        bind -r '\e[0n'
        unset -f __qd_put
        unset __qd_cmd
    }
    bind -x '"\e[0n": __qd_put'
    printf '\e[5n'
else
    unset __qd_cmd
fi
set --
