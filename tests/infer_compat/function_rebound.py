# differs: typed
# a function's name given a lambda: an error
def f(): return 1
def g(): return f()
print(g())
f = lambda: "new"
print(g())
