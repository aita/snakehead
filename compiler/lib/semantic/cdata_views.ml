(* SPDX-License-Identifier: MIT *)
(* A struct of C's memory bound to a name, `o = p[i]` or `o = r.lo` (and `for o in ps`, which is such an
   assignment at each step): cffi makes a cdata of it. Where the function only reads and writes its
   members (o.x, o.x = v, and a struct inside it bound in turn), the local holds a view instead, a
   snakehead::ffi::StructView: the cdata it was read from, which keeps the memory alive, and the
   struct's address. No cdata is made, so @noalloc code may do it, and o.x costs what p[i].x does.

   Any other use (passed on, returned, stored, printed, compared, shared with a closure), a
   generator's local and a module variable keep the cdata. *)

open Hir

let ffi = "snakehead::ffi::"

(* The runtime function [x] calls and its template arguments: snakehead::ffi::NAME<ARGS> *)
let runtime_call (x : expr) =
  match x.e with
  | Call (Builtin { bk = Runtime; info = { bcall = CFunc n; _ } }, _, _) when String.starts_with ~prefix:ffi n ->
    let k = String.length ffi in
    let n = String.sub n k (String.length n - k) in
    Some (match String.index_opt n '<' with
        | Some i -> (String.sub n 0 i, String.sub n i (String.length n - i))
        | None -> (n, ""))
  | _ -> None

(* Whether [x] gives a struct inside C's memory, and by which function it gives a view of it *)
let struct_read (x : expr) =
  match runtime_call x, Cdata_check.data_of x.ty with
  | Some ("item_cdata", _), Some (Cdata_check.Data (_, { d = Cdef.Rec _; _ })) -> Some "item_view"
  | Some ("field_cdata", _), Some (Cdata_check.Data (_, { d = Cdef.Rec _; _ })) -> Some "member_view"
  | _ -> None

(* The functions that only read their first argument's address (overloaded for a view) *)
let through (x : expr) =
  match runtime_call x with
  | Some (("field" | "field_cdata" | "set_field" | "set_field_pointer"), _) -> true
  | _ -> false

let view_ty () = TClass (Cdata_check.class_for "struct_view" "ffi_struct_view" "snakehead::ffi::StructView" Cdata_check.Buffer)

(* The locals of a body that may be views, by vid *)
let views (params : param list) (body : stmt list) =
  let found = Hashtbl.create 4 and kept = Hashtbl.create 8 in
  let keep (v : var) = Hashtbl.replace kept v.vid () in
  List.iter (fun p -> keep p.pvar) params;
  let rec ex (x : expr) =
    match x.e with
    | Call (_, { e = Local _; _ } :: rest, _) when through x -> List.iter ex rest
    | Local v -> keep v
    | Closure f -> List.iter keep f.captures
    | Comp (b, v) -> keep v; List.iter st b
    | _ -> List.iter ex (children x)
  and st (s : stmt) =
    (match s.s with
     | Assign (v, x) -> if struct_read x <> None && v.vglobal = None && not v.boxed && v.vforward = None then Hashtbl.replace found v.vid () else keep v
     | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> keep v
     | Unpack (vs, _) -> List.iter keep vs
     | With (_, v, _, _, _) -> Option.iter keep v
     | Try (_, hs, _, _) -> List.iter (fun (h : handler) -> Option.iter keep h.hvar) hs
     | Yield (_, v) | YieldFrom (_, v) | Await (_, v) -> Option.iter keep v
     | _ -> ());
    List.iter ex (stmt_exprs s);
    List.iter (List.iter st) (stmt_blocks s) in
  List.iter st body;
  Hashtbl.filter_map_inplace (fun vid () -> if Hashtbl.mem kept vid then None else Some ()) found;
  found

let rewrite (found : (int, unit) Hashtbl.t) (body : stmt list) =
  let ty = view_ty () in
  let made : (int, var) Hashtbl.t = Hashtbl.create 4 in
  let is_view (v : var) = Hashtbl.mem found v.vid in
  let view (v : var) = match Hashtbl.find_opt made v.vid with
    | Some w -> w
    | None -> let w = { v with vty = ty } in Hashtbl.replace made v.vid w; w in
  let as_view name (x : expr) = match x.e, runtime_call x with
    | Call (Builtin b, xs, order), Some (_, targs) ->
      { x with e = Call (Builtin { b with info = { b.info with bcall = CFunc (ffi ^ name ^ targs); balloc = None } }, xs, order); ty }
    | _ -> x in
  let rec ex (x : expr) =
    match x.e with
    | Local v when is_view v -> { x with e = Local (view v); ty }
    | Call (_, ({ e = Local v; _ } :: _), _) when is_view v && through x ->
      let y = Guards.map_children ex block x in
      (* (a store gives back what it was given) *)
      if Cdata_check.is_cdata x.ty && (match runtime_call x with Some (("set_field" | "set_field_pointer"), _) -> true | _ -> false) then { y with ty } else y
    | _ -> Guards.map_children ex block x
  and block b = List.map st b
  and st (s : stmt) =
    let opt = Option.map ex in
    let sd = match s.s with
      | Assign (v, x) when is_view v -> Assign (view v, as_view (Option.get (struct_read x)) (ex x))
      | Assign (v, x) -> Assign (v, ex x)
      | SetField (o, c, f, x) -> SetField (ex o, c, f, ex x)
      | SetIndex (l, i, x) -> SetIndex (ex l, ex i, ex x)
      | AugLocal (v, op, x) -> AugLocal (v, op, ex x)
      | AugField (o, c, f, op, x) -> AugField (ex o, c, f, op, ex x)
      | AugIndex (l, i, op, x) -> AugIndex (ex l, ex i, op, ex x)
      | Unpack (vs, x) -> Unpack (vs, ex x)
      | ExprStmt x -> ExprStmt (ex x)
      | If (c, a, o) -> If (ex c, block a, block o)
      | While (c, b) -> While (ex c, block b)
      | ForRange (v, a, z, k, b) -> ForRange (v, ex a, ex z, k, block b)
      | ForList (v, x, b) -> ForList (v, ex x, block b)
      | ForIter (v, x, b) -> ForIter (v, ex x, block b)
      | Return x -> Return (opt x)
      | Raise (x, c) -> Raise (opt x, c)
      | Try (b, hs, o, f) -> Try (block b, List.map (fun (h : handler) -> { h with hbody = block h.hbody }) hs, block o, block f)
      | With (m, v, en, exi, b) -> With (ex m, v, en, exi, block b)
      | Yield (x, v) -> Yield (ex x, v)
      | YieldFrom (x, v) -> YieldFrom (ex x, v)
      | Await (x, v) -> Await (ex x, v)
      | BaseInit (m, xs, o) -> BaseInit (m, List.map ex xs, o)
      | (Break | Continue | Pass | SuperInit) as d -> d in
    { s with s = sd } in
  block body

let program (p : program) =
  if Cdata_check.any () then begin
    let body params b =
      let found = views params b in
      if Hashtbl.length found = 0 then b else rewrite found b in
    List.iter (fun (f : func) -> if f.generator = None then f.body <- body f.fsig.params f.body) (program_funcs p);
    List.iter (fun (m : meth) -> if m.mbody <> [] then m.mbody <- body m.msig.params m.mbody) (program_meths p)
  end
