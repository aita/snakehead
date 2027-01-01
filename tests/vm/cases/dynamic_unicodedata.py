# SPDX-License-Identifier: MIT
# snakehead: mode=python
# unicodedata in dynamic code: defaults of any type, functions as values.
import unicodedata
from unicodedata import name, normalize
def slug(text):
    text = normalize("NFKD", text).encode("ascii", "ignore").decode("ascii")
    return "-".join(w for w in text.lower().split() if w)
print(slug("Crème  Brûlée ① ﬁn"))
print(name("\0", 5), name("a", None), unicodedata.numeric("x", "none"), unicodedata.digit("7"), unicodedata.decimal("x", []))
fs = {f.__name__: f for f in [unicodedata.category, unicodedata.bidirectional, unicodedata.east_asian_width]}
print([f("あ") for f in fs.values()], list(fs))
for bad in [lambda: unicodedata.name("\0"), lambda: unicodedata.category("ab"), lambda: unicodedata.lookup("no such"), lambda: unicodedata.normalize("X", "é")]:
    try: print(bad())
    except (ValueError, TypeError, KeyError) as e: print(type(e).__name__, e)
try:
    unicodedata.normalize("NF", "é")
except ValueError as e:
    print("ValueError", e)
