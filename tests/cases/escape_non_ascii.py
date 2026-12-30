# SPDX-License-Identifier: MIT
# A backslash before a character that is not ASCII is a backslash, of which CPython does not warn


def main() -> None:
    name = "é"
    print("\é", len("\é"), "\é" == "\\é")
    print(f"\é{name}\語", """\😀""")


if __name__ == "__main__":
    main()
