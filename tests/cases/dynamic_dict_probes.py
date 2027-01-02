# snakehead: mode=python
# As dict_display_probes.py, of dynamic code's dicts.
class K:
    def __init__(self, x, h):
        self.x = x
        self.h = h

    def __hash__(self):
        return self.h

    def __eq__(self, o):
        if isinstance(o, K):
            LOG.append(self.x * 100 + o.x)
            return self.x == o.x
        return False


LOG = []


def main():
    d = {(K(1, 1), 1): 1, (K(2, 1), 1): 1, (K(3, 1), 1): 1, (K(4, 1), 1): 1, (K(5, 1), 1): 1, (K(6, 1), 1): 1, (K(7, 1), 1): 1}
    print(LOG)
    LOG.clear()
    d[(K(11, 1), 1)] = 3
    print(LOG)
    LOG.clear()
    d.update({(K(1, 1), 1): 1, (K(2, 1), 1): 1})
    print(LOG)
    LOG.clear()
    d2 = {(K(i, 1), 1): i for i in range(9)}
    print(LOG)


main()
