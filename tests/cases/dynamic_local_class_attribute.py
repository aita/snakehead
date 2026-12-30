# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""A class attribute of a class defined inside a function, held in a local of the C++ while it is compared."""


def written():
    class Said:
        __doc__ = "said"
        name = "a"

    if not Said.__doc__ == "said":
        print("no doc")
    if not Said.name == "a" or Said().name != "a":
        print("no name")
    Said.name = 3
    print(Said.__doc__, Said.name, Said.name == "a")


written()
