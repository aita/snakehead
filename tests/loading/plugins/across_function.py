import across as api
def bad(p):
    raise ValueError("no")
def t(name, f, g):
    try:
        print(name, f(g))
    except Exception as e:
        print(name, type(e).__name__, e)
    print(api.LOG)
t("cb", api.cb, bad)
t("cb2", api.cb2, bad)
t("cb3", api.cb3, bad)
t("cb4", api.cb4, lambda p: None)
