# desk: this machine as Rust Rounds' desk (docs/reading.md). It pairs with home, fetches
# a week, and tells home how long an exercise was worked on.
#
# Home is paulgsc/server's file_host, which runs on this machine. The token opens the desk's
# routes there and nothing else (paulgsc/server, docs/identity.md, "Pairing the desk").
#
# Nothing here may keep an exercise from opening: what goes wrong is a Problem, said in one
# line by whoever asked, and the rest goes on.
import dataclasses, datetime, getpass, hashlib, http.client, json, os, pathlib, re, tempfile, urllib.error, urllib.request, uuid

HOME = pathlib.Path.home()
STATE = pathlib.Path(os.environ.get("XDG_STATE_HOME") or HOME / ".local" / "state") / "reading"
TOKEN = STATE / "desk-token"
# Why the last sending didn't get through, for `reading` to say. Gone once one does.
LAST_PROBLEM = STATE / "last-problem"
# One log an exercise: when it was opened, and each run as `scratch` notes it (SCRATCH_LOG).
# Beside it, `.sent` names what home has answered for.
LOGS = pathlib.Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local" / "share") / "rr" / "log"
API = os.environ.get("READING_HOME_API", "http://127.0.0.1:3000/api/v1")  # the variable is for tests
WEEK = re.compile("[0-9]{4}-w[0-9]{2}")
TIME = re.compile("[0-9]{4}-[0-9]{2}-[0-9]{2}T")
EXERCISE = re.compile(r"([0-9]{4}-w[0-9]{2})-([A-Z][A-Z0-9]{0,5}-[0-9]{1,6})-([1-9][0-9]?)")
# A pause longer than this ends a stretch, and isn't counted.
QUIET = 600
# Home keeps a stretch as it is first told, so one waits this much longer: a run takes its
# time a moment before it writes its line.
SETTLED = 60
# What a line cut short, as a crash does, is ended with, so that it is never read as a whole one.
CUT = " cut short\n"
SCHEMA = "some-ui.rust-desk-week/1"


class Problem(Exception):
    """Why home couldn't be asked or told, in one line."""


# --- home ------------------------------------------------------------------


def ask(method, path, body=None, headers=(), paired=True):
    """(status, headers, bytes) of home's answer."""
    request = urllib.request.Request(API + path, method=method, headers=dict(headers))
    if paired:
        request.add_unredirected_header("Authorization", f"Desk {token()}")
    if body is not None:
        request.data = json.dumps(body).encode()
        request.add_header("Content-Type", "application/json")
    # No proxy and no redirect: home is this machine, and the token goes nowhere else.
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), Stay)
    try:
        try:
            answer = opener.open(request, timeout=5)
        except urllib.error.HTTPError as refusal:
            answer = refusal
        with answer:
            status, headers, got = answer.status, answer.headers, answer.read()
    except (OSError, http.client.HTTPException):
        raise Problem("home didn't answer") from None
    if status == 401 and paired:
        raise Problem("home doesn't know this machine any more: run `reading pair`")
    if status == 429 or status >= 500:
        raise Problem(f"home couldn't take it just now ({status})")
    return status, headers, got


def token():
    try:
        kept = TOKEN.read_text().strip()
    except (OSError, ValueError):
        kept = ""
    if not kept:
        raise Problem("this machine isn't paired with home: run `reading pair`")
    if not re.fullmatch(r"[\w-]+", kept, re.ASCII):  # said without it: a header's own complaint would print it
        raise Problem("this machine's pairing is damaged: run `reading pair`")
    return kept


def understood(got):
    """The object home answered with."""
    try:
        answer = json.loads(got)
    except ValueError:
        answer = None
    if not isinstance(answer, dict):
        raise Problem("home's answer couldn't be read")
    return answer


class Stay(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_):
        return None


def write(path, data, mode=0o600, over=True):
    """Whole or not at all. With over=False the first write wins, and this says whether it was this one."""
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, prefix=f".{path.name}.", delete=False) as part:
        try:
            os.fchmod(part.fileno(), mode)
            part.write(data)
            part.flush()
            os.fsync(part.fileno())
            if over:
                os.replace(part.name, path)
                return True
            os.link(part.name, path)
        except FileExistsError:
            os.unlink(part.name)
            return False
        except BaseException:
            os.unlink(part.name)
            raise
        os.unlink(part.name)
        return True


