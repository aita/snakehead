# SPDX-License-Identifier: MIT
# snakehead: mode=python
# pickle of datetime.date, as its __reduce__() has it in CPython
import datetime
import pickle


def main():
    d = datetime.date(1980, 5, 7)
    for p in range(6):
        b = pickle.dumps({"birthday": d, "again": [d]}, p)
        print(b)
        x = pickle.loads(b)
        print(x["birthday"], x["birthday"] == d, x["again"][0] is x["birthday"])
    try:
        pickle.loads(b"cdatetime\ndate\nC\x04\x07\xbc\x0d\x07\x85R.")
    except TypeError:
        print("TypeError")


main()
