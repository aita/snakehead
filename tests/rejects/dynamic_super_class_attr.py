# error: 18:16: super().run of what B has as a class attribute is not supported yet
# snakehead: dynamic
def other(self):
    return "other"


class A:
    def run(self):
        return "A.run"


class B(A):
    run = other


class C(B):
    def run(self):
        return super().run()


print(C().run())
