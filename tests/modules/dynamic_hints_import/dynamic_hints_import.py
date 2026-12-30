"""Typed code calls a dynamic module's functions whose hints are dropped: a value of any type is taken there."""
import loose

print(loose.width([1, 2, 3]), loose.width("ab"), loose.label(4))
