"""Typed code calls a dynamic module's functions whose hints are dropped: a value of any type is taken there."""
import loose

print(loose.width([1, 2, 3]), loose.width("ab"))
label = loose.label(4)
if isinstance(label, str):   # (no hint says what it gives: an Any)
    print(label)
