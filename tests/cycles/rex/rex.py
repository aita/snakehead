"""A name re-exported inside an import cycle: hub re-exports tools.Tool after it
imports spoke, which reads hub.Tool in a function. When spoke is loaded hub has not bound
Tool yet; the loader resolves it once the cycle is loaded."""
from hub import Tool, build


def main() -> None:
    t: Tool = build()
    print(t.name)


if __name__ == "__main__":
    main()
