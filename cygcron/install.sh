#!/bin/bash
# install.sh install | uninstall | enable-cleanup | disable-cleanup | enable-wincleanup | disable-wincleanup
#
#   install            copy crontab, cygcron-run, cygtmpclean to $PREFIX/bin (default /usr/local) and
#                      put a commented cygtmpclean.conf in /etc if there is none.  Registers nothing.
#   enable-cleanup     add the daily Cygwin housekeeping job to YOUR crontab (creates a Task Scheduler task)
#   enable-wincleanup  add the weekly job for Windows' own %LOCALAPPDATA%\Temp and CrashDumps
#   disable-*          remove that job again (other crontab entries are left alone)
#   uninstall          remove what install put there (run the disable-* first; `crontab -r` removes
#                      every cron-created task)
#
# Never overwrites /etc/cygtmpclean.conf.  PREFIX= and ETC= can redirect the destinations (testing).
set -u
here=$(cd "$(dirname "$0")" && pwd)
prefix=${PREFIX:-/usr/local}
etc=${ETC:-/etc}
bin=$prefix/bin

# job NAME -> sets marker and entry
job() {
    case $1 in
    cleanup)    marker='# cygtmpclean (managed by cygcron/install.sh)'
                entry="30 3 * * * $bin/cygtmpclean";;
    wincleanup) marker='# cygtmpclean win: Windows temp + crash dumps, weekly (managed by cygcron/install.sh)'
                entry="45 3 * * 0 $bin/cygtmpclean --only win";;
    esac
}

enable() {
    job "$1"
    [ -x "$bin/crontab" ] || { echo "run '$0 install' first" >&2; exit 1; }
    cur=$("$bin/crontab" -l 2>/dev/null)
    case $cur in *"$marker"*) echo "already enabled"; return 0;; esac
    { [ -n "$cur" ] && printf '%s\n' "$cur"; printf '%s\n%s\n' "$marker" "$entry"; } | "$bin/crontab" - || exit 1
}

disable() {
    job "$1"
    cur=$("$bin/crontab" -l 2>/dev/null) || { echo "no crontab"; return 0; }
    new=$(printf '%s\n' "$cur" | grep -vxF -e "$marker" -e "$entry")
    if [ -n "$new" ]; then printf '%s\n' "$new" | "$bin/crontab" -; else "$bin/crontab" -r; fi
}

case ${1:-} in
install)
    mkdir -p "$bin" "$etc" || exit 1
    for f in crontab cygcron-run cygtmpclean; do
        install -m 755 "$here/$f" "$bin/$f" && echo "  $bin/$f"
    done
    if [ -e "$etc/cygtmpclean.conf" ]; then echo "  $etc/cygtmpclean.conf exists, kept"
    else install -m 644 "$here/cygtmpclean.conf" "$etc/cygtmpclean.conf" && echo "  $etc/cygtmpclean.conf"; fi
    echo "Installed.  Try:  cygtmpclean -n | less    (and: cygtmpclean -n -v --only win | less)"
    echo "Then:  $0 enable-cleanup   and/or   $0 enable-wincleanup"
    ;;
enable-cleanup)     enable cleanup;;
enable-wincleanup)  enable wincleanup;;
disable-cleanup)    disable cleanup;;
disable-wincleanup) disable wincleanup;;
uninstall)
    for f in crontab cygcron-run cygtmpclean; do rm -f -- "$bin/$f" && echo "  removed $bin/$f"; done
    echo "  kept $etc/cygtmpclean.conf, /var/spool/cron, /var/log/cygcron.log (delete by hand if unwanted)"
    ;;
*)
    sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
    ;;
esac
