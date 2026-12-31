# expect: ExceptionGroup: second (2 sub-exceptions)
# expect-cpython: ExceptionGroup
"""The report of an uncaught exception group, with what it was raised while handling."""


def work() -> None:
    raise ExceptionGroup("first", [ValueError(1), ExceptionGroup("inner", [KeyError("k")])])


try:
    work()
except* ValueError as e:
    raise ExceptionGroup("second", [TypeError(2), e])
