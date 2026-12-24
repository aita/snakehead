# error: 2:8: import of marshal: CPython has a module of that name built in, which it imports instead of marshal/__init__.py: rename the file
import marshal

if __name__ == "__main__":
    print(marshal.x)
