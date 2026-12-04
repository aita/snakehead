"""A module whose top raises the first time it runs (tests/modules/initorder): CPython does not
keep it, so the next import runs its top again."""
import state


def check() -> int:
    state.TRIES.append(1)
    if len(state.TRIES) == 1:
        raise state.Flaky()
    return len(state.TRIES)


VALUE = check()
