#!/usr/bin/env python3
"""binlink: pick which scripts and binaries from your source folders are symlinked into ~/.local/bin.

binlink         interactive picker
binlink FILE    link FILE into BIN_DIR as is (and add it to the picker unless a folder already covers it)
binlink -l      list the links that point into your folders
binlink -h      this help

  up/down (j/k) move · space link/unlink (on a folder: all of it) · r rename link · h/l fold/unfold folder (ctrl: all)
  s sort: config order (added) → name → folder
  o overwrite a symlink already holding the name · a add folder or file · d remove folder/file · enter apply
  q quit without changes. A folder holding a single command shows as that one row: "name (path/to/file)".

A file counts as a command when it is executable, starts with #!, or ends in .sh/.bash/.zsh.
A file added by hand is linked whatever it is. Native binaries (Mach-O/ELF, per `file`) named after
their repo, CODE_DIR/<repo>/**/<repo>[.ext] up to 3 dirs deep, are listed under CODE_DIR without
being added; hidden dirs are skipped there.
Folders are scanned recursively, build output included: in a cargo target/ only the top of each
profile dir (debug/, release/) is looked at, in a virtualenv only bin/, narrowed to the
[project.scripts] of the pyproject.toml beside it so dependency commands stay out.

Folders live in ~/.config/binlink/config.json. The first run seeds them from the folders your
existing links in BIN_DIR point into under CODE_DIR. Removing a folder leaves its links alone.
Folding (h/l) and the sort (s) are saved there the moment you change them, even if you quit with q.
Broken links (pointing into CODE_DIR or a folder at something that's gone) are listed on startup
and by -l; o on a row relinks over one. Regular files in BIN_DIR are never overwritten.
Env: BIN_DIR (default ~/.local/bin), CODE_DIR (default ~/code)

Windows: a symlink can't run a script there (no #!), so a name is held by a launcher pair
instead: <name>.ps1 for PowerShell and an extensionless <name> for Git Bash, both marked with
a "# binlink: <target>" line. Shell scripts run through Git Bash, .py through the py launcher.
.exe targets stay real symlinks (<name>.exe). zsh scripts are left out: nothing runs them.
"""
from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import stat
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path

IS_WIN = os.name == "nt"
if IS_WIN:
    import msvcrt
    for _s in (sys.stdout, sys.stderr):   # a pipe gets the ANSI code page there, which has no → or ◉
        if hasattr(_s, "reconfigure"):
            _s.reconfigure(encoding="utf-8", errors="replace")
else:
    import select
    import termios
    import tty

try:
    import tomllib
except ImportError:   # python < 3.11: venvs list all of bin/
    tomllib = None

HOME        = Path.home()
BIN_DIR     = Path(os.environ.get("BIN_DIR") or HOME / ".local/bin").expanduser()
def _code_dir() -> str:
    if os.environ.get("CODE_DIR"):
        return os.environ["CODE_DIR"]
    loader = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config") / "dotfiles/load.sh"
    if loader.is_file():
        return subprocess.check_output(["sh", "-c", '. "$1"; printf "%s" "${CODE_DIR:-$HOME/code}"', "sh", str(loader)], text=True)
    return str(HOME / "code")


CODE_DIR    = Path(_code_dir()).expanduser()
CONFIG_PATH = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config") / "binlink" / "config.json"

BOLD   = "\033[1m"
DIM    = "\033[2m"
GREEN  = "\033[32m"
RED    = "\033[31m"
CYAN   = "\033[36m"
YELLOW = "\033[33m"
RESET  = "\033[0m"
CHECK  = "◉"
EMPTY  = "◯"
HALF   = "◐"
ARROW  = "▸"

# ponytail: pruned by name; a command kept under one of these needs its dir added as a folder of its own
SKIP_DIRS   = {".git", ".hg", "node_modules", "__pycache__", ".mypy_cache", ".pytest_cache", ".ruff_cache",
               ".tox", ".cache", ".claude", ".worktrees", "tests", "test", "testdata", "fixtures", "CMakeFiles"}
CARGO_JUNK  = {"deps", "build", "incremental", ".fingerprint", "examples"}   # hashed test bins, build scripts
SHELL_EXTS  = {".sh", ".bash", ".zsh"}   # a shell runs these through sh even without #! or +x
SCRIPT_EXTS = SHELL_EXTS | {".py", ".js", ".mjs", ".cjs", ".ts", ".rb", ".pl", ".lua"}
VENV_NOISE  = re.compile(r"(python|pip)[\d.]*")
SORTS       = ("added", "name", "folder")
VENV_BIN    = "bin"

