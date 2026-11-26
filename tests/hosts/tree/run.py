"""The program's driver under CPython (tree_run.cpp is the compiled one): the steps, the host's
dispatch between them, then the report; CPython's own collector runs as it likes."""
import tree
from forest import Item, boundary, build, downcasts, install, report, shrinking, step


def main() -> None:
    install()
    root = build(40)
    for i in range(120):
        step(root, i)
        if i % 5 == 4:
            tree.flush()
    report(root)
    downcasts(root)
    # the host's side (tree_run.cpp): snakehead::is<T>, snakehead::as<T> and snakehead::type_name
    print(f"host: {type(root).__name__} is Item {isinstance(root, Item)}, name {root.name if isinstance(root, Item) else '?'}")
    boundary()
    try:
        shrinking()
        print("shrinking: returned")
    except IndexError:
        print("shrinking: IndexError")
    print("collector ok")


if __name__ == "__main__":
    main()
