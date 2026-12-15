#!/usr/bin/env bash
# Self-check for binlink.py: command detection, cargo/venv pruning, first-run seed, taken names, TUI apply,
# repo-binary discovery, linking single files (CLI and a).
# ponytail: fake HOME + BIN_DIR in a tmpdir, keys fed straight into _interactive. Run: ./test-binlink.sh
set -euo pipefail
S="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/binlink.py"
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
