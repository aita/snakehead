# snakehead: dynamic
seen = []


class Plugin:
    def __init_subclass__(cls, **kw):
        seen.append((cls.__name__, sorted(kw)))
