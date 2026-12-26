# SPDX-License-Identifier: MIT
"""An experiment (docs/design/mobile.md): a program run in the process of an app."""
import os
import random
import subprocess
import sys
import tempfile
import threading
from datetime import datetime


def down(n: int) -> int:
    return down(n + 1) + 1


class Node:
    def __init__(self, depth: int) -> None:
        self.kids = [Node(depth - 1), Node(depth - 1)] if depth > 0 else []


def trees() -> None:
    for _ in range(4):
        Node(11)


print("cwd", os.getcwd(), "argv", sys.argv)
try:
    down(0)
except RecursionError as e:
    print("recursion:", e)
sys.setrecursionlimit(10**7)
try:
    down(0)
except RecursionError as e:
    print("stack:", e)
workers = [threading.Thread(target=trees) for _ in range(4)]
for w in workers:
    w.start()
for w in workers:
    w.join()
print("threads done; cores", os.cpu_count(), "random", 0.0 <= random.random() < 1.0)
print("local time", datetime.now().isoformat())
try:
    with open("kept.txt", "w") as f:
        f.write("kept")
    print("file:", open("kept.txt").read())
except OSError as e:
    print("file:", e)
try:
    print("tempdir:", tempfile.gettempdir())
except OSError as e:
    print("tempdir:", e)
try:
    print("subprocess:", subprocess.run(["id"], capture_output=True, text=True).stdout)
except OSError as e:
    print("subprocess:", e)
open("/not/there")
