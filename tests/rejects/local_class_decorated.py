# error: 12:6: the class C, defined in a function, has a decorator, which would run once and not in each call of the function: not supported yet (define it in the module)
# snakehead: dynamic
log = []


def noted(c):
    log.append(c.__name__)
    return c


def f():
    @noted
    class C:
        pass

    return C()


f()
f()
print(log)
