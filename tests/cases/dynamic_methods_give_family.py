# snakehead: mode=python
# A method called by its name on a value of unknown type, whose overriding methods give an object of a class of the family
class Value:
    def __init__(self):
        self.up = None

    def as_object(self):
        raise ValueError("no object")

    def other(self):
        return Record({})


class Text(Value):
    def __init__(self, text):
        super().__init__()
        self.text = text


class Record(Value):
    def __init__(self, items):
        super().__init__()
        self.items = items

    def as_object(self):
        return self

    def other(self):
        return Record({"other": self})

    def names(self):
        return sorted(self.items)


def show(kept, k):
    o = kept.get(k)
    try:
        print(o.as_object().names())
    except ValueError as e:
        print("ValueError", e)
    print(o.other().names())


found = {"t": Text("a"), "r": Record({"b": Text("c"), "a": 1}), "n": 5}
for k in ("t", "r"):
    show(found, k)
