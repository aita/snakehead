"""The values argparse gave, read by typed code."""

from std_argparse_options import options


def report(argv: list[str]) -> None:
    found = options(argv)
    num = found["num"]
    if isinstance(num, int):
        print(num + 1)
    files = found["files"]
    if isinstance(files, list):
        for f in files:
            if isinstance(f, str):
                print(f.upper())
    verbose = found["verbose"]
    if isinstance(verbose, bool) and verbose:
        print("verbose")

