# error: handmade.pyi:12: Gadget.replay: a host method cannot be @reenters
from handmade import Gadget


def main(g: Gadget) -> None:
    g.replay()
