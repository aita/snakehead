# configparser: reading, interpolation, editing, writing, its errors.
import configparser
import os
import sys
from configparser import (ConfigParser, ExtendedInterpolation, RawConfigParser, Error, ParsingError,
                          NoOptionError, NoSectionError)

TEXT = """
# comment
[DEFAULT]
base = /srv
debug = no

[server]
Host = example.com
port: 8080
url = %(host)s:%(port)s%%
path = %(base)s/data
multi = one
    two

    three
; another

[paths]
home: /home/x
"""


INI = "build/std_configparser.ini"
OUT = "build/std_configparser.out.ini"


def basics() -> None:
    c = ConfigParser()
    c.read_string(TEXT)
    print(c.sections(), "server" in c, "nope" in c, len(c), list(c))
    s = c["server"]
    print(s, s["host"], s["HOST"], s["url"], s["path"], repr(s["multi"]), s.name)
    print(c.get("server", "port"), c.getint("server", "port") + 1, c.getboolean("server", "debug"), s.getint("port"),
          s.getint("nothing", 5), s.get("nothing"), s.get("nothing", "d"), c.getfloat("server", "port"))
    print(c.get("server", "x", fallback="f"), c.get("zz", "x", fallback="g"), c.getint("server", "x", fallback=3),
          c.get("server", "url", raw=True), c.get("server", "url", vars={"host": "other"}))
    print(c.options("server"), c.has_option("server", "base"), c.has_option("zz", "base"), c.has_section("paths"))
    print(c.items("paths"))
    for name, value in s.items():
        print(name, repr(value))
    print([k for k in s], "host" in s, len(s), list(s.keys()), c.defaults()["base"])
    for section in c:
        print(section, c[section])
    for k in range(4):
        try:
            if k == 0:
                c.get("server", "nothing")
            elif k == 1:
                c.get("zz", "a")
            elif k == 2:
                c["zz"]
            else:
                s["nothing"]
        except Error as e:
            print(e)
        except KeyError as e:
            print("KeyError", e)


def edit() -> None:
    c = ConfigParser()
    c["a"] = {"x": "1", "Y": "two"}
    c["DEFAULT"] = {"d": "0"}
    c.add_section("b")
    c.set("b", "k", "v%%")
    c["b"]["z"] = "%(k)s!"
    print(c.sections(), c.items("b"), c["b"]["z"])
    del c["b"]["z"]
    print(c.remove_option("a", "x"), c.remove_option("a", "x"), c.remove_section("nope"), c.options("a"))
    c.write(sys.stdout)
    c.write(sys.stdout, space_around_delimiters=False)
    del c["b"]
    print(c.sections(), c.popitem(), c.sections())
    for k in range(4):
        try:
            if k == 0:
                c.add_section("DEFAULT")
            elif k == 1:
                c.add_section("q")
                c.add_section("q")
            elif k == 2:
                c.set("q", "bad", "100%")
            else:
                c.set("nosection", "a", "b")
        except (Error, ValueError) as e:
            print(type(e).__name__, e)


def errors() -> None:
    for text in ["x = 1\n", "[a]\nnovalue\nother\n", "[a]\n[a]\n", "[a]\nx=1\nX=2\n", "[a]\n= 3\n",
                 "[a]\nx = %(y)s\n", "[a]\nx = %\n", "[a]\nx = %(x)s\n", "[a]\nx = %(y\n"]:
        c = ConfigParser()
        try:
            c.read_string(text)
            print(c["a"]["x"])
        except Error as e:
            print(type(e).__name__, e)


class KeepCase(ConfigParser):
    def optionxform(self, optionstr: str) -> str:
        return optionstr


def options() -> None:
    e = ConfigParser(interpolation=ExtendedInterpolation())
    e.read_string("[a]\nx = 1\ny = ${x}2\nz = ${b:w}-$$-${y}\n[b]\nw = ${a:x}${v}\nv = 9\nbad = ${c:d}\n")
    print(e["a"]["y"], e["a"]["z"], e["b"]["w"])
    try:
        e["b"]["bad"]
    except Error as err:
        print(err)
    r = RawConfigParser(allow_no_value=True, delimiters=("=",), inline_comment_prefixes=("#",), strict=False,
                        empty_lines_in_values=False)
    r.read_string("[a]\nflag\nk: v = 1 # note\nx=%(k)s\nx=2\n\n  not a continuation\n")
    print(r.options("a"), r["a"]["x"], r.get("a", "k: v"), r.has_option("a", "flag"), "flag" in r["a"])
    r.write(sys.stdout)
    n = ConfigParser(interpolation=None, default_section="common")
    n.read_string("[common]\nq = 1\n[s]\nr = %(q)s\n")
    print(n["s"]["r"], n["s"]["q"], list(n))
    k = KeepCase()
    k.read_string("[S]\nKey = V\n")
    print(k.options("S"), k["S"]["Key"], k.has_option("S", "key"))
    d = ConfigParser(defaults={"A": "1"}, comment_prefixes=("//",))
    d.read_string("// c\n[s]\n# not = comment\n")
    print(d.items("s"), d.items("DEFAULT"))


def files() -> None:
    with open(INI, "w") as f:
        f.write("[f]\nk = v\n")
    c = configparser.ConfigParser()
    print(c.read(["std_configparser.missing", INI]), c["f"]["k"])
    d = ConfigParser()
    with open(INI) as f:
        d.read_file(f)
    print(d.sections())
    with open(OUT, "w") as f:
        d.write(f)
    with open(OUT) as f:
        print(repr(f.read()))


basics()
edit()
errors()
options()
files()
os.remove(INI)
os.remove(OUT)
