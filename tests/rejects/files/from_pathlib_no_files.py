# error: 3:1: import of pathlib: this build has no files
"""from pathlib import Path: no OS or file modules."""
from pathlib import Path


def main() -> None:
    print(Path("a").name)


if __name__ == "__main__":
    main()
