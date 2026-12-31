# reading: a Typst page with links into code. docs/reading.md
#
#   reading          list my readings
#   reading NAME     open one, or make it from template.typ
#   reading get NAME REPOSITORY@COMMIT:PATH   save one from GitHub, unless it is here
#   reading practice seven steps to learn the note keys
#   reading week     this week of Rust Rounds, from home
#   reading pair     lets this machine ask home for weeks, and tell it what was worked
#   reading stop     close everything it started, and nothing else
#
# Every tmux pane it opens carries the pane option @reading, and only those are ever
# closed. One of them runs `reading _serve`: the live page (tinymist) and the opener,
# which turns a click on a code link into a read-only Vim at that line, and a click on an
# exercise into its scratchpad.
import collections, ctypes, dataclasses, errno, fcntl, hmac, http.client, http.server, itertools, json, os, pathlib, re, secrets
import shutil, signal, socket, subprocess, sys, tempfile, threading, time
from concurrent.futures import ThreadPoolExecutor
from typing import assert_never
from urllib.parse import parse_qs, urlparse

sys.path.insert(0, str(pathlib.Path(__file__).parent))  # -I leaves it out
import desk

HOME = pathlib.Path.home()
READINGS = HOME / "readings"
KEPT = HOME / ".cache" / "readings"
TEMPLATE = pathlib.Path(__file__).with_name("template.typ")
# `reading practice` starts from this instead: seven steps to learn the note keys.
PRACTICE = pathlib.Path(__file__).with_name("practice.typ")
# A reading named for a week is Rust Rounds': this, drawn from the week.json beside it, which is
# the week as home gives it to the desk.
WEEK = pathlib.Path(__file__).with_name("week.typ")
# \n on a line of code writes a note in ~/readings/notes.md.
NOTES = pathlib.Path(__file__).with_name("note.vim")
# An exercise's folder, kept: the one Rust Rounds' own commands use on this machine
# (some-ui, packages/ui/rust-rounds/src/lib/box-commands), so both open the same work.
DESK = pathlib.Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local" / "share") / "rr" / "desk"
# Where those commands kept it before: a cache, which may be cleared.
DESK_BEFORE = pathlib.Path(os.environ.get("XDG_CACHE_HOME") or HOME / ".cache") / "rr" / "desk"
# The scratchpad (docs/rust-scratchpad.md), on a folder it keeps. The variable is for tests.
SCRATCH = [os.environ["READING_SCRATCH"]] if "READING_SCRATCH" in os.environ else ["nix", "develop", "github:paulgsc/scratch#scratchpad", "-c", "scratch"]
# Runs it, and keeps what went wrong on screen. Nix may still hold a scratch from before `keep`.
HELD_OPEN = """
folder=$1; shift
"$@" keep "$folder" && exit
if help=$("$@" --help 2>/dev/null) && ! printf %s "$help" | grep -q "scratch keep"; then
  echo "This machine still has an older scratchpad, which can't keep an exercise. To take the new one:"
  echo "  nix develop --refresh github:paulgsc/scratch#scratchpad -c true"
else
  echo "The scratchpad didn't open."
fi
echo "Enter closes this window. Then click the exercise again."
read -r _
"""
# The only repositories a link may open, each checked out at ~/dev/<name>.
REPOS = ("some-ui", "server")
# What `reading get` may bring from: my public repositories, and the checkout that keeps each
# one's versions. dotfiles isn't checked out there, so its versions sit beside server's own,
# where a page's links find them as `server`.
SOURCES = {"some-ui": "some-ui", "server": "server", "dotfiles": "server"}
# Each part of the path starts with a letter or a digit: no "..", no option.
SOURCE = re.compile(r"([a-z-]+)@([0-9a-f]{40}):((?:[A-Za-z0-9][A-Za-z0-9._-]*/)*[A-Za-z0-9][A-Za-z0-9._-]*\.typ)")
# Fixed, because the ssh config forwards them. The variables are for tests.
PAGE = int(os.environ.get("READING_PAGE_PORT", "3143"))
OPENER = int(os.environ.get("READING_OPENER_PORT", "3142"))
NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,63}")
COMMANDS = ("get", "week", "pair", "stop", "practice")
USAGE = "usage: reading [NAME | get NAME REPOSITORY@COMMIT:PATH | week | pair | stop]"


class Trouble(Exception):
    """Something to tell the person, in one line."""


