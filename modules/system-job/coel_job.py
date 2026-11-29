#!/usr/bin/env python3
"""coelOS system jobs: rebuild / update / switch / boot / purge as a root systemd unit.

    coel-job rebuild|update                start a job (Polkit asks)
    coel-job switch N | boot N             go to generation N
    coel-job purge K [--optimise]          keep the last K generations, collect garbage
    coel-job cancel                        stop the running job (no prompt)
    coel-job drop                          forget the queued jobs (no prompt)
    coel-job generations                   JSON list for the launcher
    coel-job estimate K                    JSON: what `purge K` would free
    coel-job diff N                        JSON: current system -> generation N

`coel-job` runs `pkexec coel-job-root`, which validates the request and starts
`coel-job-exec` in coel-job.service (or queues it). The executor is the only
writer of STATE_DIR; the shell reads state.json and the log from there.
Only the standard library, one file: it runs as root with `python3 -I`.
"""

import fcntl
import json
import os
import pwd
import re
import signal
import subprocess
import sys
import threading
import time

STATE_DIR = os.environ.get("COEL_JOB_DIR", "/var/lib/coel-job")
PROFILE = os.environ.get("COEL_JOB_PROFILE", "/nix/var/nix/profiles/system")
UNIT = "coel-job"
SIMPLE_JOBS = ("rebuild", "update")
GEN_JOBS = ("switch", "boot")


def path(name):
    return os.path.join(STATE_DIR, name)


# ---------------------------------------------------------------- job requests

def parse_job(argv):
    """['purge', '5', '--optimise'] -> job dict. ValueError on anything else:
    this is the only input that crosses into root, so it is a fixed list."""
    def number(s):
        if not re.fullmatch(r"[0-9]{1,6}", s) or int(s) < 1:
            raise ValueError("not a positive number: %r" % s)
        return int(s)

    if len(argv) == 1 and argv[0] in SIMPLE_JOBS:
        return {"kind": argv[0]}
    if len(argv) == 2 and argv[0] in GEN_JOBS:
        return {"kind": argv[0], "arg": number(argv[1])}
    if argv[:1] == ["purge"] and len(argv) in (2, 3):
        if len(argv) == 3 and argv[2] != "--optimise":
            raise ValueError("unknown option: %r" % argv[2])
        return {"kind": "purge", "arg": number(argv[1]), "optimise": len(argv) == 3}
    raise ValueError("unknown job: %r" % (argv,))


def job_label(job):
    k = job["kind"]
    if k == "purge":
        return "purge · keep %d" % job["arg"]
    if k in GEN_JOBS:
        return "%s → %d" % (k, job["arg"])
    return k


# ---------------------------------------------------------------- small files

def read_json(file, default):
    try:
        with open(file, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def write_json(file, value):
    tmp = "%s.%d.tmp" % (file, os.getpid())   # root helper and executor both write
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(value, f)
    os.chmod(tmp, 0o644)
    os.replace(tmp, file)


class Locked:
    """Serialises the queue between coel-job-root and the executor."""

    def __enter__(self):
        self.f = open(path("lock"), "w")
        fcntl.flock(self.f, fcntl.LOCK_EX)
        return self

    def __exit__(self, *exc):
        self.f.close()


# ---------------------------------------------------------------- queue

def queue_push(job):
    q = read_json(path("queue.json"), [])
    q.append(job)
    write_json(path("queue.json"), q)
    return q


def queue_pop():
    """Next job, or None. With nothing left the executor stops accepting, under
    the same lock, so a request can't land in a queue nobody will read."""
    with Locked():
        q = read_json(path("queue.json"), [])
        if not q:
            remove(path("accepting"))
            return None
        write_json(path("queue.json"), q[1:])
        return q[0]


def queue_clear(close=False):
    with Locked():
        write_json(path("queue.json"), [])
        if close:
            remove(path("accepting"))


def remove(file):
    try:
        os.unlink(file)
    except OSError:
        pass


# ---------------------------------------------------------------- Nix output

ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b\][^\x07]*\x07")

# nix's ActivityType / ResultType
A_COPY_PATH, A_FILE_TRANSFER, A_COPY_PATHS, A_BUILDS, A_BUILD = 100, 101, 103, 104, 105
R_LOG_LINE, R_PROGRESS, R_EXPECTED, R_POST_LOG_LINE = 101, 105, 106, 107


def strip_ansi(s):
    return ANSI.sub("", s)


def drv_name(drv):
    """'/nix/store/<hash>-linux-6.18.65.drv' -> 'linux-6.18.65'"""
    base = drv.rsplit("/", 1)[-1]
    base = re.sub(r"^[0-9a-z]{32}-", "", base)
    return base[:-4] if base.endswith(".drv") else base


