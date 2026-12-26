# error: 10:5: run is a field of the class A (line 7) and a method of it (line 10): not supported yet, give one of them another name
# snakehead: dynamic
# CPython calls the field's function where there is one, and the method where not
class A:
    def __init__(self, fast):
        if fast:
            self.run = self.quick
        self.fast = fast

    def run(self):
        return "slow"

    def quick(self):
        return "quick"


print(A(True).run(), A(False).run())
