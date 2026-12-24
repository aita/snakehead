# Counter's + and - in a program with generators that raise (json's)
import json
from collections import Counter

a = Counter("abca")
b = Counter("bcd")
print(json.dumps({"a": a["a"]}), sorted((a + b).items()), sorted((a - b).items()))