# Windows: no exec bit, so these extensions are what makes a file a command; the name drops them
WIN_BINARY_EXTS = {".exe", ".com"}                       # symlinked as-is
WIN_NATIVE_EXTS = WIN_BINARY_EXTS | {".ps1", ".cmd", ".bat"}
WIN_HOLDER_EXTS = ("", ".ps1", ".exe", ".com", ".cmd", ".bat")   # what can answer to a name on PATH
SHIM_MARK       = "# binlink: "
EXT_PROGS = {".sh": "bash", ".bash": "bash", ".zsh": "zsh", ".py": "python", ".js": "node", ".mjs": "node",
             ".cjs": "node", ".ts": "node", ".ps1": "pwsh", ".cmd": "cmd", ".bat": "cmd", ".rb": "ruby",
             ".pl": "perl", ".lua": "lua"}
NAME_EXTS = SCRIPT_EXTS | WIN_NATIVE_EXTS if IS_WIN else SCRIPT_EXTS
if IS_WIN:   # venvs keep their commands in Scripts\ next to python.exe, pip.exe and activate.*
    VENV_NOISE = re.compile(r"(python|pythonw|pip)[\d.]*|activate|deactivate|activate_this|pydoc", re.I)
    VENV_BIN = "Scripts"


def _short(p: str | Path) -> str:
    p = str(p)
    return "~" + p[len(str(HOME)):] if p == str(HOME) or p.startswith(str(HOME) + os.sep) else p


def _abs(p: str) -> str:
    return os.path.abspath(os.path.expanduser(p))


def is_command(p: str) -> bool:
    name = os.path.basename(p)
    ext = os.path.splitext(name)[1].lower()
    if name.startswith(".") or VENV_NOISE.fullmatch(os.path.splitext(name)[0] if IS_WIN else name):
        return False
    try:
        st = os.lstat(p)
    except OSError:
        return False
    if not stat.S_ISREG(st.st_mode):   # symlinks (venv python*) point elsewhere: link the real thing
        return False
    if IS_WIN:   # the exec bit is faked from the extension here, so it says nothing about scripts
        if ext in WIN_NATIVE_EXTS:
            return True
        if (ext in SHELL_EXTS or _has_shebang(p)) and interpreter(p)[0] != "zsh":
            return True
        return False
    if ext in SHELL_EXTS or (st.st_mode & 0o111 and (not ext or ext in SCRIPT_EXTS)):
        return True   # +x with any other extension is a .dylib, .so or a stray mode bit
    try:
        with open(p, "rb") as f:
            return f.read(2) == b"#!"
    except OSError:
        return False


def _has_shebang(p: str) -> bool:
    try:
        with open(p, "rb") as f:
            return f.read(2) == b"#!"
    except OSError:
        return False


def interpreter(p: str) -> list[str]:
    """argv that runs script p on Windows: its #! line (through env, flags dropped), else its extension's program."""
    try:
        with open(p, "rb") as f:
            first = f.read(256).split(b"\n", 1)[0].decode(errors="replace").strip()
    except OSError:
        first = ""
    argv = first[2:].split() if first.startswith("#!") else []
    if argv and os.path.basename(argv[0]) == "env":
        argv = [a for a in argv[1:] if not a.startswith("-")]   # env -S uv run --script -> uv run --script
    if not argv:
        argv = [EXT_PROGS.get(os.path.splitext(p)[1].lower(), "bash")]
    prog = re.sub(r"\.exe$", "", os.path.basename(argv[0]), flags=re.I)
    prog = "python" if re.fullmatch(r"python[\d.]*", prog) else "bash" if prog in ("sh", "dash") else prog
    return [prog, *argv[1:]]


def project_scripts(venv: str) -> set[str] | None:
    """[project.scripts] names of the pyproject.toml next to a venv; None means keep all of bin/."""
    try:
        with open(os.path.join(os.path.dirname(venv), "pyproject.toml"), "rb") as f:
            return set(tomllib.load(f)["project"]["scripts"]) or None
    except (AttributeError, OSError, KeyError, TypeError, ValueError):
        return None


def scan(folder: str) -> list[str]:
    if os.path.isfile(_abs(folder)):   # a file added by hand
        return [_abs(folder)]
    out = []
    for dirpath, dirs, files in os.walk(_abs(folder)):
        if "pyvenv.cfg" in files:                          # virtualenv: commands only in bin/
            dirs[:], files = [d for d in dirs if d == VENV_BIN], []
        elif {"deps", ".fingerprint"} <= set(dirs):        # cargo profile dir: binaries sit on top
            dirs[:] = [d for d in dirs if d not in CARGO_JUNK]
        dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS)
        venv = os.path.dirname(dirpath)                    # bin/ reached from the venv or listed directly
        names = project_scripts(venv) if os.path.basename(dirpath) == VENV_BIN and os.path.isfile(os.path.join(venv, "pyvenv.cfg")) else None
        out += [p for p in (os.path.join(dirpath, f) for f in sorted(files))
                if is_command(p) and (names is None or _venv_name(p) in names)]
    return out


