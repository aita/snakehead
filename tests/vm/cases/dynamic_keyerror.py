# SPDX-License-Identifier: MIT
# snakehead: mode=python
# str(e) and repr(e) of the KeyErrors that dynamic code raises: a missing key as its repr, and the
# message of an empty set or dict as a str's.
def missing(s, d):
    for i in range(4):
        try:
            if i == 0:
                s.pop()
            elif i == 1:
                print(d.popitem())
            elif i == 2:
                print(d["a'b"])
            else:
                s.remove(4)
        except KeyError as e:
            print(e, repr(e), len(e.args))


missing(set(), {})
