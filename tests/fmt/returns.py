# SPDX-License-Identifier: MIT
# A return of two items too long for its line breaks at the last item's brackets, without parentheses
def read(t):
    return [dict(r) for r in csv.DictReader(io.StringIO(t))], list(csv.reader(t.splitlines()))


def operator(t):
    return aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa + b, list(csv.reader(t.splitlines(), delimiter=d))


def fits_in_parentheses(t):
    return first_value_of_the_pair, second_call(with_an_argument, and_another_one, third)


def trailing_comma(t):
    return first_value_of_the_pair, second_call(with_an_argument, and_another_one, third_one),


def three(t):
    return aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa, b, list(csv.reader(t.splitlines(), delimiter=d))


def names(t):
    return aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa, bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb


def comment(t):
    return [dict(r) for r in csv.DictReader(io.StringIO(t))], list(csv.reader(t.splitlines()))  # note


def assigned(t):
    x = [dict(r) for r in csv.DictReader(io.StringIO(t))], list(csv.reader(t.splitlines()))
    return x
