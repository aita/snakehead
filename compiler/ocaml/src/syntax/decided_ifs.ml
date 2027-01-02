(* SPDX-License-Identifier: MIT *)
(* Imports inside an if:

       if sys.version_info >= (3, 11):            import tomllib
           import tomllib                  -->
       else:
           import tomli as tomllib

   where the version of Python, or a name of the module that is given one such answer, decides it: the branch that runs stands for the statement, and
   the other is not read. In dynamic code an import of a standard module in an if that is decided as it runs is made at the module's top, as
   such a module's top does nothing that shows; the name it binds is given where the statement is, but for a name that is bound nowhere else:

       if fast:                                   from heapq import merge as _snk_import_merge
           from heapq import merge         -->    if fast:
       else:                                          merge = _snk_import_merge
           def merge( *xs): ...                   else: ...                                                   *)

module A = Ast
module W = Ast_walk

let hexversion = 0x030E00F0

let rec has_import (s : A.stmt) = match s.s with
  | A.Import _ | A.ImportFrom _ -> true
  | _ -> List.exists (List.exists has_import) (W.blocks s)

(* (a hidden name for the program's [n]) *)
let held n = "_snk_import_" ^ n

let module_ ~dynamic ~standard (m : A.module_) : A.module_ =
  let rec asks (s : A.stmt) = match s.s with
    | A.If _ -> has_import s || List.exists (List.exists asks) (W.blocks s)
    | A.FunctionDef f -> List.exists asks f.body
    | A.ClassDef c -> List.exists asks c.cbody
    | _ -> List.exists (List.exists asks) (W.blocks s) in
  if not (List.exists asks m.body) then m
  else begin
    let hex = Hashtbl.create 1 and sys = Hashtbl.create 1 and known = Hashtbl.create 8 in
    (* the statements of the module's top that bind each name, in its ifs too *)
    let bound = Hashtbl.create 32 in
    let rec binds (s : A.stmt) =
      let note n = Hashtbl.add bound n () in
      (match s.s with
       | A.FunctionDef f -> note f.fname
       | A.ClassDef c -> note c.cname
       | A.Import als -> List.iter (fun (a : A.alias) -> note (Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname)))) als
       | A.ImportFrom (_, als, _) -> List.iter (fun (a : A.alias) -> note (Option.value a.asname ~default:a.aname)) als
       | _ -> ());
      List.iter (List.iter binds) (W.blocks s) in
    List.iter binds m.body;
    let assigned = W.assigned_names m.body and rebound = W.rebound_globals m.body in
    let imported_once n = List.length (Hashtbl.find_all bound n) = 1 && not (Hashtbl.mem assigned n || List.mem n rebound) in
    let once n = W.binding_sites m.body n = 1 && not (Hashtbl.mem bound n || List.mem n rebound) in
    let rec value (e : A.expr) : bool option = match e.desc with
      | A.Constant (A.Bool b) -> Some b
      | A.Constant A.None_ -> Some false
      | A.Name n -> Hashtbl.find_opt known n
      | A.UnaryOp (A.Not, x) -> Option.map not (value x)
      | A.BoolOp (o, xs) ->
        let stop = o = A.Or in
        let rec go = function
          | [] -> Some (not stop)
          | x :: rest -> (match value x with Some v when v = stop -> Some v | Some _ -> go rest | None -> None) in
        go xs
      | A.Compare (a, [ op ], [ b ]) -> (
        match int a, int b with
        | Some x, Some y -> (match op with A.Lt -> Some (x < y) | A.LtE -> Some (x <= y) | A.Gt -> Some (x > y) | A.GtE -> Some (x >= y) | A.Eq -> Some (x = y) | A.NotEq -> Some (x <> y) | _ -> None)
        | _ -> None)
      | _ -> None
    and int (e : A.expr) = match e.desc with
      | A.Constant (A.Int n) -> int_of_string_opt n
      | A.Name n when Hashtbl.mem hex n -> Some hexversion
      | A.Attribute ({ desc = A.Name s; _ }, "hexversion") when Hashtbl.mem sys s -> Some hexversion
      | _ -> None in
    let note (s : A.stmt) = match s.s with
      | A.Import als -> List.iter (fun (a : A.alias) -> if a.aname = "sys" then Hashtbl.replace sys (Option.value a.asname ~default:"sys") ()) als
      | A.ImportFrom (Some "sys", als, 0) -> List.iter (fun (a : A.alias) -> if a.aname = "hexversion" then Hashtbl.replace hex (Option.value a.asname ~default:a.aname) ()) als
      | A.Assign ([ { desc = A.Name n; _ } ], v) | A.AnnAssign ({ desc = A.Name n; _ }, _, Some v, _) when once n ->
        (match value v with Some b when v.desc <> A.Constant A.None_ -> Hashtbl.replace known n b | _ -> ())
      | _ -> () in
    let made = ref [] in
    let filled (s : A.stmt) b = if b = [] then [ { s with s = A.Pass } ] else b in
    (* an import of a standard module in an if of the module's top that the program decides as it runs *)
    let lifted (s : A.stmt) : A.stmt list = match s.s with
      | A.Import als when List.for_all (fun (a : A.alias) -> standard a.aname && imported_once (Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname)))) als ->
        made := !made @ [ s ]; []
      | A.ImportFrom (Some md, als, 0) when standard md && List.for_all (fun (a : A.alias) -> a.aname <> "*") als ->
        let hoist, stores = List.split (List.map (fun (a : A.alias) ->
            let n = Option.value a.asname ~default:a.aname in
            if imported_once n then (a, [])
            else
              let k = held n ^ (if a.aname = n then "" else "_" ^ a.aname) in
              let e desc = A.mk desc a.alias_loc in
              ({ a with asname = Some k }, [ { s with s = A.Assign ([ e (A.Name n) ], e (A.Name k)) } ])) als) in
        made := !made @ [ { s with s = A.ImportFrom (Some md, hoist, 0) } ];
        List.concat stores
      | _ -> [ s ] in
    let rec block ~top ~cond body = List.concat_map (stmt ~top ~cond) body
    and stmt ~top ~cond (s : A.stmt) : A.stmt list = match s.s with
      (* (what it imports is for type checkers: no name of the running program) *)
      | A.If (({ desc = A.Name "TYPE_CHECKING" | A.Attribute (_, "TYPE_CHECKING"); _ } as t), a, b) -> [ { s with s = A.If (t, a, block ~top ~cond b) } ]
      | A.If (t, a, b) when has_import s -> (
        match value t with
        | Some v -> block ~top ~cond (if v then a else b)
        | None -> [ { s with s = A.If (t, filled s (block ~top ~cond:true a), block ~top ~cond:true b) } ])
      | (A.Import _ | A.ImportFrom _) when top && cond && dynamic -> lifted s
      | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = filled s (block ~top:false ~cond f.body) } } ]
      | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = filled s (block ~top:false ~cond c.cbody) } } ]
      | A.If (t, a, b) -> [ { s with s = A.If (t, filled s (block ~top ~cond a), block ~top ~cond b) } ]
      | _ -> if top then note s; [ s ] in
    let body = block ~top:true ~cond:false m.body in
    let at = Implicit_import.first_loc body in
    { A.body = Implicit_import.first (List.map (fun (s : A.stmt) -> { s with sloc = at }) !made) body }
  end
