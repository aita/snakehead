# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A class below html.parser's whose methods name their parameters otherwise, and keep what they are given in a list of anything
import html.parser


class Collector(html.parser.HTMLParser):
    def __init__(self, *args, **kw):
        self.events = []
        self.append = self.events.append
        super().__init__(*args, **kw)

    def handle_starttag(self, tag, attrs):
        self.append(("start", tag, attrs))

    def handle_data(self, data):
        self.append(("data", data))

    def handle_charref(self, data):
        self.append(("charref", data))

    def handle_pi(self, text: str) -> None:
        self.append(("pi", text))

    def handle_decl(self, data, more=1):
        self.append(("decl", data, more))


c = Collector(convert_charrefs=False)
c.feed("<!DOCTYPE html><a b=1 c>x&#65;<?pi?>")
c.close()
print(c.events)


def call(o):
    o.handle_charref(data="z")
    o.handle_charref("y")
    o.handle_decl("d", more=3)
    try:
        o.handle_charref(name="w")
    except TypeError as e:
        print("TypeError")


call(c)
print(c.events[-3:])
