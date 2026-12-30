(* SPDX-License-Identifier: MIT *)
(* A local's hint without a value, in a function:

       (a): int    declares nothing in CPython, a read of `a` is of the name outside: left out
       a: int      makes `a` a local, unbound until it is assigned. Dynamic code's local has no type of its hint
                   then, but what is assigned to it, so the hint is left out; where nothing is, an
                   assignment that never runs stands there (if False: a = None), so that a read raises UnboundLocalError *)

module A = Ast
module W = Ast_walk

(* a body without the hints alone, and the names that had one *)
let rec without names (body : A.stmt list) : A.stmt list =
  List.map (fun (s : A.stmt) -> match s.s with
      | A.AnnAssign ({ desc = A.Name n; _ }, _, None, simple) -> if simple then Hashtbl.replace names n (); { s with s = A.Pass }
      | A.FunctionDef _ | A.ClassDef _ -> s
      | _ -> W.map_blocks (without names) s) body

let module_ ~dynamic (m : A.module_) : A.module_ =
  let changed = ref false in
  let rec stmt (s : A.stmt) : A.stmt list = match s.s with
    | A.FunctionDef f ->
      let names = Hashtbl.create 4 in
      let assigned = lazy (W.assigned_names (without names f.body)) in
      let rec own (b : A.stmt) : A.stmt list = match b.s with
        | A.AnnAssign (_, _, None, false) when is_name b -> changed := true; [ { b with s = A.Pass } ]
        | A.AnnAssign (({ desc = A.Name n; _ } as t), _, None, true) when dynamic ->
          changed := true;
          if Hashtbl.mem (Lazy.force assigned) n then [ { b with s = A.Pass } ]
          else [ { b with s = A.If (A.mk (A.Constant (A.Bool false)) t.loc, [ { b with s = A.Assign ([ t ], A.mk (A.Constant A.None_) t.loc) } ], []) } ]
        | A.FunctionDef _ | A.ClassDef _ -> stmt b
        | _ -> [ W.map_blocks (List.concat_map own) b ] in
      [ { s with s = A.FunctionDef { f with body = List.concat_map own f.body } } ]
    | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = List.concat_map stmt c.cbody } } ]
    | _ -> [ W.map_blocks (List.concat_map stmt) s ]
  and is_name (b : A.stmt) = match b.s with A.AnnAssign ({ desc = A.Name _; _ }, _, _, _) -> true | _ -> false in
  let body = List.concat_map stmt m.body in
  if !changed then { A.body } else m
