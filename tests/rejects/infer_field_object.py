# error: 8:9: field v of H gets B here, and A from another call: their classes have no common base but object
class A:
    pass
class B:
    pass
class H:
    def __init__(self, v):
        self.v = v
def main():
    print(H(A()).v is None, H(B()).v is None)
main()
