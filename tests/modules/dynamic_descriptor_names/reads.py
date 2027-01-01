# SPDX-License-Identifier: MIT
# snakehead: dynamic
class Field:
    def __get__(self, o, c=None):
        return "reads"


Shared = Field


class A:
    x = Field()
