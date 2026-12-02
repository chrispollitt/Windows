#!/usr/bin/python3
"""Tests for the cron -> Task Scheduler translation.

    ./test_cygcron.py          pure tests (no Task Scheduler needed)
    ./test_cygcron.py --live   also register throwaway tasks under \\CygcronTest and compare Task
                               Scheduler's own "Next Run Time" with a reference cron simulator
                               (everything is deleted afterwards)
"""
import atexit
import csv
import datetime
import importlib.machinery
import importlib.util
import io
import os
import random
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.realpath(__file__))
os.environ["CYGCRON_TASKROOT"] = "\\CygcronTest"
spool = tempfile.mkdtemp(prefix="cygcron-test-")
os.environ["CYGCRON_SPOOL"] = spool
atexit.register(shutil.rmtree, spool, True)
ldr = importlib.machinery.SourceFileLoader("ct", os.path.join(HERE, "crontab"))
spec = importlib.util.spec_from_loader("ct", ldr)
ct = importlib.util.module_from_spec(spec)
ldr.exec_module(ct)

failures = 0


def check(cond, msg):
    global failures
    if not cond:
        failures += 1
        print("FAIL:", msg)


def expand(job):
    """minutes-of-day produced by the repeating triggers"""
    got = []
    for t0, step, n in ct.time_slots(job):
        got += [t0 + k * step for k in range(n)]
    return got


def parse1(line):
    jobs, errors = ct.parse_crontab(line + " cmd\n")
    check(not errors and len(jobs) == 1, "parse %r: %r" % (line, errors))
    return jobs[0]


# ---- 1. time-of-day slots reproduce exactly the minute set, with the fewest repeating triggers
specs_m = ["*", "0", "*/5", "*/7", "0,30", "5-20/5", "1,2,3,17,18", "*/15", "59", "0-59/20", "3,33"]
specs_h = ["*", "0", "9-17", "*/2", "0,12", "22-23,0-1", "8,13,18", "*/5", "23"]
for m in specs_m:
    for h in specs_h:
        job = parse1("%s %s * * *" % (m, h))
        want = sorted(hh * 60 + mm for hh in job["hours"] for mm in job["minutes"])
        got = expand(job)
        check(sorted(got) == want and len(got) == len(set(got)), "slots for '%s %s'" % (m, h))
        for t0, step, n in ct.time_slots(job):
            check(n == 1 or (step >= 1 and (n - 1) * step + 1 <= 1440), "repeat bounds for '%s %s'" % (m, h))
rnd = random.Random(7)
for _ in range(300):
    ms = sorted(rnd.sample(range(60), rnd.randint(1, 12)))
    hs = sorted(rnd.sample(range(24), rnd.randint(1, 10)))
    job = parse1("%s %s * * *" % (",".join(map(str, ms)), ",".join(map(str, hs))))
    want = sorted(h * 60 + m for h in hs for m in ms)
    check(sorted(expand(job)) == want, "random slots %s %s" % (ms, hs))
check(len(ct.time_slots(parse1("*/5 * * * *"))) == 1, "*/5 is one repeating trigger")
check(len(ct.time_slots(parse1("* * * * *"))) == 1, "* * * * * is one repeating trigger")
check(len(ct.time_slots(parse1("0,30 9-17 * * *"))) == 1, "0,30 9-17 is one repeating trigger")
check(len(ct.time_slots(parse1("0 */2 * * *"))) == 1, "0 */2 is one repeating trigger")

