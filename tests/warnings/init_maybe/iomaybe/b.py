"""Reads a's LIMIT only if FLAG is set: they may fail or not."""
import iomaybe.a

FLAG: bool = False
WIDTH: int = iomaybe.a.LIMIT * 2 if FLAG else 0
print(WIDTH, FLAG and iomaybe.a.LIMIT > 0)
