#!/bin/bash
# install.sh install | uninstall | enable-cleanup | disable-cleanup
#
#   install          copy crontab, cygcron-run, cygtmpclean to $PREFIX/bin (default /usr/local) and
#                    put a commented cygtmpclean.conf in /etc if there is none.  Registers nothing.
#   enable-cleanup   add the daily cygtmpclean job to YOUR crontab (creates the Task Scheduler task)
#   disable-cleanup  remove that job again (leaves any other crontab entries alone)
#   uninstall        remove what install put there (run disable-cleanup first; `crontab -r` removes
#                    every cron-created task)
#
# Never overwrites /etc/cygtmpclean.conf.  PREFIX= and ETC= can redirect the destinations (testing).
set -u
here=$(cd "$(dirname "$0")" && pwd)
prefix=${PREFIX:-/usr/local}
etc=${ETC:-/etc}
bin=$prefix/bin
marker='# cygtmpclean (managed by cygcron/install.sh)'
entry='30 3 * * * '$bin'/cygtmpclean'

case ${1:-} in
install)
    mkdir -p "$bin" "$etc" || exit 1
    for f in crontab cygcron-run cygtmpclean; do
        install -m 755 "$here/$f" "$bin/$f" && echo "  $bin/$f"
    done
    if [ -e "$etc/cygtmpclean.conf" ]; then echo "  $etc/cygtmpclean.conf exists, kept"
    else install -m 644 "$here/cygtmpclean.conf" "$etc/cygtmpclean.conf" && echo "  $etc/cygtmpclean.conf"; fi
    echo "Installed.  Try:  cygtmpclean -n | less      then:  $0 enable-cleanup"
    ;;
enable-cleanup)
    [ -x "$bin/crontab" ] || { echo "run '$0 install' first" >&2; exit 1; }
    cur=$("$bin/crontab" -l 2>/dev/null)
    case $cur in *"$marker"*) echo "already enabled"; exit 0;; esac
    { [ -n "$cur" ] && printf '%s\n' "$cur"; printf '%s\n%s\n' "$marker" "$entry"; } | "$bin/crontab" - || exit 1
    ;;
disable-cleanup)
    cur=$("$bin/crontab" -l 2>/dev/null) || { echo "no crontab"; exit 0; }
    new=$(printf '%s\n' "$cur" | grep -vxF -e "$marker" -e "$entry")
    if [ -n "$new" ]; then printf '%s\n' "$new" | "$bin/crontab" -; else "$bin/crontab" -r; fi
    ;;
uninstall)
    for f in crontab cygcron-run cygtmpclean; do rm -f -- "$bin/$f" && echo "  removed $bin/$f"; done
    echo "  kept $etc/cygtmpclean.conf, /var/spool/cron, /var/log/cygcron.log (delete by hand if unwanted)"
    ;;
*)
    sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
    ;;
esac