def _venv_name(p: str) -> str:
    """Name a venv entry point goes by in [project.scripts]: Windows ones are <name>.exe."""
    return os.path.splitext(os.path.basename(p))[0] if IS_WIN else os.path.basename(p)


def _native_exe(p: str) -> bool:
    if os.path.islink(p):
        return False
    if IS_WIN:   # no `file` there; a repo binary is <repo>.exe
        return os.path.splitext(p)[1].lower() == ".exe"
    try:
        desc = subprocess.run(["file", "-b", "--", p], capture_output=True, text=True).stdout
    except OSError:   # no `file` (minimal Alpine): nothing auto-found
        return False
    first = desc.split("\n", 1)[0]   # fat Mach-O adds a line per arch
    return "executable" in first and ("Mach-O" in first or "ELF" in first)


def repo_binaries() -> list[str]:
    """Native executables named after their repo: CODE_DIR/<repo>/**/<repo>[.ext], at most 3 dirs down."""
    try:
        repos = sorted((e for e in os.scandir(CODE_DIR) if e.is_dir() and not e.name.startswith(".")), key=lambda e: e.name)
    except OSError:
        return []
    out = []
    for repo in repos:
        for dirpath, dirs, files in os.walk(repo.path):
            # depth cap: a full walk of ~/code takes seconds, repo binaries sit near the top (target/release/x)
            deep = dirpath[len(repo.path):].count(os.sep) >= 3
            dirs[:] = [] if deep else sorted(d for d in dirs if d not in SKIP_DIRS and not d.startswith("."))
            out += [p for p in (os.path.join(dirpath, f) for f in sorted(files) if os.path.splitext(f)[0] == repo.name)
                    if _native_exe(p)]
    return out


def default_name(p: str) -> str:
    stem, ext = os.path.splitext(os.path.basename(p))
    return stem if ext.lower() in NAME_EXTS else os.path.basename(p)


# ── links: a symlink per name; on Windows a launcher pair (see the docstring) ──

def _shim_target(p: str) -> str | None:
    """Target recorded in a Windows binlink launcher, None for any other file."""
    try:
        with open(p, "rb") as f:
            head = f.read(1024).decode(errors="replace").splitlines()[:3]
    except OSError:
        return None
    return next((l[len(SHIM_MARK):].strip() for l in head if l.startswith(SHIM_MARK)), None)


def _entry_target(p: str | Path) -> str | None:
    """Where a symlink or a launcher of ours points, as written; None when it's neither."""
    if os.path.islink(p):
        return os.readlink(p)
    return _shim_target(str(p)) if IS_WIN and os.path.isfile(p) else None


def _entry_real(p: str | Path) -> str | None:
    if os.path.islink(p):
        return os.path.realpath(p)
    t = _shim_target(str(p)) if IS_WIN and os.path.isfile(p) else None
    return os.path.realpath(t) if t else None


def _held_by(name: str) -> list[Path]:
    """The BIN_DIR entries answering to name: just name, or on Windows also its .ps1/.exe/... twins."""
    return [p for p in (BIN_DIR / (name + e) for e in (WIN_HOLDER_EXTS if IS_WIN else ("",))) if os.path.lexists(p)]


def holder(name: str) -> tuple[str | None, str | None]:
    """("link", target) when name is held by a symlink/launcher, ("file", None) by anything else, else (None, None)."""
    held = _held_by(name)
    targets = [_entry_target(p) for p in held]
    if not held:
        return None, None
    return ("file", None) if None in targets else ("link", targets[0])


def link_real(name: str) -> str | None:
    held = _held_by(name)
    return _entry_real(held[0]) if held else None


def _link_name(entry: str) -> str:
    stem, ext = os.path.splitext(entry)
    return stem if IS_WIN and ext.lower() in WIN_HOLDER_EXTS else entry


def _managed() -> list[tuple[str, str]]:
    """(name, resolved target) of every symlink in BIN_DIR, and on Windows every launcher of ours."""
    out: list[tuple[str, str]] = []
    if BIN_DIR.is_dir():
        for e in sorted(os.scandir(BIN_DIR), key=lambda e: e.name):
            real = _entry_real(e.path)
            if real is not None and (_link_name(e.name), real) not in out:
                out.append((_link_name(e.name), real))
    return out


def _git_bash() -> str:
    git = shutil.which("git")
    cand = os.path.join(os.path.dirname(os.path.dirname(git)), "bin", "bash.exe") if git else ""
    return cand if os.path.isfile(cand) else r"C:\Program Files\Git\bin\bash.exe"


