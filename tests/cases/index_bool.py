# A bool as an index is the int it is.
def answer(ok: bool) -> str:
    return "ny"[ok] + ["no", "yes"][ok] + ("off", "on")[ok]


xs = [1, 2]
xs[len(xs) > 1] = 5
print(answer(True), answer(False), xs, b"ab"[xs == [1, 5]])
