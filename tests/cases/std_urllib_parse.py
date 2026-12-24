# urllib.parse: quoting, query strings, splitting and joining URLs, against CPython.
from urllib import parse
from urllib.parse import quote, unquote, urlencode, urljoin, urlparse, urlsplit

for s in ["", "abc def", "a/b?c=d&e", "é あ ~_.-", "100%", "a+b c"]:
    print(quote(s), quote(s, safe=""), parse.quote_plus(s), quote(s.encode()), parse.quote_from_bytes(s.encode(), "?="))
    print(unquote(quote(s)) == s, parse.unquote_plus(parse.quote_plus(s)) == s, parse.unquote_to_bytes(quote(s)))
print(unquote("%e3%81%82%zz%4 %FF"), repr(unquote("%FF", errors="ignore")), unquote("%e9", encoding="latin-1"))
print(quote("café", encoding="latin-1"), quote("aあ", encoding="ascii", errors="replace"))
print(urlencode({"q": "a b", "lang": "ja"}), urlencode({"page": 2, "size": 50}), urlencode({"x": 1.5}))
query = "a=1&b=&c=%20+x&a=2&d"
print(parse.parse_qs(query), parse.parse_qsl(query, keep_blank_values=True), parse.parse_qsl("a=1;b=2", separator=";"))
for bad in ["a=1&d", "&"]:
    try:
        print(parse.parse_qsl(bad, strict_parsing=True))
    except ValueError as e:
        print(e)
try:
    parse.parse_qsl("a&b&c", max_num_fields=2)
except ValueError as e:
    print(e)

URL = "https://user:pw@Example.COM:8443/a/b;p?x=1&y=2#frag"
r = urlparse(URL)
print(r)
print(r.scheme, r.netloc, r.path, r.params, r.query, r.fragment)
print(r.username, r.password, r.hostname, r.port, r.geturl(), r[0], len(r))
split = urlsplit(URL)
print(split, split.geturl(), parse.urlunsplit(split), parse.urlunparse(r))
print(parse.urlunsplit(("http", "h", "p", "q", "")), parse.urlunparse(("file", "", "/x", "", "", "f")))
print(parse.urldefrag(URL), parse.urldefrag("a/b").geturl())
for ref in ["g", "./g", "g/", "/g", "//g", "?y", "g?y", "#s", "g#s", ";x", "", ".", "./", "..", "../g", "../../../g",
            "g:h", "http:g", "https://x/y"]:
    print(repr(ref), urljoin("http://a/b/c/d;p?q", ref))
for bad in ["http://[::1", "http://[1.2.3.4]/", "http://[zz]/", "http://a\uff03b/", "http://[v1.x]/", "http://[::1]:x/"]:
    try:
        parts = urlsplit(bad)
        print(parts.hostname)
        print(parts.port)
    except ValueError as e:
        print(e)
