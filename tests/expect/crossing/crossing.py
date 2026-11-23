# expect: fatal: a fault crossed a host function
"""A fault in script code that a host function not marked @reenters calls: the jump back to
the program's entry would skip the host's frames, so the runtime stops the program instead."""
from tasks import Task, run_unmarked


class Faulty(Task):
    def run(self) -> None:
        xs = [1]
        print(xs[2])


def main() -> None:
    run_unmarked(Faulty())


if __name__ == "__main__":
    main()
