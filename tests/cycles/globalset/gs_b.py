"""Calls gs_a.setx(), then reads gs_a.x, while gs_a is still at its import of gs_b."""
import gs_a

gs_a.setx()
print("gs_b sees", gs_a.x)
SEEN: int = gs_a.x
