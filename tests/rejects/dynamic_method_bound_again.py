# error: 11:5: run is a value of the class A (line 11) and a method of it (line 8): not supported yet, give one of them another name
# snakehead: mode=python
def other(self):
    return "other"


class A:
    def run(self):
        return "A.run"

    run = other


print(A().run())
