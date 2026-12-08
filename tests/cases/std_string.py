"""string.Template from snakehead's standard modules (stdlib/string.py), against CPython's: the
default pattern's matches, substitute/safe_substitute, is_valid and get_identifiers. The
ValueError for an invalid placeholder and the KeyError for a missing id are in
tests/expect/stdlib/template_*.py."""

import string
from string import Template


def substitution() -> None:
    t = Template("$who likes ${what}")
    print(t.substitute({"who": "Ann", "what": "tea"}))
    print(t.safe_substitute({"who": "Ann"}), t.safe_substitute({"what": "tea"}))
    print(Template("").substitute(), Template("no placeholders")
          .substitute(), Template("no placeholders").safe_substitute())
    print(Template("$a$b$a").substitute({"a": "x", "b": "y"}))
    print(Template("${a}${b}").substitute({"a": "1", "b": "2"}))
    print(Template("$$").substitute(), Template("$$$a").substitute({"a": "v"}),
          Template("$$$").safe_substitute(), Template("a$$b").substitute())
    # an id runs while the characters are ASCII letters, digits and underscores
    print(Template("$_a1_2").substitute({"_a1_2": "u"}), Template("$A").substitute({"A": "upper"}))
    print(Template("$aé").substitute({"a": "X"}), Template("$a1b2").substitute({"a1b2": "digits"}))
    print(Template("${ä}").safe_substitute(), Template("$1").safe_substitute(),
          Template("${1}").safe_substitute(), Template("${}").safe_substitute())
    # an invalid placeholder in safe_substitute stays as written, the `$` alone
    print(Template("$").safe_substitute(), Template("${").safe_substitute(),
          Template("${x").safe_substitute(), Template("${x!r}").safe_substitute(),
          Template("a$b$").safe_substitute({"b": "B"}), Template("$é").safe_substitute())
    # every `$` that starts no match is invalid, and scanning carries on after it
    print(Template("100$ and 5$").safe_substitute(), Template("$$$").safe_substitute(),
          Template("$$$$").safe_substitute())
    # the mapping is optional: without placeholders it is an empty dict
    print(Template("plain").substitute(), Template("plain").safe_substitute())


def validity_and_ids() -> None:
    for text in ["", "plain", "$a", "${a}", "$$", "$$$a", "$_", "${_}", "$a1", "$A_b"]:
        print(text, Template(text).is_valid())
    for text in ["$", "a$", "$1", "$9x", "${", "${}", "${a", "${a!r}", "$ä", "${ä}", "$.x", "a\n$"]:
        print(text, Template(text).is_valid())
    for text in ["", "plain", "$a", "$a$b$a", "${a}${b}${a}", "$$$a", "$$a", "$a$$b",
                 "$_x1", "$a1$A1", "${a}$b", "$1${2}", "$a$"]:
        print(text, Template(text).get_identifiers())


def main() -> None:
    substitution()
    validity_and_ids()


if __name__ == "__main__":
    main()
