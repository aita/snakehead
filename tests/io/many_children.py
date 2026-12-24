"""A thousand children, some of them with a program that is not there and some stopped by a timeout, leave no
descriptor and no process behind (tests/io_test.py runs it where few descriptors may be open)."""

import os
import subprocess

FDS = "/proc/self/fd" if os.path.exists("/proc/self/fd") else "/dev/fd"


def count() -> int:
    return len(os.listdir(FDS))


def one(i: int) -> str:
    if i % 4 == 0:
        return subprocess.run(["cat"], capture_output=True, input=b"x").stdout.decode()
    if i % 4 == 1:
        try:
            subprocess.run(["no-such-program"], capture_output=True, input=b"x")
        except FileNotFoundError:
            return "not there"
    elif i % 4 == 2:
        try:
            subprocess.run(["sleep", "10"], capture_output=True, timeout=0.003)
        except subprocess.TimeoutExpired:
            return "stopped"
    else:
        # (not waited for: the next start takes its status)
        subprocess.Popen(["true"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return "left"
    return "?"


def main() -> None:
    before = count()
    seen: dict[str, int] = {}
    for i in range(1000):
        got = one(i)
        seen[got] = seen.get(got, 0) + 1
    print(seen)
    print("descriptors left:", count() - before)


main()
