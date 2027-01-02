# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What gives a value nobody asked for, called where a typed function wants one that gives None: a lambda's body
import threading


class Server:
    def __init__(self, name):
        self.name = name
        self.served = []

    def serve(self):
        self.served.append(self.name)
        return len(self.served)

    def fail(self):
        raise ValueError(self.name)


def make(name):
    return Server(name)


def main():
    for i in range(2):
        s = make("s%d" % i)
        t = threading.Thread(target=lambda: s.serve())
        t.start()
        t.join()
        u = threading.Thread(target=lambda: s.served.append(s.serve()))
        u.start()
        u.join()
        print(s.served)
    f = lambda: s.fail()
    try:
        f()
    except ValueError as e:
        print("ValueError", e)


main()
