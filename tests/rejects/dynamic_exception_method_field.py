# error: 8:5: why is a field of the class E (line 6) and a method of it (line 8): not supported yet, give one of them another name
# snakehead: mode=python
class E(ValueError):
    def __init__(self, f):
        super().__init__("text")
        self.why = f

    def why(self):
        return "method"


print(E(lambda: "field").why())
