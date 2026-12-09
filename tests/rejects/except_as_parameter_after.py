# error: 10:19: e may be unbound here: the except clause at line 6 deletes its `as` name e at its end, as CPython does (CPython raises UnboundLocalError when this read runs after the clause); use another name in the clause, or assign e again before this read
def parse(e: str) -> int:
    n = 0
    try:
        n = int(e)
    except ValueError as e:
        print("bad", str(e))
    # the clause deleted the parameter e; CPython raises UnboundLocalError here when the
    # clause ran
    print("from", e)
    return n


print(parse("x"))
