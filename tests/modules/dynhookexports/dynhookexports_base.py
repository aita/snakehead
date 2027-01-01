# snakehead: mode=python
class Plug:
    seen = []
    def __init_subclass__(cls, tag="-"): Plug.seen.append((cls.__name__, tag))
class Mid(Plug, tag="mid"): pass
