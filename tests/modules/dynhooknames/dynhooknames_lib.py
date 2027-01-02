# snakehead: mode=python
class Plug:
    seen = []
    def __init_subclass__(cls, **k): Plug.seen.append((cls.__name__, k))
class Two(Plug, z=1): pass