def split_name(name):
    """'linux-6.18.65' -> ('linux', '6.18.65')"""
    m = re.match(r"^(.*?)-([0-9][^/]*)$", name)
    return (m.group(1), m.group(2)) if m else (name, "")


class NixLog:
    """Folds `--log-format internal-json` lines into counters, errors and
    readable log lines."""

    def __init__(self, clock=time.time):
        self.clock = clock
        self.activities = {}       # id -> {type, name, since}
        self.counts = {}           # id -> (done, expected)  for Builds / CopyPaths
        self.count_type = {}
        self.transfers = {}        # id -> bytes done
        self.expected_bytes = {}   # (id, type) -> bytes
        self.errors = []           # level-0 messages, ANSI stripped

    def feed(self, line):
        """Returns the readable log lines this input line produces."""
        line = line.rstrip("\n")
        if not line.startswith("@nix "):
            text = strip_ansi(line)
            if text.startswith("error:"):
                self.errors.append(text)
            return [text]
        try:
            ev = json.loads(line[5:])
        except ValueError:
            return [strip_ansi(line)]
        action = ev.get("action")
        if action == "msg":
            text = strip_ansi(ev.get("msg", ""))
            level = ev.get("level", 3)
            if level == 0:
                self.errors.append(text)
            return text.split("\n") if level <= 3 and text else []
        if action == "start":
            return self._start(ev)
        if action == "stop":
            self.activities.pop(ev.get("id"), None)
            return []
        if action == "result":
            return self._result(ev)
        return []

    def _start(self, ev):
        i, kind, fields = ev.get("id"), ev.get("type"), ev.get("fields") or []
        name = ""
        if kind == A_BUILD and fields:
            name = drv_name(str(fields[0]))
        self.activities[i] = {"type": kind, "name": name, "since": self.clock()}
        text = strip_ansi(ev.get("text", ""))
        return [text] if text and ev.get("level", 3) <= 3 else []

    def _result(self, ev):
        i, rtype, f = ev.get("id"), ev.get("type"), ev.get("fields") or []
        act = self.activities.get(i, {})
        if rtype in (R_LOG_LINE, R_POST_LOG_LINE) and f:
            name = split_name(act.get("name", ""))[0] or "build"
            return ["%s> %s" % (name, strip_ansi(str(f[0])))]
        if rtype == R_PROGRESS and len(f) >= 2:
            if act.get("type") in (A_BUILDS, A_COPY_PATHS):
                self.counts[i] = (f[0], f[1])
                self.count_type[i] = act["type"]
            elif act.get("type") == A_FILE_TRANSFER:
                self.transfers[i] = f[0]
        if rtype == R_EXPECTED and len(f) >= 2:
            self.expected_bytes[(i, f[0])] = f[1]
        return []

    def _sum(self, kind):
        pairs = [v for i, v in self.counts.items() if self.count_type[i] == kind]
        return sum(p[0] for p in pairs), sum(p[1] for p in pairs)

    @property
    def builds(self):
        return self._sum(A_BUILDS)

    @property
    def copies(self):
        return self._sum(A_COPY_PATHS)

    @property
    def download(self):
        """(bytes fetched, bytes expected)"""
        want = sum(v for (_, kind), v in self.expected_bytes.items() if kind == A_FILE_TRANSFER)
        got = sum(self.transfers.values())
        return (min(got, want) if want else got), want

    def building(self, limit=3):
        now = self.clock()
        acts = sorted((a for a in self.activities.values() if a["type"] == A_BUILD), key=lambda a: a["since"])
        out = []
        for a in acts[:limit]:
            name, version = split_name(a["name"])
            out.append({"name": name, "version": version, "seconds": int(now - a["since"])})
        return out


# ---------------------------------------------------------------- errors

