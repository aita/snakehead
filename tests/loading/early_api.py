print("api runs")
N = 5
COUNT = 0
def bump() -> int:
    global COUNT
    COUNT += 1
    return COUNT
