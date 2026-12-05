"""A cycle entered by an import inside a function (PR 4c): main() imports dy_b, whose
function, called at dy_b's top, imports dy_a inside itself before dy_a has started; dy_a's top
then imports dy_b, still initialising. The cycle's order is then the run's, not the tops' alone,
so its reads are all checked; each finds its name bound."""


def main() -> None:
    print("main: start")
    import dy_b
    import dy_a
    print("main", dy_a.NAME, dy_a.greeting(), dy_b.label())


if __name__ == "__main__":
    main()
