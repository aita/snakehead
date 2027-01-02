# snakehead: mode=python
"""Documents that are JSON and that are not, deep ones and great values, through json's scanner."""
import json
import sys

good = ["[1, 2.5, null, true, false, \"a\"]", "{\"a\": {\"b\": [1]}, \"c\": 2, \"a\": [[], {}]}", "\"\\u00e9\\ud83d\\ude00\\n\"", "123456789012345678901234567890", "-0", "-0.0",
        "1e400", "-1E+2", "  [ ] ", "{}", "NaN", "-Infinity", "\"é日本\"", "[\"é\", {\"é\": \"日本\"}]"]
bad = ["[1, 2", "", "nul", "[1,]", "{\"a\" 1}", "{\"a\": 1,}", "{a: 1}", "[1] x", "é", "\"é", "\"\\x\"", "\"\\u12\"", "\"\t\"", "[\"日本\", }", "01", "1.", "-", "{\"é\": \"日\" 1}", "[" * 40]
for text in good:
    value = json.loads(text)
    print(text, value, type(value))
for text in bad:
    try:
        print(json.loads(text))
    except json.JSONDecodeError as e:
        print(repr(text), e, e.msg, e.pos, e.lineno, e.colno, e.doc == text)
for strict in (True, False):
    try:
        print(json.loads("\"a\tb\"", strict=strict))
    except ValueError as e:
        print(e)
print(json.JSONDecoder().raw_decode("[1] x"), json.JSONDecoder().raw_decode("x {\"a\": 2}y", 2))
try:
    json.JSONDecoder().scan_once("x", 0)
except StopIteration as e:
    print(repr(e))

# what the scanner gives is as any list and dict: it is changed, compared, held
doc = json.loads("{\"xs\": [3, 1, 2], \"d\": {\"k\": \"v\"}, \"n\": null}")
doc["xs"].append(0)
doc["xs"].sort()
doc["d"]["z"] = doc["xs"]
doc["xs"][0] = "first"
print(doc, doc["d"]["z"] is doc["xs"], len(doc), "n" in doc, list(doc))
del doc["n"]
print(json.dumps(doc, sort_keys=True), doc == {"xs": ["first", 1, 2, 3], "d": {"k": "v", "z": ["first", 1, 2, 3]}})
rows = json.loads("[" + ", ".join("{\"id\": %d, \"name\": \"n%d\"}" % (i, i) for i in range(3000)) + "]")
print(len(rows), sum(r["id"] for r in rows), rows[2999])
kept = [json.loads("[%d, [%d]]" % (i, i)) for i in range(20000)]
print(sum(k[1][0] for k in kept))


def deep(n):
    try:
        json.loads("[" * n + "]" * n)
        return "ok"
    except RecursionError as e:
        return repr(e)


def below(k, n):
    return deep(n) if k == 0 else below(k - 1, n)


print([deep(n) for n in (10, 300, 900)], below(400, 300))
sys.setrecursionlimit(150)
print(deep(100))
sys.setrecursionlimit(1000)
json.loads("[1, " + "9" * 5000 + "]")
