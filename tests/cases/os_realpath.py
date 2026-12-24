"""os.path.realpath() with strict= of each kind, on a system with symbolic links."""

import os
import shutil
import sys

ROOT = "build/os_realpath.tmp"
LINKS = [("file", "to_file"), ("dir", "to_dir"), ("none", "broken"), ("loop", "loop"), ("two", "one"), ("one", "two"), ("dir/../to_file", "around"),
         ("to_dir/", "slashed"), ("none/x/..", "up"), (".", "here"), ("to_file/..", "through")]
PATHS = ["", "to_file", "to_dir/deep", "to_dir/none", "broken", "broken/x", "loop", "loop/x", "one", "one/..", "around", "file/", "file/.", "file/..", "to_file/",
         "to_file/x", "slashed/deep/", "up", "here/here/to_dir", "through", "dir/deep/../../to_dir/deep"]


def shown(p: str, base: str) -> str:
    return p.replace(base, "BASE")


def main() -> None:
    if sys.platform == "win32":
        return
    shutil.rmtree(ROOT, ignore_errors=True)
    os.makedirs(ROOT + "/dir/deep")
    with open(ROOT + "/file", "w") as f:
        f.write("x")
    for target, link in LINKS:
        os.symlink(target, ROOT + "/" + link)
    os.symlink(os.path.abspath(ROOT + "/dir"), ROOT + "/whole")
    base = os.path.realpath(ROOT)
    for p in PATHS + ["whole/deep"]:
        print(repr(p), shown(os.path.realpath(ROOT + "/" + p), base))
        try:
            print("  strict", shown(os.path.realpath(ROOT + "/" + p, strict=True), base))
        except OSError as e:
            print("  strict", type(e).__name__, shown(str(e).replace(os.strerror(e.errno or 0), "..."), base))
        try:
            print("  missing", shown(os.path.realpath(ROOT + "/" + p, strict=os.path.ALLOW_MISSING), base))
        except OSError as e:
            print("  missing", type(e).__name__, shown(str(e).replace(os.strerror(e.errno or 0), "..."), base))
    shutil.rmtree(ROOT)


main()
