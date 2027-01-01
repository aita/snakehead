# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""Dynamic code that uses the program's Enum, so that a loaded module can have it"""


def first():
    from app import Color

    return Color.RED.name
