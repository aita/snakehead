# snakehead: mode=python
"""xml.etree.ElementTree: parsing."""
import io
import os
import tempfile
import xml.etree.ElementTree as ET

DOC = b"""<?xml version="1.0"?>
<!DOCTYPE r [<!ENTITY e "x<b/>y"> <!ATTLIST r d CDATA "def">]>
<r a=" 1\t2 ">&e;&#65;<![CDATA[<raw>]]> t\xc3\xa9<!-- c --><?p q?><s xml:lang="en"/></r>
"""


def show(e, deep=0):
    print(" " * deep, e.tag, e.attrib, repr(e.text), repr(e.tail))
    for c in e:
        show(c, deep + 1)


def failed(f, *args):
    try:
        print("no error:", f(*args))
    except ET.ParseError as e:
        print("ParseError", e, e.code, e.position, isinstance(e, SyntaxError))
    except (LookupError, TypeError, ValueError, AssertionError) as e:
        print(type(e).__name__, e)


show(ET.fromstring(DOC))
show(ET.XML("<a>\u00e9<b/>\r\n</a>"))
show(ET.fromstring(b"\xff\xfe<\x00a\x00>\x00x\x00<\x00/\x00a\x00>\x00"))
show(ET.fromstringlist(["<a>", "x<b", " c='1'", "/></a>"]))
tree, ids = ET.XMLID('<a><b id="1"/><c id="2"/></a>')
print(tree.tag, sorted(ids), ids["2"].tag)
for text in ("", "<a>", "<a></b>", "<a b='1' b='2'/>", "x", "<a/>x", "<a>&nope;</a>", "<a b=1/>", "<p:a/>", "<a><![CDATA[", "<a>\n\n <b></a>",
             b"<?xml version='1.0' encoding='nope'?><a/>", "<a>&#0;</a>", "<a>\x01</a>", "<a b='<'/>", "<!DOCTYPE a SYSTEM 'f'><a>&x;</a>", 5):
    failed(ET.fromstring, text)
f, path = tempfile.mkstemp()
os.close(f)
with open(path, "wb") as out:
    out.write(DOC)
with open(path, "rb") as given:   # (closed here: Windows deletes no file that is open)
    print(ET.parse(path).getroot().tag, ET.parse(given).find("s").tag)
print([(event, e.tag) for event, e in ET.iterparse(path)])
it = ET.iterparse(io.BytesIO(b"<a xmlns:p='u'><b/><!--c--><?d e?></a>"), ("start", "end", "start-ns", "end-ns", "comment", "pi"))
print([(event, e if e is None or isinstance(e, tuple) else e.text if event in ("comment", "pi") else e.tag) for event, e in it], it.root.tag)
os.unlink(path)
it = ET.iterparse(io.BytesIO(b"<a><b/></c>"))
print(next(it)[1].tag)
failed(next, it)
pull = ET.XMLPullParser(["start", "end"])
for part in ("<a><b", ">t</b>", "<c/>", "</a>"):
    pull.feed(part)
    print([(event, e.tag) for event, e in pull.read_events()])
pull.close()
failed(ET.XMLPullParser, ["bogus"])


class Target:
    def __init__(self):
        self.seen = []

    def start(self, tag, attrib):
        self.seen.append(("start", tag, attrib))

    def end(self, tag):
        self.seen.append(("end", tag))

    def data(self, data):
        self.seen.append(data)

    def comment(self, text):
        self.seen.append(("comment", text))

    def pi(self, target, data):
        self.seen.append(("pi", target, data))

    def start_ns(self, prefix, uri):
        self.seen.append(("ns", prefix, uri))

    def end_ns(self, prefix):
        self.seen.append(("endns", prefix))

    def doctype(self, name, public, system):
        self.seen.append(("doctype", name, public, system))

    def close(self):
        return self.seen


p = ET.XMLParser(target=Target())
p.feed("<!DOCTYPE a PUBLIC 'p' 's'><a x='1' xmlns='u'>t<!--c--><?d e f?><b/></a>")
print(p.close())
p = ET.XMLParser(target=ET.TreeBuilder(insert_comments=True, insert_pis=True))
p.feed(DOC)
print(ET.tostring(p.close()))
p = ET.XMLParser()
p.entity["foo"] = "bar"
p.feed("<!DOCTYPE a SYSTEM 'f'><a>&foo;</a>")
print(p.close().text)
b = ET.TreeBuilder()
b.start("a", {})
b.data("x")
b.start("b", {"c": "1"})
b.end("b")
b.data("y")
b.end("a")
print(ET.tostring(b.close()))
print(ET.canonicalize("<b  z='1' a='2' xmlns:q='u'><q:c/><!--x--> &amp;<d></d></b>"))
print(ET.canonicalize("<b> <c> t </c></b>", strip_text=True, with_comments=True, rewrite_prefixes=True))
