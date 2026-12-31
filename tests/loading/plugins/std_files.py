import glob
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

with tempfile.TemporaryDirectory() as d:
    name = os.path.join(d, "a.txt")
    with open(name, "w", encoding="utf-8") as f:
        print(f.write("one\ntwo\n"))
    with open(name, encoding="utf-8") as f:
        print([line.rstrip() for line in f], f.closed)
    with open(name, "rb") as f:
        print(f.read(3), f.tell())
    print(os.listdir(d), os.stat(name).st_size, os.path.splitext("a.b"), os.path.exists(name), os.path.isdir(d))
    shutil.copy(name, os.path.join(d, "b.txt"))
    print(sorted(os.path.basename(x) for x in glob.glob(os.path.join(d, "*.txt"))))
    p = Path(d) / "sub"
    p.mkdir()
    (p / "c.txt").write_text("three", encoding="utf-8")
    print((p / "c.txt").read_text(encoding="utf-8"), p.name, [x.suffix for x in p.iterdir()], (p / "none").exists())
    shutil.copytree(p, Path(d) / "copy")
    print(sorted(x.name for x in Path(d).rglob("*")))
    try:
        open(os.path.join(d, "none"), encoding="utf-8")
    except FileNotFoundError as e:
        print(type(e).__name__, e.errno, os.path.basename(e.filename))
with tempfile.TemporaryFile() as f:
    f.write(b"zz")
    f.seek(0)
    print(f.read())
with tempfile.NamedTemporaryFile("w", suffix=".t") as f:
    print(f.name.endswith(".t"), os.path.exists(f.name))
print(subprocess.run(["echo", "hi"], capture_output=True, text=True).stdout)
q = subprocess.Popen(["cat"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
print(q.communicate("given"), q.returncode)
try:
    subprocess.run(["false"], check=True)
except subprocess.CalledProcessError as e:
    print(e, e.returncode, e.cmd)
print(subprocess.check_output(["cat"], input=b"bytes"), subprocess.run(["true"]))
os.environ["SNK_STD_TEST"] = "1"
print(os.getenv("SNK_STD_TEST"), subprocess.run("echo $SNK_STD_TEST", shell=True, capture_output=True).stdout)
sys.stdout.write("written\n")
print("to stderr", file=sys.stderr)
