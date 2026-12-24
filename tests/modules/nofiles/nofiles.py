"""What a build without files has all the same: fnmatch, and the functions of posixpath that read the string."""

import fnmatch
import posixpath
import sys


def main() -> None:
    print(fnmatch.filter(["a.py", "b.txt", "sub/c.py"], "*.py"), fnmatch.fnmatch("x1", "x[0-9]"), fnmatch.translate("a?*"))
    print(posixpath.join("a", "b", "../c"), posixpath.normpath("a/./b/../c"), posixpath.splitext("x.tar.gz"), posixpath.sep)
    print(sys.platform != "", sys.maxunicode)


if __name__ == "__main__":
    main()
