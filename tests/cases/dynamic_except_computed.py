# snakehead: mode=python
# except clauses whose classes only the run knows: a parameter, a variable, an attribute.
def attempt(f, exc=Exception, log=print, **kw):
    try:
        return f()
    except ZeroDivisionError:
        log("zero")
    except exc as e:
        log("caught", type(e).__name__, e)
        e = 1
    except (OSError, exc) as other:
        log("other", other)
    except AttributeError as e:
        log("attr", e)
    except:
        log("bare")
    else:
        log("else")
    finally:
        log("fin")
    try:
        return e
    except UnboundLocalError as u:
        return "unbound"
print(attempt(lambda: 1 / 0), attempt(lambda: {}["k"], KeyError), attempt(lambda: {}["k"], (ValueError, LookupError)))
print(attempt(lambda: int("x"), KeyError), attempt(lambda: open("/nope/x"), KeyError), attempt(lambda: (3).foo, KeyError), attempt(lambda: 5, KeyError))
def nested(exc):
    for i in range(3):
        try:
            try:
                if i: raise ValueError(i)
            except exc:
                if i == 1: continue
                break
        except ValueError as e:
            print("outer", e)
    return i
print(nested(ValueError), nested(KeyError))
def through(exc):
    try:
        raise KeyError("deep")
    except exc:
        print("no")


class R:
    errors = (KeyError,)
    def go(self):
        try: {}["a"]
        except self.errors as e: print(repr(e))
R().go()


ERRS = (KeyError, ValueError)
try:
    {}["a"]
except ERRS as e:
    print(repr(e))


def default(errs=ERRS):
    try:
        {}["a"]
    except errs:
        print("default")


default()


def retry(times, exc=Exception):
    def deco(f):
        def w(*a):
            for i in range(times):
                try:
                    return f(*a)
                except exc as e:
                    last = e
                    print("try", i, e)
            raise last

        return w

    return deco


@retry(2, ValueError)
def parsed(s):
    return int(s)


print(parsed("4"))
try:
    parsed("x")
except ValueError as e:
    print("gave up:", e)


through(ValueError)
