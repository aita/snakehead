"""csv: dialect classes, the reader's line_num, DictReader and the Sniffer."""

import csv


class Pipes(csv.Dialect):
    delimiter = "|"
    quotechar = '"'
    doublequote = True
    lineterminator = "\n"
    quoting = csv.QUOTE_MINIMAL


class Semi(csv.excel):
    delimiter = ";"
    skipinitialspace = True


class Out:
    def __init__(self) -> None:
        self.text = ""

    def write(self, s: str) -> int:
        self.text += s
        return len(s)


SAMPLES = [
    "a,b,c\n1,2,3\n4,5,6\n", "name;age\nbob;3\nalice;44\n", "a\tb\n\"x\ty\"\tz\n", "'a', 'b'\n'c', 'd'\n",
    '"a""b",c\nd,e\n', "id|name\n1|aaa\n2|bbb\n3|ccc\n", "a b c\nd e f\n", "x:1\ny:2\nz:3\n", "nosep\nat\nall\n", "",
    "h1,h2\nfoo,1\nbar,22\nbaz,333\n", "n,m\n1.5,abc\n2,abd\nnan,abe\n", "a,b\n\n", '"only"\n"one"\n',
    "a,b;c\n1,2;3\n4,5;6\n",
]


def main() -> None:
    r = csv.reader(['a,b', '"c', 'd",e', "", "f"])
    print(r.line_num)
    for row in r:
        print(row, r.line_num, r.dialect.delimiter)
    print(list(csv.reader(["a|b"], Pipes())), list(csv.reader(["a; b"], Semi())), list(csv.reader(["a;b"], delimiter=";")))
    csv.register_dialect("pipes", delimiter="|", lineterminator="\n")
    csv.register_dialect("semi", delimiter=";", skipinitialspace=True, lineterminator="!")
    print(sorted(csv.list_dialects()), csv.get_dialect("semi").delimiter, csv.get_dialect("semi").lineterminator == "!")
    out = Out()
    for dialect in ["excel", "excel-tab", "unix", "pipes"]:
        csv.writer(out, dialect).writerow(["a", "b c", 'd"e', "f|g", ""])
    csv.writer(out, Semi()).writerow(["a", "b;c"])
    csv.writer(out, csv.unix_dialect()).writerow(["x"])
    w = csv.DictWriter(out, ["k", "v"], dialect=csv.excel_tab())
    w.writeheader()
    w.writerow({"k": "1", "v": "2"})
    print(repr(out.text))
    d = csv.DictReader(["a,b", "1,2", "", "3,4"])
    print(d.fieldnames, d.line_num)
    for item in d:
        print(item, d.line_num)
    empty = csv.DictReader([])
    print(empty.fieldnames, list(empty))
    named = csv.DictReader(["1|2"], ["x", "y"], dialect=Pipes())
    print(next(named), next(named, {}))
    for bad in ["", "ab"]:
        try:
            csv.reader([], delimiter=bad)
        except TypeError as e:
            print(e)
    sniffer = csv.Sniffer()
    for sample in SAMPLES:
        try:
            found = sniffer.sniff(sample)
            print(repr(sample), repr(found.delimiter), repr(found.quotechar), found.doublequote,
                  found.skipinitialspace, found.lineterminator == "\r\n", found.quoting)
            print(list(csv.reader(sample.split("\n"), found)))
            print(sniffer.has_header(sample))
        except csv.Error as e:
            print(repr(sample), e)
        except ValueError as e:
            print(repr(sample), e)
        except StopIteration:
            print("stop")
    try:
        print(sniffer.sniff("a,b;c\n1,2;3\n4,5;6\n", ";").delimiter)
    except csv.Error as e:
        print(e)

    state = 3
    pieces = ["a", "1", ",", ";", "\t", " ", "|", ":", "\"", "'", "\n", "\n", "b", "."]
    for n in range(120):
        sample = ""
        for k in range(n % 40 + 1):
            state = (state * 1103515245 + 12345) % 2147483648
            sample += pieces[(state >> 16) % len(pieces)]
        try:
            found = sniffer.sniff(sample)
            print(n, repr(found.delimiter), repr(found.quotechar), found.doublequote, found.skipinitialspace)
            print(sniffer.has_header(sample))
            print(list(csv.reader(sample.split("\n"), found)))
        except csv.Error as e:
            print(n, e)
        except ValueError as e:
            print(n, e)
        except TypeError as e:
            print(n, e)
        except StopIteration:
            print("stop")


main()