# --- tmux ------------------------------------------------------------------


def tmux(*args):
    ran = subprocess.run(["tmux", *args], capture_output=True, text=True)
    if ran.returncode:
        raise Trouble(f"tmux {args[0]}: {ran.stderr.strip()}")
    return ran.stdout.strip()


def new_pane(session, title, tag, argv, env=(), front=False):
    """A new window running argv itself (no shell in between), tagged as ours."""
    given = [part for pair in env for part in ("-e", pair)]
    where = [] if front else ["-d"]
    pane = tmux("new-window", *where, "-P", "-F", "#{pane_id}", "-t", f"{session}:", "-n", title, *given, "--", *argv)
    tmux("set-option", "-p", "-t", pane, "@reading", tag)
    return pane


def our_panes():
    """{pane id: (tag, pid)}. No server running means no panes."""
    ran = subprocess.run(["tmux", "list-panes", "-a", "-F", "#{pane_id} #{pane_pid} #{@reading}"], capture_output=True, text=True)
    rows = [row.split(" ", 2) for row in ran.stdout.splitlines()]
    return {pane: (tag, int(pid)) for pane, pid, tag in rows if tag}


# --- stopping --------------------------------------------------------------


def family(pid):
    yield pid
    try:
        children = pathlib.Path(f"/proc/{pid}/task/{pid}/children").read_text().split()
    except OSError:
        return
    for child in children:
        yield from family(int(child))


def modified(swap):
    """The first block of a Vim swap file, if its buffer has unsaved changes.

    Vim marks it with 0x55 at byte 1007. The process is at byte 24 and the file's name at
    byte 108 (struct block0, memline.c).
    """
    with open(swap, "rb") as file:
        head = file.read(1008)
    return head if len(head) == 1008 and head.startswith(b"b0") and head[1007] == 0x55 else None


def unsaved(pid):
    """Files with unsaved changes in the Vims under pid, which keep their swap files open."""
    for each in family(pid):
        try:
            links = list(pathlib.Path(f"/proc/{each}/fd").iterdir())
        except OSError:
            continue
        for link in links:
            try:
                target = os.readlink(link)
                if not re.search(r"\.s[a-z]{2}$", target):
                    continue
                head = modified(link)
            except OSError:
                continue
            if head:
                yield head[108:1007].split(b"\0")[0].decode(errors="replace") or "a file with no name"


def drafting(pid):
    """Whether a Vim under pid has a note begun and not kept or dropped (note.vim)."""
    return any(any((READINGS / "drafts").glob(f"{each}-*.md")) for each in family(pid))


def notes_left():
    """Swap files with notes that a dead Vim never saved. The next Vim wouldn't mention them."""
    for swap in sorted(READINGS.glob(".notes.md.s[a-z][a-z]")):
        head = modified(swap)
        if head and not pathlib.Path(f"/proc/{int.from_bytes(head[24:28], 'little')}").exists():
            yield swap


def stop():
    panes = our_panes()
    waiting = sorted({name for _, pid in panes.values() for name in unsaved(pid)})
    if waiting:
        raise Trouble(f"not saved in Vim yet: {', '.join(waiting)}. Save it (:w) or drop it (:q!), then try again")
    here = os.environ.get("TMUX_PANE")
    for pane in sorted(panes, key=lambda pane: pane == here):  # our own pane last
        subprocess.run(["tmux", "kill-pane", "-t", pane], capture_output=True)
    return len(panes)


def free(port):
    with socket.socket() as probe:
        probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            probe.bind(("127.0.0.1", port))
            return True
        except OSError:
            return False


def wait_free():
    until = time.monotonic() + 5
    while busy := [port for port in (PAGE, OPENER) if not free(port)]:
        if time.monotonic() > until:
            raise Trouble(f"port {' and '.join(map(str, busy))} is used by something reading didn't start, so nothing was opened")
        time.sleep(0.1)


# --- the commands ----------------------------------------------------------


def names():
    return sorted(source.parent.name for source in READINGS.glob("*/reading.typ"))


def list_all():
    opened = {tag for tag, _ in our_panes().values()}
    for name in names():
        print(name + ("  (open)" if name in opened else ""))
    if not names():
        print("No readings yet. `reading NAME` makes one.")


