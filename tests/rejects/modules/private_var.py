# error: 5:16: module private_var uses _count of module lib.hidden, which is private there
from lib import hidden

if __name__ == "__main__":
    print(1 + (hidden._count))
