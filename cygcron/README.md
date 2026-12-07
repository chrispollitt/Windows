# cygcron

Two things for Cygwin, which has no working cron out of the box:

1. **`crontab`** – a cron-compatible `crontab(1)` that turns your crontab into **Windows Task
   Scheduler** tasks. No daemon, no service; Task Scheduler does the timing.
2. **`cygtmpclean`** – the housekeeping a Linux distro does for you (tmp cleaning, log rotation,
   stale pid files, …), meant to run from that crontab.

## Install

```sh
./install.sh install            # copies crontab, cygcron-run, cygtmpclean to /usr/local/bin
cygtmpclean -n | less           # look at what it would delete first
./install.sh enable-cleanup     # adds "30 3 * * * /usr/local/bin/cygtmpclean" to your crontab
```

`install.sh` never overwrites `/etc/cygtmpclean.conf`; `disable-cleanup` / `uninstall` undo it.
Everything is Python 3 (Cygwin's `python3`).

## crontab

```
crontab FILE | -      install        crontab -l   list      crontab -e   edit ($VISUAL/$EDITOR)
crontab -r [-i]       remove         crontab -T FILE       syntax check
crontab -s            show tasks, next/last run, last result
crontab --sync        re-create the tasks from the stored crontab
crontab --dry-run FILE [-v]         show what would be registered (-v: the task XML)
```

Normal Vixie syntax: 5 fields (lists, ranges, steps, month/day names, `7` = Sunday), `@hourly @daily
@weekly @monthly @yearly @reboot`, `NAME=value` lines, `%` = newline/stdin, `#` comments. Day-of-month
and day-of-week both restricted means OR, as in cron.

### How it works

* `crontab FILE` parses the file, keeps it in `/var/spool/cron/crontabs/<user>`, and registers one
  task per entry under the task folder **`\Cygcron\<user>\`** (visible in `taskschd.msc`). Tasks that
  no longer match are deleted, unchanged ones are left alone (task name = hash of the entry).
* The cron schedule is translated into native triggers, not a "tick every minute" loop. Runs of
  evenly spaced times become one trigger with repetition (`*/5`, `0,30 9-17`, `0 */2` are each a
  single trigger); `*/7`-style schedules that restart every hour become one trigger per hour. A task
  is limited to 40 triggers, so big schedules are split over several tasks. Verified against a
  reference cron simulator and Task Scheduler's own "next run" (`test_cygcron.py --live`).
* When a task fires it runs `ptyw.exe python3 cygcron-run <user> <jobid>`. `ptyw.exe` (`C:\Windows\ptyw.exe`)
  runs a console program on a hidden pseudo console, waits for it and passes on its exit code, so no
  window flashes. Without `ptyw.exe` on the PATH the task runs python directly and a console window flashes. `cygcron-run` reads the job from
  `/var/spool/cron/jobs/<user>/<jobid>.json` (the command never goes through Windows quoting).
* Job environment is cron's: `HOME LOGNAME USER` from passwd, `SHELL=/bin/sh`, `PATH` =
  `/usr/local/bin:/usr/bin:/bin` plus the Windows PATH; the crontab's own `NAME=value` lines override
  (a `PATH=` line replaces it entirely). cwd is `$HOME`.
* Output and exit status go to `/var/log/cygcron.log`. `MAILTO=""` discards output, `MAILTO=addr`
  mails it with `sendmail` (falls back to the log). Vixie cron mails the user by default; there is
  normally no working MTA on Cygwin, so unset means "log".

### Settings (put them in the crontab; they apply to the lines below, like any `NAME=value`)

| Setting | Default | Meaning |
|---|---|---|
| `CYGCRON_ELEVATE=yes` | no | run the job **elevated** (Task Scheduler "highest privileges", no UAC prompt) |
| `CYGCRON_CATCHUP=yes` | yes | if the machine was off/asleep at the scheduled time, run once when it is back (anacron-like) |
| `CYGCRON_WAKE=yes` | no | wake the machine from sleep to run the job |

### Elevated jobs

```
CYGCRON_ELEVATE=yes
0 4 * * *  /usr/local/bin/some-admin-job
CYGCRON_ELEVATE=no
```

Registering an elevated task needs an elevated shell: run `crontab` from a Cygwin terminal opened with
**Run as administrator**, as a user in the Administrators group. From a normal shell it stops with
"Access is denied" (the other entries in the file are still registered; run it again elevated).
Once registered, the task starts elevated on its own schedule with no prompt. *Tested: the XML
(`RunLevel HighestAvailable`) and the failure path from a normal shell. Not tested: an actual
elevated run, as that needs a UAC prompt.*

### Limits

* Per-user only (no `-u other`, no `/etc/crontab`, `/etc/cron.d`, `cron.allow/deny`).
* Tasks run while you are **logged on** (interactive token, so no stored password and network
  drives/agents work). `@reboot` means "at your logon", 30 s delayed.
* Not expressible in Task Scheduler, rejected with a message: a `*/n` day step combined with a
  restricted day-of-week/month list (cron ANDs them), and a schedule needing more than 480 triggers.
  `0 0 29 2 *` (leap day) is accepted but Task Scheduler's handling of Feb 29 is unverified.
* Overlap: a job still running when its next time comes is skipped (not started twice). A job is
  stopped after 24 h.
* Windows only has minute resolution, and a missed run is caught up at most once.
* The Python interpreter and `cygcron-run` paths must not contain spaces (the task's argument string is
  kept free of quoting).
* New directories under `/var/spool` need an explicit `chmod` on this machine (an inherited ACL
  otherwise locks out their owner); `crontab` does that itself.

## cygtmpclean

| Module | Does (what a distro does) | Default |
|---|---|---|
| `tmp` | delete old files and then-empty dirs: `/tmp` 10d, `/var/tmp` 30d (systemd-tmpfiles) | on |
| `log` | rotate + gzip `/var/log` weekly or over 10M, keep 4, drop archives >120d (logrotate) | on |
| `run` | remove `*.pid` of dead processes, stale `/tmp/.X*-lock` + socket (boot-time `/run` clean) | on |
| `core` | `*.stackdump` older than 7d in `$HOME` | on |
| `cache` | cached `*.gz` man pages in `/var/cache/man` older than 30d (man-db cron job; `index.db` is kept) | on |
| `user` | `~/.local/share/Trash`, `~/.cache/thumbnails` older than 30d | off |
| `win` | Windows' own `%LOCALAPPDATA%\Temp` (7d) and `CrashDumps` `*.dmp` (30d); see below | weekly entry only |

`cygtmpclean -n` (dry run), `-v` (list every action), `--only tmp,log`, `--show-config`; settings in
`/etc/cygtmpclean.conf` (see `cygtmpclean.conf`). One summary line per run goes to
`/var/log/cygtmpclean.log`; it prints only errors.

**Safety.** Only the configured roots are touched, and a root must be under `/tmp`, `/var/{tmp,log,
cache,run,lock,spool,crash,backups}`, `/run`, or `~/.cache` / `~/.local/share/Trash` (the core module may
scan `$HOME` itself, top level only). Symlinks are never followed, other filesystems are not entered,
and a file that is in use (Windows refuses the delete) is skipped and counted.

**Things to know on Windows.**
* `/tmp` is `D:\cygwin\tmp`, shared with Windows programs. Old Office/installer temp files in it are
  fair game after 10 days, exactly as on Linux. Review `cygtmpclean -n` before the first real run:
  on this machine the first run removes about 590 MiB (mostly `/tmp`).
* Age = youngest of **mtime and ctime**, not atime: virus scanners and indexers touch atime on
  files nobody uses (seen here: 7-month-old `/var/tmp/sort*` with today's atime), which would keep
  them forever. Set `age_by = atime mtime ctime` for the systemd rule. Files copied with preserved
  times get a fresh ctime and so wait out the full age after the copy.
* `%TEMP%` (`C:\Users\...\AppData\Local\Temp`) is Windows'; use Storage Sense for it.
* Log rotation renames the file, or if Windows won't (log held open) copies then truncates.
  `lastlog`, `wtmp`, `utmp`, `faillog`, `btmp` are never rotated.
* Not included: `updatedb`, package-cache cleaning (`/var/cache/setup`), `mandb` rebuilds.

## Windows temp files (`--only win`)

Storage Sense is on here but set to run only "when disk space is low" (never, with 140+ GB free; last
run 2024-11-02), and no Windows tool ages out `%LOCALAPPDATA%\Temp`. `./install.sh enable-wincleanup`
adds a weekly entry (`45 3 * * 0 cygtmpclean --only win`) that does it. It is deliberately narrower
than the Cygwin side:

* **Two folders only**: `%LOCALAPPDATA%\Temp` (7 days) and `%LOCALAPPDATA%\CrashDumps` (`*.dmp`,
  `*.mdmp`, 30 days). The roots come from your real environment and must sit under
  `<profile>\AppData\Local`; any other path in the config (or an odd `TEMP`) is refused. It uses
  `%LOCALAPPDATA%\Temp`, not `%TEMP%`, because Cygwin's login shell sets `TEMP=/tmp`.
* **Never deletes a file any process has open.** Cygwin's `rm` *will* delete a file a Windows program
  has open if the program opened it with `FILE_SHARE_DELETE` (tested: it did), so before every delete
  the file is opened with no sharing, which fails if anything else has it open (tested against all
  three sharing modes). If that check cannot run, the module does not run.
* **Skips** `_MEI*` (PyInstaller apps), `Low`, and `claude` (Claude Code's own scratch area).
* **Safety valve**: stops after `max_remove_mib` (2 GiB) in one run and says so in the log.
* Runs as you, **not elevated**, so `C:\Windows\Temp` (admin-only) is out of scope, as are the Recycle
  Bin, Downloads, browser caches and Windows Update files; Storage Sense and Disk Cleanup own those.
* Age is mtime/ctime, like the rest (see above); a file copied in with an old mtime waits 7 days.

First dry run on this machine: 184 files and about 3,700 mostly empty directories, 112 MiB (old Word
diagnostic logs, crash dumps of explorer/Word/TFS); it skipped one file in use.

## Tests

```sh
./test_cygcron.py            # translation: slot expansion, parser, error cases
./test_cygcron.py --live     # registers throwaway tasks under \CygcronTest and compares Task
                             #   Scheduler's own next-run time with a cron simulator, then deletes them
./test_tmpclean.sh           # cygtmpclean in a sandbox tree with a faked clock; touches nothing real
```
Test hooks: `CYGCRON_TASKROOT`, `CYGCRON_SPOOL`, `CYGCRON_RUNNER`, `CYGCRON_LOG`,
`CYGTMPCLEAN_ROOT`, `CYGTMPCLEAN_NOW`.
