# snakehead: mode=python
# a class below argparse's Action, which argparse makes and calls
import argparse


class Twice(argparse.Action):
    def __call__(self, parser, namespace, values, option_string=None):
        setattr(namespace, self.dest, values * 2)


parser = argparse.ArgumentParser()
parser.add_argument("--x", action=Twice)
parser.add_argument("--y", action=Twice, type=int, default=4)
args = parser.parse_args(["--x", "ab", "--y", "5"])
print(args.x, args.y, parser.parse_args([]).y)
