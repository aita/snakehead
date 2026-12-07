# expect: a @noraise host method raised Refused
"""A host method its stub claims @noraise whose host implementation raises all the same (SPEC.md
5.2 B5): the caller does not test for it, so the runtime stops the program as the method returns
(the fatal error "a host broke its contract")."""
from gate import hook


def main() -> None:
    print(hook().score(2))
    print(hook().score(-1))
    print("not reached")


if __name__ == "__main__":
    main()
