# snakehead: mode=python
# ints against floats, compared exactly: small ints, ints beyond the 48 bits an Any keeps in its
# word, big ones, negative ones, on either side; infinities and a nan


def signs(a, b):
    return "".join("T" if x else "F" for x in (a == b, a != b, a < b, a <= b, a > b, a >= b))


ints = [0, 1, -1, -3, 2**47, -(2**47), -(2**47) - 1, 2**53 + 1, -(2**53) - 1, 2**61, -(2**61), 2**62, -(2**62) - 1, 2**70, -(2**70)]
floats = [0.0, -0.0, 0.5, -0.5, -1.0, -3.5, 140737488355328.0, -140737488355329.0, 9007199254740992.0, -9007199254740992.0,
          -2305843009213693952.0, 1e300, -1e300, float("inf"), float("-inf"), float("nan")]
for n, i in enumerate(ints):
    print(n, " ".join(signs(i, f) for f in floats))
    print(n, " ".join(signs(f, i) for f in floats))
print(sorted([3, -2.5, -7, 0.5, -(2**60), 1e10]), min(-5, 1.5), max(-5, -7.5), True > -0.5)
