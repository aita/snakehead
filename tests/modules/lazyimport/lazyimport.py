"""An import inside a function runs the module's top before the code after it, the functions that
code calls included, and a function made there when it is called later."""
from collections.abc import Callable


def by_module() -> int:
    import late
    return late.get()


def by_name() -> int:
    from late import Counter
    return Counter().go()


def outer(n: int) -> int:
    import late
    if n:
        return late.helper() + inner()
    return 0


def inner() -> int:
    import late
    return len(late.xs)


def made() -> Callable[[], int]:
    import late

    def get_later() -> int:
        return late.get() * 100

    return get_later


print("main")
later = made()
print(later())
print(by_module(), by_module(), by_name(), outer(1), outer(0))
