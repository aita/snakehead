# error: 6:13: deriving from Popen is not supported: the arguments of its call choose its type parameter; hold one in a field
# SPDX-License-Identifier: MIT
from subprocess import Popen


class Shell(Popen[str]):
    pass


print(Shell(["true"], text=True).wait())
