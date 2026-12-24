(* SPDX-License-Identifier: MIT *)
(* A host function's `T | list[T]` and *args parameters, a std::span<const T> in its C++
   (docs/hosts.md): how a call's arguments are given to them. The values a call writes out are the
   items of an array in the caller's C++ frame, evaluated in the call's own order as any arguments:
   neither the tuple of *args nor a list written there is made. What the restrictions ask (Cpp_shape),
   the effects count (Effects) and the lowering writes (Lexpr) is the same list of expressions. *)

open Hir

(* The type of the items of a span parameter; None for another parameter. *)
let item (p : param) =
  match (p.pkind, p.pty) with
  | VarArgs, TTupleOf t -> Some t
  | _, TUnion [ TList t; u ] when equal_ty t u -> Some t
  | _, TUnion [ u; TList t ] when equal_ty t u -> Some t
  | _ -> None

(* The parameters of a host's callee that has span parameters, with how many arguments come before
   them (a method's object). *)
let params (callee : callee) =
  let spans before ps = if List.exists (fun p -> item p <> None) ps then Some (before, ps) else None in
  match callee with
  | Func { extern = Some _; fsig; _ } -> spans 0 fsig.params
  | Method { mhost = Some _; msig; _ } | Super { mhost = Some _; msig; _ } -> spans 1 msig.params
  (* (a script class without an __init__ takes the host class's constructor over) *)
  | Ctor (c, _) -> (
    match find_method c "__init__" with Some { mhost = Some _; msig; _ } -> spans 0 msig.params | _ -> None)
  | _ -> None

(* An argument of a span parameter: its items written out (and which are spread, `*xs`), or a value
   whose items are known when it runs (a list, a *args tuple, a union of the two members) *)
type arg = Items of (expr * bool) list | Whole of expr

let arg (x : expr) =
  match x.e with
  | Pack items -> Items items
  | ToUnion (_, { e = ListLit xs; _ }) -> Items (List.map (fun x -> (x, false)) xs)
  | ToUnion (_, ({ ty = TList _; _ } as xs)) -> Whole xs
  | ToUnion (_, one) -> Items [ (one, false) ]
  | _ -> Whole x

(* What an argument becomes among the arguments as they are evaluated: itself (the place of it), or
   a span of the values at some places *)
type place = At of int | Span of ty * (int * bool) list | Value of ty * int

(* The arguments of a call and their order of evaluation, each span argument's items in its place;
   and where each argument is among them. None: the call has no span parameter. *)
let flatten callee (args : expr list) order =
  match params callee with
  | None -> None
  | Some (before, ps) ->
    let flat = ref [] and n = ref 0 in
    let push x = flat := x :: !flat; incr n; !n - 1 in
    let places = List.mapi (fun i x ->
        match if i < before then None else item (List.nth ps (i - before)) with
        | None -> At (push x)
        | Some t -> (
          match arg x with
          | Whole y -> Value (t, push y)
          | Items items -> Span (t, List.map (fun (y, spread) -> let k = push y in (k, spread)) items))) args in
    let of_place = function At k | Value (_, k) -> [ k ] | Span (_, ks) -> List.map fst ks in
    Some (List.rev !flat, List.concat_map (fun i -> of_place (List.nth places i)) order, places)

(* The expressions of a call's arguments that run: for the passes that ask of each *)
let evaluated callee args =
  match flatten callee args [] with Some (flat, _, _) -> flat | None -> args

(* -- the VM, which gives every span parameter a list -- *)

(* the type the VM's glue reads the parameter as *)
let wire (p : param) = match item p with Some t -> { p with pty = TList t; pkind = Positional } | None -> p

let as_lists callee (args : expr list) =
  match params callee with
  | None -> args
  | Some (before, ps) ->
    List.mapi (fun i (x : expr) ->
        match if i < before then None else item (List.nth ps (i - before)) with
        | None -> x
        | Some t -> (
          let list e = { x with e; ty = TList t } in
          match x.e with
          | Pack _ -> x
          | ToUnion (_, ({ ty = TList _; _ } as xs)) -> xs
          | ToUnion (_, one) -> list (ListLit [ one ])
          | _ -> (
            match x.ty with
            | TUnion ts ->
              (* which it holds is known when it runs: held, then the list, or a list of the one *)
              let at p = Option.get (List.find_index p ts) in
              let i = at (function TList _ -> true | _ -> false) in
              let held = Context.new_var (Context.Hidden.taken x.loc) x.ty and res = Context.new_var (Context.Hidden.taken_items x.loc) (TList t) in
              let v = { x with e = Local held } in
              let is_list = { x with e = IsInstance (v, i); ty = TBool } in
              let one = { x with e = UnionGet (v, at (equal_ty t)); ty = t } in
              let value = { x with e = IfExp (is_list, list (UnionGet (v, i)), list (ListLit [ one ])); ty = TList t } in
              list (Comp ([ Guards.mk_stmt (Assign (held, x)) x.loc; Guards.mk_stmt (Assign (res, value)) x.loc ], res))
            | _ -> x))) args
