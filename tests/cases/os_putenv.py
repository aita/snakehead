"""os.putenv() and os.unsetenv(): the process's own environment, which os.environ does not follow."""
import os
import subprocess
import sys

CHILD = "import os; print(os.environ.get('SNAKEHEAD_PUTENV'))"


def child() -> str:
    return subprocess.run([sys.argv[1], "-c", CHILD], capture_output=True, text=True).stdout.strip()


def main() -> None:
    os.putenv("SNAKEHEAD_PUTENV", "one")
    print(os.environ.get("SNAKEHEAD_PUTENV"), os.getenv("SNAKEHEAD_PUTENV"))
    if len(sys.argv) > 1:
        print(child())
    os.unsetenv("SNAKEHEAD_PUTENV")
    print(os.environ.get("SNAKEHEAD_PUTENV"))
    if len(sys.argv) > 1:
        print(child())


main()
