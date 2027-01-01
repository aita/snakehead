# snakehead: mode=python
"""pickle.dump() and Pickler: the bytes are CPython's, and a pickler refers to what it wrote before."""
import io
import pickle

two = "two"   # (one object: MSVC keeps two literals of the same text apart)
xs = [1, two, (3.0, None)]
for protocol in range(6):
    f = io.BytesIO()
    p = pickle.Pickler(f, protocol)
    p.dump(xs)
    p.dump([xs, two])
    p.clear_memo()
    p.dump({"a": xs})
    pickle.dump(xs, f, protocol)
    print(protocol, f.getvalue())
print(pickle.loads(f.getvalue()))
f = io.BytesIO()
p = pickle.Pickler(f, protocol=-1)
p.dump(b"")
print(f.getvalue())
f = io.BytesIO()
pickle.Pickler(f).dump(b"x" * 100_000)
print(len(f.getvalue()))
for wrong in (lambda: pickle.Pickler(3), lambda: pickle.dump(1, f, 9)):
    try:
        wrong()
    except (TypeError, ValueError) as e:
        print(type(e).__name__, e)
