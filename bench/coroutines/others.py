"""The same round trips by others, for scale: greenlet, Lua and LuaJIT (pip install greenlet lupa), and CPython's `yield from`."""
import importlib
import time

import greenlet

N = 100_000


def g_looped(rounds, d):
    if d == 0:
        s = 0
        for i in range(rounds):
            s += yield i
        return s
    return (yield from g_looped(rounds, d - 1)) + 1


def looped(rounds, d, stop):
    if d == 0:
        s = 0
        for i in range(rounds):
            s += stop(i)
        return s
    return looped(rounds, d - 1, stop) + 1


LUA = """
local function looped(rounds, d)
  if d == 0 then local s = 0; for i = 1, rounds do s = s + coroutine.yield(i) end; return s end
  return looped(rounds, d - 1) + 1
end
local N = ...
local out = {}
for _, d in ipairs{0, 20, 100} do
  local best = 1e9
  for _ = 1, 3 do
    local co = coroutine.create(function() return looped(N + 1, d) end)
    coroutine.resume(co)
    local resume = coroutine.resume
    local t = os.clock()
    for i = 1, N do resume(co, 1) end
    best = math.min(best, (os.clock() - t) / N * 1e9)
  end
  out[#out + 1] = string.format("depth %d %.0f ns", d, best)
end
local t = os.clock()
for i = 1, N do coroutine.resume(coroutine.create(function(v) return v end), 1) end
out[#out + 1] = string.format("made, run %.0f ns", (os.clock() - t) / N * 1e9)
collectgarbage()
local before, held = collectgarbage("count"), {}
for i = 1, 1000 do held[i] = coroutine.create(function() return looped(3, 20) end); coroutine.resume(held[i]) end
out[#out + 1] = string.format("stopped at depth 20 %.0f bytes", (collectgarbage("count") - before) * 1.024)
return table.concat(out, ", ")
"""


def best(f, k=3):
    return min(f() for _ in range(k))


for d in (0, 20, 100):
    def by_generators():
        g = g_looped(N + 1, d)
        next(g)
        t = time.perf_counter()
        for i in range(N // 10):
            g.send(1)
        return (time.perf_counter() - t) / (N // 10) * 1e9

    def by_greenlet():
        main = greenlet.getcurrent()
        g = greenlet.greenlet(lambda: looped(N + 1, d, main.switch))
        g.switch()
        t = time.perf_counter()
        for i in range(N):
            g.switch(1)
        return (time.perf_counter() - t) / N * 1e9

    print(f"CPython, depth {d}: yield from {best(by_generators):.0f} ns, greenlet {best(by_greenlet):.0f} ns")
for name in ("lua54", "luajit21"):
    lua = importlib.import_module("lupa." + name).LuaRuntime()
    print(name, lua.execute(LUA, N))
