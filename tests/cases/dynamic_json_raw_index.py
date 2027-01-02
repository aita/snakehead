# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""JSONDecoder.raw_decode() from an index anywhere: past the text's end, below zero and past what an index holds; and keys that
a document has many of in few characters."""
import json


def of(text, idx):
    try:
        return json.JSONDecoder().raw_decode(text, idx)
    except (ValueError, OverflowError) as e:
        return type(e).__name__, str(e), getattr(e, "pos", None)


for text in ("1", "\u00e9[1]", "", "\u00e9\u00e9 "):
    print([of(text, i) for i in (0, 1, 2, 3, 4, 5, -1, 2**62, 2**63 - 1, 2**63, 2**64, 2**64 + 1, -(2**63), -(2**63) - 1, -(2**64))])
few = "[" + ",".join('{"%s":%d}' % (chr(97 + i % 26) + (chr(97 + i // 26) if i >= 26 else ""), i) for i in range(300)) + "]"
twice = json.loads("[" + few + "," + few + "]")
print(len({id(k) for half in twice for d in half for k in d}), twice[0] == twice[1])
