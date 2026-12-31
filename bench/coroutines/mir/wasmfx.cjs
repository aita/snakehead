// node wasmfx.cjs wasmfx.wasm: in Chromium (playwright), whose V8 has the proposal; and JSPI there, by work.c's module if given
const { chromium } = require("playwright");
(async () => {
  const bytes = [...require("fs").readFileSync(process.argv[2])];
  for (const flags of ["", "--wasm-wasmfx"]) {
    const browser = await chromium.launch({ args: flags ? [`--js-flags=${flags}`] : [] });
    const page = await browser.newPage();
    const out = await page.evaluate((bytes) => {
      try {
        const x = new WebAssembly.Instance(new WebAssembly.Module(new Uint8Array(bytes))).exports, lines = [];
        for (const d of [0, 20, 100]) {
          let b = Infinity;
          for (let k = 0; k < 5; k++) { const t = performance.now(); x.rounds(200000, d); b = Math.min(b, performance.now() - t); }
          lines.push(`depth ${d}: ${(b * 5).toFixed(1)} ns`);
        }
        const t = performance.now(); x.made(5000); lines.push(`made, stopped once: ${((performance.now() - t) * 200).toFixed(0)} ns`);
        return lines.join(", ");
      } catch (e) { return String(e); }
    }, bytes);
    console.log(browser.version(), flags || "(no flag)", out);
    await browser.close();
  }
})();
