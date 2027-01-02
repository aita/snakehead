# snakehead: mode=python
"""Files and directories by paths of no known type."""
import os, pathlib, shutil, tempfile, glob, json, csv, configparser, logging, subprocess, sys, gzip, zlib, stat
d = tempfile.mkdtemp()
def g(p):
    out = []
    def t(n, f):
        try: r = f()
        except Exception as e: r = type(e).__name__
        out.append((n, r))
    t("mk", lambda: os.makedirs(p))
    t("isdir", lambda: os.path.isdir(p)); t("list", lambda: os.listdir(p))
    q = os.path.join(p, "a.txt")
    with open(q, "w") as f: f.write("k=1\n")
    t("size", lambda: os.path.getsize(q)); t("glob", lambda: len(glob.glob(q)))
    t("walk", lambda: [(len(a), b, c) for a, b, c in os.walk(p)])
    t("copy", lambda: os.path.basename(shutil.copy(q, os.path.join(p, "b.txt"))))
    t("stat", lambda: os.stat(p).st_size > 0); t("scandir", lambda: sorted(e.name for e in os.scandir(p)))
    t("rename", lambda: os.rename(q, os.path.join(p, "c.txt"))); t("rm", lambda: os.remove(os.path.join(p, "c.txt")))
    t("split", lambda: os.path.split(p)[1]); t("rel", lambda: os.path.relpath(p, d)); t("isabs", lambda: os.path.isabs(p)); t("norm", lambda: os.path.normpath(p) == str(p))
    t("rmtree", lambda: shutil.rmtree(p)); t("ex", lambda: os.path.exists(p))
    return out
print(g(os.path.join(d, "x"))); print(g(pathlib.Path(d) / "y"))
os.rmdir(d)