def parse_error(errors, source_path="", repo=""):
    """The first thing worth reading from Nix's level-0 messages.

    build  "Cannot build X.drv. Reason: builder failed with exit code N" + log tail
    eval   the last "error: ..." text and the position in our flake
    other  the last error line, unparsed
    """
    for msg in errors:
        exit_code = re.search(r"failed with exit code (\d+)", msg)
        drv = re.search(r"(/nix/store/[^'\"\s]+\.drv)", msg)
        if exit_code and drv:
            tail = [m.group(1) for m in (re.match(r"^\s*> ?(.*)$", l) for l in msg.split("\n")) if m]
            hl = next((n for n, l in enumerate(tail) if re.search(r"error:|Error|FAILED", l)), -1)
            return {"type": "build", "title": "Build failed", "drv": drv_name(drv.group(1)),
                    "exit": int(exit_code.group(1)), "message": "builder exited with code " + exit_code.group(1),
                    "logTail": tail[-25:], "highlight": hl - max(0, len(tail) - 25) if hl >= 0 else -1}

    for msg in reversed(errors):
        lines = msg.split("\n")
        found = None
        for n, line in enumerate(lines):
            m = re.match(r"^\s*error:\s*(\S.*)$", line)
            if m:
                found = (n, m.group(1))
        if not found:
            continue
        start, text = found
        positions = []   # (line index, file in repo, line, col)
        for n, line in enumerate(lines):
            m = re.search(r"\bat (.+?):(\d+):(\d+):?\s*$", line)
            if not m:
                continue
            rel = repo_relative(m.group(1), source_path, repo)
            if rel:
                positions.append((n, rel, int(m.group(2)), int(m.group(3))))
        if not positions:
            continue
        after = [p for p in positions if p[0] >= start]
        _, rel, line_no, col = after[0] if after else positions[-1]
        return {"type": "eval", "title": "Evaluation failed", "message": text, "file": rel,
                "line": line_no, "col": col, "excerpt": excerpt(os.path.join(repo, rel), line_no),
                "frames": sum(1 for l in lines if l.lstrip().startswith("… "))}

    last = ""
    for msg in errors:
        for line in msg.split("\n"):
            if line.strip():
                last = line.strip()
    return {"type": "other", "title": "Job failed", "message": re.sub(r"^error:\s*", "", last) or "no error message"}


def repo_relative(file, source_path, repo):
    """A position's path inside our flake, or "" if it belongs to something else
    (nixpkgs also lives in a '<hash>-source' directory)."""
    for root in (source_path, repo):
        if root and file.startswith(root.rstrip("/") + "/"):
            return file[len(root.rstrip("/")) + 1:]
    return ""


def excerpt(file, line, around=1):
    try:
        with open(file, encoding="utf-8", errors="replace") as f:
            lines = f.read().split("\n")
    except OSError:
        return []
    return [{"n": n, "text": lines[n - 1][:200], "hit": n == line}
            for n in range(max(1, line - around), min(len(lines), line + around) + 1)]


# ---------------------------------------------------------------- summaries

def parse_nvd(text):
    """`nvd diff` output -> {updated, added, removed: [{name, from, to}], disk}"""
    out = {"updated": [], "added": [], "removed": [], "disk": ""}
    section = ""
    for line in strip_ansi(text).split("\n"):
        if line.startswith("Version changes"):
            section = "updated"
        elif line.startswith("Added packages"):
            section = "added"
        elif line.startswith("Removed packages"):
            section = "removed"
        elif line.startswith("Selection state"):
            section = ""
        m = re.match(r"^\[[A-Z][.*+-]?\]\s+#\d+\s+(\S+)\s*(.*)$", line)
        if m and section:
            name, rest = m.group(1), m.group(2).strip()
            if section == "updated" and " -> " in rest:
                old, new = rest.split(" -> ", 1)
                out["updated"].append({"name": name, "from": old, "to": new})
            elif section == "added":
                out["added"].append({"name": name, "from": "", "to": rest})
            elif section == "removed":
                out["removed"].append({"name": name, "from": rest, "to": ""})
        m = re.search(r"disk usage ([+-]?[0-9.]+\s*[KMGT]?i?B)", line)
        if m:
            out["disk"] = m.group(1)
    return out


def parse_units(lines):
    """Units switch-to-configuration says it (re)started."""
    units = []
    for line in lines:
        m = re.match(r"^(?:restarting|starting|reloading) the following (?:user )?units: (.*)$", line.strip())
        if m:
            units += [u.strip() for u in m.group(1).split(",") if u.strip() and u.strip() not in units]
    return units


