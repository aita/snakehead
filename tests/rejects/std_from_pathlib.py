# error: 3:1: import of pathlib: Snakehead does not support the module pathlib (files and storage come from a host API, a stub named in snakehead.build)
"""from pathlib import Path: no OS or file modules."""
from pathlib import Path


def main() -> None:
    print(Path("a").name)


if __name__ == "__main__":
    main()
