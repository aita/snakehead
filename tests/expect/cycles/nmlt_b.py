# expect-helper
"""scaled() reads SCALE, bound only after the import of nmlt_a, whose top calls scaled()."""


def scaled(n: int) -> int:
    return n * SCALE


import nmlt_a  # noqa: E402,F401

SCALE: int = 3
