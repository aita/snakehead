# error: 3:38: expected str, got int (the default of a parameter of type T is a value of each of its constraints)
# a constrained type parameter's default must be a value of each constraint, as mypy checks it
def pick[T: (int, str)](a: T, b: T = 0) -> T:
    return b


print(pick(1))