def _launchers(path: str) -> tuple[str, str]:
    """(PowerShell, Git Bash) launcher bodies that run path with its interpreter and pass args, stdin and exit code."""
    psq = lambda s: "'" + s.replace("'", "''") + "'"
    shq = lambda s: "'" + s.replace("'", "'\\''") + "'"
    fwd = path.replace("\\", "/")
    prog, *extra = interpreter(path)
    if prog == "bash":
        ps, sh = [_git_bash(), fwd], ["bash", fwd]
    elif prog in ("pwsh", "cmd"):
        ps, sh = [path], (["pwsh", "-NoLogo", "-NoProfile", "-File", fwd] if prog == "pwsh" else ["cmd", "//c", path])
    elif prog == "python":
        py = ["py", "-3"] if shutil.which("py") else ["python"]   # an explicit -3 beats the script's #!
        ps = sh = [*py, *extra, path]
    else:
        ps = sh = [prog, *extra, path]
    call = "& " + " ".join(map(psq, ps)) + " @args"
    ps1 = (f"{SHIM_MARK}{path}\n# Generated by binlink: manage with binlink, not by hand.\n"
           f"if ($MyInvocation.ExpectingInput) {{ $input | {call} }} else {{ {call} }}\nexit $LASTEXITCODE\n")
    bash = f"#!/usr/bin/env bash\n{SHIM_MARK}{path}\nexec {' '.join(map(shq, sh))} \"$@\"\n"
    return ps1, bash


def make_link(path: str, name: str) -> None:
    if not IS_WIN:
        os.symlink(path, BIN_DIR / name)
        return
    ext = os.path.splitext(path)[1].lower()
    if ext in WIN_BINARY_EXTS:
        os.symlink(path, BIN_DIR / (name + ext))
        return
    made = []
    try:
        for dst, body in zip((BIN_DIR / (name + ".ps1"), BIN_DIR / name), _launchers(path)):
            with open(dst, "x", encoding="utf-8", newline="\n") as f:   # x: never clobber anything
                f.write(body)
            made.append(dst)
    except OSError:
        for dst in made:
            os.remove(dst)
        raise


def remove_link(name: str) -> None:
    for p in _held_by(name):
        if _entry_real(p) is not None:   # ours: a symlink or a launcher, never a plain file
            os.remove(p)


def rename_link(old: str, new: str, path: str) -> None:
    if IS_WIN:   # launchers carry no name of their own: write the new pair, then drop the old one
        make_link(path, new)
        remove_link(old)
    else:
        os.rename(BIN_DIR / old, BIN_DIR / new)


def current_links() -> dict[str, list[str]]:
    """Resolved target -> names in BIN_DIR (symlinks, or Windows launchers) pointing at it."""
    links: dict[str, list[str]] = {}
    for name, real in _managed():
        links.setdefault(real, []).append(name)
    return links


def broken_links(folders: list[str]) -> list[tuple[str, str]]:
    """(name, target) of the dangling links in BIN_DIR that point into CODE_DIR or a folder."""
    roots = tuple(os.path.normcase(os.path.realpath(p) + os.sep) for p in [CODE_DIR, *map(_abs, folders)])
    return [(n, t) for n, t in _managed() if not os.path.exists(t) and os.path.normcase(t).startswith(roots)]


def load_config() -> dict:
    global _config_corrupt
    try:
        return json.loads(CONFIG_PATH.read_text())
    except json.JSONDecodeError as e:
        print(f"binlink: {CONFIG_PATH}: {e}; using defaults without overwriting it", file=sys.stderr)
        _config_corrupt = True
    except FileNotFoundError:
        pass
    code = os.path.realpath(CODE_DIR) + os.sep
    return {"folders": sorted({_short(os.path.dirname(t)) for t in current_links() if t.startswith(code)})}

_config_corrupt = False

def save_config(cfg: dict) -> None:
    if _config_corrupt:
        print(f"binlink: not saving over corrupt {CONFIG_PATH}", file=sys.stderr)
        return
    CONFIG_PATH.parent.mkdir(parents=True, exist_ok=True)
    tmp = CONFIG_PATH.with_suffix(".tmp")
    tmp.write_text(json.dumps(cfg, indent=2) + "\n")
    tmp.replace(CONFIG_PATH)


@dataclass
class FolderRow:
    path: str            # as stored in the config
    is_new: bool = False
    collapsed: bool = False
    auto: bool = False   # repo binaries found under CODE_DIR; never saved as a folder


@dataclass
class ToolRow:
    folder: str
    path: str
    real: str
    name: str
    linked: list[str] = field(default_factory=list)   # names in BIN_DIR that point at it now
    want: bool = False
    force: bool = False   # replace a foreign symlink already sitting at BIN_DIR/name

    @property
    def changed(self) -> bool:
        return self.want != bool(self.linked) or (self.want and self.name not in self.linked)


Row = FolderRow | ToolRow


def folder_rows(folder: str, links: dict[str, list[str]], seen: set[str], is_new: bool = False,
                paths: list[str] | None = None) -> list[Row]:
    rows: list[Row] = [FolderRow(folder, is_new)]
    for p in scan(folder) if paths is None else paths:
        real = os.path.realpath(p)
        if real in seen:   # nested or overlapping folders: the first one owns the file
            continue
        seen.add(real)
        names = links.get(real, [])
        rows.append(ToolRow(folder, p, real, names[0] if names else default_name(p), names, bool(names)))
    return rows


