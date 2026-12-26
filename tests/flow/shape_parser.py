# SPDX-License-Identifier: MIT
"""A parser by recursive descent: values of several classes under one base, an error of the program's own that is
raised and caught, strs taken apart, a method that is a property. Without hints (tests/flow_test.py)."""


class ParseError(Exception):
    def __init__(self, message, at):
        super().__init__(message)
        self.at = at


class Value:
    def is_number(self):
        return False

    def as_text(self):
        return "?"


class Number(Value):
    def __init__(self, text):
        self.text = text

    def is_number(self):
        return True

    def as_text(self):
        return self.text


class Text(Value):
    def __init__(self, text):
        self.text = text

    def as_text(self):
        return '"' + self.text + '"'


class Array(Value):
    def __init__(self):
        self.values = []

    def add(self, v):
        self.values.append(v)
        return self

    @property
    def size(self):
        return len(self.values)

    def as_text(self):
        return "[" + ",".join([v.as_text() for v in self.values]) + "]"


class Parser:
    def __init__(self, text):
        self.text = text
        self.index = 0
        self.current = None
        self.read()

    def read(self):
        if self.index < len(self.text):
            self.current = self.text[self.index]
            self.index += 1
        else:
            self.current = None

    def value(self):
        c = self.current
        if c is None:
            raise ParseError("end of input", self.index)
        if c == "[":
            return self.array()
        if c == '"':
            return self.string()
        if c.isdigit():
            return self.number()
        raise ParseError("unexpected " + c, self.index)

    def array(self):
        self.read()
        a = Array()
        while self.current is not None and self.current != "]":
            a.add(self.value())
            if self.current == ",":
                self.read()
        if self.current is None:
            raise ParseError("no ]", self.index)
        self.read()
        return a

    def string(self):
        start = self.index
        self.read()
        while self.current is not None and self.current != '"':
            self.read()
        if self.current is None:
            raise ParseError("no end of the str", start)
        self.read()
        return Text(self.text[start:self.index - 2])

    def number(self):
        start = self.index - 1
        while self.current is not None and self.current.isdigit():
            self.read()
        end = self.index - 1 if self.current is not None else self.index
        return Number(self.text[start:end])


def parse(text):
    try:
        return Parser(text).value()
    except ParseError as e:
        print("error:", e, e.at)
        return None


def main():
    v = parse('[1,"two",[3,44],"five"]')
    if v is not None:
        print(v.as_text(), v.is_number())
        if isinstance(v, Array):
            print(v.size, [x.is_number() for x in v.values])
    print(parse("[1,") is None, parse("x") is None)
    n = parse("12")
    if n is not None:
        print(n.as_text(), n.is_number())


main()
