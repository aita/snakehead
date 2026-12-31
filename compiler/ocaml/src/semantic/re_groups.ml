(* SPDX-License-Identifier: MIT *)
(* How many groups a pattern written in the program has, which decides what re.findall() and
   re.split() of it give: findall() a list of strs with no group or one, of tuples with more;
   split() a list without None where there is no group. typeshed says list[Any] and
   list[str | Any], for any pattern. *)

module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module SW = Syntax.Ast_walk
module Lower = H1.Lower

(* The capturing groups of a pattern's text; None where its comments could hold parentheses (a
   verbose pattern, which [flags], a call's flags given, may make it). *)
let count ~flags (s : string) : int option =
  let n = String.length s in
  let at i c = i < n && s.[i] = c in
  let rec flag_x i = i < n && (match s.[i] with 'x' -> true | 'a' .. 'z' | 'A' .. 'Z' -> flag_x (i + 1) | _ -> false) in
  let groups = ref 0 and verbose = ref false in
  let rec outside i =
    if i < n then
      match s.[i] with
      | '\\' -> outside (i + 2)
      | '[' ->
        let i = if at (i + 1) '^' then i + 2 else i + 1 in
        inside (if at i ']' then i + 1 else i)   (* a first ] is one of the set *)
      | '(' when not (at (i + 1) '?') -> incr groups; outside (i + 1)
      | '(' when at (i + 2) '#' ->   (* a comment, up to the first ) *)
        (match String.index_from_opt s i ')' with Some j -> outside (j + 1) | None -> ())
      | '(' ->
        if at (i + 2) 'P' && at (i + 3) '<' then incr groups;
        if flag_x (i + 2) then verbose := true;
        outside (i + 2)
      | _ -> outside (i + 1)
  and inside i =
    if i < n then
      match s.[i] with
      | '\\' -> inside (i + 2)
      | ']' -> outside (i + 1)
      | _ -> inside (i + 1) in
  outside 0;
  if (flags || !verbose) && String.contains s '#' then None else Some !groups

(* Whether a comprehension or a lambda in the statements binds [n] too: a use of the name may be
   of that one. *)
let bound_inside (body : A.stmt list) n =
  let names (a : A.arguments) =
    List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
  let binds (e : A.expr) = match e.desc with
    | A.Comp (`List, _, gs) | A.Comp (`Set, _, gs) | A.Comp (`Dict, [ _; _ ], gs) | A.Comp (`Gen, _, gs) ->
      List.exists (fun (g : A.comprehension) -> List.mem n (W.target_names g.target)) gs
    | A.Lambda (a, _) -> List.mem n (names a)
    | _ -> false in
  List.exists (fun s -> List.exists (W.exists_expr binds) (W.stmt_exprs s)) body

(* The one value the statements [body] bind [n] to: by `n = v`, once and nowhere else; a nested
   function may not rebind it (global, nonlocal). *)
let single_value (body : A.stmt list) n : A.expr option =
  let values = ref [] and others = ref false in
  let rec target (e : A.expr) = match e.desc with
    | A.Name (m, _) -> if m = n then others := true
    | A.Tuple es | A.List es -> List.iter target es
    | A.Starred t -> target t
    | _ -> () in
  (* [own]: a statement of the scope itself, not of a function in it *)
  let rec stmt own (s : A.stmt) =
    (match s.s with
     | A.Assign ([ { desc = A.Name (m, _); _ } ], v) when own && m = n -> values := v :: !values
     | A.AnnAssign ({ desc = A.Name (m, _); _ }, _, Some v, _) when own && m = n -> values := v :: !values
     | A.Assign (ts, _) -> if own then List.iter target ts
     | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> if own then target t
     | A.With (items, _) -> if own then List.iter (fun (i : A.withitem) -> Option.iter target i.optional_vars) items
     | A.Global ns | A.Nonlocal ns -> if List.mem n ns then others := true
     | A.FunctionDef f -> if own && f.fname = n then others := true; List.iter (stmt false) f.body
     | A.ClassDef c -> List.iter (stmt false) c.cbody
     | _ -> ());
    List.iter (List.iter (stmt own)) (W.blocks s);
    if own && Hashtbl.mem (W.assigned_names [ s ]) n && W.blocks s = []
       && (match s.s with A.Assign _ | A.AnnAssign _ | A.AugAssign _ | A.FunctionDef _ -> false | _ -> true) then others := true in
  List.iter (stmt true) body;
  match !values with [ v ] when not (!others || bound_inside body n) -> Some v | _ -> None
