# SPDX-License-Identifier: MIT
# snakehead: dynamic
# A def of the module that is a class's attribute is a method of it; a field and a method of one name
def other(self):
    return "other"


class A:
    def run(self):
        return "A.run"


class B(A):
    run = other


class Fast:
    def __init__(self, fast):
        if fast:
            self.run = self.quick
        self.fast = fast

    def run(self):
        return "slow"

    def quick(self):
        return "quick"


print(A().run(), B().run(), Fast(True).run(), Fast(False).run())
