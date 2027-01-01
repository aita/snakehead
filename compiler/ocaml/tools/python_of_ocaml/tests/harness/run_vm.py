# SPDX-License-Identifier: MIT
"""run_vm.py FILE: the VM's image that the compiler made from the OCaml writes of it (tests/questions/vm_q.ml).
Run it with a large stack (ulimit -s): what the OCaml does by recursion is recursion here."""

from __future__ import annotations

import sys

import vm_q

if __name__ == "__main__":
    sys.setrecursionlimit(1_000_000)
    sys.stdout.buffer.write(vm_q.answer(sys.argv[1].encode()))
    sys.stdout.buffer.flush()
