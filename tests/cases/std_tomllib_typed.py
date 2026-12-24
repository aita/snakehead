"""tomllib called from typed code."""

import os
import tomllib


def main() -> None:
    d = tomllib.loads('title = "x"\n[s]\nn = 3\nf = 2.5\nl = [1, 2]\nb = true\n')
    title = d["title"]
    if isinstance(title, str):
        print(title.upper())
    print("s" in d, len(d))
    os.makedirs("build", exist_ok=True)
    with open("build/std_tomllib.toml", "w") as f:
        f.write('a = [1]\n')
    with open("build/std_tomllib.toml", "rb") as g:
        loaded = tomllib.load(g)
    print(len(loaded), "a" in loaded)
    os.remove("build/std_tomllib.toml")
    try:
        tomllib.loads("x = ")
    except tomllib.TOMLDecodeError as e:
        print(e, e.pos, e.lineno, e.colno, e.msg)
    except ValueError as e:
        print("ValueError", e)


main()