def build_rows(cfg: dict) -> list[Row]:
    links, seen, rows = current_links(), set(), []
    shut = set(cfg.get("collapsed", []))
    for f in cfg.get("folders", []):
        new = folder_rows(f, links, seen)
        new[0].collapsed = f in shut
        rows += new
    auto = folder_rows(_short(CODE_DIR), links, seen, paths=repo_binaries())   # last: configured folders own a file
    if len(auto) > 1:
        auto[0].auto, auto[0].collapsed = True, auto[0].path in shut
        rows += auto
    return rows


def taken(rows: list[Row], row: ToolRow, name: str) -> str | None:
    """Why row can't be linked as name, or None. Symlinks only get replaced with row.force; files never."""
    if any(r is not row and isinstance(r, ToolRow) and r.want and r.name == name for r in rows):
        return f"another file is already set to link as {name}"
    dst = BIN_DIR / name
    kind, target = holder(name)
    if kind == "link" and name not in row.linked and not row.force:
        return f"{_short(dst)} already exists → {_short(target)}; o to overwrite, r to rename"
    if kind == "file":
        return f"{_short(dst)} already exists (not a link); r to pick another name"
    return None


def link_new(path: str, name: str) -> str:
    """Link path as name (chmod +x first where that means something); returns the log note."""
    note = ""
    mode = os.stat(path).st_mode
    if not IS_WIN and not mode & 0o100:
        os.chmod(path, mode | 0o111)
        note = f"  {DIM}(chmod +x){RESET}"
    make_link(path, name)
    return note


def apply(rows: list[Row]) -> list[str]:
    log = []
    todo = [r for r in rows if isinstance(r, ToolRow) and r.changed]
    BIN_DIR.mkdir(parents=True, exist_ok=True)
    for r in sorted(todo, key=lambda r: r.want):   # unlinks first, so their names are free
        try:
            if not r.want:
                for n in r.linked:
                    if link_real(n) == r.real:   # recheck right before deleting
                        remove_link(n)
                log.append(f"{RED}unlinked{RESET}  {', '.join(r.linked)}")
                continue
            dst = BIN_DIR / r.name
            if r.force and holder(r.name)[0] == "link":   # recheck: only ever a link, never a file
                remove_link(r.name)
            if holder(r.name)[0]:
                log.append(f"{YELLOW}skipped{RESET}   {r.name}: {_short(dst)} already exists")
            elif r.linked:
                rename_link(r.linked[0], r.name, r.path)
                log.append(f"{GREEN}renamed{RESET}   {r.linked[0]} → {r.name}")
            else:
                note = link_new(r.path, r.name)
                log.append(f"{GREEN}linked{RESET}    {r.name} → {_short(r.path)}{note}")
        except OSError as e:
            log.append(f"{RED}failed{RESET}    {r.name}: {e}")
    return log


# ── TUI (same keys and frame as freespace -c) ─────────────────────────────────

def _read_key_win() -> str:
    """_read_key on a Windows console: arrows arrive as a 0xE0/0x00 prefix + scan code, or as VT
    sequences when the host left VT input on; Ctrl+C arrives as KeyboardInterrupt."""
    size = shutil.get_terminal_size()
    try:
        while not msvcrt.kbhit():
            if shutil.get_terminal_size() != size:
                return ""
            time.sleep(0.03)
        key = msvcrt.getwch()
        if key in ("\x00", "\xe0"):
            return {"H": "\x1b[A", "P": "\x1b[B", "M": "\x1b[C", "K": "\x1b[D"}.get(msvcrt.getwch(), "")
        if key == "\x1b":
            for _ in range(2):
                time.sleep(0.01)
                if not msvcrt.kbhit():
                    break
                key += msvcrt.getwch()
        return key
    except KeyboardInterrupt:
        return "\x03"


def _read_key() -> str:
    """One keypress. "" when the terminal was resized (the caller redraws), "q" on EOF."""
    if IS_WIN:
        return _read_key_win()
    fd = sys.stdin.fileno()
    old = termios.tcgetattr(fd)
    size = shutil.get_terminal_size()
    try:
        tty.setraw(fd)
        while not select.select([fd], [], [], 0.2)[0]:
            if shutil.get_terminal_size() != size:
                return ""
        key = os.read(fd, 1)
        if key == b"\x1b":
            # arrows are ESC [ A; a lone Esc has no tail, so never block waiting for one
            for _ in range(2):
                if not select.select([fd], [], [], 0.05)[0]:
                    break
                key += os.read(fd, 1)
        if b"\x03" in key:
            return "\x03"
        return key.decode(errors="replace") if key else "q"
    finally:
        termios.tcsetattr(fd, termios.TCSADRAIN, old)


