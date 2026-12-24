"""A module of dynamic code and the files' in one program: their classes have tables for it."""

import io
import json
import pathlib


def main() -> None:
    p = pathlib.Path("build/std_json_files.tmp")
    p.write_text(json.dumps([1, {"a": None}]), encoding="utf-8")
    print(json.loads(p.read_text(encoding="utf-8")) is not None, p.name)
    with p.open("rb") as f:
        print([len(line) for line in f], isinstance(f, io.BufferedReader))
    p.unlink()


main()
