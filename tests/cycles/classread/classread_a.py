import classread_b


class A:
    count = 7
    names = ["n"]

    @classmethod
    def size(cls) -> int:
        return len(cls.names)

    @staticmethod
    def st() -> int:
        return 5


classread_b.seen(1)
