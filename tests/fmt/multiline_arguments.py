# A multiline string that is the whole of a call's arguments
exec("""
a
""")
exec(
    """
a
""",
    x,
)
exec(
    """
a
""",
)
x = f(
    g("""
a
""")
)
x = f(b"""
a
""")
x = f(f"""
a{x}
""")
x = f(
    *"""
a
"""
)
x = f(
    """a"""
    """
b
"""
)
x = f(
    a="""
b
"""
)
x = f(
    """
b
"""
    % y
)
x = f(
    """
b
""".strip()
)
x = f("""
b
""").strip(a)
x = aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb.ccccccc("""
b
""")
x = f("""a bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
b
""")
x = f(
    """
b
"""
)
x = f(
    # note
    """
b
"""
)
x = f(
    """
b
"""  # note
)
x = f("""b \
c""")
x = f(
    "b \
c"
)
x[
    f("""
b
""")
] = 1
assert (
    f("""
b
""")
    == 3
), g("""
c
""")


class A(
    f("""
b
""")
):
    pass
