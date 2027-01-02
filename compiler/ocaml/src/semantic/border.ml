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
  | Call ((Func f | Generic (f, _)), _, _) -> hint f.fmod f.name
  | Call ((Method m | GenericMethod (m, _)), _, _) -> member m.mcls m.mname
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

(* Whether [x] is what a function, a field or a variable without a hint gives in a user's module of dynamic code: an Any for typed code, as the type that was
   found for it depends on the rest of the program. (Those that no Any holds keep their type: a function, an iterator, an object of a generic class) *)
let unhinted (x : expr) =
  let of_ md = not (Stdmods.is_std_module md) && (match Hashtbl.find_opt mod_files md with Some f -> Hashtbl.mem Syntax.Plain_hints.files f | None -> false) in
  let held = for_dynamic (fun () -> match x.ty with
      | TAny | TNone | TClass { cbuiltin = true; _ } | TType _ -> false
      | TList _ | TDict _ | TSet _ | TFrozenSet _ -> by_reference x
      | t -> unboxable t = None) in
  held && (match x.e with
      | Call ((Func f | Generic (f, _)), _, _) -> of_ f.fmod
      | Call ((Method m | GenericMethod (m, _)), _, _) -> of_ m.mcls.cmod
      | Field (_, c, _) -> of_ c.cmod && not c.dataclass && not (is_namedtuple c) && c.tparams = [] && c.targs = []
      | Local { vglobal = Some m; _ } -> of_ m
      | _ -> false)

(* The arguments that typed code gives a function of dynamic code go there as they are, an int for a hint of float too. What the hints refuse is a compile
   error here, as mypy has it *)
let arguments (x : expr) =
  let check md key (params : param list) xs =
    match Hashtbl.find_opt mod_files md with
    | Some file when not (Stdmods.is_std_module md) && List.compare_lengths params xs = 0 ->
      (match Hashtbl.find_opt Syntax.Plain_hints.shown_args (file, key) with
       | None | Some [] -> ()
       | Some hints ->
         List.iter2 (fun (p : param) (x : expr) ->
             let given = match x.e with Call (Builtin { bk = AnyBox | Dyn ("reflist" | "boxlist"); _ }, [ y ], _) -> y | _ -> x in
             let left_out = match p.pdefault with Some d -> d == x | None -> false in
             match if left_out || given.ty = TNone && p.pdefault <> None || mentions_any given.ty then None else List.assoc_opt p.pname hints with
             | None -> ()
             | Some h ->
               match type_of (md, file, h) with
               | None | Some (TFunc _ | TOptional (TFunc _)) -> ()
               | Some t ->
                 let takes (y : expr) = equal_ty t y.ty || (match Syntax.Diag.quietly (fun () -> ignore (expect_ty y.loc ~target:t y)) with () -> true | exception Syntax.Diag.Error _ -> false) in
                 if not (takes given || given.ty = TBool && takes { given with ty = TInt }) then
                   error x.loc "expected %s, got %s: the hint of %s in %s" (ty_name t) (ty_name given.ty) p.pname (Option.value (Hashtbl.find_opt mod_pynames md) ~default:md))
           params xs)
    | _ -> () in
  match x.e with
  | Call ((Func f | Generic (f, _)), xs, _) -> check f.fmod f.name f.fsig.params xs
  | Call ((Method m | GenericMethod (m, _)), _ :: xs, _) -> check m.mcls.cmod (m.mcls.cname ^ "." ^ shown_own m.mname) m.msig.params xs
  | Call (Ctor (c, _), xs, _) ->
    let rec init (c : cls) = match List.find_opt (fun (m : meth) -> m.mname = "__init__") (generic_of c).methods with
      | Some m -> Some m
      | None -> Option.bind c.base init in
    Option.iter (fun (m : meth) -> check m.mcls.cmod (m.mcls.cname ^ ".__init__") m.msig.params xs) (init c)
  | _ -> ()

(* [x], as typed code has it. [alone]: a call whose None is its value *)
let value ?named ~(alone : expr -> expr) loc (x : expr) =
  match Option.bind (hint_of ?named x) type_of with
  | None when named = None && hint_of x = None && unhinted x -> for_dynamic (fun () -> to_any loc x)
  | None -> x
  | Some t when equal_ty t x.ty || t = TNone -> x
  | Some t when x.ty <> TAny && x.ty <> TNone && assignable ~target:t x.ty -> expect_ty loc ~target:t x
  | Some t when dyn_reads_as t -> dyn_to loc ~target:t (boxed loc (if x.ty = TNone then alone x else x))
  | Some _ -> x
