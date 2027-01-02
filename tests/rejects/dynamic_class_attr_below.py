# error: 11:20: A.sm, which B gives another value of as a class attribute, looked up on a class that may be any of them is not supported yet
# snakehead: mode=python
class A:
    @staticmethod
    def sm():
        return "A.sm"

    @classmethod
    def cm(cls):
        # B.cm() calls 5()
        return "", cls.sm()


class B(A):
    sm = 5


print(B.cm())
