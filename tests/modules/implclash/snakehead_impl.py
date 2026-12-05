"""A user module named snakehead_impl: the runtime's implementation unit is built to
snakehead_impl.o, and this module's was too (LNK4042, then an unresolved
snakehead::run_main); it is the C++ module __snk_u_snakehead_impl now."""

STEP = 7


def bump(n: int) -> int:
    return n + STEP
