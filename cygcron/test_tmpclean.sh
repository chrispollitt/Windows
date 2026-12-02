#!/bin/bash
# Sandbox test for cygtmpclean.  Builds a fake filesystem under a temp dir (CYGTMPCLEAN_ROOT) and
# fakes the clock (CYGTMPCLEAN_NOW) so "old" and "new" files can be made without waiting.
# Nothing outside the sandbox is touched.
set -u
here=$(cd "$(dirname "$0")" && pwd)
clean="$here/cygtmpclean"
S=$(mktemp -d /tmp/cygtmpclean-test.XXXXXX)
trap 'chmod -R u+rwx "$S" 2>/dev/null; rm -rf "$S"' EXIT
fail=0
t() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=$((fail+1)); fi; }

real=$(date +%s)
NOW=$((real + 31*86400))          # the pretend clock: 31 days from now (ctime of fresh files stays "now")
young=$((NOW - 86400))            # "a day ago" on the pretend clock
touch_at() { touch -d "@$1" "$2"; }
export HOME=/home/chris CYGTMPCLEAN_ROOT=$S CYGTMPCLEAN_NOW=$NOW

mkdir -p $S/tmp/olddir $S/tmp/mixdir $S/tmp/.X11-unix $S/tmp/keepdir $S/var/tmp $S/var/log/sub \
         $S/var/run $S/var/cache/man $S/home/chris $S/var/lib/cygtmpclean
cd $S
echo x > tmp/old.txt;            touch_at $((real-40*86400)) tmp/old.txt
echo x > tmp/new.txt;            touch_at $young tmp/new.txt
echo x > tmp/olddir/a;           touch_at $((real-40*86400)) tmp/olddir/a; touch_at $((real-40*86400)) tmp/olddir
echo x > tmp/mixdir/old;         touch_at $((real-40*86400)) tmp/mixdir/old
echo x > tmp/mixdir/new;         touch_at $young tmp/mixdir/new
echo x > tmp/.X11-unix/X0;       touch_at $((real-40*86400)) tmp/.X11-unix/X0
ln -s /nonexistent tmp/oldlink
echo x > var/tmp/old20;          touch_at $((NOW-20*86400)) var/tmp/old20       # 20d old: kept (limit 30d)
echo x > var/tmp/old40;          touch_at $((real-40*86400)) var/tmp/old40
echo x > var/cache/man/page.gz;  touch_at $((real-40*86400)) var/cache/man/page.gz
echo x > home/chris/old.stackdump; touch_at $((real-40*86400)) home/chris/old.stackdump
echo x > home/chris/new.stackdump; touch_at $young home/chris/new.stackdump
echo x > home/chris/precious.txt;  touch_at $((real-400*86400)) home/chris/precious.txt
echo 99999 > var/run/dead.pid;   touch_at $((real-40*86400)) var/run/dead.pid
echo $$ > var/run/live.pid;      touch_at $((real-40*86400)) var/run/live.pid
echo 99998 > tmp/.X7-lock;       mkdir -p tmp/.X11-unix; echo s > tmp/.X11-unix/X7
head -c 11000000 /dev/zero | tr '\0' 'a' > var/log/big.log
echo line > var/log/static.log;  touch_at $young var/log/static.log
echo x > var/log/wtmp
echo x > var/log/big.log.1.gz.keep

H=/home/chris
echo "--- dry run"
out=$("$clean" -c /nonexistent -n 2>&1)
echo "$out" | tail -3
t "dry run removes nothing"        '[ -e tmp/old.txt ] && [ -e var/tmp/old40 ] && [ -e var/run/dead.pid ] && [ -e var/log/big.log ]'
t "dry run reports work"           'echo "$out" | grep -q "would remove"'

echo "--- real run"
"$clean" -c /nonexistent 2>&1
t "old /tmp file removed"          '[ ! -e tmp/old.txt ]'
t "new /tmp file kept"             '[ -e tmp/new.txt ]'
t "old empty dir removed"          '[ ! -e tmp/olddir ]'
t "dir with a young file kept"     '[ -e tmp/mixdir/new ] && [ ! -e tmp/mixdir/old ]'
t "X11 socket dir untouched"       '[ -e tmp/.X11-unix/X0 ]'
t "dangling old symlink removed"   '[ ! -L tmp/oldlink ]'
t "/var/tmp 30d rule (20d kept)"   '[ -e var/tmp/old20 ] && [ ! -e var/tmp/old40 ]'
t "/tmp itself kept"               '[ -d tmp ] && [ -d var/tmp ]'
t "man cache pruned"               '[ ! -e var/cache/man/page.gz ]'
t "old stackdump removed"          '[ ! -e home/chris/old.stackdump ]'
t "young stackdump kept"           '[ -e home/chris/new.stackdump ]'
t "ordinary old home file kept"    '[ -e home/chris/precious.txt ]'
t "dead pid file removed"          '[ ! -e var/run/dead.pid ]'
t "live pid file kept"             '[ -e var/run/live.pid ]'
t "stale X lock + socket removed"  '[ ! -e tmp/.X7-lock ] && [ ! -e tmp/.X11-unix/X7 ]'
t "big log rotated + gzipped"      '[ -e var/log/big.log.1.gz ] && [ ! -e var/log/big.log.1 ] && [ ! -s var/log/big.log ]'
t "rotated log is valid gzip"      'gzip -t var/log/big.log.1.gz'
t "small young log not rotated"    '[ ! -e var/log/static.log.1.gz ] && [ -s var/log/static.log ]'
t "wtmp excluded from rotation"    '[ ! -e var/log/wtmp.1.gz ]'
t "summary line logged"            'grep -q "removed" var/log/cygtmpclean.log'
t "state file written"             '[ -s var/lib/cygtmpclean/state.json ]'

