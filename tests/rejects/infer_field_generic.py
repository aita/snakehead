# error: 4:9: field v of Box gets str here, and int from another call: Snakehead infers one type for a field, and these have no join
class Box:
    def __init__(self, v):
        self.v = v


def main():
    print(Box(1).v, Box("a").v)


if __name__ == "__main__":
    main()
