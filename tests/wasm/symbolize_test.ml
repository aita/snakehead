(* Driver.Wasm.rewrite_with: each "  in f (wasm offset 0x..)" becomes the Python and C++ lines
   of the innermost frame in a generated file; anything else is left as it was. *)

let smap_text =
  "file sample.cppm sample.py\n\
   10 3 def cast(cost: int) -> None:\n\
   14 5     xs[cost] = 1\n\
   20 9 cast(7)\n"

let frames = function
  (* inlined runtime frames first, then the generated function *)
  | "0x1a2b" -> [ ("/emsdk/snakehead/core.hpp", 400); ("/build/sample.cppm", 16) ]
  | "0x3c4d" -> [ ("/build/sample.cppm", 21) ]
  | "0x0bad" -> [ ("/emsdk/system/lib/libc.c", 3) ]
  | _ -> []

let () =
  let path = Filename.temp_file "snakehead_symbolize" ".snkmap" in
  let oc = open_out_bin path in
  output_string oc smap_text;
  close_out oc;
  let smap = Driver.Wasm.read_smap path in
  Sys.remove path;
  let report =
    "Traceback (most recent call last):\n\
    \  in sample::cast (wasm offset 0x1a2b)\n\
     IndexError: list index out of range\n\
     Traceback (most recent call last):\n\
    \  in sample::main (wasm offset 0x3c4d)\n\
    \  in somewhere (wasm offset 0x0bad)\n\
     ValueError: x\n" in
  let expected =
    "Traceback (most recent call last):\n\
    \  File \"sample.py\", line 5\n\
    \        xs[cost] = 1\n\
    \  (generated C++: sample.cppm, line 16)\n\
     IndexError: list index out of range\n\
     Traceback (most recent call last):\n\
    \  File \"sample.py\", line 9\n\
    \    cast(7)\n\
    \  (generated C++: sample.cppm, line 21)\n\
    \  in somewhere (wasm offset 0x0bad)\n\
     ValueError: x\n" in
  let got = Driver.Wasm.rewrite_with ~frames ~smap report in
  if got <> expected then (Printf.printf "FAIL rewrite_with:\n%s\n-- expected --\n%s\n" got expected; exit 1);
  (* no source map: unchanged *)
  if Driver.Wasm.rewrite_with ~frames ~smap:[] report <> report then (print_endline "FAIL without a source map"; exit 1)
