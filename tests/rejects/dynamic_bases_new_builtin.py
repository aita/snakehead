# error: 5:17: __new__ here is not supported yet: only in classes of a module's top without a decorator or an argument of the class statement, whose bases are of the same module
# SPDX-License-Identifier: MIT
# snakehead: mode=python
class M:
    def __new__(cls, *args):
        print("M")
        return super().__new__(cls, *args)


class T(M, dict):
    pass


print(T())
