import itertools

print([x for x in itertools.product([1, 2], [3])])
print([x for x in itertools.pairwise(iter([1, 2, 3]))])
print([x for x in itertools.dropwhile(lambda x: x < 2, iter([1, 2, 3]))])
print([x for x in itertools.takewhile(lambda x: x < 2, iter([1, 2, 3]))])
print([x for x in itertools.filterfalse(lambda x: x < 2, iter([1, 2, 3]))])
print([x for x in itertools.chain([1], [2])])
print([x for x in itertools.accumulate([1, 2])])
print([x for x in itertools.combinations([1, 2, 3], 2)])
print([x for x in itertools.batched([1, 2, 3], 2)])
print([x for x in itertools.starmap(lambda a, b: a + b, [(1, 2)])])
