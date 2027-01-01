# snakehead: mode=python
# super().run of what the class above has as an attribute.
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
