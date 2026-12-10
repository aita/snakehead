"""A module named errno, a C macro (`namespace snk::errno` would not compile): its C++ module is
errno_. Not in the corpus run: CPython's own built-in errno is imported before this file."""
import errno

print(errno.code(), errno.Err(4).n)
