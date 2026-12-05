"""Registers show, which reads K, then imports cb_a before binding K."""
import cb_c


def show() -> None:
    print("K is", K)


cb_c.hooks.append(show)
import cb_a  # noqa: E402,F401

K: int = 5
