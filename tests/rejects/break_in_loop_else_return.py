# error: 4:1: f can reach its end without returning a int
# (the break of the else block leaves the outer loop, and the function ends without a return)

def f(n: int) -> int:
    while True:
        for i in range(n):
            if i == 2:
                return i
        else:
            break


print(f(3))
