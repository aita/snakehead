"""os.path: posixpath and ntpath, on every system."""

import ntpath
import os
import posixpath

PATHS = ["", "a", "/", "//", "///x", "a/b", "a/b/", "/a/b.c/d.tar.gz", ".hidden", "..", "a/../b", "a/./b//c", "/..", "../../x", ".a.b", "a.",
         "~", "~/x", "~none/x", "C:", "C:\\", "C:a", "C:\\a\\b.txt", "c:/a/../b", "\\a", "\\\\server\\share\\x\\y", "\\\\?\\C:\\x", "//server/share/x",
         "\\\\?\\UNC\\server\\share\\x", "a\\b/c\\", "C:\\..\\x", "x:y:z"]


def main() -> None:
    os.environ["HOME"] = "/home/me/"
    os.environ["USERPROFILE"] = "C:\\Users\\me"
    os.environ["USERNAME"] = "me"
    for p in PATHS:
        print(repr(p), posixpath.split(p), posixpath.splitext(p), posixpath.splitroot(p), posixpath.normpath(p), posixpath.isabs(p),
              posixpath.basename(p), posixpath.dirname(p), posixpath.expanduser(p), posixpath.join(p, "x"), posixpath.join("y", p, "z"))
        print("  ", ntpath.split(p), ntpath.splitext(p), ntpath.splitroot(p), ntpath.normpath(p), ntpath.isabs(p), ntpath.basename(p),
              ntpath.splitdrive(p), ntpath.normcase(p), ntpath.expanduser(p), ntpath.join(p, "x"), ntpath.join("C:\\y", p, "z"), ntpath.join("d:y", p))
    print(posixpath.commonpath(["/a/b/c", "/a/b", "/a/./b/d"]), posixpath.commonpath(["a/b", "c"]) == "", posixpath.commonprefix(["abc", "abd", "ab"]))
    print(ntpath.commonpath(["C:\\a\\b", "c:/A/b/c"]), posixpath.relpath("/a/b/c", "/a/d"), posixpath.relpath("/a", "/a"), ntpath.relpath("C:\\a\\b", "c:\\A\\c"))
    print(posixpath.sep, posixpath.altsep, posixpath.pathsep, posixpath.defpath, posixpath.devnull, posixpath.curdir, posixpath.pardir, posixpath.extsep)
    print(ntpath.sep, ntpath.altsep, ntpath.pathsep, ntpath.defpath, ntpath.devnull, ntpath.curdir, ntpath.pardir, ntpath.extsep)
    print([p for p in ["nul", "nul .txt", "a/NUL", "com1.x", "com0", "a.", "a ", "..", "a:b", "a\x1f", "a*", "lpt\xb9", "c:/x", "conin$", "con1"] if ntpath.isreserved(p)])
    names = {"/a/b", "/a/c"}
    print(posixpath.commonpath(sorted(names)), posixpath.commonpath(iter(["/a", "/a/b"])), posixpath.commonprefix(sorted(names)), posixpath.isjunction("a"),
          ntpath.isjunction("a"))
    print(os.path.ALLOW_MISSING, os.path.isjunction("none"))
    none: list[str] = []
    for paths in (["/a", "b"], none):
        try:
            posixpath.commonpath(paths)
        except ValueError as e:
            print(e)
    try:
        posixpath.relpath("")
    except ValueError as e:
        print(e)
    os.environ["V"] = "val"
    for text in ("$V", "${V}", "a$V/b", "$V1", "${none}", "$", "${V", "%V%", "'$V'$V", "$$V", "%none%x", "%%V%"):
        print(posixpath.expandvars(text), ntpath.expandvars(text))
    print(os.path.join("a", "b") == "a" + os.sep + "b", os.path.isabs(os.path.abspath("x")), os.path.realpath(".") == os.path.realpath(os.getcwd()))
    print(os.path.isdir("."), os.path.isfile("."), os.path.exists("none"), os.path.ismount("/"), os.path.splitext("x.py"))


main()