def from_home(name):
    """The week's name, its file brought from home where that can be done. A week that is here opens without."""
    try:
        if name == "week":
            here = [each for each in names() if desk.WEEK.fullmatch(each)]
            try:
                newest = desk.newest_week()
                if not newest:
                    raise desk.Problem("home has no week yet")
                name = newest
            except desk.Problem:
                if not here:
                    raise
                name = here[-1]
        desk.fetch_week(name, READINGS / name, try_drawing)
    except (Trouble, desk.Problem, OSError, ValueError) as problem:  # home's answer, this disk, or an odd tag here
        here = [READINGS / name / file for file in ("reading.typ", "week.json")]
        if name == "week":
            raise Trouble(f"there is no week on this machine, and {problem}") from None
        if not any(each.exists() for each in here):
            raise Trouble(f"the week {name} isn't on this machine, and {problem}") from None
        print(f"Opened as it is here: {problem}")
    return name


def try_drawing(week):
    """Raises Trouble for a week's file this version can't draw, before it takes the place of one it can."""
    with tempfile.TemporaryDirectory(prefix="reading-") as folder:
        page = pathlib.Path(folder) / "reading.typ"
        page.write_bytes(WEEK.read_bytes())
        (page.parent / "week.json").write_bytes(week)
        draw(page)


def draw_week(source):
    """The week's page as this version draws it. One that was changed by hand is kept beside it."""
    if source.read_bytes() != WEEK.read_bytes():
        kept = next(each for n in itertools.count(1) if not (each := source.with_name(f"reading-before-{n}.typ")).exists())
        source.rename(kept)
        source.write_bytes(WEEK.read_bytes())
        print(f"Drawn afresh. The page as it was: ~/{kept.relative_to(HOME)}")
    draw(source)


def draw(source):
    ran = subprocess.run(["typst", "query", str(source), "<exercise>"], capture_output=True, text=True)
    if ran.returncode:
        why = re.search(r"^error: (?:assertion failed: |panicked with: )?(.*)", ran.stderr, re.M)
        raise Trouble(f"this week can't be drawn: {why[1] if why else 'Typst said nothing'}")


def check_name(name):
    if not NAME.fullmatch(name):
        raise Trouble("a name is letters, digits, dots, dashes and underscores")
    if name.startswith("notes.md") or name == "drafts":
        raise Trouble(f"~/readings/{name} is where notes are kept. Pick another name")


def blank(name):
    """What `reading NAME` starts a new reading from."""
    return TEMPLATE.read_text().replace("@NAME@", name).encode()


def get(name, asked):
    """Saves a page of mine from GitHub under that name. The first write wins: one that is here stays as it is."""
    check_name(name)
    if name in COMMANDS or desk.WEEK.fullmatch(name):
        raise Trouble(f"`reading {name}` has a meaning of its own. Pick another name")
    source = SOURCE.fullmatch(asked)
    if not source or source[1] not in SOURCES:
        raise Trouble(f"a page is named REPOSITORY@COMMIT:PATH, with one of {', '.join(SOURCES)}, all 40 digits of the commit, and a path to a .typ file. Nothing was saved")
    repo, commit, path = source.groups()
    page = READINGS / name / "reading.typ"
    shown = f"~/{page.relative_to(HOME)}"
    if not os.path.lexists(page):
        text = bring(repo, commit, path)
        try:
            saved = desk.write(page, text, 0o644, over=False)
        except OSError as error:
            raise Trouble(f"couldn't save {shown} ({error.strerror}), so nothing was saved. ~/readings/{name} has to be a folder you can write in, on a disk with room") from None
        if saved:
            print(f"Saved: {shown}\nTo open it, inside tmux: reading {name}")
            return
    print(f"Already there, and nothing changed: {shown}")
    try:
        here = page.read_bytes() if page.is_file() else None
    except OSError:
        here = None
    if here is None:
        print("It isn't a file that can be read, though. Look at what it is, or get this page under another name.")
        return
    if here == blank(name):
        print("It is the blank page `reading` starts one from. To make room for this one, remove it, then run the same command again:")
        print(f"  rm {shown}")
    elif here != kept_version(repo, commit, path):
        print("It may not be the version you asked for. To have that one too, get it under another name.")
    print(f"To open it, inside tmux: reading {name}")


def kept_version(repo, commit, path):
    """The page at that version if it is on this machine already, or None."""
    try:
        return blob(SOURCES[repo], commit, path) if have(SOURCES[repo], commit) else None
    except Trouble:
        return None


