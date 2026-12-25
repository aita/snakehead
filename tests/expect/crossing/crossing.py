# expect: an exception (IndexError) was raised where nothing can test for it: inside a host function called from script code
"""An exception in script code that a host function not marked @reenters calls: the host's code would
go on with it pending, so the runtime stops the program instead."""
from tasks import Task, run_unmarked


class Faulty(Task):
    def run(self) -> None:
        xs = [1]
        print(xs[2])


def main() -> None:
    run_unmarked(Faulty())


if __name__ == "__main__":
    main()
