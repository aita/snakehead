(* SPDX-License-Identifier: MIT *)
(* Built-in names that are functions of stdlib/: a module that uses one, and does not bind the
   name itself, imports it. open() is io's (docs/design/files.md). *)

module A = Ast
module W = Ast_walk

(* `from [m] import [name]` first in [body], after its docstring *)
let add ~m name (body : A.stmt list) =
  let at = match body with s :: _ -> { s.A.sloc with end_line = s.sloc.line; end_col = s.sloc.col } | [] -> A.no_loc in
  let import = { A.s = A.ImportFrom (Some m, [ { A.aname = name; asname = None; alias_loc = at } ], 0); sloc = at } in
  match body with
  | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> doc :: import :: rest
  | _ -> import :: body

(* Whether [body] reads the name [n] anywhere *)
let reads n (body : A.stmt list) =
  let found = ref false in
  List.iter (fun s -> ignore (Ctxmgr.map_stmt (fun (e : A.expr) -> (match e.desc with A.Name x when x = n -> found := true | _ -> ()); e) s)) body;
  !found

(* Whether the module's top binds [n]: a def, a class, an import, an assignment *)
let binds n (body : A.stmt list) =
  let rec target (e : A.expr) = match e.desc with
    | A.Name x -> x = n
    | A.Tuple xs | A.List xs -> List.exists target xs
    | A.Starred x -> target x
    | _ -> false in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f -> f.fname = n
     | A.ClassDef c -> c.cname = n
     | A.Import als -> List.exists (fun (a : A.alias) -> Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname)) = n) als
     | A.ImportFrom (_, als, _) -> List.exists (fun (a : A.alias) -> Option.value a.asname ~default:a.aname = n) als
     | A.Assign (ts, _) -> List.exists target ts
     | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) -> target t
     | A.For (t, _, _, _) -> target t
     | A.With (items, _) -> List.exists (fun (i : A.withitem) -> Option.fold ~none:false ~some:target i.optional_vars) items
     | _ -> false)
    || (match s.s with A.FunctionDef _ | A.ClassDef _ -> false | _ -> List.exists (List.exists stmt) (W.blocks s)) in
  List.exists stmt body

let open_ (m : A.module_) : A.module_ =
  if reads "open" m.body && not (binds "open" m.body) then { A.body = add ~m:"io" "open" m.body } else m
