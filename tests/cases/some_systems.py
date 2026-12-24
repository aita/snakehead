"""An import of a module that some systems do not have yet (subprocess, on Windows and WebAssembly) raises
ImportError there when it runs, and the program does without: the same lines on every system."""

try:
    import subprocess

    missing = ""
except ImportError as e:
    missing = str(e)
finally:
    print("imported")

KNOWN = ["", "subprocess is not supported on Windows yet", "subprocess is not supported on WebAssembly yet"]


def caught() -> str:
    try:
        import subprocess as sp
        from subprocess import PIPE
    except ImportError as e:
        return str(e)
    return "" if [sp.PIPE, PIPE] == [-1, -1] else "?"


def lazy() -> int:
    from subprocess import call

    return call([])


class Runner:
    def start(self) -> int:
        import subprocess as sp

        return sp.PIPE


def told() -> str:
    try:
        return "" if Runner().start() == -1 else "?"
    except ImportError as e:
        return str(e)


def main() -> None:
    print(missing in KNOWN, caught() == missing, told() == missing)
    try:
        lazy()
    except (ImportError, IndexError, ValueError, OSError):
        print("not started")
    # (the rest of the module is there for the checker, and works where it needs no child)
    if not missing:
        print(subprocess.list2cmdline(["a b", 'c"d']))
    else:
        print('"a b" c\\"d')


main()
