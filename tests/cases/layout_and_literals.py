"""Layout and literals CPython's tokenizer reads in ways of its own: tabs, a nested f-string with
any quote in its fields (PEP 701), underscores in numbers."""


def tabs(x: bool) -> None:
	if x:
		print("tab")
	if x:
	    print("tab, then spaces")


tabs(True)
d = {"}": 1, "#": 2, "a": 3}
print(f"{f"{"#"}"}", f"{f"{d["}"]}"}", f"{f"{d["a"]:>{f"{4}"}}"}|")
print(0x_ff, 0b_1_0, 0o17, 1_000.5_0e1_0, 1e-0_3, .5, 5., 0_0)
print(b"\xe9", rb"\d", "\U0010FFFF" == chr(0x10ffff))
