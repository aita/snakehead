# getopt: short and long options in both scanning modes, and the errors, against CPython.
import getopt

SHORT = "ab:c::"
LONG = ["alpha", "beta=", "gamma=?", "gap"]
LINES = ["", "-a", "-a -b x y", "-abx -a", "-c z", "-cz z", "--alpha --beta 1 --beta=2 rest -a",
         "--gamma x --gamma=x", "--al --be=3", "x -a y -b 1 z", "-- -a", "-a -- -b", "- -a", "--beta", "-b",
         "-z", "--zeta", "--ga", "--alpha=1", "--gamma", "--gap"]


def run(args: list[str], shortopts: str) -> None:
    for gnu in [False, True]:
        try:
            if gnu:
                opts, rest = getopt.gnu_getopt(args, shortopts, LONG)
            else:
                opts, rest = getopt.getopt(args, shortopts, LONG)
            for name, value in opts:
                print(name, repr(value), end="; ")
            print(rest)
        except getopt.GetoptError as e:
            print(e, "|", e.opt, "|", e.msg)


for line in LINES:
    run(line.split(), SHORT)
    run(line.split(), "+" + SHORT)
try:
    getopt.getopt(["-q"], "")
except getopt.GetoptError as e:
    print(e)
opts, rest = getopt.getopt(["-v", "file"], "v")
print(opts, rest)
