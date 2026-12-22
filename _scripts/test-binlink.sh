#!/usr/bin/env bash
# Self-check for binlink.py: command detection, cargo/venv pruning, first-run seed, taken names, TUI apply,
# repo-binary discovery, linking single files (CLI and a).
# ponytail: fake HOME + BIN_DIR in a tmpdir, keys fed straight into _interactive. Run: ./test-binlink.sh
set -euo pipefail
S="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/binlink.py"

# Windows (Git Bash): links are launcher pairs and .exe symlinks, so it gets its own checks,
# which also run the generated launchers through pwsh and Git Bash.
case "${OSTYPE:-}" in msys*|cygwin*)
py -3 -I -B - "$(cygpath -w "$S")" >/dev/null <<'PY'
import os, shutil, subprocess, sys, tempfile, types
from importlib.machinery import SourceFileLoader
T = tempfile.mkdtemp()
try:
    os.environ.update(USERPROFILE=T, HOME=T, CODE_DIR=T + r"\src", BIN_DIR=T + r"\bin", XDG_CONFIG_HOME=T + r"\.config")
    b = sys.modules["b"] = types.ModuleType("b"); SourceFileLoader("b", sys.argv[1]).exec_module(b)
    S, B = T + r"\src\scripts", T + r"\bin"
    os.makedirs(S); os.makedirs(T + r"\src\pj\.venv\Scripts"); os.makedirs(B)
    w = lambda p, s: open(p, "w", newline="\n").write(s)
    w(S + r"\a.sh", 'echo "a:$1"\n')                                   # .sh: Git Bash
    w(S + r"\b.py", "#!/usr/bin/env python3\nimport sys\nprint('b:' + sys.argv[1]); sys.exit(7)\n")
    w(S + r"\c.py", "print(1)\n")                                      # plain module: not a command
    w(S + r"\x.ps1", "'x'\n")
    w(S + r"\z.zsh", "echo z\n")                                       # nothing runs zsh here
    w(S + r"\lib.dll", "MZ")
    shutil.copy(shutil.which("whoami"), S + r"\tool.exe")
    w(T + r"\src\pj\.venv\pyvenv.cfg", ""); w(T + r"\src\pj\pyproject.toml", '[project.scripts]\npj = "pj:main"\n')
    for f in ("pj.exe", "ruff.exe", "python.exe", "activate.bat", "Activate.ps1"):
        w(T + r"\src\pj\.venv\Scripts" + "\\" + f, "MZ")
    names = lambda ps: sorted(os.path.basename(p) for p in ps)
    assert names(b.scan(S)) == ["a.sh", "b.py", "tool.exe", "x.ps1"], b.scan(S)
    assert names(b.scan(T + r"\src\pj")) == ["pj.exe"], b.scan(T + r"\src\pj")
    assert b.default_name(S + r"\tool.exe") == "tool" and b.default_name(S + r"\x.ps1") == "x"

    w(B + r"\c.cmd", "mine\n")                                         # a regular file holds "c"
    assert b.holder("c") == ("file", None) and b.holder("a") == (None, None)
    os.makedirs(T + r"\src\zap\out"); shutil.copy(shutil.which("whoami"), T + r"\src\zap\out\zap.exe")
    assert b.repo_binaries() == [T + r"\src\zap\out\zap.exe"], b.repo_binaries()   # <repo>.exe, no `file` needed

    b._render = lambda *a, **k: 0
    def drive(keys, prompts=()):
        b._read_key, p = iter(keys).__next__, iter(prompts)
        b._prompt_inline = lambda *a: next(p)
        return b._interactive(b.load_config())
    b.save_config({"folders": [r"~\src\scripts"]})
    # rows: 0 folder, 1 a.sh, 2 b.py, 3 tool.exe, 4 x.ps1, then the auto ~\src row for zap.exe
    drive(["j", " ", "j", " ", "j", " ", "\r"])                         # link a, b, tool
    assert sorted(os.listdir(B)) == ["a", "a.ps1", "b", "b.ps1", "c.cmd", "tool.exe"], os.listdir(B)
    assert os.path.islink(B + r"\tool.exe") and b.holder("a")[0] == "link"
    assert b.current_links()[os.path.realpath(S + r"\a.sh")] == ["a"], b.current_links()

    run = lambda *argv: subprocess.run(argv, capture_output=True, text=True)
    r = run("pwsh", "-NoProfile", "-File", B + r"\a.ps1", "hi");  assert r.stdout.strip() == "a:hi", r
    r = run("pwsh", "-NoProfile", "-File", B + r"\b.ps1", "yo");  assert (r.stdout.strip(), r.returncode) == ("b:yo", 7), r
    r = run(b._git_bash(), B.replace("\\", "/") + "/b", "sh");    assert (r.stdout.strip(), r.returncode) == ("b:sh", 7), r
    r = run(b._git_bash(), B.replace("\\", "/") + "/a", "sh");    assert r.stdout.strip() == "a:sh", r

    drive(["j", " ", "j", "r", "\r"], prompts=["bee"])                 # unlink a, rename b -> bee
    assert sorted(os.listdir(B)) == ["bee", "bee.ps1", "c.cmd", "tool.exe"], os.listdir(B)
    r = run("pwsh", "-NoProfile", "-File", B + r"\bee.ps1", "z");   assert r.stdout.strip() == "b:z", r
    assert drive(["j", "j", "j", "j", "r", "\r"], prompts=["c"]) == []  # x as "c": held by c.cmd, refused
    os.remove(S + r"\a.sh"); b.link_file(S + r"\x.ps1"); os.remove(S + r"\x.ps1")
    assert b.broken_links([S]) == [("x", os.path.realpath(S + r"\x.ps1"))], b.broken_links([S])
