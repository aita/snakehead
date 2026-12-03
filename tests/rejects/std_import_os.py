# error: 3:8: import of os: Snakehead does not support the module os (use the engine's platform API for files and storage)
"""import os: no OS or file modules."""
import os


def main() -> None:
    print(os.getcwd())


if __name__ == "__main__":
    main()
