# error: 8:5: Assignment to variable "e" outside except: block
def parse(e: str) -> int:
    n = -1
    try:
        n = int(e)
    except ValueError as e:
        print("bad", str(e))
    e = "fallback"
    print("then", e)
    return n


print(parse("3"))
