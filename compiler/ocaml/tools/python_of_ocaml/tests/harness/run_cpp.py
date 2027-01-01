# SPDX-License-Identifier: MIT
"""run_cpp.py FILE [--modules]: the C++ that the compiler made from the OCaml writes of it (tests/questions/cpp_q.ml).
Run it with a large stack (ulimit -s): what the OCaml does by recursion is recursion here."""

from __future__ import annotations

import sys

import cpp_q

if __name__ == "__main__":
    sys.setrecursionlimit(1_000_000)
    sys.stdout.buffer.write(cpp_q.answer(len(sys.argv) > 2 and sys.argv[2] == "--modules", sys.argv[1].encode()))
    sys.stdout.buffer.flush()
