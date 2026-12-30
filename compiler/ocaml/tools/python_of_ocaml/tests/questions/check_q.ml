(* SPDX-License-Identifier: MIT *)
(* What the checker says of a program, as text: python_of_ocaml translates this module too, and with it all of the
   compiler that it uses, so the same code asks the OCaml's checker and the Python's (tests/python_of_ocaml_test.py).

   Of a program that is right: its modules, and in them each function and method with the exceptions it raises, and the
   place and type of every expression in its body. Of another one: the error. The warnings go to standard error. *)

open Hir

let place (l : Syntax.Ast.loc) = Printf.sprintf "%d:%d-%d:%d" l.line l.col l.end_line l.end_col

let answer (file : string) : string =
  Syntax.Int_mode.set Syntax.Int_mode.Big;
  try
    let p = Semantic.Front.load_program file in
    Syntax.Diag.flush_warnings ~default:file ();
    let b = Buffer.create 65536 in
    let line s = Buffer.add_string b s; Buffer.add_char b '\n' in
    let expr (x : expr) = line ("    " ^ place x.loc ^ " " ^ ty_name x.ty) in
    let body ss =
      List.iter (iter_stmt (fun s ->
          line ("  " ^ place s.sloc);
          List.iter (iter_expr expr) (stmt_exprs s))) ss in
    let raised cs fails = (if fails then " fails" else "") ^ String.concat "" (List.map (fun (c : cls) -> " " ^ c.cname) cs) in
    List.iter (fun (m : module_) ->
        line ("module " ^ m.mod_name);
        List.iter (function
            | IClass c ->
              line ("class " ^ c.cname);
              List.iter (fun (f : field) -> line ("  " ^ f.fname ^ " " ^ ty_name f.fty)) c.fields;
              List.iter (fun (m : meth) ->
                  line ("def " ^ c.cname ^ "." ^ m.mname ^ " " ^ ty_name m.msig.ret ^ raised m.mraises m.mfails);
                  body m.mbody) c.methods
            | IFunc _ -> ()
            | IConst k -> line ("const " ^ k.kname ^ " " ^ ty_name k.kty); expr k.kvalue
            | IEnum e -> line ("enum " ^ e.ename)) m.items) p.modules;
    List.iter (fun (f : func) ->
        line ("def " ^ f.name ^ " " ^ ty_name f.fsig.ret ^ raised f.raises f.fails);
        body f.body) (program_funcs p);
    Buffer.contents b
  with Syntax.Diag.Error (l, msg) -> !Syntax.Diag.file ^ ":" ^ place l ^ ": " ^ msg ^ "\n"
