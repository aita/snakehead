class Own(ValueError):
    def __str__(self):
        return "own text"


raise Own(1, 2)
