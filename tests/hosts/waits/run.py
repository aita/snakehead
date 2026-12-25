"""The program's driver under CPython (waits_run.cpp is the compiled one)."""

import time

from waits import finish, setup


def main() -> None:
    for name in ("no call", "HostWaits", "steps"):
        w = setup()
        time.sleep(0.05)
        print(name + ":", finish(w, True))
        if name != "no call":
            print("collected meanwhile")


if __name__ == "__main__":
    main()
