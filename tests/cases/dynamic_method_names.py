# snakehead: dynamic
"""The names and the texts of the methods of built-in types, of a value and of the type."""


def cut(x):
    text = repr(x)
    at = text.find(" at 0x")
    return text if at < 0 else text[:at] + " at 0x"


print(list.append.__qualname__, str.join.__qualname__, [].append.__qualname__, "a".join.__name__, list.append.__name__)
for method in [[].append, "a".join, {}.get, {1}.add, list.append, str.join, dict.items, float.from_number, dict.fromkeys, "a".__len__]:
    print(cut(method), method.__qualname__)
print({"f": [].append}["f"].__name__, cut([len, list.append]))