def _prompt_inline(question: str, default: str = "") -> str | None:
    sys.stdout.write(f"\033[?25h\n  {question}{f' [{default}]' if default else ''}: ")
    sys.stdout.flush()
    try:
        return sys.stdin.readline().strip() or default or None
    except (KeyboardInterrupt, EOFError):
        return None
    finally:
        sys.stdout.write("\033[?25l")
        sys.stdout.flush()


def _kids(rows: list[Row], folder: str) -> list[ToolRow]:
    return [r for r in rows if isinstance(r, ToolRow) and r.folder == folder]


def _group_key(group: list[Row], sort: str) -> tuple[int, str]:
    """Sort key of a folder and its files. "name": the first column as shown, folder rows (paths) before
    lone files; "folder": the folder path."""
    if sort == "name" and len(group) == 2:
        return 1, group[1].name.lower()
    return 0, _short(_abs(group[0].path)).lower()


def _view(rows: list[Row], sort: str = "added") -> list[Row]:
    """Rows on screen, folders in sort order: a folder with one file shows as just that file;
    a collapsed folder hides its files. rows itself stays in config order."""
    groups: list[list[Row]] = []
    for r in rows:
        if isinstance(r, FolderRow):
            groups.append([r])
        else:
            groups[-1].append(r)
    if sort != "added":
        groups.sort(key=lambda g: _group_key(g, sort))
    out = []
    for folder, *kids in groups:
        if len(kids) != 1:
            out.append(folder)
        if len(kids) == 1 or not folder.collapsed:
            out += kids
    return out


def _row_line(rows: list[Row], row: Row, is_cur: bool, width: int) -> str:
    mark = f"{CYAN}{ARROW}{RESET} " if is_cur else "  "
    if isinstance(row, FolderRow):
        kids = _kids(rows, row.path)
        dot = (f"{GREEN}{CHECK}{RESET}" if kids and all(k.want for k in kids)
               else f"{YELLOW}{HALF}{RESET}" if any(k.want for k in kids) else f"{DIM}{EMPTY}{RESET}")
        tag = f"  {GREEN}← new{RESET}" if row.is_new else f"  {DIM}repo binaries{RESET}" if row.auto else ""
        empty = f"  {DIM}(no commands found){RESET}" if not kids else ""
        count = f"  {DIM}({sum(k.want for k in kids)}/{len(kids)}){RESET}" if row.collapsed and kids else ""
        return f"{mark}{dot}  {BOLD}{_short(_abs(row.path))}{RESET}{count}{tag}{empty}"
    dot = f"{GREEN}{CHECK}{RESET}" if row.want else f"{DIM}{EMPTY}{RESET}"
    names = ", ".join([row.name] + [n for n in row.linked if n != row.name and row.want])
    tag = ""
    if row.changed:
        tag = (f"  {RED}← will unlink{RESET}" if not row.want
               else f"  {GREEN}← will link{RESET}" if not row.linked
               else f"  {YELLOW}← rename from {row.linked[0]}{RESET}")
        if row.want and row.force:
            kind, target = holder(row.name)
            tag += f"  {YELLOW}(overwrites {_short(target)}){RESET}" if kind == "link" else ""
    name = f"{names:<{width}}" if row.want else f"{DIM}{names:<{width}}{RESET}"
    if len(_kids(rows, row.folder)) == 1:   # lone file stands in for its folder
        return f"{mark}{dot}  {name}  {DIM}({_short(row.path)}){RESET}{tag}"
    rel = os.path.relpath(row.path, _abs(row.folder))
    rel = "" if rel == names else rel
    return f"{mark}     {dot}  {name}  {DIM}{rel}{RESET}{tag}"


