# error: 8:20: self read in a function inside a method that assigns self is not supported yet: give the variable another name
# snakehead: mode=python
class A:
    def by(self, other):
        def put():
            # (CPython: the object that self is when put is called)

            return self

        self = other
        return put()


a = A()
print(A().by(a) is a)
