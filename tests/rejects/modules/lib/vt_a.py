"""x has no annotation, and lib.vt_b's top reads it while this module is initialising."""
x = 1

import lib.vt_b  # noqa: E402


def y_of_b() -> int:
    return lib.vt_b.z