finally:
    shutil.rmtree(T, ignore_errors=True)
PY
echo "binlink self-check (windows): OK"; exit 0 ;;
esac

T="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$T"' EXIT
export HOME="$T" CODE_DIR="$T/src" BIN_DIR="$T/bin" XDG_CONFIG_HOME="$T/.config"
cd "$T"
mkdir -p src/scripts src/rs/target/debug/{deps,build/x,.fingerprint} src/rs/tests src/py/.venv/{bin,lib} bin
printf 'echo a\n'               > src/scripts/a.sh        # .sh: no #! or +x needed
printf '#!/usr/bin/env python3\n' > src/scripts/b.py      # shebang, not +x
printf 'print(1)\n'             > src/scripts/c.py        # plain module: not a command
printf 'MIT\n'                  > src/scripts/LICENSE
printf 'echo\n'                 > src/scripts/.hidden.sh
printf '\xcf\xfa'               > src/scripts/tool;      chmod +x src/scripts/tool
printf '\xcf\xfa'               > src/scripts/lib.dylib; chmod +x src/scripts/lib.dylib
for f in target/debug/rsbin target/debug/deps/rsbin-0abc target/debug/build/x/build-script-build tests/fixture; do
  printf '\xcf\xfa' > "src/rs/$f"; chmod +x "src/rs/$f"
done
printf 'dep\n' > src/rs/target/debug/rsbin.d
touch src/py/.venv/pyvenv.cfg
for f in bin/mycli bin/pip lib/site.py; do printf '#!/x/python\n' > "src/py/.venv/$f"; chmod +x "src/py/.venv/$f"; done
ln -s /usr/bin/python3 src/py/.venv/bin/python
mkdir -p src/pj/.venv/bin && touch src/pj/.venv/pyvenv.cfg  # pyproject [project.scripts] narrows bin/ to its own
printf '[project.scripts]\npj = "pj:main"\n' > src/pj/pyproject.toml
for f in pj ruff; do printf '#!/x/python\n' > "src/pj/.venv/bin/$f"; chmod +x "src/pj/.venv/bin/$f"; done
ln -s "$T/src/scripts/b.py" bin/bee                       # existing link: seeds ~/src/scripts
printf 'mine\n' > bin/a                                    # takes a.sh's default name

