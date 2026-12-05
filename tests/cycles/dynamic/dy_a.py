"""Binds NAME, then imports dy_b."""
NAME: str = "a"
import dy_b  # noqa: E402


def greeting() -> str:
    return "hello " + dy_b.label()


print("dy_a: end", greeting())
