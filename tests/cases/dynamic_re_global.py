# snakehead: mode=python
"""A compiled pattern kept in a global that is None at first."""
import re
rx = None
def get():
    global rx
    if rx is None:
        rx = re.compile("a+")
    return rx
print(get().findall("aabca"), get().sub("x", "aabca"))
m = get().search("bbaa")
print(m.group(), m[0], m is None, bool(m))
