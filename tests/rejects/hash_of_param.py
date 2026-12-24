# error: 10:7: hash() of a A, which a type parameter stands for here, is not supported yet
def f[T](x: T) -> int:
    return hash(x)


class A:
    pass


print(f(A()))
