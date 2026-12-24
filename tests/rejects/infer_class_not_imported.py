# error: 7:10: the type here is Match[str], and this module does not import a class it names
import re


def main() -> None:
    # (the element's type is found, but the module has no name for it)
    ms = []
    for m in re.finditer("a", "aba"):
        ms.append(m)
    print(len(ms))


main()
