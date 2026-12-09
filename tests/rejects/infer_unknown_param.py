# error: 3:5: <unknown> has no method append: the type of parameter acc of push (None where a call leaves it out) could not be determined; add a type annotation
def push(v, acc=None):
    acc.append(v)
    return v


def main():
    print(push(1))


if __name__ == "__main__":
    main()
