(* SPDX-License-Identifier: MIT *)
(* `a, b = [], 0` as `a = []` and `b = 0`, where a hint has its place on each: an empty display among a tuple's values says
   no type, and a tuple's targets take no hint. Only where the order cannot be seen: the targets are different names (or
   attributes of self), and each value is an empty display, a constant, or a name that is no target.
   Of None alone in an ordinary module too; dynamic code has its own rule for those (Semantic.Types.target_objects). *)

module A = Ast
module W = Ast_walk

let empty (e : A.expr) = match e.desc with
  | A.List [] | A.Dict ([], []) | A.Call ({ desc = A.Name ("list" | "dict" | "set"); _ }, [], []) -> true
  | _ -> false

let key (t : A.expr) = match t.desc with
  | A.Name n -> Some n
  | A.Attribute ({ desc = A.Name "self"; _ }, f) -> Some ("self." ^ f)
  | _ -> None

let parts ~dynamic (s : A.stmt) : A.stmt list option = match s.s with
  | A.Assign ([ { desc = A.Tuple ts; _ } ], { desc = A.Tuple vs; _ }) when List.length ts = List.length vs && List.length ts > 1 ->
    let keys = List.map key ts in
    let none (v : A.expr) = v.desc = A.Constant A.None_ in
    let plain (v : A.expr) = empty v || (match v.desc with
        | A.Constant _ -> true
        | A.Name n -> not (List.mem (Some n) keys)
        | _ -> false) in
    if List.for_all Option.is_some keys && List.length (List.sort_uniq compare keys) = List.length keys && List.for_all plain vs
       && (List.exists empty vs || (not dynamic && List.exists none vs)) then
      (* (each at its own place: a hint is found by its statement's) *)
      Some (List.map2 (fun (t : A.expr) v -> { A.s = A.Assign ([ t ], v); sloc = t.loc }) ts vs)
    else None
  | _ -> None

let module_ ~dynamic (m : A.module_) : A.module_ =
  let changed = ref false in
  let rec stmt (s : A.stmt) : A.stmt list = match parts ~dynamic s with
    | Some l -> changed := true; l
    | None -> (
      match s.s with
      | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = List.concat_map stmt f.body } } ]
      | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = List.concat_map stmt c.cbody } } ]
      | _ -> [ W.map_blocks (List.concat_map stmt) s ]) in
  let body = List.concat_map stmt m.body in
  if !changed then { A.body } else m
