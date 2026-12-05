# error: 3:8: import of os: Snakehead does not support the module os (files and storage come from a host API, a stub named in snakehead.build)
"""import os: no OS or file modules."""
import os


def main() -> None:
    print(os.getcwd())


if __name__ == "__main__":
    main()
