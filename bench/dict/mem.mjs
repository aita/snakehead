const [kind, n, m, build] = process.argv.slice(2);
const make = {int: i => Number((BigInt(i) * 2654435761n + 12345n) % 1073741824n), sstr: i => "k" + i,
  lstr: i => "/usr/share/snakehead/bench/dictionary/entries/item-" + (10000000 + i), tup: i => `${i % 1000},${Math.floor(i / 1000)}`}[kind];
const keys = []; for (let i = 0; i < +n; i++) { const k = make(i); if (typeof k === "string") k.charCodeAt(0); keys.push(k); }
const ds = [];
if (+build) for (let j = 0; j < +m; j++) { const d = new Map(); for (const x of keys) d.set(x, 1); ds.push(d); }
console.log(keys.length, ds.length);
