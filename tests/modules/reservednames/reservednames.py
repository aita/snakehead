"""Modules named like a C++ keyword (default, template, and the package delete, whose submodule
errno is a C macro's name) or a name C++ reserves (a__b, _Up): each becomes a C++ namespace and a
file of a safe name."""
import a__b
import _Up
import default
import template
import delete.errno

print(delete.errno.code())
print(default.pick(), template.number())
print(a__b.twice(4), _Up.thrice(4))
