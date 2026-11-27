# expect: fatal: a host function allocated on the script heap
"""A host class's method that allocates on the script heap but whose stub does not say
@allocates (SPEC.md 5.2 B17): it goes through host_call as a host function does, so the runtime
stops the program when it returns."""
from tables import Shelf


def main() -> None:
    s = Shelf()
    s.put(1)
    print(s.sneaky_count())
    print("not reached")


if __name__ == "__main__":
    main()
