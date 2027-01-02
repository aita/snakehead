# snakehead: mode=python
"""xml.etree.ElementTree: building, finding, writing."""
import copy
import io
import xml.etree.ElementTree as ET


def failed(f, *args, **kwargs):
    try:
        print("no error:", f(*args, **kwargs))
    except (TypeError, ValueError, SyntaxError, IndexError, AttributeError, KeyError) as e:
        print(type(e).__name__, e)


root = ET.Element("root", {"a": "1"}, b="2")
one = ET.SubElement(root, "one", x="<&\">\n")
one.text = "a < b & c > d"
one.tail = "tail\n"
two = ET.SubElement(root, "two")
two.append(ET.Comment("note"))
two.append(ET.PI("go", "now"))
for i in range(4):
    ET.SubElement(two, "item", {"n": str(i)}).text = "v%d" % i
print(ET.tostring(root))
print(ET.tostring(root, encoding="unicode", short_empty_elements=False))
print(ET.tostring(root, "utf-8", xml_declaration=True))
print(ET.tostring(root, method="html"), ET.tostring(root, method="text"))
print(root.attrib, root.get("b"), root.get("z"), root.get("z", 5), list(root.keys()), list(root.items()))
print(len(root), len(two), two[2].tag, two[-1].text, [e.text for e in two[2:4]], root[0] is one)
print([e.tag for e in root.iter() if isinstance(e.tag, str)], [e.text for e in root.iter("item")], "".join(root.itertext()))
for path in ("two/item", ".//item", "two/*", "*", ".", "./two/item[2]", "two/item[last()]", "two/item[last()-1]", ".//item[@n='1']",
             ".//item[@n!='1']", ".//*[@n]", "two/item/..", ".//item[.='v3']", "two[item='v2']", "two[item]", "nothing", ".//{*}item", ".//{}item", "{*}one"):
    print(path, [e.get("n") or str(e.tag)[:5] for e in root.findall(path)])
print(root.find("two/item").text, root.findtext("one"), root.findtext("no"), root.findtext("no", "d"), root.findtext("two") == "")
for path in ("/root", "two/item[0]", "two/item[position()]", "p:x"):
    failed(root.findall, path)
two[0:2] = []
two[0] = ET.Element("first")
del two[1]
two.insert(1, ET.Element("inserted"))
two.remove(two[-1])
two.extend([ET.Element("e1"), ET.Element("e2")])
print([e.tag for e in two])
failed(two.remove, one)
failed(two.append, "x")
failed(two.insert, 0, 3)
failed(two.extend, ["x"])
failed(ET.Element, "x", 5)
failed(ET.SubElement, "x", "y")
failed(lambda: two[17])
failed(lambda: ET.tostring(ET.Element(5)))
bad = ET.Element("n")
bad.text = 7
failed(ET.tostring, bad)
two.clear()
print(ET.tostring(two), two.text, two.tail)
c = copy.copy(root)
d = copy.deepcopy(root)
print(c[0] is root[0], d[0] is root[0], ET.tostring(d) == ET.tostring(root))
n = ET.fromstring('<a xmlns="u" xmlns:p="v"><p:b p:c="1" d="2"/><e/></a>')
print([e.tag for e in n.iter()], n[0].attrib)
print(ET.tostring(n))
print(n.find("q:b", {"q": "v"}).tag, n.find("{u}e").tag, n.find("e", {"": "u"}).tag)
ET.register_namespace("pp", "v")
print(ET.tostring(n, default_namespace=None), ET.tostring(n[1], default_namespace="u"))
failed(ET.register_namespace, "ns1", "z")
q = ET.Element(ET.QName("v", "t"), {ET.QName("v", "k"): ET.QName("v", "w")})
print(ET.tostring(q), ET.QName("v", "t") == "{v}t", repr(ET.QName("a")))
t = ET.ElementTree(root)
out = io.BytesIO()
t.write(out, encoding="iso-8859-1")
one.text = "é€"
t.write(out, encoding="iso-8859-1")
print(out.getvalue())
text = io.StringIO()
t.write(text, encoding="unicode", xml_declaration=True)
print(text.getvalue())
ET.indent(t, space=" ")
ET.dump(t)
print(t.getroot() is root, t.find("one").tag, [e.tag for e in t.iter("two")], ET.iselement(root), ET.iselement(5))
print(repr(root).split(" at ")[0], ET.tostringlist(one))
