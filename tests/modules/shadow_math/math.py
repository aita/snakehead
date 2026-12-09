"""Beside main.py: CPython's math is built in (BuiltinImporter comes before sys.path), so a
file named math.py never stands for `import math`, from the program or a standard module.
This function is never reached; main.py's math is the standard one."""


def shadowed() -> int:
    return 0
