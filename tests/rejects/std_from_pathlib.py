# error: 3:1: import of pathlib: snakehead does not support the module pathlib (use the engine's platform API for files and storage)
"""from pathlib import Path: no OS or file modules."""
from pathlib import Path


def main() -> None:
    print(Path("a").name)


if __name__ == "__main__":
    main()
