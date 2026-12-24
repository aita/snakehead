# textwrap: wrap, fill, shorten and TextWrapper, against CPython.
import textwrap
from textwrap import TextWrapper, fill, shorten, wrap

TEXT = ("Look, goof-ball -- use the -b option!  It's a well-known e-mail-like  thing.\tSee \"here.\" And 'there'? "
        "Yes! supercalifragilisticexpialidocious café-au-lait and x--y, a---b, --foo, -1-2, I'm done.\n")
for width in [3, 7, 10, 16, 30, 70]:
    print(wrap(TEXT, width))
    print(wrap(TEXT, width, break_long_words=False))
    print(wrap(TEXT, width, break_on_hyphens=False, fix_sentence_endings=True))
    print(wrap(TEXT, width, drop_whitespace=False, expand_tabs=False))
    for lines in [1, 2, 4]:
        try:
            print(wrap(TEXT, width, max_lines=lines))
        except ValueError as e:
            print(e)
print(fill(TEXT, 40, initial_indent="* ", subsequent_indent="  "))
print(shorten(TEXT, 30), shorten("Hello  world!", width=12), shorten("Hello  world!", width=11, placeholder="..."))
w = TextWrapper(width=20, placeholder=" (more)", max_lines=3)
print(w.wrap(TEXT))
w.max_lines = None
w.width = 25
print(w.fill(TEXT))
print(textwrap.wrap(""), textwrap.fill("   "), repr(textwrap.shorten("", 10)), textwrap.wrap("a\u00a0b c", 2))
try:
    wrap(TEXT, 0)
except ValueError as e:
    print(e)
