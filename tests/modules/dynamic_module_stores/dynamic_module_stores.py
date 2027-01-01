# snakehead: mode=python
"""Names of other modules given other values: a function and a variable of a module of the program, and re's functions."""

import re

import helper

first = helper.work


def louder(x, *more):
    return "louder", first(x), more


print(helper.use(1), helper.work(1))
helper.work = louder
helper.LIMIT = 10
print(helper.use(1), helper.work(1, 2))
helper.work = first
print(helper.use(1), helper.work is first)


def captured(text):
    """What the module patterns asks re for."""
    asked = []
    real_compile = re.compile
    real_search = re.search

    def compile(pattern, flags=0):
        asked.append((pattern, flags))
        return real_compile(pattern, flags)

    def search(pattern, string, flags=0):
        asked.append((pattern, flags))
        return real_search(pattern, string, flags)

    re.compile = compile
    re.search = search
    try:
        import patterns

        print(patterns.all_of(text), patterns.first_of(text))
    finally:
        re.compile = real_compile
        re.search = real_search
    return asked


print(captured("a cat, a Dog"))
print(captured("one dog"), re.compile("a").pattern)
print(re.I | re.M, repr(re.S), f"{re.X}", re.I == 2, re.NOFLAG, [re.I & re.M])

# the function that had the name first keeps its own
helper.work = louder
print(helper.work.__name__, first.__name__, helper.LIMIT)
helper.work = first


def own_import():
    import patterns as helper   # (this function's, not the module's)

    return helper.first_of("a dog")


print(own_import(), louder.__name__)

# the patterns kept go, those of the functions with other values too
for pattern in ("a+b", b"a+b"):
    kept = re.compile(pattern)
    print(kept is re.compile(pattern))
    re.purge()
    print(kept is re.compile(pattern), kept == re.compile(pattern))
