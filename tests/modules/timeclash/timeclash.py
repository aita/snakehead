"""A user module time_.py beside `import time`: both are modules of the program, two C++ modules
(once both became the C++ module time_, and time lost its standard-module status)."""

import time

import time_


def main() -> None:
    t = time.perf_counter()
    time.sleep(0.001)
    print(time.perf_counter() - t > 0.0, time.time() > 1.7e9)
    print(time_.tick(1), time_.tick(time_.STEP))


if __name__ == "__main__":
    main()