def bring(repo, commit, path):
    """The page's bytes. GitHub gives out a fork's commits under my name too, so only what is on the main branch counts."""
    store = SOURCES[repo]
    checkout = HOME / "dev" / store
    top = git(store, "rev-parse", "--show-toplevel")  # not a repository it only sits in
    if top.returncode or os.path.realpath(os.fsdecode(top.stdout.rstrip(b"\n"))) != os.path.realpath(checkout):
        if os.path.lexists(checkout):
            raise Trouble(f"git can't use ~/dev/{store} as a checkout, and versions of {repo} are kept there. Nothing was saved. To see why: git -C ~/dev/{store} status")
        raise Trouble(f"there is no ~/dev/{store}, and versions of {repo} are kept there. Nothing was saved. To make it: git clone {address(store)} ~/dev/{store}")
    main = git(store, "ls-remote", address(repo), "HEAD", timeout=30).stdout.decode()[:40]
    if not re.fullmatch("[0-9a-f]{40}", main):
        raise Trouble("couldn't reach GitHub, so nothing was saved. Run the same command again once it can be reached")
    if fetch_missing(store, [main, commit], [repo]):
        raise Trouble(f"couldn't get that version of {repo}, so nothing was saved. Run the same command again. If it still fails, check that it was copied whole")
    if git(store, "merge-base", "--is-ancestor", commit, main).returncode:
        if repo == store and git(store, "rev-parse", "--is-shallow-repository").stdout == b"true\n":
            raise Trouble(f"~/dev/{store} holds only part of its history, so that version couldn't be checked, and nothing was saved. To bring the rest: git -C ~/dev/{store} fetch --unshallow")
        raise Trouble(f"that version isn't on the main branch of {repo}, so nothing was saved. Ask for the commit it was merged as")
    try:
        text = blob(store, commit, path)
    except Trouble as trouble:
        raise Trouble(f"{trouble}, so nothing was saved. Run the same command again. If it still fails, see what git says: git -C ~/dev/{store} show {commit}:{path}") from None
    if text is None:
        raise Trouble(f"{repo} has no file {path} at that version, so nothing was saved. Check the path")
    return text


def begin(source, page):
    """A new reading's page, unless one came meanwhile: a `reading get` may have just saved it."""
    if desk.write(source, page, 0o644, over=False):
        print(f"New reading: ~/{source.relative_to(HOME)}")
    elif not source.exists():
        raise Trouble(f"~/{source.relative_to(HOME)} is a link to nothing. Remove it, or make what it points to")


def open_one(name):
    check_name(name)
    if not os.environ.get("TMUX"):
        raise Trouble("run this inside tmux")
    pane = os.environ.get("TMUX_PANE")
    session = tmux("display-message", "-p", *(["-t", pane] if pane else []), "#{session_id}")
    if pane in our_panes():
        raise Trouble("this window belongs to an open reading. Run it from another one")
    if name == "week" or desk.WEEK.fullmatch(name):
        name = from_home(name)
    stop()
    wait_free()

    source = READINGS / name / "reading.typ"
    week_name = desk.WEEK.fullmatch(name)
    week = week_name and (source.parent / "week.json").exists()
    if not source.exists():
        if week_name and not week:
            raise Trouble(f"the week {name} isn't on this machine")
        begin(source, WEEK.read_bytes() if week else PRACTICE.read_bytes() if name == "practice" else blank(name))

    if week:
        draw_week(source)

    ports = (f"READING_PAGE_PORT={PAGE}", f"READING_OPENER_PORT={OPENER}")
    if "READING_SCRATCH" in os.environ:
        ports += (f"READING_SCRATCH={os.environ['READING_SCRATCH']}",)
    serving = new_pane(session, f"{name}-page", name, [os.environ["READING_SELF"], "_serve", name, session], ports)
    state = ""
    until = time.monotonic() + 90
    while not state and time.monotonic() < until:
        time.sleep(0.1)
        if serving not in our_panes():
            state = "failed the page's window closed"
        else:
            state = tmux("show-options", "-pqv", "-t", serving, "@reading-state")
    word, _, note = state.partition(" ")
    if word != "ready":
        stop()
        raise Trouble(note or "the page didn't start in 90 seconds")
    if note:
        print(note)
    vim = new_pane(session, name, name, [shutil.which("vim"), "--cmd", "let g:typst_preview_auto = 0", "--", str(source)])
    for swap in notes_left():
        print(f"A window died with unsaved changes to your notes. To get them back: vim -r ~/{swap.relative_to(HOME)}")
        print("Then save with :w, and delete that file.")
    if late := desk.unsent():
        print(late)
    print(f"Vim is in window {tmux('display-message', '-p', '-t', vim, '#{window_index}')}. The page:")
    print(f"http://localhost:{PAGE}/")


