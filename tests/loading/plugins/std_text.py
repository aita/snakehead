import base64
import binascii
import csv
import difflib
import fnmatch
import html
import io
import json
import keyword
import re
import string
import textwrap
import urllib.parse


class Point:
    pass


print(json.dumps({"b": 1, "a": [None, True, 2.5]}, indent=2, sort_keys=True))
print(json.loads('{"a": [1, 2.5, "x"]}')["a"][1], json.dumps([Point()], default=lambda o: "a point"))
try:
    json.dumps(Point())
except TypeError as e:
    print(e)
print(re.findall("A", "aA", re.I), re.compile("^b", re.M | re.I).sub("x", "a\nB"), re.escape("a.b"))
for m in re.finditer(r"(?P<key>\w)=(\d)", "a=1 b=2"):
    print(m["key"], m.groups(), m.span(), m.groupdict())
print(re.split(r"[,;]", "a,b;c"), re.fullmatch("a+", "aab"), re.sub("a+", lambda m: str(len(m.group())), "caat"))
out = io.StringIO()
w = csv.writer(out)
w.writerow([1, "a,b", None])
print(repr(out.getvalue()), list(csv.reader(["x;y"], delimiter=";")))
print([dict(row) for row in csv.DictReader(io.StringIO("a,b\n1,2\n"))])
print(urllib.parse.urlparse("http://a/b?c=1#d").netloc, urllib.parse.parse_qs("a=1&a=2"), urllib.parse.urljoin("http://a/b", "c"))
print(urllib.parse.urlencode({"a": "b c", "d": 1}), urllib.parse.urlencode([("k", ["x", "y"])], doseq=True), urllib.parse.quote("a b"))
print(base64.b64encode(b"abc"), binascii.hexlify(b"\x01a"), html.escape("<a>"), html.unescape("&lt;&eacute;"))
print(list(difflib.unified_diff(["a"], ["b"], lineterm="")), fnmatch.fnmatch("a.py", "*.py"), keyword.iskeyword("if"))
print(string.ascii_lowercase[:3], textwrap.shorten("a long line of text", 12))
