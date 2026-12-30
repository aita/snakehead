# SPDX-License-Identifier: MIT
# snakehead: dynamic
"""An Element's attrib, a dict that is made once it is asked for: read, changed, given, copied, pickled and written."""
import copy
import pickle
import xml.etree.ElementTree as ET


def attempt(f):
    try:
        print(f())
    except Exception as e:
        print(type(e).__name__, e)


class Mine(ET.Element):
    pass


e = ET.Element("a")
d = e.attrib
print(d, d is e.attrib, e.get("x"), e.get("x", 5), list(e.items()), list(e.keys()))
d["x"] = "1"
print(e.attrib, e.get("x"), ET.tostring(e))
given = {"k": "v"}
f = ET.SubElement(e, "b", given, z="3")
g = ET.SubElement(e, "c", given)
given["k"] = "changed"
print(f.attrib, g.attrib, ET.tostring(e))
f.attrib = given
print(f.attrib is given, ET.tostring(e))
f.clear()
print(given, f.attrib, len(f))


def wrong():
    e.attrib = 3


attempt(wrong)
h = copy.copy(e)
i = copy.deepcopy(e)
h.set("x", "2")
i.set("x", "3")
print(e.attrib, h.attrib, i.attrib, ET.tostring(i))
m = Mine("m")
print(m.attrib)
m.set("q", "r")
m.append(e)
print(ET.tostring(m))
root = ET.fromstring("<r><s t='u'/>text<v/>tail</r>")
print([(x.tag, x.attrib, x.text, x.tail) for x in root.iter()])
root[1].attrib["w"] = "&"
print(ET.tostring(root))
print(ET.tostring(pickle.loads(pickle.dumps(root))))
