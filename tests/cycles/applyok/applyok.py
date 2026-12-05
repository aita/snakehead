"""Calls of values whose type cannot run a callback that reads a later name (PR 4b review):
ap_b calls apply(one) before any other module of the cycle runs, and ap_a calls a str -> str
value while ap_b is running, where the () -> int later, which reads ap_b.K, cannot run."""
import ap_b  # noqa: F401


def main() -> None:
    print("done")


if __name__ == "__main__":
    main()
