# snakehead: mode=python
"""`A, B = 0, 1` and `A = B = 0` in a class body of dynamic code."""


from enum import Enum


def made():
    print("made")
    return [1]


W = 4


class C:
    A, B = 0, 1
    X = Y = 7
    N = 3
    P, (Q, R) = "p", (1.5, True)
    [S, T] = [W, W + 1]
    L = M = made()
    U = V = N + X


class E(C):
    A, B = 5, 6

    def both(self):
        return self.A * 10 + self.B


class Dir(Enum):
    UP, DOWN = 1, 2
    LEFT = WEST = 3


print(C.A, C.B, C().B, C.X, C.Y, C.N, C.P, C.Q, C.R, C.S, C.T, C.U, C.V)
print(E.A, E().B, E.X, E().both())
C.L.append(2)
print(C.M, E.L)
C.X = 1
print(C.X, C.Y, E.X)
print(Dir.UP, Dir.WEST, Dir.DOWN.value)
