(* SPDX-License-Identifier: MIT *)
(* The C++ of a program, as text: every file that `snakehead emit cpp` writes, or the error. python_of_ocaml translates this
   module too, so the same code asks the OCaml's compiler and the Python's. *)

let answer ~(modules : bool) (file : string) : string =
  Syntax.Int_mode.set Syntax.Int_mode.Big;
  let b = Buffer.create 65536 in
  let part name text = Buffer.add_string b ("==> " ^ name ^ "\n"); Buffer.add_string b text; Buffer.add_char b '\n' in
  (try
     let g = Driver.Generate.generate ~modules file in
     Syntax.Diag.flush_warnings ~default:file ();
     List.iter (fun (n, t) -> part (n ^ ".cppm") t) g.cppms;
     List.iter (fun (n, t) -> part (Driver.Generate.impl_file n) t) g.impls;
     List.iter (fun (n, h, parts) ->
         part (n ^ ".hpp") h;
         List.iter (fun (p, t) -> part p t) parts) g.headers;
     Option.iter (part "main") g.main_cpp;
     Option.iter (part "register") g.register_cpp;
     part "smap" g.smap;
     List.iter (fun (n, t) -> part (n ^ ".snki") t) g.summaries;
     List.iter (fun (n, l) -> part ("imports of " ^ n) (String.concat " " l)) (g.imports @ g.interface_imports)
   with
   | Syntax.Diag.Error (l, msg) -> part "error" (Printf.sprintf "%s:%d:%d: %s" !Syntax.Diag.file l.line l.col msg)
   | Failure msg -> part "failure" msg
   | Driver.Generate.Runtime_header_host msg -> part "header host" msg);
  Buffer.contents b