def _render(rows: list[Row], view: list[Row], cursor: int, top: int, sort: str, message: str | None,
            folders_changed: bool = False) -> int:
    """Draw one frame that fits the terminal; returns the scroll offset that keeps the cursor visible."""
    header = [
        f"{BOLD}binlink{RESET}  {DIM}→ {_short(BIN_DIR)}   ({_short(CONFIG_PATH)}){RESET}",
        f"{DIM}up/down navigate  {YELLOW}·{DIM}  space link/unlink  {YELLOW}·{DIM}  h/l fold (ctrl: all)  {YELLOW}·{DIM}"
        f"  s sort: {RESET}{BOLD}{CYAN}{sort}{RESET}{DIM}"
        f"  {YELLOW}·{DIM}  r rename  {YELLOW}·{DIM}  o overwrite  {YELLOW}·{DIM}  a add folder/file  {YELLOW}·{DIM}  d remove"
        f"  {YELLOW}·{DIM}  enter apply  {YELLOW}·{DIM}  q quit{RESET}",
        "",
    ]
    tools = [r for r in rows if isinstance(r, ToolRow) and r.changed]
    n_link = sum(1 for r in tools if r.want and not r.linked)
    n_unlink = sum(1 for r in tools if not r.want)
    n_rename = len(tools) - n_link - n_unlink
    parts = [f"{n} to {what}" for n, what in ((n_link, "link"), (n_unlink, "unlink"), (n_rename, "rename")) if n]
    if folders_changed:
        parts.append("folder changes")
    summary = (f"  {YELLOW}{', '.join(parts)}{RESET}  {DIM}— enter to apply  ·  q to discard{RESET}"
               if parts else f"  {DIM}No unsaved changes{RESET}")
    footer = ["", "", summary] + (["", f"  {YELLOW}{message}{RESET}"] if message else [])

    width = min(max((len(r.name) for r in rows if isinstance(r, ToolRow)), default=0), 28)
    body = view or [None]
    term = shutil.get_terminal_size().lines
    if term - len(header) - len(footer) < 3:
        header, footer = header[:1], footer[:1] + footer[-1:]
    height = max(term - len(header) - len(footer), 1)
    top = max(min(max(top, cursor - height + 1), cursor, max(len(body) - height, 0)), 0)
    visible = [f"  {DIM}No folders yet: press a to add one.{RESET}" if r is None
               else _row_line(rows, r, i == cursor, width) for i, r in enumerate(body[top:top + height], top)]
    above, below = top, max(len(body) - top - height, 0)
    if above or below:
        footer[0] = f"  {DIM}{'↑ ' + str(above) + ' more' if above else ''}"\
                    f"{'  ·  ' if above and below else ''}{'↓ ' + str(below) + ' more' if below else ''}{RESET}"
    lines = (header + visible + footer)[:term]
    sys.stdout.write("\033[H" + "\n".join(l + "\033[K" for l in lines) + "\033[J")
    sys.stdout.flush()
    return top


def _folders(rows: list[Row]) -> list[str]:
    return [r.path for r in rows if isinstance(r, FolderRow) and not r.auto]


def _interactive(cfg: dict) -> list[str] | None:
    """Run the picker. Returns the apply log, or None when quit without applying."""
    rows = build_rows(cfg)
    sort = cfg.get("sort") if cfg.get("sort") in SORTS else SORTS[0]

    def save_view() -> None:   # fold + sort persist right away; folder edits wait for enter
        cfg["collapsed"] = [r.path for r in rows if isinstance(r, FolderRow) and r.collapsed]
        cfg["sort"] = sort
        save_config(cfg)

    original = _folders(rows)
    cursor = top = 0
    broken = broken_links(cfg.get("folders", []))
    idle = (f"Broken links: {', '.join(f'{n} → {_short(t)}' for n, t in broken)}  (o on a row relinks over one)"
            if broken else None)   # shown whenever no other message is
    message = idle
    norm = lambda p: os.path.normcase(os.path.normpath(p))
    if norm(str(BIN_DIR)) not in {norm(p) for p in os.environ.get("PATH", "").split(os.pathsep) if p}:
        message = f"{_short(BIN_DIR)} is not in $PATH: links work but aren't callable until it is."

    sys.stdout.write("\033[?1049h\033[?7l\033[?25l")
    sys.stdout.flush()
    try:
        while True:
            view = _view(rows, sort)
            cursor = min(cursor, max(len(view) - 1, 0))
            top = _render(rows, view, cursor, top, sort, message, _folders(rows) != original)
            message = idle
            key = _read_key()
            row = view[cursor] if view else None

            if key in ("q", "\x03"):
                return None
            elif key in ("k", "\x1b[A"):
                cursor = max(0, cursor - 1)
            elif key in ("j", "\x1b[B"):
                cursor = min(len(view) - 1, cursor + 1)
            elif key in ("\r", "\n"):
                cfg["folders"] = _folders(rows)
                save_config(cfg)
                return apply(rows)

            elif key == " " and isinstance(row, ToolRow):
                why = None if row.want else taken(rows, row, row.name)
                if why:
                    message = why
                else:
                    row.want, row.force = not row.want, False
            elif key == " " and isinstance(row, FolderRow):
                kids = _kids(rows, row.path)
                want = not all(k.want for k in kids)
                skipped = []
                for k in kids:
                    if k.want != want:
                        if want and taken(rows, k, k.name):
                            skipped.append(k.name)
                        else:
                            k.want = want
                if skipped:
                    message = f"Name taken, left alone (o on a row to overwrite, r to rename): {', '.join(skipped)}"

            elif key in ("h", "l", "\x08", "\x0c") and row is not None:   # \x08/\x0c: ctrl+h/ctrl+l, every folder
                folder = row.path if isinstance(row, FolderRow) else row.folder
                fr = next(r for r in rows if isinstance(r, FolderRow) and r.path == folder)
                for r in rows if key < " " else [fr]:
                    if isinstance(r, FolderRow):
                        r.collapsed = key in ("h", "\x08")
                view = _view(rows, sort)
                cursor = view.index(fr if fr in view else row)
                save_view()

            elif key == "s":
                sort = SORTS[(SORTS.index(sort) + 1) % len(SORTS)]
                view = _view(rows, sort)
                cursor = view.index(row) if row is not None else 0
                save_view()

            elif key == "o" and isinstance(row, ToolRow):
                dst = BIN_DIR / row.name
                row.force = holder(row.name)[0] == "link" and row.name not in row.linked
                why = taken(rows, row, row.name) if row.force else f"no other link at {_short(dst)} to overwrite"
                if why:
                    row.force, message = False, why
                else:
                    row.want = True

            elif key == "r" and isinstance(row, ToolRow):
                new = _prompt_inline(f"Link {os.path.basename(row.path)} as", row.name)
                # typing a name a foreign symlink holds is the overwrite; the row tag says so before enter
                old_force = row.force
                bad = not new or "/" in new or os.sep in new or new.startswith(".")
                row.force = not bad and holder(new)[0] == "link" and new not in row.linked
                why = not bad and taken(rows, row, new)
                if bad:
                    row.force, message = old_force, "Rename cancelled."
                elif why:
                    row.force, message = old_force, why
                else:
                    row.name, row.want = new, True

            elif key == "a":
                path = _prompt_inline("Add folder or file")
                if path:
                    path = _short(_abs(path))
                hit = path and next((r for r in rows if isinstance(r, ToolRow)
                                     and r.real == os.path.realpath(_abs(path))), None)
                if not path:
                    message = "Add cancelled."
                elif not os.path.exists(_abs(path)):
                    message = f"Not found: {path}"
                elif _abs(path) in {_abs(f) for f in _folders(rows)}:
                    message = f"Already a folder: {path}"
                elif hit:
                    message = f"Already listed: {path}"
                    cursor = view.index(hit) if hit in view else cursor
                else:
                    seen = {r.real for r in rows if isinstance(r, ToolRow)}
                    new_rows = folder_rows(path, current_links(), seen, is_new=True)
                    rows += new_rows
                    cursor = next(i for i, r in enumerate(_view(rows, sort)) if r in new_rows)
                    message = f"Added {path}: {len(new_rows) - 1} command(s)  (enter to save)"

            elif key == "d" and row is not None:
                folder = row.path if isinstance(row, FolderRow) else row.folder
                start = next(i for i, r in enumerate(rows) if isinstance(r, FolderRow) and r.path == folder)
                if rows[start].auto:
                    message = "Repo binaries are found anew every run; nothing to remove."
                    continue
                end = start + 1 + len(_kids(rows, folder))
                cursor = next(i for i, r in enumerate(view) if r in rows[start:end])
                del rows[start:end]
                message = f"Removed {folder} (its links stay; enter to save, q to undo)"
    finally:
        sys.stdout.write("\033[?25h\033[?7h\033[?1049l")
        sys.stdout.flush()


