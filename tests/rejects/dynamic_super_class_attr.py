# error: 21:16: super().run of what B has as a class attribute is not supported yet
# snakehead: dynamic
def make():
    return lambda self: "other"


other = make()


class A:
    def run(self):
        return "A.run"


class B(A):
    run = other


class C(B):
    def run(self):
        return super().run()


print(C().run())
