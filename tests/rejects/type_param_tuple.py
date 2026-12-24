# error: 2:10: a type parameter for several types (*Ts, a TypeVarTuple) is not supported yet: write a tuple[T, ...], or a function for each number of values
def pack[*Ts](*xs: *Ts) -> tuple[*Ts]:
    return xs


print(pack(1, "a"))