def link_file(arg: str) -> None:
    p = _abs(arg)
    if not os.path.isfile(p):
        sys.exit(f"binlink: not a file: {arg}")
    cfg = load_config()
    rows = build_rows(cfg)
    real = os.path.realpath(p)
    row = next((r for r in rows if isinstance(r, ToolRow) and r.real == real), None)
    if row is None:
        row = ToolRow(_short(p), p, real, default_name(p))
        rows.append(row)
        cfg["folders"] = cfg.get("folders", []) + [row.folder]
        save_config(cfg)
    if row.linked:
        print(f"already linked: {', '.join(row.linked)} → {_short(p)}")
        return
    why = taken(rows, row, row.name)
    if why:
        sys.exit(f"binlink: {why} (in the picker)")
    row.want = True
    print("\n".join(apply([row])))


def main() -> None:
    if IS_WIN:
        os.system("")   # turns on VT processing, so the escape codes render on a plain console too
    args = sys.argv[1:]
    if args in (["-h"], ["--help"]):
        print(__doc__.strip())
    elif args in (["-l"], ["--list"]):
        cfg = load_config()
        for r in build_rows(cfg):
            if isinstance(r, ToolRow) and r.linked:
                print(f"{', '.join(r.linked):<24} → {_short(r.path)}")
        for name, target in broken_links(cfg.get("folders", [])):
            print(f"{name:<24} → {_short(target)}  (broken)")
    elif len(args) == 1 and not args[0].startswith("-"):
        link_file(args[0])
    elif args:
        sys.exit(f"unknown option: {' '.join(args)}  (try -h)")
    elif not (sys.stdin.isatty() and sys.stdout.isatty()):
        sys.exit("binlink needs an interactive terminal (or use -l).")
    else:
        log = _interactive(load_config())
        if log is None:
            print("No changes.")
        else:
            print("\n".join(log) or f"Saved {_short(CONFIG_PATH)}; no link changes.")


if __name__ == "__main__":
    main()
