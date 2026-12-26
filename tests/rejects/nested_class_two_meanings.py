# error: 3:5: B names the class defined here and something else in the body of A (line 6): not supported (rename one)
class A:
    class B:
        pass

    B = 3


print(A.B)
