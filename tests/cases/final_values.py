# SPDX-License-Identifier: MIT
"""The values of Final names that are computed as the program is compiled: by arithmetic, comparisons, and, or, not, an index, a slice and len()."""
from typing import Final
N: Final = 3
A: Final = N * 2 + 1
B: Final = 3 > 2
C: Final = len("abc")
D: Final = (1, 2, 3)
E: Final = D[1]
S: Final = "ab" + "cd"
F: Final = not B
G: Final = 1 if B else 2
H: Final = len(D)
I: Final = N << 4 | 1
J: Final = B and N > 2
K: Final = S[1]
L: Final = "x" * 3
P: Final = -N / 2
def f() -> None:
    print(N, A, B, C, D, E, S, F, G, H, I, J, K, L, P)
f()
Q: Final = "é日本"[1:] + "!"
R: Final = len(Q)
T: Final = (N, "a", (1.5, True))
U: Final = T[2][0] * 2
V: Final = 3 in D and "b" < "c" <= "c"
W: Final = D + (4,) == (1, 2, 3, 4)
X: Final = 2 ** 70 > 1
Y: Final = 1e308 * 10
Z: Final = -0.0 or 0.0
AA: Final = 10 ** 30
AB: Final = (AA, 1)[0] - 1
AC: Final = 0.1 + 0.2 < 0.3
def g() -> None:
    print(Q, R, T, U, V, W, X, Y, Z, AA, AB, AC)
    if V: print("yes")
g()
class KK:
    M: Final = len("abcd") > N
    N: Final = 9
    O: Final = len(S)
print(KK.M, KK.N, KK.O)
