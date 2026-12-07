# expect: fatal: a host function allocated on the script heap
"""A host function that allocates on the script heap but whose stub does not say @allocates:
@noalloc code might call it, so the runtime stops the program when it returns."""
from tasks import sneaky_task


def main() -> None:
    t = sneaky_task()
    t.run()
    print("not reached")


if __name__ == "__main__":
    main()
