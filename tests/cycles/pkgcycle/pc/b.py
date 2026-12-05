"""Calls load() and read() at its top, while pc.a is still initialising."""
from pc import a

print("b: start")


def load() -> int:
    from pc.a import LIMIT
    return LIMIT


def read() -> int:
    return a.LIMIT


try:
    print(load())
except ImportError:
    print("b: ImportError caught")
try:
    print(read())
except AttributeError:
    print("b: AttributeError caught")
print("b: end")