def age(seconds):
    for size, unit in ((30 * 86400, "month"), (7 * 86400, "week"), (86400, "day"), (3600, "hour"), (60, "minute")):
        if seconds >= size:
            n = int(seconds // size)
            return "%d %s%s" % (n, unit, "" if n == 1 else "s")
    return "just now"


def lock_inputs(before, after, now):
    """Which direct flake inputs moved between two flake.lock dicts."""
    out = []
    root = after.get("nodes", {}).get(after.get("root", "root"), {})
    for name, node in sorted(root.get("inputs", {}).items()):
        if not isinstance(node, str):
            continue
        new = after["nodes"].get(node, {})
        old = before.get("nodes", {}).get(node, {})
        n_new, n_old = new.get("locked", {}), old.get("locked", {})
        pinned = "rev" in new.get("original", {})
        out.append({
            "name": name,
            "pinned": pinned,
            "moved": n_new.get("rev", n_new.get("narHash")) != n_old.get("rev", n_old.get("narHash")),
            "old": age(now - n_old["lastModified"]) if "lastModified" in n_old else "",
            "new": age(now - n_new["lastModified"]) if "lastModified" in n_new else "",
        })
    return out


# ---------------------------------------------------------------- generations

def generation_links(profile=None):
    """[(number, symlink path)] ascending."""
    profile = profile or PROFILE
    folder, base = os.path.split(profile)
    out = []
    for name in os.listdir(folder):
        m = re.fullmatch(re.escape(base) + r"-(\d+)-link", name)
        if m:
            out.append((int(m.group(1)), os.path.join(folder, name)))
    return sorted(out)


def current_generation(profile=None):
    profile = profile or PROFILE
    m = re.search(r"-(\d+)-link$", os.readlink(profile))
    return int(m.group(1)) if m else 0


def booted_generation(links, booted):
    """Newest generation that is the booted system (0 if none is left)."""
    return max((n for n, link in links if os.path.realpath(link) == booted), default=0)


def doomed(numbers, keep, current, booted):
    """Generations `purge keep` deletes: all but the newest `keep`, never the
    current or the booted one, even past the count."""
    newest = set(sorted(numbers)[-max(1, keep):])
    return sorted(n for n in numbers if n not in newest and n not in (current, booted))


def needs_reboot(booted, new):
    """The new kernel's version (or "systemd") when `new` needs a reboot."""
    def real(system, part):
        return os.path.realpath(os.path.join(system, part))
    for part in ("kernel", "initrd", "kernel-modules"):
        if real(booted, part) != real(new, part):
            m = re.search(r"-linux-([0-9][^/]*)/", real(new, "kernel"))
            return m.group(1) if m else "new"
    return "systemd" if real(booted, "systemd") != real(new, "systemd") else ""


# ---------------------------------------------------------------- executor

class Cancelled(Exception):
    pass


class Failed(Exception):
    def __init__(self, error):
        super().__init__(error.get("message", ""))
        self.error = error


PHASES = {
    "rebuild": ["authorize", "evaluate", "build", "download", "switch"],
    "update": ["authorize", "inputs", "evaluate", "build", "download", "switch"],
    "switch": ["authorize", "switch"],
    "boot": ["authorize", "boot menu"],
    "purge": ["authorize", "generations", "collect", "boot menu", "optimise"],
}


class Job:
    """One job's state file and log."""

    def __init__(self, request, log_file):
        self.log_file = log_file
        self.lock = threading.RLock()
        self.written = 0.0
        self.state = {
            "id": int(time.time() * 1000), "kind": request["kind"], "arg": request.get("arg"),
            "status": "running", "phase": "authorize", "pct": None, "detail": "", "cancellable": True,
            "started": time.time(), "ended": None, "bootId": boot_id(), "building": [],
            "queue": [job_label(j) for j in read_json(path("queue.json"), [])],
            "phases": [{"name": n, "state": "wait", "meta": ""} for n in PHASES[request["kind"]]],
            "result": None, "error": None,
        }
        self.set_phase("authorize", "done", time.strftime("%H:%M"))
        self.flush()

    def row(self, name):
        return next(p for p in self.state["phases"] if p["name"] == name)

    def set_phase(self, name, state, meta=None):
        with self.lock:
            row = self.row(name)
            if state == "run":
                self.state["phase"] = name
                row.setdefault("since", time.time())
            row["state"] = state
            if meta is not None:
                row["meta"] = meta
        self.flush()

    def update(self, **kw):
        with self.lock:
            self.state.update(kw)

    def log(self, lines):
        for line in lines:
            self.log_file.write(line + "\n")
        self.log_file.flush()

    def flush(self, throttle=False):
        with self.lock:
            now = time.time()
            if throttle and now - self.written < 0.4:
                return
            self.written = now
            self.state["queue"] = [job_label(j) for j in read_json(path("queue.json"), [])]
            write_json(path("state.json"), self.state)

    def finish(self, status, result=None, error=None):
        with self.lock:
            for row in self.state["phases"]:
                if row["state"] == "run":
                    row["state"] = "done" if status == "done" else "fail"
                elif row["state"] == "wait" and status == "done":
                    row["state"] = "skip"
            self.state.update(status=status, result=result, error=error, building=[], ended=time.time(),
                              cancellable=False)
        self.flush()


def boot_id():
    try:
        with open("/proc/sys/kernel/random/boot_id") as f:
            return f.read().strip()
    except OSError:
        return ""


def seconds(s):
    s = int(s)
    return "%ds" % s if s < 60 else "%dm %02ds" % (s // 60, s % 60)


def mb(n):
    return "%.1f GB" % (n / 1e9) if n >= 1e9 else "%d MB" % round(n / 1e6)


class Executor:
    def __init__(self, config):
        self.user = config["user"]
        self.flake = config["flake"]
        self.host = config["host"]
        self.child = None

    # -- processes --
    def stream(self, job, argv, on_line, env=None, stdout_to=None):
        """Run argv, feeding its stderr (and stdout, unless collected into
        `stdout_to`) to on_line. Returns the exit status."""
        job.log(["$ " + " ".join(argv)])
        self.child = subprocess.Popen(
            argv, env=env, stdin=subprocess.DEVNULL, text=True, errors="replace",
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE if stdout_to is not None else subprocess.STDOUT)
        child = self.child
        if stdout_to is not None:
            reader = threading.Thread(target=lambda: stdout_to.append(child.stdout.read()))
            reader.start()
            source = child.stderr
        else:
            source = child.stdout
        for line in source:
            on_line(line.rstrip("\n"))
        if stdout_to is not None:
            reader.join()
        status = child.wait()
        self.child = None
        return status

    def plain(self, job, argv, env=None):
        """Run a command, logging its output; raise Failed on a bad exit."""
        lines = []
        def on_line(line):
            line = strip_ansi(line)
            lines.append(line)
            job.log([line])
        if self.stream(job, argv, on_line, env=env) != 0:
            errors = [l for l in lines if l.strip()][-5:] or ["%s failed" % argv[0]]
            raise Failed(parse_error(errors))
        return lines

    def as_user(self, argv):
        home = pwd.getpwnam(self.user).pw_dir
        return ["runuser", "-u", self.user, "--", "env", "HOME=" + home] + argv

    # -- rebuild / update --
    def lockfile(self):
        return read_json(os.path.join(self.flake, "flake.lock"), {})

    def source_path(self):
        r = subprocess.run(self.as_user(["nix", "flake", "metadata", "--json", "--no-write-lock-file", self.flake]),
                           capture_output=True, text=True)
        try:
            return json.loads(r.stdout)["path"]
        except (ValueError, KeyError):
            return ""

    def run_nix(self, job, argv, nixlog, on_progress, stdout_to=None):
        def on_line(line):
            job.log(nixlog.feed(line))
            on_progress()
        stop = threading.Event()

        def tick():   # keeps timers moving while a build prints nothing
            while not stop.wait(1):
                on_progress()
        ticker = threading.Thread(target=tick, daemon=True)
        ticker.start()
        try:
            status = self.stream(job, argv, on_line, stdout_to=stdout_to)
        finally:
            stop.set()
            ticker.join()
        if status != 0:
            error = parse_error(nixlog.errors, self.source_path(), self.flake)
            if error["type"] == "build":
                error["built"] = "%d / %d built" % nixlog.builds
            raise Failed(error)

    def rebuild(self, job, update=False):
        old_system = os.path.realpath(PROFILE)
        inputs = None
        if update:
            before = self.lockfile()
            job.set_phase("inputs", "run", "updating flake.lock")
            self.run_nix(job, self.as_user(["nix", "flake", "update", "--flake", self.flake,
                                            "--log-format", "internal-json"]), NixLog(), lambda: None)
            inputs = lock_inputs(before, self.lockfile(), time.time())
            job.set_phase("inputs", "done", "%d of %d moved" % (sum(i["moved"] for i in inputs), len(inputs)))
        else:
            # Add lock entries for new inputs as the user, so root never writes flake.lock.
            self.run_nix(job, self.as_user(["nix", "flake", "lock", self.flake, "--log-format", "internal-json"]),
                         NixLog(), lambda: None)

        job.set_phase("evaluate", "run", "flake %s#%s" % (self.flake, self.host))
        nixlog = NixLog()
        started = time.time()
        built = []

        def progress():
            done_b, want_b = nixlog.builds
            done_c, want_c = nixlog.copies
            if want_b + want_c > 0:
                if job.row("evaluate")["state"] == "run":
                    job.set_phase("evaluate", "done", seconds(time.time() - started))
                    job.set_phase("build", "run" if want_b else "wait")
                    job.set_phase("download", "run" if want_c else "wait")
                    job.update(phase="build")
                got, want = nixlog.download
                if want_b:
                    job.row("build").update(state="done" if done_b >= want_b else "run",
                                            meta="%d / %d derivations" % (done_b, want_b))
                if want_c:
                    size = " · %s / %s" % (mb(got), mb(want)) if want else ""
                    job.row("download").update(state="done" if done_c >= want_c else "run",
                                               meta="%d / %d paths%s" % (done_c, want_c, size))
                pct = int(100 * (done_b + done_c) / (want_b + want_c))
                # Never backwards: Nix raises the total as it discovers work.
                job.update(pct=max(pct, job.state["pct"] or 0),
                           detail="%d/%d" % (done_b, want_b) if want_b else "%d/%d" % (done_c, want_c))
            job.update(building=nixlog.building())
            job.flush(throttle=True)

        self.run_nix(job, ["nixos-rebuild", "build", "--flake", "%s#%s" % (self.flake, self.host),
                           "--no-reexec", "--no-link", "--no-write-lock-file",
                           "--log-format", "internal-json", "-v"], nixlog, progress, stdout_to=built)
        system = "".join(built).strip().split("\n")[-1]
        if not system.startswith("/nix/store/"):
            raise Failed({"type": "other", "title": "Job failed", "message": "nixos-rebuild printed no system path"})
        if job.row("evaluate")["state"] == "run":
            job.set_phase("evaluate", "done", seconds(time.time() - started))
        for name in ("build", "download"):
            if job.row(name)["state"] == "run":
                job.set_phase(name, "done")
        job.update(building=[], pct=None, detail="", cancellable=False)

        job.set_phase("switch", "run", "activating")
        output = self.plain(job, ["nixos-rebuild", "switch", "--store-path", system, "--no-reexec"])
        generation = current_generation()
        job.set_phase("switch", "done", "generation %d" % generation)
        result = self.summary(old_system, system, output)
        result.update(generation=generation, inputs=inputs)
        self.remember(generation, job.state["kind"], result)
        return result

    def summary(self, old, new, output):
        r = subprocess.run(["nvd", "--color", "never", "diff", old, new], capture_output=True, text=True)
        return {"diff": parse_nvd(r.stdout), "units": parse_units(output),
                "reboot": needs_reboot("/run/booted-system", new)}

    def remember(self, generation, kind, result):
        history = read_json(path("history.json"), {})
        d = result["diff"]
        history[str(generation)] = {"kind": kind, "time": time.time(),
                                    "delta": [len(d["updated"]), len(d["added"]), len(d["removed"])],
                                    "disk": d["disk"]}
        write_json(path("history.json"), history)

    # -- generations --
    def switch(self, job, number, boot_only):
        links = dict(generation_links())
        if number not in links:
            raise Failed({"type": "other", "title": "Job failed", "message": "generation %d no longer exists" % number})
        previous, old_system = current_generation(), os.path.realpath(PROFILE)
        phase = "boot menu" if boot_only else "switch"
        job.update(cancellable=False)
        job.set_phase(phase, "run", "generation %d" % number)
        self.plain(job, ["nix-env", "-p", PROFILE, "--switch-generation", str(number)])
        env = dict(os.environ, NIXOS_INSTALL_BOOTLOADER="0")
        try:
            output = self.plain(job, [links[number] + "/bin/switch-to-configuration",
                                      "boot" if boot_only else "switch"], env=env)
        except Failed:
            if boot_only:   # nothing changed on the running system: put the pointer back
                self.plain(job, ["nix-env", "-p", PROFILE, "--switch-generation", str(previous)])
            raise
        job.set_phase(phase, "done")
        result = self.summary(old_system, os.path.realpath(links[number]), output)
        result.update(generation=number, previous=previous)
        return result

    # -- purge --
    def purge(self, job, keep, optimise):
        links = generation_links()
        current = current_generation()
        booted = booted_generation(links, os.path.realpath("/run/booted-system"))
        gone = doomed([n for n, _ in links], keep, current, booted)
        job.update(cancellable=False)
        job.set_phase("generations", "run", "measuring")
        try:   # only for the progress ring; a failure here must not stop the purge
            expected = estimate(keep)["bytes"]
        except Exception:
            expected = 0
        free_before = free_bytes()

        if gone:
            self.plain(job, ["nix-env", "-p", PROFILE, "--delete-generations"] + [str(n) for n in gone])
        job.set_phase("generations", "done", "%d deleted" % len(gone))

        job.set_phase("collect", "run", "collecting garbage")
        stop = threading.Event()

        def watch():
            while not stop.wait(0.5):
                freed = max(0, free_bytes() - free_before)
                job.row("collect")["meta"] = mb(freed) + (" / ~%s freed" % mb(expected) if expected else " freed")
                job.update(detail=mb(freed), pct=min(99, int(100 * freed / expected)) if expected else None)
                job.flush(throttle=True)
        watcher = threading.Thread(target=watch, daemon=True)
        watcher.start()
        try:
            self.plain(job, ["nix-store", "--gc"])
        finally:
            stop.set()
            watcher.join()
        job.set_phase("collect", "done")
        job.update(pct=None, detail="")

        job.set_phase("boot menu", "run")
        self.plain(job, [PROFILE + "/bin/switch-to-configuration", "boot"],
                   env=dict(os.environ, NIXOS_INSTALL_BOOTLOADER="0"))
        job.set_phase("boot menu", "done")

        if optimise:
            job.set_phase("optimise", "run", "deduplicating")
            self.plain(job, ["nix-store", "--optimise"])
            job.set_phase("optimise", "done")
        else:
            job.set_phase("optimise", "skip", "off")

        freed = max(0, free_bytes() - free_before)
        job.row("collect")["meta"] = mb(freed) + " freed"
        history = read_json(path("history.json"), {})
        write_json(path("history.json"), {k: v for k, v in history.items() if int(k) not in gone})
        return {"freed": freed, "freedText": mb(freed), "deleted": len(gone), "kept": len(links) - len(gone)}

    # -- loop --
    def run_one(self, request):
        with open(path("log"), "w", encoding="utf-8") as log:
            os.chmod(path("log"), 0o644)
            job = Job(request, log)
            job.update(flake=self.flake)   # the shell opens error positions in it
            try:
                kind = request["kind"]
                if kind in SIMPLE_JOBS:
                    result = self.rebuild(job, update=kind == "update")
                elif kind in GEN_JOBS:
                    result = self.switch(job, request["arg"], kind == "boot")
                else:
                    result = self.purge(job, request["arg"], request.get("optimise", False))
                result["duration"] = seconds(time.time() - job.state["started"])
                job.finish("done", result=result)
                return True
            except Cancelled:
                job.log(["cancelled"])
                job.finish("cancelled")
                raise
            except Failed as e:
                error = e.error
            except Exception as e:   # a bug must still leave a readable state behind
                import traceback
                job.log(traceback.format_exc().split("\n"))
                error = {"type": "other", "title": "Job failed", "message": "%s: %s" % (type(e).__name__, e)}
            switched = any(p["name"] == "switch" and p["state"] == "run" for p in job.state["phases"])
            error["unchanged"] = not switched and request["kind"] in SIMPLE_JOBS
            error["generation"] = current_generation()
            queue_clear()   # whatever was queued assumed this one would work
            job.finish("failed", error=error)
            return False

    def run(self, request):
        def on_term(*_):
            if self.child:
                self.child.terminate()
            raise Cancelled()
        signal.signal(signal.SIGTERM, on_term)
        try:
            while request:
                self.run_one(request)
                request = queue_pop()
                if request:
                    time.sleep(2)   # long enough for the shell to read this result
        except Cancelled:
            queue_clear(close=True)


def free_bytes():
    s = os.statvfs("/nix/store")
    return s.f_bavail * s.f_frsize


# ---------------------------------------------------------------- user queries

def history_kind(history, number):
    return history.get(str(number), {}).get("kind", "terminal")


def list_generations():
    r = subprocess.run(["nixos-rebuild", "list-generations", "--json"], capture_output=True, text=True, check=True)
    history = read_json(path("history.json"), {})
    links = generation_links()
    booted = booted_generation(links, os.path.realpath("/run/booted-system"))
    out = []
    for g in json.loads(r.stdout):
        n = g["generation"]
        h = history.get(str(n), {})
        out.append({"generation": n, "date": g.get("date", ""), "kernel": g.get("kernelVersion", ""),
                    "nixos": g.get("nixosVersion", ""), "current": bool(g.get("current")), "booted": n == booted,
                    "kind": history_kind(history, n), "delta": h.get("delta"), "disk": h.get("disk", "")})
    return sorted(out, key=lambda g: -g["generation"])


def parse_roots(lines, ignore):
    """`nix-store --gc --print-roots` -> store paths kept by anything but `ignore`."""
    keep = set()
    for line in lines:
        link, sep, target = line.partition(" -> ")
        if sep and target.startswith("/nix/store/") and link not in ignore:
            keep.add(target)
    return keep


def reachable(roots, graph):
    """Every path the roots keep alive. graph: path -> `nix path-info` entry."""
    seen, todo = set(), [r for r in roots if r in graph]
    while todo:
        p = todo.pop()
        if p in seen:
            continue
        seen.add(p)
        info = graph[p]
        # keep-derivations (on by default): a live output keeps its .drv.
        edges = list(info.get("references", []))
        if info.get("deriver"):
            edges.append(info["deriver"])
        todo += [e for e in edges if e in graph and e not in seen]
    return seen


def store_graph():
    r = subprocess.run(["nix", "--extra-experimental-features", "nix-command", "path-info", "--all", "--json",
                        "--json-format", "1"], capture_output=True, text=True, check=True)
    return {p: info for p, info in json.loads(r.stdout).items() if info}


def estimate(keep):
    """Bytes `purge keep` would free: everything no surviving root reaches."""
    links = generation_links()
    current = current_generation()
    booted = booted_generation(links, os.path.realpath("/run/booted-system"))
    gone = doomed([n for n, _ in links], keep, current, booted)
    doomed_links = {link for n, link in links if n in gone}
    roots = subprocess.run(["nix-store", "--gc", "--print-roots"], capture_output=True, text=True, check=True)
    graph = store_graph()
    alive = reachable(parse_roots(roots.stdout.split("\n"), doomed_links), graph)
    total = sum(info.get("narSize", 0) for p, info in graph.items() if p not in alive)
    return {"keep": keep, "delete": gone, "bytes": total, "text": mb(total),
            "store": sum(info.get("narSize", 0) for info in graph.values())}


def diff(number):
    link = dict(generation_links()).get(number)
    if not link:
        return {"error": "no generation %d" % number}
    r = subprocess.run(["nvd", "--color", "never", "diff", PROFILE, link], capture_output=True, text=True, check=True)
    out = parse_nvd(r.stdout)
    out.update(generation=number, reboot=needs_reboot("/run/booted-system", os.path.realpath(link)))
    return out


# ---------------------------------------------------------------- entry points

def unit_active():
    return subprocess.run(["systemctl", "is-active", "--quiet", UNIT + ".service"]).returncode == 0


def root_main(argv, exec_path):
    """`coel-job-root` (via pkexec): start the job, or queue it behind the running one."""
    job = parse_job(argv)
    uid = os.environ.get("PKEXEC_UID", "")
    for _ in range(100):
        with Locked():
            if unit_active() and os.path.exists(path("accepting")):
                queue_push(job)
                state = read_json(path("state.json"), None)
                if state:
                    state["queue"] = [job_label(j) for j in read_json(path("queue.json"), [])]
                    write_json(path("state.json"), state)
                print("queued")
                return 0
            if not unit_active():
                write_json(path("queue.json"), [])
                open(path("accepting"), "w").close()
                # SUDO_UID: lets root's libgit2 open the user's repository.
                r = subprocess.run(["systemd-run", "--unit=" + UNIT, "--collect", "--quiet",
                                    "--property=KillMode=control-group", "--setenv=SUDO_UID=" + uid,
                                    exec_path, json.dumps(job)])
                if r.returncode != 0:
                    remove(path("accepting"))
                return r.returncode
        time.sleep(0.1)   # the previous run is on its way out
    print("coel-job.service is stuck", file=sys.stderr)
    return 1


def main(argv):
    mode, argv = argv[0], argv[1:]
    if mode == "client":
        root_bin, drop_bin = argv[0], argv[1]
        argv = argv[2:]
        if argv == ["cancel"]:
            return subprocess.run(["systemctl", "stop", UNIT + ".service"]).returncode
        if argv == ["drop"]:
            return subprocess.run(["/run/wrappers/bin/pkexec", drop_bin]).returncode
        if argv == ["generations"]:
            print(json.dumps(list_generations()))
        elif len(argv) == 2 and argv[0] == "estimate":
            print(json.dumps(estimate(parse_job(["purge", argv[1]])["arg"])))
        elif len(argv) == 2 and argv[0] == "diff":
            print(json.dumps(diff(parse_job(["switch", argv[1]])["arg"])))
        else:
            try:
                parse_job(argv)
            except ValueError as e:
                print("%s\n\n%s" % (e, __doc__), file=sys.stderr)
                return 2
            # pkexec: 126 = dialog dismissed, 127 = not authorized.
            return subprocess.run(["/run/wrappers/bin/pkexec", root_bin] + argv).returncode
        return 0
    if mode == "root":
        os.umask(0o022)
        return root_main(argv[1:], argv[0])
    if mode == "drop":
        queue_clear()
        state = read_json(path("state.json"), None)
        if state:
            state["queue"] = []
            write_json(path("state.json"), state)
        return 0
    if mode == "exec":
        os.umask(0o022)
        config = read_json(argv[0], None)
        job = json.loads(argv[1])
        Executor(config).run(parse_job(
            [job["kind"]] + ([str(job["arg"])] if "arg" in job else []) + (["--optimise"] if job.get("optimise") else [])))
        return 0
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
