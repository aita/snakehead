// SPDX-License-Identifier: MIT
// Runs WebAssembly modules under node: the manifest (a JSON file) lists each module and the calls
// to make of it; the output is one JSON line per module, of what each call wrote and returned.
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";

const manifest = process.argv[2];
const view = new DataView(new ArrayBuffer(8));

function showFloat(x) {
  if (Number.isNaN(x)) return "nan";
  view.setFloat64(0, x);
  return "f" + view.getBigUint64(0).toString(16).padStart(16, "0");
}

function show(type, x) {
  return type.startsWith("f") ? showFloat(x) : String(x);
}

function read(type, text) {
  if (type === "i64") return BigInt(text);
  if (!type.startsWith("f")) return Number(text);
  if (text === "nan") return NaN;
  view.setBigUint64(0, BigInt("0x" + text.slice(1)));
  return view.getFloat64(0);
}

for (const entry of JSON.parse(readFileSync(manifest, "utf8"))) {
  const lines = [];
  let heap = 0;
  const env = {
    out_i64: (x) => void lines.push("out " + String(x)),
    out_f64: (x) => void lines.push("out " + showFloat(x)),
    alloc: (n) => {
      const at = heap;
      heap = (heap + (n >>> 0) + 15) & ~15;
      return at;
    },
    free: () => {},
    snk_int_add_big: (a, b) => BigInt.asIntN(64, a + b),
    snk_gc_shade: () => void lines.push("shade"),
  };
  let error = "";
  try {
    // modules after the first see the first one's exports beside the host's
    let instance = null;
    for (const file of entry.files) {
      const bytes = readFileSync(join(dirname(manifest), file));
      const { instance: next } = await WebAssembly.instantiate(bytes, { env });
      Object.assign(env, next.exports);
      instance = next;
    }
    heap = instance.exports.__heap_base.value;
    for (const [name, params, results, args] of entry.runs) {
      let got;
      try {
        got = instance.exports[name](...args.map((a, i) => read(params[i], a)));
      } catch (e) {
        if (!(e instanceof WebAssembly.RuntimeError)) throw e;
        lines.push("trap " + e.message);
        break;
      }
      const values = results.length === 0 ? [] : results.length === 1 ? [got] : [...got];
      lines.push(name + " = " + values.map((x, i) => show(results[i], x)).join(", "));
    }
  } catch (e) {
    error = String(e);
  }
  console.log(JSON.stringify({ id: entry.id, lines, error }));
}
