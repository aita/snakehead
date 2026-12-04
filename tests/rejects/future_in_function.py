# error: 6:5: from __future__ imports must occur at the beginning of the file
from __future__ import annotations


def main() -> None:
    from __future__ import annotations
    print(1)


if __name__ == "__main__":
    main()