def pair():
    print("On a computer signed in to the app, ask to pair your desk. It shows a code for ten minutes.")
    code = getpass.getpass("The code (it won't show as you type): ").strip()
    if not code:
        raise Problem("no code, so nothing changed")
    status, _, got = ask("POST", "/auth/desk/finish", {"code": code}, paired=False)
    if status == 422:
        raise Problem("home doesn't know that code. Ask for a new one, and type it here")
    if status != 200:
        raise Problem(f"home refused to pair ({status})")
    answer = understood(got)
    if not (isinstance(answer.get("token"), str) and isinstance(answer.get("expiresAt"), int)):
        raise Problem("home's answer couldn't be read")
    STATE.mkdir(parents=True, exist_ok=True, mode=0o700)
    write(TOKEN, answer["token"].encode())
    LAST_PROBLEM.unlink(missing_ok=True)
    until = datetime.datetime.fromtimestamp(answer["expiresAt"] / 1000)
    return f"Paired. It lasts until {until:%Y-%m-%d}, and longer each day it is used."


# --- the week --------------------------------------------------------------


def newest_week():
    status, _, got = ask("GET", "/rust-desk/weeks")
    if status != 200:
        raise Problem(f"home didn't list its weeks ({status})")
    weeks = understood(got).get("weeks")
    if not isinstance(weeks, list):
        raise Problem("home's answer couldn't be read")
    return next((week for week in weeks if isinstance(week, str) and WEEK.fullmatch(week)), None)


def fetch_week(week, folder, draws):
    """Brings the week's file here if home's is newer, once `draws` has raised nothing over it."""
    held, tag = folder / "week.json", folder / ".week.etag"
    headers = {"If-None-Match": tag.read_text()} if held.exists() and tag.exists() else {}
    status, answered, got = ask("GET", f"/rust-desk/weeks/{week}", headers=headers)
    if status == 304:
        return
    if status == 404:
        raise Problem(f"home has no week {week}")
    if status != 200:
        raise Problem(f"home didn't give the week {week} ({status})")
    answer = understood(got)
    if answer.get("schema") != SCHEMA:
        raise Problem(f"home's {week} is in a format this version of `reading` doesn't know")
    if answer.get("id") != week:
        raise Problem("home's answer couldn't be read")
    draws(got)
    tag.unlink(missing_ok=True)  # so that a file and another file's tag never stand together
    write(held, got, 0o644)
    if answered["ETag"]:
        write(tag, answered["ETag"].encode(), 0o644)


# --- what was worked -------------------------------------------------------


def log_of(name):
    """An exercise's log, or None for one that isn't of a week.

    A week, a ticket and a number name one program for good: home takes a newer revision of a
    week only if it leaves every ticket already there as it was.
    """
    return LOGS / f"{name}.log" if EXERCISE.fullmatch(name) else None


def clock():
    return datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def boot():
    return pathlib.Path("/proc/sys/kernel/random/boot_id").read_text().strip()


def uptime():
    return pathlib.Path("/proc/uptime").read_text().split()[0]


def opened(name, program):
    """Notes that an exercise was opened, and its own program's hash, to tell a changed one by."""
    log = log_of(name)
    if log:
        log.parent.mkdir(parents=True, exist_ok=True)
        with open(log, "a+b") as file:
            if file.seek(0, os.SEEK_END) and file.seek(-1, os.SEEK_END) >= 0 and file.read() != b"\n":
                file.write(CUT.encode())
            file.write(f"{clock()} {boot()} {uptime()} open {hashlib.sha256(program.encode()).hexdigest()}\n".encode())


@dataclasses.dataclass
class Stretch:
    """Work on one exercise with no pause longer than QUIET."""

    at: str
    boot: str
    began: float
    last: float
    runs: int = 0
    done: bool = False

    def over(self, boot_now, uptime_now):
        return self.boot != boot_now or uptime_now - self.last > QUIET + SETTLED


