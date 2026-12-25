(* SPDX-License-Identifier: MIT *)
(* importlib.import_module and sys.path in a program compiled to C++ (docs/design/loading.md, 3): what they load is
   bytecode, which only a program that runs on the register VM can. An error when the program is compiled, at the
   import or the read that needs it. *)
module A = Syntax.Ast

let place (m : Hir.module_) =
  let found = ref None in
  let at (loc : A.loc) = if !found = None then found := Some loc in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.Import names when List.exists (fun (a : A.alias) -> a.aname = "importlib") names -> at s.sloc
     | A.ImportFrom (Some "importlib", _, 0) -> at s.sloc
     | _ -> ());
    List.iter (fun e -> ignore (Syntax.Ast_walk.exists_expr (fun (e : A.expr) ->
        (match e.desc with A.Attribute ({ desc = A.Name "sys"; _ }, "path") -> at e.loc | _ -> ()); false) e)) (Syntax.Ast_walk.stmt_exprs s);
    List.iter (List.iter stmt) (Syntax.Ast_walk.blocks s);
    match s.s with A.FunctionDef f -> List.iter stmt f.body | A.ClassDef c -> List.iter stmt c.cbody | _ -> () in
  (match Syntax.Parse.module_ m.source with
   | tree -> List.iter stmt tree.body
   | exception Syntax.Diag.Error _ -> ());
  !found

let refuse_compiled (p : Hir.program) =
  if !Front.loads then begin
    let places = List.filter_map (fun (m : Hir.module_) ->
        if Stdmods.is_std_module m.mod_name then None else Option.map (fun loc -> (m, loc)) (place m)) p.modules in
    (match places with (m, _) :: _ -> Syntax.Diag.file := m.file | [] -> ());
    raise (Syntax.Diag.Error ((match places with (_, loc) :: _ -> loc | [] -> A.no_loc),
                              "importlib.import_module and sys.path load bytecode, which is not supported yet in a program compiled to C++: "
                              ^ "build it with --kind=bytecode or --kind=bundle, or run it with snakehead vm --run"))
  end
