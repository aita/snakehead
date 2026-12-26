"""Calls functions of the program's module that is still at its top: what they read has no value yet."""
import reads_api


def tried(f):
    try:
        print(f())
    except NameError as e:
        print("NameError", e)


tried(reads_api.reader)
tried(reads_api.unseen)
tried(lambda: reads_api.Late().get())
