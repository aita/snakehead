# snakehead: mode=python
"""open() and os in dynamic code: a path that is an Any, and a mode known when the program runs."""

import os


def write(p, text):
    return open(p, "w").write(text)


def read(p):
    return open(p).read()


def attempt(p, mode):
    try:
        open(p, mode)
    except (ValueError, OSError) as e:
        return str(e)
    return "opened"


os.makedirs("build", exist_ok=True)
place = "build/io_dynamic.tmp"
print(write(place, "one\ntwo\n"), read(place), os.path.getsize(place), os.path.basename(place))
print([attempt(place, m) for m in ["", "rw", "rr", "tb", "rbt", "b", "+"]])
print(attempt(os.devnull, "r" + "b"), attempt(place, "q"), attempt(place, "x"), attempt(place + ".none", "r"))
os.remove(place)
print(os.path.exists(place))
