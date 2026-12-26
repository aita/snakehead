(* SPDX-License-Identifier: MIT *)
(* `RATE: Final = 3000`, then `RATE = 300`: CPython runs it, and mypy refuses every other assignment of a Final name, at
   the module's top or by a function that declares it global. So is it refused here, on the tree as it was parsed. *)
module A = Ast
module W = Ast_walk

let final (ann : A.expr) = match ann.desc with
  | A.Name "Final" | A.Subscript ({ desc = A.Name "Final"; _ }, _) -> true
  | _ -> false

(* The names a statement itself binds, an `x += 1` too (not those of its blocks) *)
let bound (s : A.stmt) = match s.s with
  | A.Assign (ts, _) -> List.concat_map W.target_names ts
  | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> W.target_names t
  | A.AnnAssign (t, ann, _, _) when not (final ann) -> W.target_names t
  | A.With (items, _) -> List.concat_map (fun (i : A.withitem) -> Option.fold ~none:[] ~some:W.target_names i.optional_vars) items
  | _ -> []

let module_ (m : A.module_) =
  let finals = Hashtbl.create 8 in
  let rec note (s : A.stmt) =
    (match s.s with A.AnnAssign ({ desc = A.Name n; _ }, ann, _, _) when final ann -> Hashtbl.replace finals n () | _ -> ());
    List.iter (List.iter note) (W.blocks s) in
  List.iter note m.body;
  if Hashtbl.length finals > 0 then begin
    let rec check seen (s : A.stmt) =
      List.iter (fun n -> if Hashtbl.mem finals n && seen n then Diag.error s.sloc "Cannot assign to final name \"%s\"" n) (bound s);
      List.iter (List.iter (check seen)) (W.blocks s) in
    List.iter (check (fun _ -> true)) m.body;
    let rec defs (s : A.stmt) = match s.s with
      | A.FunctionDef f ->
        let globals = List.map fst (W.global_decls f.body) in
        if globals <> [] then List.iter (check (fun n -> List.mem n globals)) f.body;
        List.iter defs f.body
      | A.ClassDef c -> List.iter defs c.cbody
      | _ -> List.iter (List.iter defs) (W.blocks s) in
    List.iter defs m.body
  end
