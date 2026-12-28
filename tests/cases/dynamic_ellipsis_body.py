# SPDX-License-Identifier: MIT
# snakehead: dynamic
class A:
    def hook(self): ...
    def value(self):
        """Doc."""
        ...
def todo(): ...
def nothing():
    """Only this."""
print(A().hook(), nothing())
try:
    print(A().value(), todo())
except Exception as e:
    print(e)
