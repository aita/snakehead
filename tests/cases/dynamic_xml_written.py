# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""xml.etree.ElementTree.tostring() of trees with everything that is written in a way of its own: comments, instructions,
qualified names, elements without a tag, tails, escapes, and what is no text."""
import xml.etree.ElementTree as ET

root = ET.Element("root", {"a": "<&>\"\n\t\r'", "b": "plain"}, c="\u00e9")
root.text = "x < y & z > w \"q\""
one = ET.SubElement(root, "one")
one.tail = "tail & \u4e2d"
ET.SubElement(one, "{http://a.example/ns}two", {"{http://a.example/ns}at": "v", "{http://b.example/}bt": "w", "plain": ""}).text = ""
root.append(ET.Comment("a comment -- & <"))
root.append(ET.ProcessingInstruction("target", "text ? >"))
loose = ET.SubElement(root, "loose")
loose.tag = None
loose.text = "no tag"
ET.SubElement(loose, "inner").text = "in it"
named = ET.SubElement(root, ET.QName("http://a.example/ns", "named"), {ET.QName("http://b.example/", "k"): ET.QName("http://a.example/ns", "v")})
named.text = "n"
for kw in ({}, {"encoding": "unicode"}, {"encoding": "utf-8"}, {"encoding": "utf-8", "xml_declaration": True}, {"short_empty_elements": False}, {"method": "html"}, {"method": "text", "encoding": "unicode"}):
    print(ET.tostring(root, **kw))
print([e.tag if isinstance(e.tag, str) else type(e.tag).__name__ for e in root.iter()], ET.tostring(one), ET.tostring(ET.Element("alone")))
top = ET.Element("d0")
deep = top
for i in range(1, 40):   # (each level is a call: the stack of WebAssembly is small)
    deep = ET.SubElement(deep, "d%d" % i)
    if i % 7 == 0:
        ET.SubElement(top, "side", n=str(i))
print(len(ET.tostring(top)), ET.tostring(top)[-200:])
for tag, text, attrib in ((5, None, {}), ("a", 5, {}), ("a", None, {"k": 5}), ("a", None, {"k": None}), ("a", ["x"], {}), (b"a", None, {})):
    e = ET.Element(tag, attrib)
    e.text = text
    outer = ET.Element("outer")
    outer.append(e)
    for what in (e, outer):
        try:
            print(ET.tostring(what), end=" ")
        except Exception as x:
            print(type(x).__name__, x, end=" ")
print()


class Keeping(ET.Element):
    kept = []

    def makeelement(self, tag, attrib):
        Keeping.kept.append(attrib)
        return ET.Element(tag, attrib)


parent = Keeping("p")
mine = {"a": "1"}
ET.SubElement(parent, "x", mine)
ET.SubElement(parent, "y")
ET.SubElement(parent, "z")
print([k is mine for k in Keeping.kept], len({id(k) for k in Keeping.kept}))
