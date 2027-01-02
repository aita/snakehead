(* SPDX-License-Identifier: MIT *)
(* Declarations (Decl): a function's signature, from its hints, and what its decorators claim. *)

open Hir
open Context
open Types
open Decl_defaults
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast

let error = Syntax.Diag.error

(* A parameter of [f] of the type [ty], with its default [d] where it has one *)
let make_param ~const menv (f : A.funcdef) (x : A.arg) ty kind (d : A.expr option) =
  (* `[]` in a host's stub, a std::span's `{}`: no list is made (Host_spans) *)
  let empty = match (d, ty) with
    | Some { desc = A.List []; loc }, TUnion ts when !host_stub ->
      Option.map (fun t -> expect_ty loc ~target:ty (mk (ListLit []) t loc)) (List.find_opt (function TList _ -> true | _ -> false) ts)
    | _ -> None in
  if empty <> None then { pname = x.name; pty = ty; pdefault = empty; pvar = new_var x.name ty; pkind = kind } else begin
  Option.iter check_default d;
  let pdefault = Option.map (fun (d : A.expr) -> at_def_time (fun () ->
      Def_defaults.checking := Some (A.to_syntax d);
      Fun.protect ~finally:(fun () -> Def_defaults.checking := None) @@ fun () ->
      match d.desc with
      | A.Name (n, _) when Def_defaults.is_hidden n ->
        (* computed where the def runs: the module's variable that holds it *)
        let held () =
          let v = new_var n ty in
          v.vglobal <- Some !cur_mod; v in
        (match ty with
         | TVar _ when not (Implicit.is_placeholder ty) ->
           error d.loc "a default value computed where the def runs, for parameter %s of %s, whose type is a type parameter, is not supported yet" x.name f.fname
         | _ -> ());
        (* (while types are looked for, the variable's is the default's: Check_inferred.implicit_args) *)
        let v = if Implicit.is_placeholder ty then held () else match Hashtbl.find_opt menv.globals n with
          | Some (GVar v) -> v
          | _ ->
            let v = held () in
            Hashtbl.replace menv.globals n (GVar v);
            v in
        mk (Local v) v.vty d.loc
      | _ ->
      if Implicit.is_placeholder ty then const menv d
      else match ty with
        | TVar n when (match bound_of n with Some (TConstraints _) -> true | _ -> false) ->
          (* a constrained type parameter's default (`b: T = 0`, T: (int, float)): a value of
             each constraint, as mypy checks it; each call converts it to the type it gives T
             (Check_generics.infer_generic) *)
          let x = const menv d in
          let cs = match bound_of n with Some (TConstraints cs) -> cs | _ -> [] in
          List.iter (fun c ->
              if not (assignable ~target:c x.ty || (c = TFloat && x.ty = TInt)) then
                error d.A.loc "expected %s, got %s (the default of a parameter of type %s is a value of each of its constraints)" (ty_name c) (ty_name x.ty) n) cs;
          x
        | _ -> expect_ty d.A.loc ~target:ty (const menv d))) d in
  { pname = x.name; pty = ty; pdefault; pvar = new_var x.name ty; pkind = kind } end

(* [none_params]: a parameter may be of type None (an overload's, which only matches a call:
   the implementation takes it) *)
let plain_signature ~const ?(loc = A.no_loc) ?(none_params = false) menv (f : A.funcdef) ~is_method : signature =
  let a = f.fargs in
  (match a.kwarg with
   | Some _ when dynamic_now () -> ()   (* dynamic code: a dict[str, Any] (below) *)
   | Some k -> error k.aloc "**%s is not supported: name the keyword parameters (after * they can only be passed by keyword)" k.name
   | None -> ());
  (* by position: those before / only so; then *args, then the keyword-only ones. (The first parameters of a function
     without a / that are named __x are so for a type checker, though CPython takes them by keyword.) *)
  let rec by_name = function
    | (x : A.arg) :: rest when a.posonlyargs = [] && not is_method && not (dynamic_now ())
                               && String.starts_with ~prefix:"__" x.name && not (String.ends_with ~suffix:"__" x.name) -> (x, PosOnly) :: by_name rest
    | rest -> List.map (fun x -> (x, Positional)) rest in
  let positional = List.map (fun x -> (x, PosOnly)) a.posonlyargs @ by_name a.args in
  let bound k = is_method && List.exists (fun (d : A.expr) -> A.is_name k d) f.decorators in
  let saved_ann = fctx.self_ann in
  if bound "staticmethod" then fctx.self_ann <- `Static;
  Fun.protect ~finally:(fun () -> fctx.self_ann <- saved_ann) @@ fun () ->
  let positional = if bound "staticmethod" then positional else if bound "classmethod" then (match positional with
      | ({ name = "cls"; _ }, _) :: rest -> rest
      | (x, _) :: _ -> error x.aloc "a class method's first parameter must be cls"
      | [] -> error loc "a class method needs cls") else if is_method then (match positional with
      | ({ name = "self"; _ }, _) :: rest -> rest
      | (x, _) :: _ when f.fname = "__new__" ->   (* (Syntax.New_method has taken those that it can) *)
        if dynamic_now () then
          error x.aloc "__new__ here is not supported yet: only in classes of a module's top without a decorator or an argument of the class statement, whose bases are of the same module"
        else error x.aloc "__new__ is not supported in typed code"
      | (x, _) :: _ -> error x.aloc "a method's first parameter must be self"
      | [] -> error loc "a method needs self") else positional in
  let ndefaults = List.length a.defaults in
  let npos = List.length positional in
  let param_ty i (x : A.arg) =
    let ty = match (x.annotation, fctx.eq_other) with
      | Some { desc = S.Name "object"; _ }, Some c when f.fname = "__eq__" && i = 0 -> TClass c
      | Some { desc = S.Name "object"; _ }, _ when is_method && f.fname = "__ne__" && i = 0 -> TAny   (* the object's, narrowed inside *)
      | Some t, _ ->
        let ty = ann_ty menv t in
        (* an override of object's __eq__ or __ne__ takes object (or Any) as mypy requires (Liskov) *)
        if is_method && (f.fname = "__eq__" || f.fname = "__ne__") && i = 0 && ty <> TAny then
          error x.aloc "Argument 1 of \"%s\" is incompatible with supertype \"object\"; supertype defines the argument type as \"object\" (take other: object and narrow it with isinstance)" f.fname;
        ty
      | None, _ when !Implicit.active -> Implicit.param_placeholder   (* an implicit template (Implicit) *)
      | None, _ -> error x.aloc "parameter %s needs a type annotation" x.name in
    if ty = TNone && not none_params && not (Hashtbl.mem Syntax.Overloads.none_params (!Syntax.Diag.file, x.aloc)) then begin
      if x.annotation <> None && Hashtbl.length Anys.trees > 0 then Anys.suspect := Some (Param_at (!Syntax.Diag.file, x.aloc));
      error x.aloc "a parameter of type None is not supported"
    end;
    ty in
  let make (x : A.arg) ty kind (d : A.expr option) =
    let p = into ?hint:(with_type ty (Option.bind x.annotation (Wider_hints.of_hint !cur_mod))) (match x.annotation with Some a -> written_ann a | None -> false) (fun () -> make_param ~const menv f x ty kind d) in
    note_param p.pvar x; p in
  let params =
    List.mapi (fun i ((x : A.arg), kind) ->
        let d = if i >= npos - ndefaults then Some (List.nth a.defaults (i - (npos - ndefaults))) else None in
        make x (param_ty i x) kind d) positional
  in
  (* *args: T collects the extra positional arguments as a tuple[T, ...] *)
  let vararg = match a.vararg with
    | None -> []
    | Some x -> (
      match x.annotation with
      | Some { desc = S.Subscript ({ desc = S.Name "Unpack"; _ }, _); _ } ->
        error x.aloc "*%s: Unpack[...] is not supported: annotate *%s with the type of each argument" x.name x.name
      | _ -> [ make x (TTupleOf (param_ty npos x)) VarArgs None ]) in
  let kwonly = List.map2 (fun (x : A.arg) d -> make x (param_ty (-1) x) KwOnly d) a.kwonlyargs a.kw_defaults in
  let kwarg = List.map (fun (x : A.arg) -> make x (TDict (TStr, param_ty (-1) x)) KwArgs None) (Option.to_list a.kwarg) in
  (* (a method's `self` or `cls` that a keyword argument could name: for the runtimes, which bind dynamic code's calls;
     as the default of **kwargs, which has none) *)
  let kwarg = match a.posonlyargs, a.args with
    | [], x :: _ when is_method && not (bound "staticmethod") ->
      List.map (fun p -> { p with pdefault = Some (mk (Str x.name) TStr x.aloc) }) kwarg
    | _ -> kwarg in
  let params = params @ vararg @ kwonly @ kwarg in
  if dynamic_now () then List.iter (fun p -> Hashtbl.replace dynamic_params p.pvar.vid ()) params;
  note_ret f;
  let ret =
    match f.returns with
    | Some r when is_never menv r ->
      let rec returns (s : A.stmt) = match s.s with
        | A.Return _ -> error s.sloc "Return statement in function which does not return"
        | A.FunctionDef _ | A.ClassDef _ -> ()
        | _ -> List.iter (List.iter returns) (W.blocks s) in
      if not (dynamic_now ()) then List.iter returns f.body;
      Hashtbl.replace never_returns (!Hir.cur_mod, f.fname, loc) (); TNone
    (* a generator's `-> Iterable[T]`: an Iterator[T], which next() does not take (Check_tools.iterable_only) *)
    | Some { desc = S.Subscript ({ desc = S.Name "Iterable"; _ }, t); _ }
      when Hashtbl.find_opt menv.globals "Iterable" = Some (GTyping "Iterable") && (not (dynamic_now ())) && (not f.is_async) && W.contains_yield f.body ->
      Hashtbl.replace iterable_results (!Hir.cur_mod, f.fname, loc) ();
      TIter (ann_ty menv t)
    | Some r -> (match type_is_of menv r with Some t -> type_is_result menv ~is_method loc f t | None -> ann_ty menv r)
    | None when !Implicit.active -> TVar "?ret"
    | None -> error loc "function %s needs a return annotation" f.fname
  in
  { params; ret }

(* A function's or method's signature (a method's without self): its parameters with their
   defaults ([const]: a constant expression's value) and its result. A generic one's type
   parameters must each appear in a parameter's type. *)
let signature ~const ?(loc = A.no_loc) ?none_params menv (f : A.funcdef) ~is_method : signature =
  match f.type_params with
  | [] -> plain_signature ~const ~loc ?none_params menv f ~is_method
  | tps ->
    let names = List.map (fun (t : A.type_param) -> t.tname) tps in
    let saved = fctx.type_vars and saved_b = fctx.type_bounds in
    fctx.type_vars <- names @ saved;
    fctx.type_bounds <- type_param_bounds menv tps @ saved_b;
    let s = Fun.protect ~finally:(fun () -> fctx.type_vars <- saved; fctx.type_bounds <- saved_b) (fun () -> plain_signature ~const ~loc ?none_params menv f ~is_method) in
    let constrained n = match List.assoc_opt n (type_param_bounds menv tps) with Some (TConstraints _) -> true | _ -> false in
    List.iter (fun p ->
        match p.pdefault with
        | Some { e = (None_ | ToUnion (_, { e = None_; _ })); _ } -> ()   (* None (of `T | None`): typed at each call (Check_generics.infer_generic) *)
        | Some _ when (match p.pty with TVar n -> constrained n | _ -> false) -> ()   (* a value of each constraint (plain_signature), converted at each call *)
        | Some _ when has_type_var p.pty ->
          error loc "a default value for %s, whose type has a type parameter, is not supported yet (None is)" p.pname
        | _ -> ()) s.params;
    (* each must be inferred from the arguments: the C++ call names them all *)
    List.iter (fun (t : A.type_param) ->
        if not (List.exists (fun p -> mentions_var t.tname p.pty) s.params) then
          error t.tloc "%s appears in no parameter type, so a call could not infer it" t.tname) tps;
    s

(* What an async def yields to the task running it: the host awaitable it waits on
   (snakehead::Awaitable, SPEC.md 9.4 C6). *)
let awaitable_cls = builtin_class "Awaitable" None

(* A function with a yield is a generator, of the element type its annotation gives; an
   async def is a coroutine, which yields what it waits on and returns its annotated result
   (its call gives a Coroutine[None, None, T]). *)
let generator_of loc (f : A.funcdef) (fsig : signature) =
  if f.is_async then begin
    if W.contains_yield f.body then error loc "async generators (yield in an async def) are not supported";
    ({ fsig with ret = TCoro fsig.ret }, Some (TClass awaitable_cls))
  end
  else if W.contains_yield f.body then
    match fsig.ret with
    | TVar "?ret" -> (fsig, Some (TVar "?yield"))
    | TIter t | TGen (t, _, _) -> (fsig, Some t)
    | _ -> error loc "a generator must be annotated -> Iterator[T] or Generator[Y, S, R]"
  else (fsig, None)

(* The decorators a function or method may carry besides those of its kind: the claims @noalloc
   and @noraise (from snakehead.pragma import noalloc, noraise; SPEC.md 4.5), checked by the effects pass,
   not run at import time, and typing's @final and @override, checked as mypy checks them
   (Decl.overrides). *)
let claim_names = [ "noalloc"; "noraise"; "final"; "override" ]

let is_claim (d : A.expr) = match d.desc with A.Name (n, _) -> List.mem n claim_names | _ -> false

(* What the decorators [ds] of a function or method ([what]) claim: (@noalloc, @noraise, @final,
   @override), each by its place. Each needs its import; any other decorator is refused. *)
type claims = { c_noalloc : loc option; c_noraise : loc option; c_final : loc option; c_override : loc option }

let claims_of menv what (ds : A.expr list) =
  List.fold_left (fun c (d : A.expr) ->
      match d.desc with
      | A.Name (n, _) when List.mem n claim_names ->
        let from = if n = "final" || n = "override" then "typing" else "snakehead.pragma" in
        if Hashtbl.find_opt menv.globals n <> Some (GTyping n) then error d.loc "@%s needs `from %s import %s`" n from n;
        let again = function Some _ -> error d.loc "@%s twice" n | None -> Some d.loc in
        (match n with
         | "noalloc" -> { c with c_noalloc = again c.c_noalloc }
         | "noraise" -> { c with c_noraise = again c.c_noraise }
         | "final" -> { c with c_final = again c.c_final }
         | _ -> { c with c_override = again c.c_override })
      | _ -> error d.loc "%s decorators other than @noalloc, @noraise, @final and @override are not supported yet" what)
    { c_noalloc = None; c_noraise = None; c_final = None; c_override = None } ds

(* The methods claimed @final and @override, and the classes claimed @final, by Stdmods.abstract_key
   (a class by its key with an empty method name), for Decl.overrides. *)
let final_methods : (string, unit) Hashtbl.t = Hashtbl.create 8
let override_methods : (string, unit) Hashtbl.t = Hashtbl.create 8
let final_classes : (string, unit) Hashtbl.t = Hashtbl.create 8
