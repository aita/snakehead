# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""json.loads() reads each key of a document as one str, however many keys it has and however alike they are."""

import json


def key(form: str, i: int) -> str:
    return form.replace("#", str(i))


def main() -> None:
    for n in [1, 10, 100, 3000]:
        for form in ["key#", "#", "a long name of a key, number #, that ends alike", "\u00e9#"]:
            one = "{" + ", ".join('"' + key(form, i) + '": ' + str(i) for i in range(n)) + "}"
            pairs = json.loads("[" + one + ", " + one + ', {"": 1}, {"": 2}]')
            first, second = pairs[0], pairs[1]
            shared = len({id(k) for k in first} | {id(k) for k in second})
            print(n, len(first), len(second), first == second, shared == n, pairs[2:], first[key(form, n // 2)])


main()
