# snakehead: mode=python
"""A submodule as a value."""
import os
import os.path
import xml.etree.ElementTree
import json


def held(m):
    return m.join("a", "b")


p = os.path
print(p.join("a", "b"), held(os.path), p is os.path, p.basename("x/y"))
et = xml.etree.ElementTree
print(et.tostring(et.Element("a")), xml.etree.ElementTree is et)
for m in (json, os.path):
    print(hasattr(m, "dumps"), hasattr(m, "join"))