# --- git -------------------------------------------------------------------


def git(repo, *args, timeout=60):
    quiet = {**os.environ, "GIT_TERMINAL_PROMPT": "0"}
    # No housekeeping and no hooks: these are my working checkouts, and a click only reads them.
    argv = ["git", "-C", str(HOME / "dev" / repo), "-c", "gc.auto=0", "-c", "maintenance.auto=false", "-c", "core.hooksPath=/dev/null", *args]
    try:
        return subprocess.run(argv, capture_output=True, timeout=timeout, env=quiet)
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(argv, 124, b"", b"")


def have(repo, commit):
    return git(repo, "cat-file", "-e", commit + "^{commit}").returncode == 0


def address(repo):
    """Over https whatever origin says: tmux has no ssh agent."""
    return f"https://github.com/paulgsc/{repo}.git"


def fetch(store, repo, commits, until):
    """From repo into the checkout `store`. No branch or tag moves."""
    git(store, "fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "--no-recurse-submodules", address(repo), *commits, timeout=max(1, until - time.monotonic()))


def fetch_missing(store, commits, repos=None):
    """The commits that still aren't in the checkout after trying for half a minute.

    From every repository whose versions are kept there, unless told which: nothing holds
    dotfiles' versions in server's checkout, so git may clear them away and they come again.
    """
    until = time.monotonic() + 30
    missing = [commit for commit in commits if not have(store, commit)]
    for repo in repos or [each for each, kept_in in SOURCES.items() if kept_in == store]:
        if missing:
            several = len(missing) > 1
            fetch(store, repo, missing, until)  # all or nothing, so then one by one
            missing = [commit for commit in missing if not have(store, commit)]
            for commit in missing if several else ():
                if time.monotonic() < until:
                    fetch(store, repo, [commit], until)
            missing = [commit for commit in missing if not have(store, commit)]
    return [f"{store} {commit[:10]}" for commit in missing]


def blob(store, commit, path):
    """An ordinary file's bytes at a version, or None if it has none there: a folder, submodule or symlink isn't one."""
    # One row, "mode type id<tab>path".
    row = git(store, "ls-tree", "-z", commit, "--", path)
    if row.returncode == 0 and not re.fullmatch(r"100\d+ blob [0-9a-f]+\t" + re.escape(path) + "\0", row.stdout.decode(errors="replace")):
        return None
    found = git(store, "cat-file", "blob", f"{commit}:{path}")
    if row.returncode or found.returncode:
        raise Trouble(f"couldn't read {path} from ~/dev/{store}")
    return found.stdout


def linked_commits(source):
    """{repo: commits} over the reading's links, as Typst itself lays them out."""
    ran = subprocess.run(["typst", "query", str(source), "link", "--field", "dest"], capture_output=True, text=True)
    found = collections.defaultdict(set)
    for dest in json.loads(ran.stdout) if ran.returncode == 0 else ():
        url = urlparse(dest) if isinstance(dest, str) else None
        if url and url.path == "/open":
            asked = {k: v[0] for k, v in parse_qs(url.query).items()}
            if asked.get("repo") in REPOS and re.fullmatch("[0-9a-f]{40}", asked.get("at", "")):
                found[asked["repo"]].add(asked["at"])
    return found


# --- what a click opens ----------------------------------------------------


@dataclasses.dataclass(frozen=True)
class Code:
    """A file at a version of a repository, read at a line."""

    repo: str
    at: str
    file: str
    line: str


@dataclasses.dataclass(frozen=True)
class Exercise:
    """An exercise of the reading that is open, by its ticket and its number there."""

    ticket: str
    n: str


def asked_for(query, key):
    """What a click's address names, or None. It names a thing in the page and never carries one."""
    try:
        fields = {name: value for name, (value,) in parse_qs(query, keep_blank_values=True).items()}
    except ValueError:  # a name given twice
        return None
    if not hmac.compare_digest(fields.pop("key", "").encode(), key.encode()):
        return None
    if fields.keys() == {"repo", "at", "file", "line"}:
        repo, at, path, line = (fields[name] for name in ("repo", "at", "file", "line"))
        plain = re.fullmatch(r"[\w.@$()+,~=\[\]/-]+", path) and ".." not in path and path[0] not in "/-"
        if repo in REPOS and re.fullmatch("[0-9a-f]{40}", at) and re.fullmatch("[1-9][0-9]{0,5}", line) and plain:
            return Code(repo, at, path, line)
    if fields.keys() == {"ticket", "n"}:
        if re.fullmatch("[A-Z][A-Z0-9]{0,5}-[0-9]{1,6}", fields["ticket"]) and re.fullmatch("[1-9][0-9]?", fields["n"]):
            return Exercise(fields["ticket"], fields["n"])
    return None


# --- the opener ------------------------------------------------------------

clicking = threading.Lock()  # one click at a time picks the window, so two can't both open one
clicks = itertools.count(1)
newest = 0  # the last click shown


def show_vim(click, session, title, tag, argv):
    """In the one code window, over the file it had, so clicks don't pile Vims up.

    One that holds unsaved text or words in a note is left alone, and another opens. False if
    a later click is already shown: this one waited for its version, and mustn't replace it.
    """
    global newest
    with clicking:
        if click < newest:
            return False
        form = "#{pane_id} #{window_id} #{window_panes} #{?@reading-code,1,0}"
        rows = [row.split(" ") for row in tmux("list-panes", "-s", "-t", f"{session}:", "-F", form).splitlines()]
        code = {pane: (window, alone == "1") for pane, window, alone, ours in rows if ours == "1"}
        for pane, (_, pid) in our_panes().items():
            if pane in code and not drafting(pid) and not any(unsaved(pid)):
                window, alone = code[pane]
                tmux("respawn-pane", "-k", "-t", pane, "--", *argv)
                if alone:  # beside someone else's pane, the window's name is theirs
                    tmux("rename-window", "-t", window, "--", title)
                tmux("select-window", "-t", f"{session}:{window}")  # not another session's view of it
                tmux("select-pane", "-t", pane)
                break
        else:
            pane = new_pane(session, title, tag, argv, front=True)
            tmux("set-option", "-p", "-t", pane, "@reading-code", "1")
        newest = click
        return True


def show(asked, session, tag):
    """(status, words) for one click."""
    click = next(clicks)
    try:
        match asked:
            case None:
                return 403, "not a link from the reading that is open"
            case Code():
                return show_code(click, asked, session, tag)
            case Exercise():
                return show_exercise(click, asked, session, tag)
            case _:
                assert_never(asked)
    except Trouble as trouble:
        return 500, str(trouble)


def starter(name, exercise):
    """The program the open page gives this exercise, as Typst reads the page. None if it has none."""
    source = READINGS / name / "reading.typ"
    try:
        ran = subprocess.run(["typst", "query", str(source), "<exercise>", "--field", "value"], capture_output=True, text=True, timeout=20)
    except subprocess.TimeoutExpired:
        raise Trouble("reading the page took too long") from None
    if ran.returncode:
        raise Trouble("the page has a mistake in it, so its exercises can't be read. Fix it, then click again")
    for each in json.loads(ran.stdout):
        if (each["ticket"], str(each["n"])) == (exercise.ticket, exercise.n):
            return each["program"].rstrip("\n") + "\n"
    return None


def desk_folder(name):
    """The exercise's kept folder, with what an older command left in the cache brought here first.

    The phone's command keeps the same rules (some-ui, box-commands, `deskFolder`).
    """
    folder, before = DESK / name, DESK_BEFORE / name
    if before.is_dir() and not (folder.exists() and before.samefile(folder)):
        # A link, or a swap file: a Vim has it open, or died there with text that is found by its place.
        if before.is_symlink() or any(before.glob(".*.sw?")):
            if not folder.is_dir():
                return before
        else:
            # Never into a folder that is there: then it goes beside, and both are kept.
            to = next((each for each in (folder, DESK / f"{name}-from-cache") if not os.path.lexists(each)), None)
            if to:
                DESK.mkdir(parents=True, exist_ok=True)
                try:
                    before.rename(to)  # an open editor follows it
                except OSError as error:
                    if error.errno != errno.EXDEV:
                        raise
                    # Another disk: copied, put in place in one step, and only then removed.
                    with tempfile.TemporaryDirectory(prefix=".moving.", dir=DESK) as part:
                        shutil.copytree(before, pathlib.Path(part) / "desk", symlinks=True)
                        (pathlib.Path(part) / "desk").rename(to)
                    shutil.rmtree(before)
    folder.mkdir(parents=True, exist_ok=True)
    return folder


def noted(reading, which, program):
    """Has the runs of a week's exercise noted, for home to be told how long it was worked on."""
    log = desk.log_of(f"{reading}-{which}")
    if not log or not (READINGS / reading / "week.json").exists():
        return ()
    try:
        desk.opened(f"{reading}-{which}", program)
    except OSError as error:  # the exercise matters more
        say = f"this work won't be counted: {error.strerror}"
        print(say, flush=True)
        # On screen too, over the status line of the window that is about to open.
        tmux("display-message", "-d", "15000", say)
        return ()
    return (f"SCRATCH_LOG={log}",)


def show_exercise(click, exercise, session, tag):
    """Its scratchpad, in a window of its own: the one it has, or a new one on its kept folder."""
    global newest
    came = time.monotonic()
    which = f"{exercise.ticket}-{exercise.n}"
    # One that is open is shown whatever the page says now: it may have a mistake half typed.
    program = None
    if which not in tmux("list-panes", "-a", "-F", "#{@reading-exercise}").splitlines():
        program = starter(tag, exercise)
        if program is None:
            return 404, "this page has no such exercise"
    with clicking:
        if click < newest:  # a later click is already shown
            return (409, "you clicked something else while this was opening. Click it again") if time.monotonic() - came > 2 else (200, "")
        rows = [row.split(" ") for row in tmux("list-panes", "-a", "-F", "#{pane_id} #{window_id} #{session_id} #{?@reading-exercise,#{@reading-exercise},-}").splitlines()]
        # Ours first: a window can be in several sessions, or have been moved out of this one.
        open_in = sorted((where != session, where, window, pane) for pane, window, where, held in rows if held == which)
        if open_in:
            elsewhere, where, window, pane = open_in[0]
            tmux("select-window", "-t", f"{where}:{window}")
            tmux("select-pane", "-t", pane)
            if elsewhere:
                newest = click
                return 409, "that exercise is open in another tmux session, so it wasn't opened twice"
        elif program is None:  # it closed just now
            return 409, "that exercise was closing. Click it again"
        else:
            try:
                folder = desk_folder(f"{tag}-{which}")
                desk.write(folder / "main.rs", program.encode(), 0o644, over=False)
            except (OSError, shutil.Error) as error:
                raise Trouble(f"couldn't make the exercise's folder: {error}") from None
            pane = new_pane(session, which, tag, ["/bin/sh", "-c", HELD_OPEN, "sh", str(folder), *SCRATCH], noted(tag, which, program), front=True)
            tmux("set-option", "-p", "-t", pane, "@reading-exercise", which)
        newest = click
    return 200, ""


def show_code(click, code, session, tag):
    """Its file, read-only, in the one code window."""
    came = time.monotonic()
    repo, at, path, line = code.repo, code.at, code.file, code.line
    if fetch_missing(repo, [at]):
        return 404, f"couldn't get that version of {repo}"
    text = blob(repo, at, path)
    if text is None:
        return 404, "no such file at that version"
    kept = KEPT / repo / at / path
    if not kept.is_file() or kept.read_bytes() != text:
        kept.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(dir=kept.parent, delete=False) as part:
            part.write(text)
        os.chmod(part.name, 0o444)
        os.replace(part.name, kept)
    # The file is only text here: its modelines set nothing. An autocommand, because the
    # vimrc turns the option back on after any --cmd has run.
    # It has a swap file, so that unsaved() sees text typed there. Two windows on one file are
    # normal here, so shortmess A: no questions about it.
    vim = [shutil.which("vim"), "-R", "--cmd", "set shortmess+=A", "--cmd", "autocmd BufReadPre * setlocal nomodeline", "--cmd", "let g:ale_enabled = 0"]
    vim += ["-S", str(NOTES), "--cmd", "let g:typst_preview_auto = 0", f"+{line}", "-c", "normal! zz", "--", str(kept)]
    # Clicks at almost the same moment: the last one is what was wanted, and nothing is said.
    if not show_vim(click, session, kept.name, tag, vim) and time.monotonic() - came > 2:
        return 409, "you clicked something else while this was being fetched. It's here now: click it again"
    return 200, ""


def opener(key, session, tag):
    hosts = {f"localhost:{OPENER}", f"127.0.0.1:{OPENER}"}

    class Opener(http.server.BaseHTTPRequestHandler):
        timeout = 20

        def do_GET(self):
            url = urlparse(self.path)
            if self.headers.get("Host") not in hosts or url.path != "/open":
                code, words = 404, "nothing here: use a link in the reading"
            else:
                code, words = show(asked_for(url.query, key), session, tag)
            # A link opens in a new tab. When it worked, that tab closes itself.
            body, kind = (words, "text/plain") if words else ("<script>close()</script>", "text/html")
            self.send_response(code)
            self.send_header("Content-Type", f"{kind}; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body.encode())
            print(code, words or "opened", flush=True)

        def log_message(self, *_):  # the default would print the link, key and all
            pass

    # Threads, because Firefox opens spare connections and says nothing on them: one at a
    # time, a click waits seconds behind them.
    return http.server.ThreadingHTTPServer(("127.0.0.1", OPENER), Opener)


def page_answers():
    try:
        page = http.client.HTTPConnection("127.0.0.1", PAGE, timeout=2)
        page.request("GET", "/")
        return page.getresponse().status == 200
    except OSError:
        return False


def serve(name, session):
    pane = os.environ["TMUX_PANE"]
    say = lambda state: tmux("set-option", "-p", "-t", pane, "@reading-state", state)
    source = READINGS / name / "reading.typ"
    key = secrets.token_hex(16)
    try:
        server = opener(key, session, name)
    except OSError as error:
        return say(f"failed the opener didn't start: {error.strerror}")
    threading.Thread(target=server.serve_forever, daemon=True).start()

    argv = ["tinymist", "preview", "--no-open", "--data-plane-host", f"127.0.0.1:{PAGE}"]
    argv += ["--control-plane-host", "127.0.0.1:0"]  # its fixed default would clash with a second preview
    argv += ["--input", f"key={key}", "--input", f"opener=http://localhost:{OPENER}", str(source)]
    libc = ctypes.CDLL(None)
    die_with_me = lambda: libc.prctl(1, signal.SIGTERM)  # PR_SET_PDEATHSIG
    page = subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", preexec_fn=die_with_me)
    last = collections.deque(maxlen=3)

    def pass_on():
        for row in page.stdout:
            last.append(row.strip().replace(key, "<key>"))
            print(last[-1], flush=True)

    reader = threading.Thread(target=pass_on, daemon=True)
    reader.start()

    with ThreadPoolExecutor() as pool:
        commits = linked_commits(source)
        lost = [each for rest in pool.map(lambda repo: fetch_missing(repo, sorted(commits[repo])), commits) for each in rest]
    until = time.monotonic() + 20
    while page.poll() is None and not page_answers() and time.monotonic() < until:
        time.sleep(0.1)
    if page.poll() is not None or not page_answers():
        reader.join(1)
        return say("failed the page didn't start: " + " / ".join(last))
    say("ready" + (f" Couldn't get these versions, so their links won't open: {', '.join(lost)}" if lost else ""))

    page.wait()
    server.shutdown()
    server.server_close()
    print("\nThe page has stopped. `reading stop` tidies up, or press Enter to close this window.")
    sys.stdin.readline()


def main(args):
    if args[:1] == ["_serve"] and len(args) == 3:
        return serve(*args[1:])
    if args in (["pair"], ["week"], ["get"]) and (READINGS / args[0] / "reading.typ").exists():
        raise Trouble(f"`reading {args[0]}` is a command. Give your reading of that name another: mv ~/readings/{args[0]} ~/readings/NAME")
    if args == ["_send"]:
        return desk.send() if desk.TOKEN.exists() else None
    if args == ["pair"]:
        return print(desk.pair())
    if args and args[0] in ("-h", "--help"):
        return print(USAGE)
    if len(args) == 3 and args[0] == "get":
        return get(*args[1:])
    if args == ["get"] or len(args) > 1 or (args and args[0].startswith("-")):
        raise Trouble(USAGE)
    if not args:
        return list_all()
    KEPT.mkdir(parents=True, exist_ok=True)
    with open(KEPT / ".lock", "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Trouble("another reading command is still running") from None
        if args == ["stop"]:
            print("Closed." if stop() else "Nothing was open.")
        else:
            open_one(args[0])


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (Trouble, desk.Problem) as trouble:
        sys.exit(f"reading: {trouble}")
    except KeyboardInterrupt:
        sys.exit(130)