python3 -I -B - "$S" >/dev/null <<'PY'
import os, sys, types
from importlib.machinery import SourceFileLoader
b = sys.modules["b"] = types.ModuleType("b"); SourceFileLoader("b", sys.argv[1]).exec_module(b)
H = os.environ["HOME"]
rel = lambda ps: sorted(os.path.relpath(p, H + "/src") for p in ps)

assert rel(b.scan("~/src/scripts")) == ["scripts/a.sh", "scripts/b.py", "scripts/tool"], b.scan("~/src/scripts")
assert rel(b.scan("~/src/rs")) == ["rs/target/debug/rsbin"], b.scan("~/src/rs")
assert rel(b.scan("~/src/py")) == ["py/.venv/bin/mycli"], b.scan("~/src/py")
assert rel(b.scan("~/src/pj")) == ["pj/.venv/bin/pj"], b.scan("~/src/pj")
assert rel(b.scan("~/src/pj/.venv/bin")) == ["pj/.venv/bin/pj"], b.scan("~/src/pj/.venv/bin")  # folder is bin/ itself
assert b.load_config() == {"folders": ["~/src/scripts"]}, b.load_config()

b._render = lambda *a, **k: 0
def drive(keys, prompts=()):
    b._read_key, p = iter(keys).__next__, iter(prompts)
    b._prompt_inline = lambda *a: next(p)
    return b._interactive(b.load_config())

# rows: 0 folder, 1 a.sh (off, "a" taken), 2 b.py (linked as bee), 3 tool (off)
assert drive(["j", "r", "\r"], prompts=["a"]) == []                   # r + enter on a taken default: refused
assert drive([" ", "j", " ", "q"]) is None and not os.path.lexists(H + "/bin/tool")   # q applies nothing
assert os.path.islink(H + "/bin/bee")
log = drive(["j", " ", "r", "j", " ", "j", " ", "a", "a", "\r"], prompts=["aa", "~/src/rs", "/nope"])
assert os.readlink(H + "/bin/aa") == H + "/src/scripts/a.sh" and os.access(H + "/src/scripts/a.sh", os.X_OK), log
assert not os.path.lexists(H + "/bin/bee"), log                      # unlinked
assert os.readlink(H + "/bin/tool") == H + "/src/scripts/tool", log
assert open(H + "/bin/a").read() == "mine\n"                          # taken name never touched
assert b.load_config()["folders"] == ["~/src/scripts", "~/src/rs"], b.load_config()

# ~/src/rs holds one file, so it is one row ("rsbin (path)"); h folds ~/src/scripts so j lands on it
rows = b.build_rows(b.load_config()); rows[0].collapsed = True
assert b._view(rows) == [rows[0], rows[5]], b._view(rows)            # rows[4] is the ~/src/rs folder itself
assert "(2/3)" in b._row_line(rows, rows[0], False, 8), b._row_line(rows, rows[0], False, 8)   # aa + tool linked
assert "(~/src/rs/target/debug/rsbin)" in b._row_line(rows, rows[5], False, 8)
drive(["j", "h", "h", "j", " ", "\r"])                                # h on a file folds its folder; h again keeps it folded
assert os.readlink(H + "/bin/rsbin") == H + "/src/rs/target/debug/rsbin"
assert b.load_config()["collapsed"] == ["~/src/scripts"]              # fold state saved, reloaded by the next drive
drive(["h", "l", "j", " ", "\r"])                                     # l unfolds: j lands on a.sh again, not rsbin
assert not os.path.lexists(H + "/bin/aa") and os.path.islink(H + "/bin/rsbin")
drive(["\x08", "j", " ", "\r"])                                       # ctrl+h folds all: j lands on rsbin
assert not os.path.lexists(H + "/bin/rsbin")
drive(["\x08", "\x0c", "j", "j", "j", " ", "j", " ", "\r"])           # ctrl+l unfolds all: j j j is tool, then rsbin
assert not os.path.lexists(H + "/bin/tool") and os.path.islink(H + "/bin/rsbin")
drive(["h", "q"]); assert b.load_config()["collapsed"] == ["~/src/scripts"]   # saved even when quitting
drive(["l", "q"]); assert b.load_config()["collapsed"] == []

