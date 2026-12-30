# SPDX-License-Identifier: MIT
# Fields and methods whose names are those of built-ins that list or run names: `self.dir` is no dir(), so the
# program computes no name and its sets are there.
# holds: Disk dir = list
# holds: Disk vars = int
# holds: main found = File,NoneType
# holds: main got = int


class File:
    def __init__(self, name, size):
        self.name = name
        self.size = size


class Disk:
    def __init__(self):
        self.dir = []
        self.vars = 0

    def eval(self, name):
        self.vars += 1
        for f in self.dir:
            if f.name == name:
                return f
        return None


def main():
    disk = Disk()
    disk.dir.append(File("a", 3))
    disk.dir.append(File("b", 4))
    found = disk.eval("b")
    got = found.size if found is not None else 0
    print(got, disk.eval("c"), len(disk.dir), disk.vars)


main()
