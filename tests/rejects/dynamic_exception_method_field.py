# error: 5:9: self.why of an exception whose class has a method why is not supported yet
# snakehead: dynamic
class E(ValueError):
    def __init__(self, f):
        super().__init__("text")
        self.why = f

    def why(self):
        return "method"


print(E(lambda: "field").why())
