# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""The flow of types (docs/design/flow-types.md): a function kept in a field is called through the field, not
looked for as a method; the functions that meet in one field get their parameters from all that call them."""


class Record:
    def __init__(self):
        self.count = 0


class Task:
    def __init__(self, link, record, fn):
        self.link = link
        self.record = record
        self.fn = fn

    def run(self, step):
        return self.fn(self.record, step)

    def fn_of(self):
        return self.fn


def chain():
    def add(record, step):
        record.count = record.count + step
        return record.count

    def double(record, step):
        record.count = record.count * 2 + step
        return record.count

    t = Task(None, Record(), add)
    t = Task(t, Record(), double)
    return t


def each(xs, f):
    out = []
    for x in xs:
        out.append(f(x))
    return out


def main():
    t = chain()
    total = 0
    while t is not None:
        for i in range(3):
            total += t.run(i + 1)
        print(t.record.count, t.fn_of() is t.fn)
        t = t.link
    print(total)
    print(each([1, 2, 3], lambda x: x * 2), each(["a", "b"], lambda s: s + "!"))


main()
