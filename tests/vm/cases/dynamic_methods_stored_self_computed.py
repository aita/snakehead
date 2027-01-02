# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The same by a name made as the program runs."""


class A:
    def run(self):
        return "A.run"

    def go(self):
        return self.run()


class Other:
    @staticmethod
    def put(self, name, v):
        setattr(self, name, v)


a = A()
Other.put(a, "r" + "un", lambda: "own")
print(a.go(), a.run(), A().go(), A().run())
