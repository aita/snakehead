"""pickle.dump() and Pickler in typed code."""
import io
import pickle


def main() -> None:
    f = io.BytesIO()
    p = pickle.Pickler(f, pickle.HIGHEST_PROTOCOL)
    p.dump({"a": [1, 2]})
    pickle.dump((1, "x"), f)
    print(f.getvalue())


main()
