# snakehead: mode=python
# A clause in another with the same name, where the name is an Any: the inner one unbinds it for what is left of the outer.
def two():
    e = 1
    with open("/dev/null") as f:
        while True:
            try:
                raise ValueError("b")
            except ValueError as e:
                try:
                    raise KeyError("c") from e
                except KeyError as e:
                    print(repr(e))
                try:
                    print(e)
                except NameError as z:
                    print(z)
                break
    try:
        print(e)
    except UnboundLocalError as z:
        print(z)
two()
import collections
def nested(k):
    e = k
    try:
        raise ValueError("outer")
    except ValueError as e:
        try:
            if k: raise KeyError("inner")
        except KeyError as e:
            print("in", repr(e))
        try:
            print("after", repr(e))
        except NameError as z:
            print(z)
    try:
        print(e)
    except UnboundLocalError as z:
        print(z)
nested(0)
nested(1)
def asked(x):
    return [isinstance(x, tuple)]
def main():
    for x in [collections.OrderedDict(), collections.defaultdict(int)]:
        print(asked(x))
main()
def typed(n): return n + 1
print(typed(1))
