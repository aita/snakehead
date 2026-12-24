# collections.ChainMap: lookups through the mappings, writes to the first.
import collections
from collections import ChainMap


def show() -> None:
    low: dict[str, int] = {"a": 1, "b": 2}
    high = {"b": 20, "c": 30}
    cm = ChainMap(low, high)
    print(cm, len(cm), bool(cm))
    print(cm["a"], cm["b"], cm["c"], cm.get("c"), cm.get("z"), cm.get("z", 5), "c" in cm, "z" in cm)
    print(list(cm), list(cm.keys()), list(cm.values()), list(cm.items()))
    print(cm.keys(), cm.values(), cm.items(), len(cm.keys()), "a" in cm.keys(), 30 in cm.values(), ("b", 2) in cm.items())
    for k, v in cm.items():
        print(k, v)
    for k in cm:
        print(k, end=" ")
    print()
    cm["c"] = 3
    print(cm, low, high)
    high["d"] = 4
    print(cm["d"], sorted(cm))
    child = cm.new_child()
    child["a"] = 100
    print(child, child["a"], cm["a"], child.parents, child.parents == cm, len(child.maps))
    print(cm.new_child({"z": 0})["z"], ChainMap(low).parents)
    copy = cm.copy()
    copy["a"] = -1
    print(copy["a"], cm["a"], copy.maps[1] is high)
    del cm["c"]
    print(cm["c"], cm.pop("a"), cm)
    for bad in range(3):
        try:
            if bad == 0:
                del cm["c"]
            elif bad == 1:
                cm.pop("d")
            else:
                print(cm["nope"])
        except KeyError as e:
            # CPython's message of del and pop names the key, which this one leaves out
            print(str(e).strip("'\"").split(":")[0])
    print(cm.setdefault("c", 9), cm.setdefault("e", 5), cm)
    cm.update({"f": 6})
    print(cm.popitem(), cm)
    cm.clear()
    print(cm, len(cm))
    try:
        cm.popitem()
    except KeyError as e:
        print(e)
    print(dict(cm), dict(cm) == {"b": 20, "c": 30, "d": 4}, cm == {"b": 20, "c": 30, "d": 4})
    merged = cm | {"g": 7}
    cm |= {"h": 8}
    print(merged, cm)
    empty: ChainMap[int, str] = ChainMap()
    print(empty, bool(empty), len(empty), list(empty))
    empty[1] = "one"
    print(empty, collections.ChainMap({1: 2}))


show()
