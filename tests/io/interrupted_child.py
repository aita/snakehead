"""A Ctrl+C while the program waits for a child (tests/io_test.py sends one after each line)."""

import subprocess


def main() -> None:
    p = subprocess.Popen(["sleep", "30"])
    print("a wait", flush=True)
    try:
        p.wait()
    except KeyboardInterrupt:
        print("interrupted", p.poll(), flush=True)
    p.kill()
    print(p.wait(), flush=True)
    print("a run", flush=True)
    try:
        subprocess.run(["sleep", "30"], capture_output=True)
    except KeyboardInterrupt:
        print("interrupted")


main()
