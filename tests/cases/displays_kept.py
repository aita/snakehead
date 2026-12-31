# Short lists and dicts, made in one block with what they hold, that live while others come and go: with a collector that
# moves objects (SNAKEHEAD_GC_MINI_MOVE=1) as with one that does not.
def make(n: int) -> list[dict[str, int]]:
    out: list[dict[str, int]] = []
    for i in range(n):
        junk = [str(j) for j in range(i % 7)]
        out.append({"a": i, "b": len(junk), "k" + str(i): 3})
        if i % 3 == 0:
            out.pop()
    return out


def make_lists(n: int) -> list[list[int]]:
    out: list[list[int]] = []
    for i in range(n):
        junk = [str(j) for j in range(i % 7)]
        out.append([i, len(junk), 3])
        if i % 3 == 0:
            out.pop()
    return out


for r in range(40):
    ds = make(150)
    big = [{1: i, 2: i, 3: i, 4: i, 5: i, 6: i, 7: r} for i in range(50)]
    print(sum(d["a"] + d["b"] for d in ds), sum(len(d) for d in ds), sum(d[6] + d[7] for d in big))

for r in range(40):
    ls = make_lists(150)
    more = [[i, i, i, i, i, i, r] for i in range(50)]
    print(sum(x[0] + x[1] for x in ls), sum(len(x) for x in ls), sum(x[5] + x[6] for x in more))
