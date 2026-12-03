# error: 3:8: import of subprocess: Snakehead does not support the module subprocess
"""import subprocess."""
import subprocess


def main() -> None:
    print(subprocess.run)


if __name__ == "__main__":
    main()
