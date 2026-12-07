# error: handmade_noraise.pyi:11: ping: @noraise is for a host class's methods
"""@noraise on a host function in a stub: it claims overrides, which a function has none of."""
from handmade_noraise import ping


def main() -> None:
    print(ping())
