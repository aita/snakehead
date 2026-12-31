"""run_check1.py FILE: the checker's answer, with no thread (ulimit -s unlimited)."""

from __future__ import annotations

import sys

import check_q


def main() -> None:
    sys.stdout.buffer.write(check_q.answer(sys.argv[1].encode()))
    sys.stdout.buffer.flush()


if __name__ == "__main__":
    main()
