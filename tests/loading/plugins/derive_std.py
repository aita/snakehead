# SPDX-License-Identifier: MIT
import argparse
import csv
import html.parser
import io
import json
import logging


class Encoder(json.JSONEncoder):
    def default(self, o):
        if isinstance(o, set):
            return sorted(o)
        return super().default(o)


class Links(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self.found = []

    def handle_starttag(self, tag, attrs):
        self.found.append((tag, dict(attrs)))

    def handle_data(self, data):
        self.found.append(data)


class Keep(logging.Handler):
    def __init__(self):
        super().__init__()
        self.kept = []

    def emit(self, record):
        self.kept.append(self.format(record))


class Short(logging.Formatter):
    def format(self, record):
        return "<" + super().format(record) + ">"


class Semi(csv.Dialect):
    delimiter = ";"
    quotechar = '"'
    lineterminator = "\n"
    quoting = csv.QUOTE_MINIMAL


def main():
    print(json.dumps({"a": {3, 1, 2}}, cls=Encoder), Encoder(indent=1).encode([{5}]))
    try:
        json.dumps({"a": object}, cls=Encoder)
    except TypeError as e:
        print(e)
    p = Links()
    p.feed('<p class="x">hi <a href="u">there</a></p>')
    print(p.found)
    h = Keep()
    h.setFormatter(Short("%(levelname)s %(message)s"))
    log = logging.getLogger("derive")
    log.addHandler(h)
    log.propagate = False
    log.warning("careful %d", 5)
    print(h.kept)
    out = io.StringIO()
    csv.writer(out, dialect=Semi()).writerow(["a;b", 2])
    print(out.getvalue())

    class Upper(argparse.Action):
        def __call__(self, parser, namespace, values, option_string=None):
            setattr(namespace, self.dest, values.upper())

    a = argparse.ArgumentParser()
    a.add_argument("--name", action=Upper)
    print(a.parse_args(["--name", "bob"]).name)
