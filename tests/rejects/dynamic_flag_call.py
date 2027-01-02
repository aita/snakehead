# error: 7:12: Flag(...) is supported as NAME = Flag("NAME", names) at a module's top: write a class statement
# snakehead: mode=python
from enum import Flag


def make(name):
    return Flag(name, "x y")


print(make("P"))
