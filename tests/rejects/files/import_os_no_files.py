# error: 3:8: import of os: this build has no files
"""import os in a build without files."""
import os


def main() -> None:
    print(os.getcwd())


if __name__ == "__main__":
    main()
