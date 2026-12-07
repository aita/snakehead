"""Reads of a module still initialising that may fail or not (D1): no warning, only the
check where they run."""
import iomaybe.a

print(iomaybe.a.LIMIT)
