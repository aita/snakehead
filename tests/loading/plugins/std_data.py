import argparse
import calendar
import configparser
import copy
import http
import itertools
import math
import pickle
import random
import statistics
import struct
import time
import tomllib
from fractions import Fraction


class Thing:
    def __init__(self):
        self.items = [1]


a = Thing()
b = copy.deepcopy(a)
c = copy.copy(a)
b.items.append(2)
print(a.items, b.items, c.items is a.items)
p = pickle.loads(pickle.dumps({"a": (1, 2), "thing": b}))
print(p["a"], p["thing"].items, type(p["thing"]) is Thing)
random.seed(3)
xs = [1, 2, 3, 4]
random.shuffle(xs)
print(xs, random.choice("abc"), random.sample(range(10), 3), random.choices([1, 2], k=3), random.Random(5).randint(1, 100))
print(statistics.median([3, 1, 2]), statistics.stdev([1, 2, 3, 4]), statistics.mode("aab"), Fraction(3, 6) + 1, math.prod([2, 3]))
print(struct.pack("<Ih", 3, -1), struct.unpack("<Ih", struct.pack("<Ih", 3, -1)))
print(tomllib.loads('a = 1\n[t]\nb = ["x"]'), calendar.isleap(2020), time.time() > 0)
ini = configparser.ConfigParser(delimiters=(":",))
ini.read_string("[a]\nb:1")
print(ini.get("a", "b"), ini.sections(), configparser.ConfigParser().sections())
print(http.HTTPStatus.NOT_FOUND, repr(http.HTTPStatus(200)), http.HTTPStatus(200).phrase, http.HTTPStatus.OK == 200)
print(list(itertools.product("ab", [1, 2])), list(itertools.product([0, 1], repeat=2)), list(itertools.pairwise([1, 2, 3])))
print(list(itertools.islice(itertools.cycle("ab"), 5)), list(itertools.repeat(1, 2)), list(itertools.combinations("abc", 2)))
parser = argparse.ArgumentParser(prog="q")
parser.add_argument("--n", type=int, default=3, help="a number")
parser.add_argument("-v", action="store_true")
commands = parser.add_subparsers(dest="command")
go = commands.add_parser("go")
go.add_argument("words", nargs="*")
given = parser.parse_args(["--n", "4", "go", "a", "b"])
print(given.n, given.v, given.command, given.words)
