"""xml.etree.ElementTree from typed code, which narrows what it is given."""
import xml.etree.ElementTree as ET


def main() -> None:
    root = ET.fromstring("<a><b n='1'>x</b><b n='2'/></a>")
    if isinstance(root, ET.Element):
        print(len(root))
        for e in root.iter("b"):
            if isinstance(e, ET.Element):
                n = e.get("n")
                if isinstance(n, str):
                    print(n)
    text = ET.tostring(root, encoding="unicode")
    if isinstance(text, str):
        print(text)
    try:
        ET.fromstring("<a>")
    except ET.ParseError as error:
        print(error)


main()
