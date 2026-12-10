"""A constrained type parameter's default (`b: T = 0`, T: (int, float)): a value of each constraint,
converted at each call to the type the call gives T (an int to a float there, SPEC.md 8.1 item 14)."""
def dflt[T: (int, float)](a: T, b: T = 0) -> T:
    return a + b


def second[T: (int, str)](a: T, b: T | None = None) -> T:
    return a if b is None else b


def run() -> None:
    print(dflt(1), dflt(1.5), dflt(2, 3), dflt(2.5, 0.5))
    print(second(1), second("a"), second(1, 2), second("a", "b"))


run()
