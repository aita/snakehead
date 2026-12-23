# error: 13:1: Sub.made = ... would give Sub an attribute of its own (made is bound in the class Counter): not supported yet; bind it in the body of Sub too
"""CPython gives the subclass an attribute of its own, which the base's later value does not change."""


class Counter:
    made = 0


class Sub(Counter):
    pass


Sub.made += 1
print(Counter.made)
