# SPDX-License-Identifier: MIT
"""An alias of another module's classes, which main.py imports from here."""

import shapes


class Line:
    pass


Any2 = Line | shapes.Square
