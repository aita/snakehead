(* SPDX-License-Identifier: MIT *)
(* Where a warning is from. warnings.warn() asks CPython's frames who called it; here the call says it itself:

       warnings.warn("old")     -->     warnings.warn("old", _snk_place=("prog.py", 3, "__main__", "warnings.warn(\"old\")"))

   the file as a traceback names it, the line, the module's __name__ and the text of the line (stdlib/warnings.py). warnings.deprecated(...) gets it too,
   as its function's calls are not known. A name that the module binds again is left, and so is a warn() read as a value. *)

module A = Ast

let given = [ "warn"; "deprecated" ]

let module_ ~file ~name ~src (m : A.module_) : A.module_ =
  let modules = Hashtbl.create 2 and names = Hashtbl.create 2 in
  let rec imports (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f -> List.iter imports f.body
     | A.ClassDef c -> List.iter imports c.cbody
     | A.Import als -> List.iter (fun (a : A.alias) -> if a.aname = "warnings" then Hashtbl.replace modules (Option.value a.asname ~default:"warnings") ()) als
     | A.ImportFrom (Some "warnings", als, 0) -> List.iter (fun (a : A.alias) -> if List.mem a.aname given then Hashtbl.replace names (Option.value a.asname ~default:a.aname) ()) als
     | _ -> ());
    List.iter (List.iter imports) (Ast_walk.blocks s) in
  List.iter imports m.body;
  if Hashtbl.length modules = 0 && Hashtbl.length names = 0 then m
  else begin
    let lines = lazy (Array.of_list (String.split_on_char '\n' src)) in
    let expr (e : A.expr) = match e.desc with
      | A.Call (({ desc = A.Name n; _ } as f), args, kws) when Hashtbl.mem names n -> ignore f; (e, Some (f, args, kws))
      | A.Call (({ desc = A.Attribute ({ desc = A.Name w; _ }, n); _ } as f), args, kws) when Hashtbl.mem modules w && List.mem n given -> (e, Some (f, args, kws))
      | _ -> (e, None) in
    let expr e = match expr e with
      | e, None -> e
      | e, Some (f, args, kws) ->
        let at k desc = A.mk desc { e.loc with col = e.loc.col + k } in
        let line = e.loc.line in
        let text = let ls = Lazy.force lines in if line >= 1 && line <= Array.length ls then String.trim ls.(line - 1) else "" in
        let text = if String.is_valid_utf_8 text then text else "" in
        let place = at 0 (A.Tuple [ at 0 (A.Constant (A.Str file)); at 0 (A.Constant (A.Int (string_of_int line))); at 0 (A.Constant (A.Str name)); at 0 (A.Constant (A.Str text)) ]) in
        { e with desc = A.Call (f, args, kws @ [ { A.arg = Some "_snk_place"; value = place; kloc = e.loc } ]) } in
    { A.body = List.map (Ctxmgr.map_stmt expr) m.body }
  end
