"""Functions on a cycle of calls, whose results come from the part of a return that waits on none: an arm of a
conditional expression, an operand; and those that give nothing."""


def fact(n):
    return 1 if n == 0 else n * fact(n - 1)



def fib(n):
    return n if n < 2 else fib(n - 1) + fib(n - 2)



def gcd(a, b):
    return a if b == 0 else gcd(b, a % b)



def even(n):
    return n == 0 or odd(n - 1)



def odd(n):
    return n != 0 and even(n - 1)

def hanoi(n, a, b, c, out):
    if n > 0:
        hanoi(n - 1, a, c, b, out)
        out.append((a, c))
        hanoi(n - 1, b, a, c, out)
def ping(n):
    if n: pong(n - 1)
def pong(n):
    if n: ping(n - 1)
def ack(m, n):
    if m == 0: return n + 1
    if n == 0: return ack(m - 1, 1)
    return ack(m - 1, ack(m, n - 1))


def text(n):
    return "" if n == 0 else text(n - 1) + str(n)



def half(x):
    return x / 2 if x > 100 else half(x * 3)



def flat(n):
    return [n] if n == 0 else flat(n - 1) + [n]

class T:
    def __init__(self, n): self.n = n; self.c = 0
    def run(self, n):
        self.c += 1
        if n:
            self.run(n - 1)
            self.run(n - 1)
t = T(1); t.run(4)
o = []; hanoi(3, "a", "b", "c", o)
ping(5)
print(fact(20), fib(15), gcd(84, 36), even(10), odd(7), o, t.c, ack(2, 3), text(5), half(7), flat(3))
