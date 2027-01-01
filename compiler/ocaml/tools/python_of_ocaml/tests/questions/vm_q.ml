(* SPDX-License-Identifier: MIT *)
(* The register VM's image of a program, or the error. python_of_ocaml translates this module too, so the same code asks
   the OCaml's compiler and the Python's. *)

let answer (file : string) : string =
  Syntax.Int_mode.set Syntax.Int_mode.Big;
  try
    let p, settable = Driver.Exports.load_vm ~project:Semantic.Project.empty file in
    Vmgen.settable := settable;
    Vmgen.offer := Driver.Exports.offer;
    ignore (Opt.run ~vm:true p);
    let image = Vmgen.compile p in
    Syntax.Diag.flush_warnings ~default:file ();
    image
  with
  | Syntax.Diag.Error (l, msg) -> Printf.sprintf "error %s:%d:%d: %s\n" !Syntax.Diag.file l.line l.col msg
  | Vmgen.Unsupported (l, msg) -> Printf.sprintf "unsupported %d:%d: %s\n" l.line l.col msg
  | Failure msg -> "failure " ^ msg ^ "\n"
