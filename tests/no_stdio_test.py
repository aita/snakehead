# SPDX-License-Identifier: MIT
"""The runtime and the generated C++ use neither the C library's streams nor C++'s (docs/design/output.md).

What a program prints goes through the runtime's own stream (runtime/src/core_output.cpp), what the runtime
reads through descriptors (runtime/src/files.hpp). Searched, without comments and string literals: runtime/src,
runtime/include, runtime/modules, the desktop's VM (runtime/vm) and the generated C++ of tests/golden. EXCEPT has what still
uses them, with the reason; a file there that no longer does is a failure too.

    python tests/no_stdio_test.py
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TREES = ("runtime/src", "runtime/include", "runtime/modules", "runtime/vm", "tests/golden")
SUFFIXES = {".c", ".h", ".cpp", ".hpp", ".cppm", ".inc"}

EXCEPT = {
    "runtime/include/snakehead/stdio.hpp": "a host's sink for lines, which takes a FILE*",
    "runtime/modules/snakehead_gmf.inc": "the same header's, in the module's interface",
    "runtime/src/gc/mini_host_malloc.inc": "operator new's last words over the mini collector's malloc",
    "runtime/src/gc/mini.cpp": "the mini collector's reports",
    "runtime/vm/jit/jit.inc": "the JIT's figures",
    "runtime/vm/vm.cpp": "the JIT's figures: the include",
    "runtime/vm/shvm_main.cpp": "the REPL's standard input, and the image's file",
    "runtime/vm/attached.cpp": "the executable's own file, whose image it reads",
}

# (a literal is kept as "": what it says is no use of a stream; an #include's <name> is none)
SKIPPED = re.compile(r"""R"([^()\\ ]{0,16})\(.*?\)\1"|//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|(?<![0-9A-Fa-f])'(?:\\.|[^'\\\n])+'""", re.S)
USE = re.compile(r"""\#\s*include\s*<(?:cstdio|stdio\.h|iostream|sstream|fstream|ostream|istream|iomanip|print)>
    |\b(?:std::)?(?:FILE|v?[fsd]?n?printf(?:_s)?|f?puts|f?putc|putchar|f?gets|f?getc|getchar|f(?:open|reopen|close|read|write|flush|seek|tell|dopen)(?:_s)?|popen|pclose|perror)\b(?=\s*[(*&])
    |\bstd::(?:FILE|cout|cerr|clog|cin|[io]?f?stream|[io]?stringstream)\b""", re.X)


def uses(text: str) -> list[tuple[int, str]]:
    """The uses of a stream in a C++ text: the line and the word."""
    code = SKIPPED.sub(lambda m: '""' + "\n" * m.group().count("\n"), text)
    return [(code.count("\n", 0, m.start()) + 1, m.group().strip()) for m in USE.finditer(code)
            if not re.search(r"(?:\.|->|\w::)\s*$", code[max(0, m.start() - 40):m.start()])]


def self_test() -> None:
    for text, n in (('#include <cstdio>\n', 1), ('// printf("x")\n', 0), ('auto s = "printf(";', 0), ("std::fprintf(stderr, \"%d\", 1);", 1),
                    ("std::FILE* f;", 1), ("text.puts(1); io::fopen(x);", 0), ("char c = '\"'; puts(\"a\");", 1), ("std::ostringstream s;", 1),
                    ("int n = 1'000; puts(\"a\"); int m = 2'000;", 1), ("snprintf(b, 4, \"\");", 1), ("print(1); fixed(2);", 0)):
        assert len(uses(text)) == n, (text, uses(text))


def main() -> int:
    self_test()
    failed = files = 0
    seen: set[str] = set()
    for tree in TREES:
        for path in sorted((ROOT / tree).rglob("*")):
            if path.suffix not in SUFFIXES or not path.is_file():
                continue
            files += 1
            name = path.relative_to(ROOT).as_posix()
            found = uses(path.read_text(encoding="utf-8", errors="replace"))
            if found and name in EXCEPT:
                seen.add(name)
                continue
            for line, word in found:
                print(f"FAIL {name}:{line}: {word}")
                failed += 1
    for name in sorted(EXCEPT.keys() - seen):
        print(f"FAIL {name}: uses no stream any more: take it off the list")
        failed += 1
    print(f"{files} files: no stdio, no iostream but in {len(EXCEPT)} named" if failed == 0 else f"{failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