def stretches(lines):
    """The stretches in a log's whole lines, in order. The same log always gives the same ones.

    Opening an exercise and starting a run are what counts as working. Lengths come from the
    machine's uptime, so setting the clock doesn't change them, and none spans a boot.
    """
    found, given, seen, runs = [], set(), set(), {}
    just_opened = False
    for line in lines:
        # DSK1: a line cut short is no line, nor is one with the next written on its end. Each
        # starts with its time, so a time further in shows that.
        if not line.endswith("\n") or line.endswith(CUT) or TIME.search(line, 1):
            continue
        try:
            at, boot_id, up, what, *rest = line[:-1].split(" ")
            began, up = up, float(up)
            if what == "open":
                given.add(rest[0])
                just_opened = True
            elif what == "ran":
                started, status, sha, name = rest
                ours = runs.get((boot_id, started))
                # Done is the exercise's own file, changed from what the page gave, ending well.
                # One that ends once its stretch is over is too late: home may have been told.
                if ours and status == "0" and name == "main.rs" and sha not in given and up - ours.last <= QUIET:
                    ours.done = True
                continue
            elif what != "run" or len(rest) < 2 or not re.fullmatch("[0-9a-f]{64}", rest[0]):
                continue  # the last: its file was gone when it was to be read
        except (ValueError, IndexError):
            continue
        now = found[-1] if found else None
        if not now or now.boot != boot_id or up - now.last > QUIET:
            now = Stretch(at, boot_id, up, up)
            found.append(now)
        now.last = max(now.last, up)  # two lines written at once may be out of order
        if what == "run":
            # Opening an exercise runs it by itself: no work, unless its file is a new one.
            if not (just_opened and rest[0] in given | seen):
                now.runs += 1
                runs[boot_id, began] = now
            seen.add(rest[0])
            just_opened = False
    return found


def waiting():
    """(sent file, body) for each stretch that is over and home hasn't answered for.

    An exercise whose files here can't be read gives (None, the Problem), and the others go on.
    """
    boot_now, uptime_now = boot(), float(uptime())
    for log in sorted(LOGS.glob("*.log")):
        named = EXERCISE.fullmatch(log.stem)
        if not named:
            continue
        sent = log.with_suffix(".sent")
        try:
            known = set(sent.read_text(errors="replace").splitlines()) if sent.exists() else set()
            lines = log.read_text(errors="replace").splitlines(keepends=True)
        except OSError as error:
            yield None, Problem(f"couldn't read what was worked on {log.stem}: {error.strerror}")
            continue
        for each in stretches(lines):
            # Opened and nothing changed is no work to tell of.
            if not each.runs or not each.over(boot_now, uptime_now):
                continue
            # From the log alone, so that telling home again is telling it the same.
            name = str(uuid.uuid5(uuid.NAMESPACE_URL, f"rust-desk {log.stem} {each.boot} {each.began} {each.at}"))
            if name not in known:
                yield sent, {
                    "id": name,
                    "week": named[1],
                    "ticket": named[2],
                    "exercise": int(named[3]),
                    "at": each.at,
                    "seconds": min(int(each.last - each.began), 86400),  # the most home takes, as of runs
                    "runs": min(each.runs, 10000),
                    "done": each.done,
                }


def send():
    """Tells home each stretch it hasn't answered that it has. Any other answer, and it goes again later."""
    refused = None
    try:
        for sent, body in waiting():
            if sent is None:
                refused = body
                continue
            status, _, _ = ask("POST", "/rust-desk/stretches", body)
            if status not in (200, 201):  # the others still go
                why = "it began ahead of the clock, and goes once that time has come" if body["at"] > clock() else status
                refused = Problem(f"home refused work on {body['week']} {body['ticket']}, exercise {body['exercise']} ({why})")
                continue
            try:
                with open(sent, "a") as file:
                    file.write(f"{body['id']}\n")
                    file.flush()
                    os.fsync(file.fileno())
            except OSError as error:  # home has it, and is told the same again
                refused = Problem(f"couldn't note that home has work on {body['week']}: {error.strerror}")
        if refused:
            raise refused
        LAST_PROBLEM.unlink(missing_ok=True)
    except Problem as problem:
        try:
            write(LAST_PROBLEM, f"{problem}\n".encode())
        except OSError:
            pass  # it is said below all the same
        raise


def unsent():
    """What to say about work home doesn't have yet, or None while nothing is wrong."""
    try:
        if not LAST_PROBLEM.exists():
            return None
        why = LAST_PROBLEM.read_text(errors="replace").strip()
        count = sum(1 for sent, _ in waiting() if sent)
    except OSError as error:
        return f"couldn't tell what work home has: {error.strerror}"
    if count:
        return f"{count} {'stretch' if count == 1 else 'stretches'} of work not at home yet: {why}"
    return why if why.startswith("couldn't read") else None