# ---- 2. parser behaviour
check(parse1("0 0 * * 7")["dow"] == [0], "dow 7 is Sunday")
check(parse1("0 0 * * Mon-Wed")["dow"] == [1, 2, 3], "dow names")
check(parse1("0 0 1 Feb *")["months"] == [2], "month names")
check(parse1("@hourly")["minutes"] == [0] and len(parse1("@hourly")["hours"]) == 24, "@hourly")
check(parse1("@reboot")["reboot"], "@reboot")
for bad in ["61 * * * *", "* 24 * * *", "* * 0 * *", "* * * 13 *", "* * * * 8", "*/0 * * * *",
            "5-2 * * * *", "* * 30 2 *", "* * */2 * 1", "x * * * *", "* * * *"]:
    jobs, errors = ct.parse_crontab(bad + " cmd\n" if bad != "* * * *" else bad + "\n")
    check(errors, "should reject %r" % bad)
jobs, errors = ct.parse_crontab('A=1\nMAILTO="x@y"\n\n# c\n0 1 * * * a\\%b%in1%in2\n')
check(not errors and jobs[0]["env"] == {"A": "1", "MAILTO": "x@y"}, "env lines")
check(jobs[0]["command"] == "a%b" and jobs[0]["stdin"] == "in1\nin2\n", "percent handling: %r" % jobs[0])

# ---- 3. reference simulator (Vixie semantics) for the live comparison
def cron_matches(job, t):
    if t.minute not in job["minutes"] or t.hour not in job["hours"] or t.month not in job["months"]:
        return False
    dom_ok, dow_ok = t.day in job["dom"], (t.isoweekday() % 7) in job["dow"]
    if job["dom_star"] or job["dow_star"]:
        return dom_ok and dow_ok
    return dom_ok or dow_ok


def next_run(job, after):
    t = after.replace(second=0, microsecond=0) + datetime.timedelta(minutes=1)
    for _ in range(60 * 24 * 400):
        if cron_matches(job, t):
            return t
        t += datetime.timedelta(minutes=1)


LIVE = [
    "*/5 * * * *", "0 9-17 * * 1-5", "30 2 1,15 * *", "0 0 * * mon,thu", "15 3 13 * 5", "*/7 * * * *",
    "0 6 * jan,jul sun", "@daily", "@weekly", "@monthly", "17,47 */3 * * *",
    "45 23 31 * *", "5 4 * 3,9 1-5", "10 10 10 10 *", "*/20 8-9,18 * * 6,0", "* * * * *",
]


def live():
    global failures
    now = datetime.datetime.now()
    job_lines = [l + " true\n" for l in LIVE]
    crontab_py = os.path.join(HERE, "crontab")
    cron = tempfile.NamedTemporaryFile("w", suffix=".cron", delete=False)
    cron.write("".join(job_lines))
    cron.close()
    py = sys.executable
    try:
        r = subprocess.run([py, crontab_py, cron.name], capture_output=True, text=True)
        print(r.stdout.strip(), r.stderr.strip())
        check(r.returncode == 0, "install failed")
        user = ct.me()
        rows = ct.folder_tasks(user, verbose=True)
        by_cmd = {}
        for row in rows:
            sched = row["Comment"].split(": ", 1)[1].rsplit(" true", 1)[0]
            by_cmd.setdefault(sched, []).append(row)
        for line in LIVE:
            job = parse1(line)
            want = next_run(job, now)
            nexts = []
            for row in by_cmd.get(line, []):
                try:
                    nexts.append(datetime.datetime.strptime(row["Next Run Time"], "%Y-%m-%d %H:%M:%S"))
                except ValueError:
                    pass
            got = min(nexts) if nexts else None
            ok = got == want
            check(ok, "next run for %-24s  simulator=%s  TaskScheduler=%s" % (line, want, got))
            print("%-4s %-24s sim=%s  ts=%s  (%d task(s))" % ("ok" if ok else "BAD", line, want, got,
                                                              len(by_cmd.get(line, []))))
    finally:
        subprocess.run([py, crontab_py, "-r"], capture_output=True)
        os.unlink(cron.name)
        left = ct.folder_tasks(ct.me())
        check(not left, "leftover test tasks: %s" % left)


if "--live" in sys.argv:
    live()
print("%d failure(s)" % failures if failures else "all tests passed")
sys.exit(1 if failures else 0)
