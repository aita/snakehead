# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""xml.etree.ElementTree's elements whose list of children is made with the first of them, and tostring() where the tags change
from element to element, or an element's class is one below Element."""
import copy
import xml.etree.ElementTree as ET


def shown(call):
    try:
        return call()
    except Exception as x:
        return "%s: %s" % (type(x).__name__, x)


def edited(e, what):
    if what == "del":
        del e[0]
    elif what == "del slice":
        del e[:]
    elif what == "set":
        e[0] = ET.Element("x")
    elif what == "set slice":
        e[:] = [ET.Element("x"), ET.Element("y")]
    elif what == "insert":
        e.insert(3, ET.Element("x"))
    elif what == "remove":
        e.remove(ET.Element("x"))
    elif what == "extend none":
        e.extend([])
    elif what == "extend":
        e.extend([ET.Element("x"), ET.Element("y")])
    elif what == "clear":
        e.clear()
    return len(e), [c.tag for c in e], ET.tostring(e)


# an element that never had a child
for what in ("nothing", "del", "del slice", "set", "set slice", "insert", "remove", "extend none", "extend", "clear"):
    print(what, shown(lambda: edited(ET.Element("a"), what)))
    print(what, shown(lambda: edited(copy.deepcopy(ET.Element("a", k="v")), what)))
a = ET.Element("a")
print(len(a), a[:], shown(lambda: a[0]), shown(lambda: a[-1]), a.find("b"), a.findall("b"), a.findtext("b", "none"), a.find("*"), a.findall(".//b"),
      list(a), [e.tag for e in a.iter()], list(a.iter("b")), list(a.itertext()), list(a.iterfind("b")))

# children that come while the tree is gone through
grown = ET.Element("grown")
seen = []
for e in grown.iter():
    seen.append(e.tag)
    if len(seen) < 6:
        ET.SubElement(e, "n%d" % len(seen))
print(seen, ET.tostring(grown))
b = ET.SubElement(a, "b")
b.append(ET.Element("c"))
b.clear()
print(len(b), ET.tostring(a))
ET.SubElement(b, "d")
print(len(b), ET.tostring(a))

# tags that change, and the same ones in other places, with and without attributes, text and tails
rows = ET.Element("rows")
for i in range(6):
    row = ET.SubElement(rows, "row", n=str(i)) if i % 2 else ET.SubElement(rows, "row")
    for tag in ("a", "b", "a", "a", "{http://a.example/ns}a", ET.QName("a"), ET.QName("http://a.example/ns", "a"), "row"):
        cell = ET.SubElement(row, tag)
        if i % 3:
            cell.text = "%s<%d" % (tag, i)
        if i == 4:
            cell.tail = " & "
        if i == 5:
            cell.text = cell.tail = ""
for kw in ({}, {"short_empty_elements": False}, {"encoding": "unicode", "short_empty_elements": 0}, {"encoding": "unicode", "short_empty_elements": "yes"}):
    print(ET.tostring(rows, **kw))
print(shown(lambda: ET.tostring(rows, default_namespace="http://a.example/ns")))
own = ET.Element("{http://a.example/ns}r")
ET.SubElement(own, "{http://a.example/ns}s", {"{http://b.example/ns}k": "v"})
print(ET.tostring(own, default_namespace="http://a.example/ns"))


class Longer(ET.Element):
    def __len__(self):
        return 7

    def items(self):
        return [("told", "yes")]


low = Longer("low")
print(len(low), shown(lambda: low[0]), low[:], ET.tostring(low))
ET.SubElement(low, "in").text = "t"
top = ET.Element("top")
top.append(ET.Element("before"))
top.append(low)
top.append(ET.Element("after"))
print(shown(lambda: low[1]), low[0].tag, ET.tostring(top))
print([e.tag for e in ET.fromstring("<r><a/><b><c>t</c></b><a>u</a></r>").iter()], len(ET.fromstring("<r/>")), ET.fromstring("<r/>")[:])
