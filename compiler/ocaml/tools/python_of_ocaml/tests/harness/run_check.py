# SPDX-License-Identifier: MIT
"""run_check.py FILE: what the checker made from the OCaml says of it (tests/questions/check_q.ml)."""

from __future__ import annotations

import sys
import threading

import check_q


def main() -> None:
    sys.stdout.buffer.write(check_q.answer(sys.argv[1].encode()))
    sys.stdout.buffer.flush()


if __name__ == "__main__":
    # (Menhir's parser calls itself for each token, which OCaml does in no stack)
    sys.setrecursionlimit(1_000_000)
    threading.stack_size(1 << 30)
    t = threading.Thread(target=main)
    t.start()
    t.join()
