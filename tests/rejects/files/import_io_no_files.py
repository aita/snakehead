# error: 6:5: import of io: this build has no files (files and storage come from a host API, a stub named in snakehead.toml; files = true in [build]
"""io in a build without files, inside a function too."""


def main() -> None:
    from io import BytesIO

    print(BytesIO(b"x").read())


if __name__ == "__main__":
    main()
