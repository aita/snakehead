# SPDX-License-Identifier: MIT
"""In place of the compiler's Driver.Tree_bytes, a value as bytes: the translator writes the functions of each type where they are called."""
from __future__ import annotations

# What tells this compiler's files from the OCaml's
kind = b"translated "
