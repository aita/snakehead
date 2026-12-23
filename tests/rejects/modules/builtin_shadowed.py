# error: 2:8: import of gc: CPython has a module of that name built in, which it imports instead of gc/__init__.py: rename the file
import gc

if __name__ == "__main__":
    print(gc.x)
