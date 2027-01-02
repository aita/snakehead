# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An Enum's member called name beside other values in a list, where the Enum itself is as in typed code
from enum import Enum


class A(Enum):
    name = 1


xs = [A.name, "a", 1]
xs.append(2.5)
print(xs)
