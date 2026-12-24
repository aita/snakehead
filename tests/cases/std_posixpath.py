# posixpath: the functions of the string alone, against CPython.
import posixpath
from posixpath import basename, join

PATHS = ["", "/", "//", "///", "a", "a/", "/a", "//a", "///a", "a/b", "a//b", "/a/b/", "a/b.c", "a/.b",
         "a/..b", "a/b..c", ".", "..", "./a", "../a", "a/..", "a/../..", "/..", "/../a", "a/./b", "x.tar.gz",
         "...", ".hidden.txt", "dir.d/file", "é/ü.π", "a b/c d.e f"]
for p in PATHS:
    print(repr(p), posixpath.split(p), posixpath.splitext(p), posixpath.splitroot(p), posixpath.splitdrive(p))
    print(repr(basename(p)), repr(posixpath.dirname(p)), repr(posixpath.normpath(p)), posixpath.isabs(p),
          repr(posixpath.normcase(p)))
for p in PATHS[:12]:
    for q in ["", "x", "/x", "x/"]:
        print(repr(join(p, q)), repr(posixpath.join(p, q, "y")), repr(join(q, p)), repr(join(p)))
for paths in [["/usr/lib", "/usr/local/lib"], ["a/b", "a/b/c"], ["a", "b"], ["/a", "/a/"], ["./a/b", "a/c"],
              ["//a/b", "/a"], ["abc", "abd"], ["", ""]]:
    print(repr(posixpath.commonpath(paths)), repr(posixpath.commonprefix(paths)))
for bad in [["/a", "a"], []]:
    try:
        print(posixpath.commonpath(bad))
    except ValueError as e:
        print(e)
print(repr(posixpath.commonprefix([])))
print(posixpath.sep, posixpath.curdir, posixpath.pardir, posixpath.extsep, posixpath.pathsep,
      posixpath.defpath, posixpath.devnull)
