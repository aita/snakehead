"""fnmatch and glob, against CPython's: the patterns, hidden names, ** and root_dir."""

import fnmatch
import glob
import os

ROOT = "build/std_glob.tmp"

NAMES = ["", "a", "b", "ab", "abc", "a.txt", ".a", "A", "-", "]", "!", "[", "a-b", "x\ny", "é", "^", "\\", "z9", "[a]"]
PATTERNS = ["", "*", "?", "??", "a*", "*b", "*.txt", "a*c", "**", "[ab]", "[!ab]", "[a-c]", "[!a-c]", "[]]", "[!]]", "[]a]",
            "[-a]", "[a-]", "[b-a]", "[!b-a]", "[a", "[", "[!", "[]", "[]-a]", "[a-c-e]", "[^a]", "[\\\\]", "[[]", "[[]a]", "*[0-9]",
            "a?b", "x*y", "x?y", "*a*", "[z-a9]", "[!-a]", "[c-ab]", "?*", "*?", "*-*", "[!!]", "[a-cx-z]?"]


def write(path: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(path)


def show(pattern: str, recursive: bool = False, hidden: bool = False, root: str | None = None) -> None:
    found = [p.replace(os.sep, "/") for p in glob.glob(pattern, recursive=recursive, include_hidden=hidden, root_dir=root)]
    print(pattern, recursive, hidden, root, sorted(found))


def clean() -> None:
    for top, dirs, files in os.walk(ROOT, topdown=False):
        for f in files:
            os.remove(os.path.join(top, f))
        for d in dirs:
            os.rmdir(os.path.join(top, d))
    if os.path.isdir(ROOT):
        os.rmdir(ROOT)


def main() -> None:
    for pat in PATTERNS:
        print(repr(pat), [n for n in NAMES if fnmatch.fnmatchcase(n, pat)])
    print(fnmatch.filter(["a.py", "b.txt", "c.py"], "*.py"), fnmatch.filterfalse(["a.py", "b.txt"], "*.py"), fnmatch.fnmatch("a.py", "a.*"))
    clean()
    for name in ["a.py", "b.py", "c.txt", ".hidden.py", "sub/d.py", "sub/deep/e.py", "sub/deep/f.txt", ".dot/g.py", "[x]/h.py"]:
        write(os.path.join(ROOT, name))
    for pattern in ["*.py", "*", ".*", "sub/*", "*/*.py", "*/", "sub", "sub/", "none", "none/*", "s*/d*/*.txt", "**", "**/", "**/*.py",
                    "sub/**", "sub/**/*.py", "**/deep", "[[]x[]]/*", "", "./*.py", "sub/../*.txt", "**/**/e.py"]:
        for recursive in (False, True):
            show(pattern, recursive, False, ROOT)
    show("**", True, True, ROOT)
    show("**/*.py", True, True, ROOT)
    show(ROOT + "/*.py")
    show(ROOT + "/**/*.txt", True)
    show(os.path.join(glob.escape(ROOT + "/[x]"), "*"))
    for pat in ["*.py", "**/*.py", "a/**/b", "?x[!a-c]/.y", "[]-a]", "a+b/**", "[b-a]", "[!]", "**", "x//y/", "[a-c&&d]"]:
        print(fnmatch.translate(pat), glob.translate(pat, seps="/"), glob.translate(pat, recursive=True, seps="/\\"),
              glob.translate(pat, recursive=True, include_hidden=True, seps="/"))
    print(glob.escape("a*b?[c]"), glob.has_magic("a*"), glob.has_magic("a"))
    it = glob.iglob("*.txt", root_dir=ROOT)
    print(next(it), next(it, "end"))
    clean()


main()
