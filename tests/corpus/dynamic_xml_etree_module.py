# snakehead: mode=python
"""xml.etree.ElementTree given to functions as a value, and OSError by its two older names."""
import io
import os
import tempfile


def build(etree):
    SubElement = etree.SubElement
    root = etree.Element("root")
    for c in range(3):
        child = SubElement(root, "child-%d" % c, tag_type="child")
        for i in range(4):
            SubElement(child, "sub").text = "LEAF-%d-%d" % (c, i)
    root.set("n", str(sum(1 for elem in root.iter())))
    return root


def moved(etree, root):
    new_root = root.makeelement("parent", {})
    new_root[:] = root[0]
    el = root[0]
    del el[:]
    for child in new_root:
        if child is not None:
            el.append(child)
    return len(el), etree.tostring(root, encoding="utf8")[:60]


def run():
    import xml.etree.ElementTree as et

    root = build(et)
    data = et.tostring(root)
    tf, path = tempfile.mkstemp()
    try:
        et.ElementTree(root).write(path)
        print([(event, elem.tag) for event, elem in et.iterparse(path, ("start", "end"))][:5])
        print(et.tostring(et.parse(path).getroot()) == data == et.tostring(et.fromstring(data)))
        print(len(list(et.iterparse(io.BytesIO(data)))), moved(et, root), root.find(".//sub").text)
    finally:
        try:
            os.close(tf)
        except EnvironmentError:
            pass
        os.unlink(path)
    try:
        os.unlink(path)
    except IOError as e:
        print(type(e).__name__)


run()
