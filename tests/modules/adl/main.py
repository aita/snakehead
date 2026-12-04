"""A module's call of its own function where an imported module's function of the same name
takes the same class: in C++ argument-dependent lookup found both, so the call names
the function with its namespace."""
from pk.m1 import R
from pk.m2 import show
from pk.m3 import other


def main() -> None:
    print(show(R(1)), other(R(2)))


if __name__ == "__main__":
    main()
