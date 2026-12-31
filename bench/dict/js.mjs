const [kind, ns, opsArg, targetArg] = process.argv.slice(2);
const n = +ns, ops = opsArg.split(","), target = +targetArg;
function shuffled(n, seed) {
  const o = Array.from({length: n}, (_, i) => i);
  let x = BigInt(seed);
  for (let i = n - 1; i > 0; i--) {
    x = (x * 1103515245n + 12345n) % 2147483648n;
    const j = Number(x % BigInt(i + 1));
    const t = o[i]; o[i] = o[j]; o[j] = t;
  }
  return o;
}
const flat = s => (s.charCodeAt(0), s.length > 0 && /x/.test(s), s);  // flatten a concatenation
const make = {
  int: i => Number((BigInt(i) * 2654435761n + 12345n) % 1073741824n),
  sstr: i => flat("k" + i),
  lstr: i => flat("/usr/share/snakehead/bench/dictionary/entries/item-" + (10000000 + i)),
  tup: i => flat(`${i % 1000},${Math.floor(i / 1000)}`),
}[kind];
const klen = kind === "int" ? k => k & 7 : kind === "tup" ? k => k.charCodeAt(0) - 48 : k => k.length;
const d = new Map();
for (let i = 0; i < n; i++) d.set(make(i), i);
const hits = shuffled(n, 1).map(make);
const misses = shuffled(n, 2).map(i => make(i + n));
const stream = shuffled(n * 4, 3).map(i => make(i % n));
let warm = 0;
for (const k of hits) warm += d.get(k);
for (const k of misses) if (d.has(k)) warm++;
for (const k of stream) warm += d.get(k);
console.log("sum warm", warm);
const reps = Math.max(1, Math.floor(target / n));
// each op in its own function, so that V8 optimises each by itself
const F = {
  get_hit: rr => { let s = 0; for (let r = 0; r < rr; r++) for (const k of hits) s += d.get(k) ?? 0; return s; },
  get_miss: rr => { let s = 0; for (let r = 0; r < rr; r++) for (const k of misses) s += d.get(k) ?? 1; return s; },
  read: rr => { let s = 0; for (let r = 0; r < rr; r++) for (const k of hits) s += d.get(k); return s; },
  write: rr => { let s = 0; for (let r = 0; r < rr; r++) for (const k of hits) d.set(k, r); return s; },
  in_hit: rr => { let s = 0; for (let r = 0; r < rr; r++) for (const k of hits) if (d.has(k)) s++; return s; },
  in_miss: rr => { let s = 0; for (let r = 0; r < rr; r++) for (const k of misses) if (!d.has(k)) s++; return s; },
  keys: rr => { let s = 0; for (let r = 0; r < rr; r++) for (const k of d.keys()) s += klen(k); return s; },
  values: rr => { let s = 0; for (let r = 0; r < rr; r++) for (const v of d.values()) s += v; return s; },
  items: rr => { let s = 0; for (let r = 0; r < rr; r++) for (const [k, v] of d) s += v + klen(k); return s; },
  insert: rr => { let s = 0; for (let r = 0; r < rr; r++) { const e = new Map(); for (const k of hits) e.set(k, 1); s += e.size; } return s; },
  copy: rr => { let s = 0; for (let r = 0; r < rr; r++) s += new Map(d).size; return s; },
  del: rr => { let s = 0; for (let r = 0; r < rr; r++) { const e = new Map(d); for (const k of hits) e.delete(k); s += e.size + 1; } return s; },
  count: rr => { let s = 0; for (let r = 0; r < rr; r++) { const c = new Map(); for (const k of stream) c.set(k, (c.get(k) ?? 0) + 1); s += c.size; } return s; },
};
for (const op of ops) {
  let r = reps;
  if (op === "count") r = Math.max(1, Math.floor(reps / 4));
  else if (["insert", "copy", "del"].includes(op) && n >= 100000) r = 1;
  let w = Math.floor(r / 5);
  if (w === 0 && n < 100000) w = 1;
  F[op](w);
  const t0 = performance.now();
  const s = F[op](r);
  const dt = performance.now() - t0;
  console.log("res", op, n, dt * 1e6 / (r * n * (op === "count" ? 4 : 1)));
  console.log("sum", op, s);
}
