"""Modules named like the C library's functions and objects: a module's namespace was at
C++'s global scope, where <unistd.h> declares dup2 and getpid and <cstdio> stdout (now snk::)."""
import dup2
import getpid
from stdout import show

print(dup2.copy(3), getpid.pid())
show(dup2.Fd(5))
