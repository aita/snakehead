# error: 3:5: __init__ must be annotated -> None
class C:
    def __init__(self) -> int:
        return 5
