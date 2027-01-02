# snakehead: mode=python
# http.cookies: cookies read, written and quoted, against CPython.
from http import cookies

c = cookies.SimpleCookie()
c["fig"] = "newton"
c["sugar"] = "wa;fer, \"x\"\\ é\n" if False else "wa;fer, \"x\"\\ é"
c["n"] = 7
c["fig"]["path"] = "/a b"
c["fig"]["max-age"] = 60
c["fig"]["Secure"] = True
c["fig"]["comment"] = "two words"
c["fig"]["samesite"] = "Lax"
print(c)
print(c.output(header="Cookie:", sep=" | "), c.output(attrs=["path"]))
print(repr(c), len(c), "fig" in c, sorted(c.keys()), c["sugar"].value, c["sugar"].coded_value, c["fig"].key)
print(c["fig"]["path"], repr(c["fig"]["domain"]), repr(c["fig"]), c["n"].OutputString())
print(c.js_output())
texts = [
    "a=1; b=2", "chips=ahoy; vienna=finger", 'keebler="E=everybody; L=\\"Loves\\"; fudge=\\012;"', "keebler=E=mc2", "a=b; expires=Wed, 09 Jun 2027 10:18:14 GMT; path=/; HttpOnly; c=d",
    "$Version=1; Customer=\"W\"; $Path=/acme", "path=/; a=b", "a=b; secure; httponly", "a=b; max-age", "a=b;;c=d", "a", "a=b; c", "a = b ; c =d", "a=b c=d", "a=[1,2]; e=",
    "x=\"unended; y=2", "a=b; Expires=Wednesday, 09-Jun-27 10:18:14 GMT", "a=é; b=1", "", "   ", "=1", "a==b", "a=b=c;d=e", "a=1\t;b=2", "z=\"a\\\\b\\101\"", "a=b; partitioned; SameSite=Strict",
    "a=x,y; b=(z)", "a=Mon, x", "a=\"b\"c; d=e",
]
for t in texts:
    c = cookies.SimpleCookie()
    try:
        c.load(t)
        print(repr(t), repr(c), [m.OutputString() for m in c.values()])
    except cookies.CookieError as e:
        print(repr(t), "CookieError", e)
b = cookies.BaseCookie({"k": "v w"})
print(b, repr(b), b["k"].coded_value)
m = cookies.Morsel()
m.set("k", "v", "coded")
m2 = m.copy()
print(m == m2, m.isReservedKey("PATH"), m.isReservedKey("x"), m)
m2["path"] = "/"
print(m == m2, m2.setdefault("path", "z"), m2.get("nope", 1))
for f in (lambda: m.set("path", 1, 1), lambda: m.set("a b", 1, 1), lambda: m.set("a", "x\r", "x\r"), lambda: m.update({"nope": 1}), lambda: b.load("a=b; path=/\x01")):
    try:
        print(f())
    except cookies.CookieError as e:
        print(e)
