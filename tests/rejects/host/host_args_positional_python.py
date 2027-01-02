# error: 7:11: too many arguments (2 given, 1 expected): the parameters after * are passed only by keyword
# snakehead: mode=python
from controls import clamp


def main():
    print(clamp(1, 2))
