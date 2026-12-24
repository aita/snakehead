"""html.parser: HTMLParser subclassed, fed whole and in pieces, and random markup."""

from html.parser import HTMLParser


class P(HTMLParser):
    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        print("start", tag, attrs, self.getpos(), self.get_starttag_text())

    def handle_endtag(self, tag: str) -> None:
        print("end", tag)

    def handle_data(self, data: str) -> None:
        print("data", repr(data))

    def handle_comment(self, data: str) -> None:
        print("comment", repr(data))

    def handle_decl(self, decl: str) -> None:
        print("decl", repr(decl))

    def handle_pi(self, data: str) -> None:
        print("pi", repr(data))

    def unknown_decl(self, data: str) -> None:
        print("unknown", repr(data))

    def handle_charref(self, name: str) -> None:
        print("charref", name)

    def handle_entityref(self, name: str) -> None:
        print("entityref", name)


class Q(HTMLParser):
    def handle_startendtag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        print("startend", tag, attrs)


DOC = """<!DOCTYPE html><html><head><title>A &amp; B</title><style>p { x: "<b>" }</style></head>
<body><p class=big id="x&lt;y" data-a='1&amp;2&ampx' hidden>Hello &eacute; &#233; &#x41; &nosuch; & <br/>
<script>if (a < b && c) { "</div>" }</script><!-- note --><!--> <?php x ?><![CDATA[raw]]></p><textarea><p>&lt;</textarea>
</BODY></html><!bogus></ x></>< a <3"""

PIECES = ["<", "a", "</", "!", "-", "--", ">", "=", "\"", "'", " ", "&", "#", "x", "1", ";", "script", "title", "p", "/",
          "?", "[CDATA[", "]]", "\n", "DOCTYPE", "amp", "plaintext"]


def run(doc: str, convert: bool, step: int) -> None:
    p = P(convert_charrefs=convert)
    for i in range(0, len(doc), step):
        p.feed(doc[i:i + step])
    p.close()
    print(p.getpos())


def main() -> None:
    for convert in [True, False]:
        for step in [1, 7, 1000]:
            run(DOC, convert, step)
    q = Q()
    q.feed("<br/><a></a>")
    q.close()
    state = 1
    for n in range(250):
        doc = ""
        for k in range(n % 17 + 1):
            state = (state * 1103515245 + 12345) % 2147483648
            doc += PIECES[(state >> 16) % len(PIECES)]
        print(repr(doc))
        run(doc, n % 2 == 0, n % 5 + 1 if n % 3 else 1000)


main()
