"""A dict comprehension evaluates each key before its value, where the value is a comprehension of
its own too."""


def say(n: int, x: int) -> int:
    print("say", n, x)
    return x


print({say(1, k): [say(2, i) for i in range(k)] for k in [1, 2]})
print({say(3, k) + 1: {say(4, i): i for i in range(k)} for k in [1]})
print({k: [say(5, i) for i in range(k)] for k in [2]})
print({"a": [say(6, i) for i in range(k)] for k in [1]})
try:
    print({1 // k: [say(7, i) for i in range(2)] for k in [0]})
except ZeroDivisionError as e:
    print(e)