# s cycles added → name → folder, saved immediately; "name" sorts the first column, folder paths before lone files
drive(["s", "q"]); cfg = b.load_config(); assert cfg["sort"] == "name", cfg
rows = b.build_rows(cfg)
assert b._view(rows, "name") == [rows[0], rows[1], rows[2], rows[3], rows[5]], b._view(rows, "name")
drive(["s", "s", "q"]); assert b.load_config()["sort"] == "added"
drive(["j", "j", "j", "j", "d", "\r"])
assert b.load_config()["folders"] == ["~/src/scripts"] and os.path.islink(H + "/bin/rsbin")

# foreign symlink on the name: space refuses, o overwrites; renaming onto one overwrites; broken links listed
os.symlink("/usr/bin/true", H + "/bin/b")
os.symlink(H + "/src/scripts/gone.sh", H + "/bin/gone")
os.symlink("/nowhere/x", H + "/bin/elsewhere")                         # dangling, but not into our tree
assert b.broken_links(["~/src/scripts"]) == [("gone", H + "/src/scripts/gone.sh")], b.broken_links([])
drive(["j", "j", " ", "\r"]); assert os.readlink(H + "/bin/b") == "/usr/bin/true"   # row 2: b.py
drive(["j", "j", "o", "\r"]); assert os.readlink(H + "/bin/b") == H + "/src/scripts/b.py"
drive(["j", "j", "j", "r", "\r"], prompts=["gone"])                    # row 3: tool, linked as tool
assert os.readlink(H + "/bin/gone") == H + "/src/scripts/tool" and not os.path.lexists(H + "/bin/tool")
assert b.broken_links(["~/src/scripts"]) == []

# repo-named native binaries are listed without a folder; d leaves them; files link by hand (CLI and a)
import shutil
os.makedirs(H + "/src/zap/bin"); os.makedirs(H + "/src/loose")
shutil.copy("/bin/echo", H + "/src/zap/bin/zap")                       # name = repo name: auto-found
shutil.copy("/bin/echo", H + "/src/zap/bin/zip")                       # other name: not
open(H + "/src/zap/zap.c", "w").write("int main(){}\n")                  # repo name, not a binary: not
shutil.copy("/bin/echo", H + "/src/loose/thing")
open(H + "/src/loose/other.sh", "w").write("echo\n")
cfg = b.load_config(); rows = b.build_rows(cfg)
zap = next(r for r in rows if isinstance(r, b.ToolRow) and r.folder == "~/src")
assert [r.path for r in b._kids(rows, "~/src")] == [H + "/src/zap/bin/zap"], rows
n = b._view(rows, cfg.get("sort", "added")).index(zap)
drive(["j"] * n + [" ", "d", "\r"])                                    # d on it refused, space links it
assert os.readlink(H + "/bin/zap") == H + "/src/zap/bin/zap" and b.load_config()["folders"] == ["~/src/scripts"]
sys.argv = ["binlink", "~/src/loose/thing"]; b.main(); b.main()        # second run: already linked, no error
assert os.readlink(H + "/bin/thing") == H + "/src/loose/thing"
assert b.load_config()["folders"] == ["~/src/scripts", "~/src/loose/thing"], b.load_config()
drive(["a", " ", "\r"], prompts=["~/src/loose/other.sh"])             # a takes a file; cursor lands on it
assert os.readlink(H + "/bin/other") == H + "/src/loose/other.sh" and os.access(H + "/src/loose/other.sh", os.X_OK)
assert b.load_config()["folders"][-1] == "~/src/loose/other.sh"
drive(["a", "\r"], prompts=["~/src/zap/bin/zap"])                     # already listed (auto): not added
assert b.load_config()["folders"][-1] == "~/src/loose/other.sh"

# A corrupt config is never replaced, even if the user applies changes.
b.CONFIG_PATH.write_text('{broken')
assert b.load_config()["folders"]
b.save_config({"folders": []})
assert b.CONFIG_PATH.read_text() == '{broken'
PY
echo "binlink self-check: OK"
