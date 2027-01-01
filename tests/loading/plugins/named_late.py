# SPDX-License-Identifier: MIT
"""Raises when it is imported for the first time: ../named_app.py calls its functions by its name before and after."""
import named


def first():
    return "first", named.add(1)


named.kept.append(first())
if len(named.kept) < 3:
    raise RuntimeError("not yet")


def second():
    return "second"
