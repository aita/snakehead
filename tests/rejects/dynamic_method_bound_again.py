# error: 11:5: run, a method of the class, given another value in its body is not supported yet
# snakehead: dynamic
def other(self):
    return "other"


class A:
    def run(self):
        return "A.run"

    run = other


print(A().run())
