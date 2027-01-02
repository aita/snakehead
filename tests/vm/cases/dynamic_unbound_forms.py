# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A name that some statement of a function binds is the function's own all through it, whichever form binds it: where that did not
# run, a read raises UnboundLocalError (in a function within, NameError), also where the module has a variable of the name.
n = "the module's"
m = "the module's too"


def tried(f):
    try:
        print(f.__name__, f(3))
    except NameError as x:
        print(f.__name__, type(x).__name__, x)



def by_except(i):
    if i > 5:
        try:
            raise KeyError(1)
        except KeyError as n:
            pass
    return n


def within_except(i):
    if i > 5:
        try:
            raise KeyError(1)
        except KeyError as n:
            pass
    return (lambda: n)()


tried(by_except)
tried(within_except)


def by_except_noraise(i):
    if i > 5:
        try:
            pass
        except KeyError as n:
            pass
    return n


def within_except_noraise(i):
    if i > 5:
        try:
            pass
        except KeyError as n:
            pass
    return (lambda: n)()


tried(by_except_noraise)
tried(within_except_noraise)


def by_with(i):
    if i > 5:
        with open('never') as n:
            pass
    return n


def within_with(i):
    if i > 5:
        with open('never') as n:
            pass
    return (lambda: n)()


tried(by_with)
tried(within_with)


def by_for(i):
    if i > 5:
        for n in (1, 2):
            pass
    return n


def within_for(i):
    if i > 5:
        for n in (1, 2):
            pass
    return (lambda: n)()


tried(by_for)
tried(within_for)


def by_fortuple(i):
    if i > 5:
        for n, m in [(1, 2)]:
            pass
    return n


def within_fortuple(i):
    if i > 5:
        for n, m in [(1, 2)]:
            pass
    return (lambda: n)()


tried(by_fortuple)
tried(within_fortuple)


def by_match(i):
    if i > 5:
        match 3:
            case n:
                pass
    return n


def within_match(i):
    if i > 5:
        match 3:
            case n:
                pass
    return (lambda: n)()


tried(by_match)
tried(within_match)


def by_matchstar(i):
    if i > 5:
        match [1, 2]:
            case [_, *n]:
                pass
    return n


def within_matchstar(i):
    if i > 5:
        match [1, 2]:
            case [_, *n]:
                pass
    return (lambda: n)()


tried(by_matchstar)
tried(within_matchstar)


def by_matchas(i):
    if i > 5:
        match 3:
            case 3 as n:
                pass
    return n


def within_matchas(i):
    if i > 5:
        match 3:
            case 3 as n:
                pass
    return (lambda: n)()


tried(by_matchas)
tried(within_matchas)


def by_matchmap(i):
    if i > 5:
        match {'a': 1}:
            case {**n}:
                pass
    return n


def within_matchmap(i):
    if i > 5:
        match {'a': 1}:
            case {**n}:
                pass
    return (lambda: n)()


tried(by_matchmap)
tried(within_matchmap)


def by_def(i):
    if i > 5:
        def n():
            return 1
    return n


def within_def(i):
    if i > 5:
        def n():
            return 1
    return (lambda: n)()


tried(by_def)
tried(within_def)


def by_walrus(i):
    if i > 5:
        if (n := 5):
            pass
    return n


def within_walrus(i):
    if i > 5:
        if (n := 5):
            pass
    return (lambda: n)()


tried(by_walrus)
tried(within_walrus)


def by_walruscomp(i):
    if i > 5:
        [n := k for k in (1, 2)]
    return n


def within_walruscomp(i):
    if i > 5:
        [n := k for k in (1, 2)]
    return (lambda: n)()


tried(by_walruscomp)
tried(within_walruscomp)


def by_aug(i):
    if i > 5:
        n += 1
    return n


def within_aug(i):
    if i > 5:
        n += 1
    return (lambda: n)()


tried(by_aug)
tried(within_aug)


def by_ann(i):
    if i > 5:
        n: int = 4
    return n


def within_ann(i):
    if i > 5:
        n: int = 4
    return (lambda: n)()


tried(by_ann)
tried(within_ann)


def by_del(i):
    if i > 5:
        del n
    return n


def within_del(i):
    if i > 5:
        del n
    return (lambda: n)()


tried(by_del)
tried(within_del)


def by_assign(i):
    if i > 5:
        n = 4
    return n


def within_assign(i):
    if i > 5:
        n = 4
    return (lambda: n)()


tried(by_assign)
tried(within_assign)


def by_unpack(i):
    if i > 5:
        n, m = 1, 2
    return n


def within_unpack(i):
    if i > 5:
        n, m = 1, 2
    return (lambda: n)()


tried(by_unpack)
tried(within_unpack)


def by_star(i):
    if i > 5:
        *n, m = 1, 2
    return n


def within_star(i):
    if i > 5:
        *n, m = 1, 2
    return (lambda: n)()


tried(by_star)
tried(within_star)
