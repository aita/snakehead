# SPDX-License-Identifier: MIT
# One of the programs the flow of types was reviewed with: no hints, and no type may be outside a set (flow_test.py).
class Cat:
    sound = "meow"
    def __init__(self, n):
        self.n = n
    def speak(self):
        return self.sound + str(self.n)
class Dog:
    sound = "woof"
    def __init__(self, n):
        self.n = n
    def speak(self):
        return self.sound * self.n
    def fetch(self):
        return [self.n]
class Robot:
    def __init__(self):
        self.n = 2.5
    def speak(self):
        return self.n
zoo = [Cat(1), Dog(2)]
def chorus(animals):
    return [a.speak() for a in animals]
print(chorus(zoo))
zoo.append(Robot())
zoo.insert(0, Dog(1))
print(chorus(zoo), [a.n + 1 for a in zoo], [a.fetch() for a in zoo if hasattr(a, "fetch")])
by = {}
for a in zoo:
    by.setdefault(type(a).__name__, []).append(a)
print(sorted((k, len(v), v[0].speak()) for k, v in by.items()))
zoo[1] = "not an animal"
try:
    print(chorus(zoo))
except AttributeError as e:
    print("AttributeError", e)
zoo[1:2] = [Cat("s"), None]
try:
    print(chorus(zoo))
except AttributeError as e:
    print("AttributeError", e)
pets = [Cat(i) for i in range(3)]
pets[0].n = "zero"
pets[1].sound = 5
pets[2].speak = lambda: None
try:
    print(chorus(pets[:1]), chorus(pets[2:]), chorus(pets))
except TypeError as e:
    print("TypeError", e)
