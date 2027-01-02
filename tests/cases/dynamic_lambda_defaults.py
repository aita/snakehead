# snakehead: mode=python
# Lambdas with *args and defaults: a default is evaluated in its turn.
log = []
def t(x): log.append(x); return x
def call(f, *a, **k): return f(*a, **k)
print(call(lambda *a, k=t(1): (a, k), 5), t(2), log)
if call(lambda **k: k, a=1): print("yes")
for v in call(lambda *a, n=t(3): [a, n], 1, 2): print(v)
x = [lambda *a: a, lambda *a, z=t(4): z]
print(x[1](), x[0](1))
i = 0
while (lambda *a, top=3: i < top)(): i += 1
print(i, log)
