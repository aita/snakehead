"""A read through a callback a module outside the cycle runs (PR 4b review, 4c): K of cb_b is
not bound yet when cb_a calls cb_c.fire(), so the check of show()'s read raises CPython's
NameError there."""
import cb_b


def main() -> None:
    print(cb_b.K)


if __name__ == "__main__":
    main()
