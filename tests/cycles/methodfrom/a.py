"""Binds x before constructing b.K, which imports x inside its __init__."""
import b

x: int = 1
k = b.K()
print(k.n)