echo "--- a week later: a changed log is rotated by schedule; archives shift"
NOW2=$((NOW + 8*86400)); export CYGTMPCLEAN_NOW=$NOW2
echo more >> var/log/static.log; touch_at $((NOW2 - 3600)) var/log/static.log
echo fresh > var/log/big.log;    touch_at $((NOW2 - 3600)) var/log/big.log
"$clean" -c /nonexistent --only log 2>&1
t "weekly rotation of changed log" '[ -e var/log/static.log.1.gz ]'
t "second rotation shifts archive" '[ -e var/log/big.log.1.gz ] && [ -e var/log/big.log.2.gz ]'

echo "--- refuses roots outside the allow-list"
printf '[tmp]\npaths = /home/chris:1d /etc:1d\n' > etc.conf
"$clean" -c /etc.conf --only tmp 2>&1 | grep -c refusing | grep -q 2 && echo "ok    refuses /home and /etc" || { echo "FAIL  allow-list"; fail=$((fail+1)); }
t "home file still there"          '[ -e home/chris/precious.txt ]'

echo "--- win module: Windows env vars pointed at a sandbox profile (the real %TEMP% is never involved)"
W=$S/winprof; T=$W/AppData/Local/Temp; D=$W/AppData/Local/CrashDumps
mkdir -p $T/olddir $T/mixdir $T/_MEI12345 $T/claude $T/Low $D $S/other
old=$((real-40*86400))
for f in $T/old.tmp $T/inuse.tmp $T/olddir/a $T/mixdir/old $T/_MEI12345/x $T/claude/y $D/old.dmp $D/old.txt $S/other/old.tmp; do
    echo x > $f; touch_at $old $f; done
touch_at $old $T/olddir
young=$((CYGTMPCLEAN_NOW - 86400))       # (the clock was moved on by the log test above)
echo x > $T/young.tmp; touch_at $young $T/young.tmp
echo x > $T/mixdir/new; touch_at $young $T/mixdir/new
echo x > $D/young.dmp; touch_at $young $D/young.dmp
printf '[general]\nlog=%s/win.log\nstate=%s/win.state\n' $S $S > $S/win.conf
export USERPROFILE=$(cygpath -w $W) LOCALAPPDATA=$(cygpath -w $W/AppData/Local) TEMP=$(cygpath -w $T)
exec 3< $T/inuse.tmp                       # hold a file open, as an application would
w() { env -u CYGTMPCLEAN_ROOT "$clean" -c $S/win.conf --only win "$@" 2>&1; }
w -n | tail -1
t "win dry run removes nothing"    '[ -e $T/old.tmp ] && [ -e $D/old.dmp ]'
w
t "old temp file removed"          '[ ! -e $T/old.tmp ]'
t "young temp file kept"           '[ -e $T/young.tmp ]'
t "file held open is kept"         '[ -e $T/inuse.tmp ]'
t "old empty dir removed"          '[ ! -e $T/olddir ]'
t "dir with young file kept"       '[ -e $T/mixdir/new ] && [ ! -e $T/mixdir/old ]'
t "_MEI*, claude, Low excluded"    '[ -e $T/_MEI12345/x ] && [ -e $T/claude/y ] && [ -d $T/Low ]'
t "only *.dmp in CrashDumps"       '[ ! -e $D/old.dmp ] && [ -e $D/old.txt ] && [ -e $D/young.dmp ]'
exec 3<&-
w >/dev/null; t "file removed once closed"  '[ ! -e $T/inuse.tmp ]'
echo x > $T/old2.tmp; touch_at $old $T/old2.tmp
cp $S/win.conf $S/win-bad.conf; printf '[win]\npaths = %%USERPROFILE%%/../other:1d /tmp:1d\n' >> $S/win-bad.conf
out=$(env -u CYGTMPCLEAN_ROOT "$clean" -c $S/win-bad.conf --only win 2>&1); echo "$out" | head -3
t "roots outside the allow-list refused" 'echo "$out" | grep -c "refusing root" | grep -q 2 && [ -e $S/other/old.tmp ]'
head -c 3000000 /dev/zero > $T/big.tmp; touch_at $old $T/big.tmp; echo x > $T/old3.tmp; touch_at $old $T/old3.tmp
sed -i '$a [win]\nmax_remove_mib=1' $S/win.conf
out=$(w); echo "$out" | head -2
t "removal limit stops deleting"   'echo "$out" | grep -q "limit" && [ -e $T/big.tmp ]'

echo
[ $fail -eq 0 ] && echo "all tests passed" || { echo "$fail failure(s)"; exit 1; }
