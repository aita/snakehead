(* SPDX-License-Identifier: MIT *)
(* What typed code gets of a module in python mode (SPEC.md 3.2, "Between the modes").

   A hint there is a comment (Syntax.Plain_hints): the function gives what it gives. Typed code that calls it goes by the hint all the same,

       lib.py (python):  def count(n) -> int: ...         typed code:  lib.count(3) + 1     -->     <int>(lib.count(3)) + 1

   so the value is tested as it comes back, a TypeError where it is of another type. A name without a hint gives an Any, as before. The test is one
   expression of the HIR (Types.dyn_to), so both back ends have it. *)
open Hir
open Types
module A = Syntax.Ast

(* The hint that the value [x] has in its module of dynamic code, with that module. [named]: what it is of, where x is found by name as the program runs *)
let hint_of ?named (x : expr) =
  let hint md n = Option.bind (Hashtbl.find_opt mod_files md) (fun file -> Option.map (fun h -> (md, file, h)) (Hashtbl.find_opt Syntax.Plain_hints.shown (file, n))) in
  let member (c : cls) n = hint c.cmod (c.cname ^ "." ^ n) in
  let rec owner has (c : cls) = if has (generic_of c) then Some (generic_of c) else Option.bind c.base (owner has) in
  let field (c : cls) n = owner (fun k -> List.exists (fun (g : field) -> g.fname = n) k.fields) c in
  match x.e with
  | _ when named <> None ->
    let c, n = Option.get named in
    let meth = owner (fun k -> List.exists (fun (m : meth) -> shown_own m.mname = n) k.methods) c in
    Option.bind (match meth with Some _ -> meth | None -> field c n) (fun o -> member o n)
  | Call (Func f, _, _) -> hint f.fmod f.name
  | Call (Method m, _, _) -> member m.mcls m.mname
  | Field (_, c, f) -> member (Option.value (field c f.fname) ~default:c) f.fname
  | Local { vglobal = Some m; vname; _ } ->
    Option.bind (hint m vname) (fun (_, file, _ as h) -> if Hashtbl.mem Syntax.Plain_hints.functions (file, vname) then None else Some h)
  | _ -> None

(* Its type, by the names of that module and, for one that only its hints read, of the module it is from. None: one that says nothing here
   (a type parameter's, one that cannot be made) *)
let type_of (md, file, (h : A.expr)) =
  match Hashtbl.find_opt Context.pctx.module_globals md with
  | None -> None
  | Some own ->
    let globals = Hashtbl.copy own in
    Hashtbl.iter (fun (f, n) (src, x) ->
        if f = file && not (Hashtbl.mem globals n) then
          Option.iter (fun g -> Option.iter (Hashtbl.replace globals n) (Hashtbl.find_opt g x)) (Hashtbl.find_opt Context.pctx.module_globals src)) Syntax.Plain_hints.origins;
    match Syntax.Diag.quietly (fun () -> ann_ty { globals } h) with
    | t when has_type_var t || t = TAny -> None
    | t -> Some t
    | exception (Syntax.Diag.Error _ | Failure _ | Not_found) -> None

(* What the hints of a function [f] of dynamic code say that it takes and gives, where they say all of it *)
let signature (f : func) =
  match Hashtbl.find_opt mod_files f.fmod with
  | None -> None
  | Some file ->
    match Hashtbl.find_opt Syntax.Plain_hints.shown_params (file, f.name), Hashtbl.find_opt Syntax.Plain_hints.shown (file, f.name) with
    | Some ps, Some r ->
      let ts = List.filter_map (fun h -> type_of (f.fmod, file, h)) ps in
      if List.compare_lengths ts ps <> 0 then None else Option.map (fun r -> (ts, r)) (type_of (f.fmod, file, r))
    | _ -> None

(* [x] in an Any, for the test. One whose type cannot be in one (a list[int | None]) is an Any in its module from the next load on: the name to
   blame is that of the value there, and the error's place is here *)
let boxed loc (x : expr) =
  let file md = Hashtbl.find_opt mod_files md in
  let blamed = match x.e with
    | Call (Func f, _, _) -> Option.map (fun d -> Anys.Result_at (d, f.floc_)) (file f.fmod)
    | Call (Method m, _, _) -> Option.map (fun d -> Anys.Result_at (d, m.mloc)) (file m.mcls.cmod)
    | Field (_, _, f) -> Some (Anys.Attr f.fname)
    | Local { vglobal = Some md; vname; _ } -> Option.map (fun d -> Anys.Name_at (d, vname)) (file md)
    | _ -> None in
  if x.ty <> TAny && unboxable x.ty <> None && blamed <> None then Anys.suspect := blamed;
  to_any loc x

(* [x], as typed code has it. [alone]: a call whose None is its value *)
let value ?named ~(alone : expr -> expr) loc (x : expr) =
  match Option.bind (hint_of ?named x) type_of with
  | None -> x
  | Some t when equal_ty t x.ty || t = TNone -> x
  | Some t when x.ty <> TAny && x.ty <> TNone && assignable ~target:t x.ty -> expect_ty loc ~target:t x
  | Some t when dyn_reads_as t -> dyn_to loc ~target:t (boxed loc (if x.ty = TNone then alone x else x))
  | Some _ -> x
