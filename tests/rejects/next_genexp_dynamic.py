# error: 5:12: next() of a generator expression is not supported in a module of dynamic code yet: write a for loop with a break
# snakehead: dynamic
xs = [1, 2]

print(next((x for x in xs if x > 1), 0))
