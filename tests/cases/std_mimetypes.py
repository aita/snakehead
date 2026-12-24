"""mimetypes: the guesses, both ways, and files of the mime.types form."""

import mimetypes
import os


def main() -> None:
    urls = ["a.html", "a.HTML", "x.tar.gz", "x.tgz", "x.TGZ", "a.svgz", "noext", ".bashrc", "http://e.com/p/a.js?q=1#f",
            "data:,hello", "data:text/html;base64,AAAA", "data:image/png,xx", "data:bad", "file:///tmp/a.pdf", "c:\\a\\b.txt",
            "a.rtf", "a.jpg", "a.mid", "a.gz", "a.Z", "a.z", "dir.d/file", "https://x.org/", "a.json.br", "mailto:x@y.z"]
    # (an object of its own, of the module's tables: the module's functions know the types of Windows' registry too)
    types = mimetypes.MimeTypes()
    for url in urls:
        print(url, types.guess_type(url), types.guess_type(url, False), types.guess_file_type(url))
    for t in ["text/html", "TEXT/PLAIN", "image/jpg", "application/octet-stream", "nope/nope", "text/javascript"]:
        print(t, sorted(types.guess_all_extensions(t)), types.guess_extension(t), types.guess_extension(t, False))
    mimetypes.add_type("application/x-mine", ".mine")
    print(mimetypes.guess_type("f.mine"), mimetypes.guess_extension("application/x-mine"),
          mimetypes.guess_type("f.mine", False), mimetypes.guess_file_type("a/f.mine"), mimetypes.guess_all_extensions("application/x-mine"))
    os.makedirs("build", exist_ok=True)
    with open("build/std_mimetypes.types", "w") as f:
        f.write("# comment\ntext/x-foo foo bar  # trailing\nempty/type\n\n")
    db = mimetypes.MimeTypes()
    print(db.guess_type("a.foo"))
    db.read("build/std_mimetypes.types")
    print(db.guess_type("a.foo"), db.guess_type("a.bar"), sorted(db.guess_all_extensions("text/x-foo")))
    made = mimetypes.read_mime_types("build/std_mimetypes.types")
    if made is not None:
        print(made[".foo"], made[".html"])
    print(mimetypes.read_mime_types("does-not-exist"))
    print(mimetypes.MimeTypes(["build/std_mimetypes.types"], strict=False).guess_type("a.bar", strict=False))
    mimetypes.init()
    print(mimetypes.inited, ".py" in mimetypes.types_map, mimetypes.encodings_map[".gz"], mimetypes.suffix_map[".tgz"],
          mimetypes.common_types[".pic"], len(mimetypes.knownfiles))

    os.remove("build/std_mimetypes.types")


main()
