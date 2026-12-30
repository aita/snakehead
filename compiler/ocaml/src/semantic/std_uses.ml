(* SPDX-License-Identifier: MIT *)
(* The standard modules' functions and classes that a module taken with exceptions (Anys) has as typed code has them, where
   the checked program gives them an Any, or makes an Any of an object of theirs: there they are dynamic code's from
   the next load on (Syntax.Twins). An error of the checker's asks for the same by itself (Anys.std_error); what passes the
   checker with an Any in it would convert the Any to the type that typed code has there, a TypeError where CPython's
   function takes anything.

   A function that gives nothing of its own (heapq.heappush) is asked for at its place; a class, whose objects are one class
   for all of the program, by its module. *)

open Hir

module A = Syntax.Ast
module T = Syntax.Twins

(* The standard module of [among] that a C++ module is, or is a part of *)
let module_in among m =
  List.find_opt (fun n -> m = n || m = n ^ "_" || String.starts_with ~prefix:(n ^ ".") m) among

(* The one of [by_module] that a class is of, or a class above it *)
let rec class_module_in (c : cls) =
  match module_in T.by_module (generic_of c).cmod with
  | Some _ as m -> m
  | None -> Option.bind c.base class_module_in

(* The modules that a type names a class of *)
let rec named (t : ty) = match t with
  | TClass c -> Option.to_list (class_module_in c) @ List.concat_map named c.targs
  | TList t | TSet t | TFrozenSet t | TTupleOf t | TOptional t | TMaybe t | TIter t | TCoro t | TJob t -> named t
  | TGen (a, b, c) -> List.concat_map named [ a; b; c ]
  | TDict (a, b) | TDictView (_, a, b) -> named a @ named b
  | TTuple ts | TUnion ts -> List.concat_map named ts
  | TFunc (ps, r) -> List.concat_map named (r :: ps)
  | _ -> []

(* ... with an Any in it *)
let rec of_anys (t : ty) = match t with
  | TClass c when List.exists Types.mentions_any c.targs -> named t
  | TClass c -> List.concat_map of_anys c.targs
  | TList t | TSet t | TFrozenSet t | TTupleOf t | TOptional t | TMaybe t | TIter t | TCoro t | TJob t -> of_anys t
  | TGen (a, b, c) -> List.concat_map of_anys [ a; b; c ]
  | TDict (a, b) | TDictView (_, a, b) -> of_anys a @ of_anys b
  | TTuple ts | TUnion ts -> List.concat_map of_anys ts
  | TFunc (ps, r) -> List.concat_map of_anys (r :: ps)
  | _ -> []

(* Whether an argument is an Any, holds one, or was one and is converted for the call *)
let rec from_any (x : expr) =
  Types.mentions_any x.ty
  || match x.e with
  | Call (Builtin { bk = DynTo _; _ }, _, _) -> true
  | TupleLit xs | ListLit xs -> List.exists from_any xs
  | Pack xs -> List.exists (fun (x, _) -> from_any x) xs
  | ToUnion (_, x) | WidenUnion x | Widen x | ToFloat x | UnionGet (x, _) | UnionCast x | NotNone (x, _) -> from_any x
  | IfExp (_, a, b) -> from_any a || from_any b
  | _ -> false

(* A value that is the same as an Any: no list, dict or tuple, whose items typed code has of one type and dynamic code
   may give another *)
let rec plain = function
  | TInt | TFloat | TBool | TStr | TBytes | TNone | TAny | TEnum _ | TFixed _ | TLiteral _ -> true
  | TOptional t | TMaybe t -> plain t
  | TUnion ts -> List.for_all plain ts
  | TClass c -> c.targs = []
  | _ -> false

(* The calls whose result an expression gives as it is *)
let rec results (x : expr) = match x.e with
  | Call ((Func _ | Generic _ | Method _ | GenericMethod _ | Super _), _, _) -> [ x ]
  | IfExp (_, a, b) -> results a @ results b
  | ToUnion (_, x) | WidenUnion x | Widen x | UnionGet (x, _) | UnionCast x | NotNone (x, _) -> results x
  | Comp (b, _) -> (match List.rev b with { s = Assign (_, v); _ } :: _ -> results v | _ -> [])
  | _ -> []

let expression path (x : expr) =
  let at (l : A.loc) = (path, Anys.at (A.written_there l)) in
  let whole for_ m = ignore (Anys.std_other ~for_ (at x.loc) m) in
  let other for_ (x : expr) fmod =
    match module_in T.by_place fmod with
    | Some m -> if Hashtbl.mem Anys.std_uses (at x.loc) then ignore (Anys.std_other ~for_ (at x.loc) m)
    | None -> Option.iter (whole for_) (module_in T.by_module fmod) in
  let calls fmod args =
    if List.exists from_any args || Types.mentions_any x.ty then other "it is given an Any" x fmod in
  (* (a list that a function gives, made an Any: dynamic code's holds anything) *)
  let boxed (a : expr) =
    List.iter (whole "an object is an Any") (named a.ty);
    List.iter (fun (y : expr) -> if not (plain y.ty) then match y.e with
        | Call ((Func f | Generic (f, _)), _, _) -> other "what it gives is an Any" y f.fmod
        | Call ((Method m | GenericMethod (m, _) | Super m), _, _) -> Option.iter (whole "what its method gives is an Any") (class_module_in m.mcls)
        | _ -> ()) (results a) in
  List.iter (whole "one of Anys") (of_anys x.ty);
  match x.e with
  | Call ((Func f | Generic (f, _)), args, _) -> calls f.fmod args
  | Call ((Method m | GenericMethod (m, _) | Super m), args, _) ->
    if List.exists from_any (List.drop 1 args) then Option.iter (whole "its method is given an Any") (class_module_in m.mcls)
  | Operator (_, _, m, a, b) ->
    let args = [ a; b ] in
    if List.exists from_any args then Option.iter (whole "its method is given an Any") (class_module_in m.mcls)
  | Call (Ctor (c, _), args, _) -> if List.exists from_any args then Option.iter (whole "it is made of an Any") (class_module_in c)
  | Call (Builtin { bk = AnyBox | Dyn _ | Reflect _; _ }, args, _) -> List.iter boxed args
  | Call (Builtin { bk = DynTo (t, _) | AnyIs t | AnyGet t | Narrow t; _ }, _, _) -> List.iter (whole "an Any is asked for its class") (named t)
  | _ -> ()

let check (modules : module_ list) =
  if Hashtbl.length Anys.std_uses > 0 then
    List.iter (fun (m : module_) ->
        let path = Hashtbl.fold (fun path (d, _) found -> if Hashtbl.find_opt mod_files m.mod_name = Some d then Some path else found) Anys.trees None in
        match path with
        | Some path when Hashtbl.mem Types.mixed_mods m.mod_name ->
          let body b = Ordered_args.iter_all (expression path) b in
          List.iter (function
              | IFunc f -> body f.body
              | IClass c -> List.iter (fun (me : meth) -> body me.mbody) c.methods
              | IConst k -> iter_expr (expression path) k.kvalue
              | IEnum _ -> ()) m.items;
          Option.iter (fun (f : func) -> body f.body) m.main;
          List.iter (fun ((f : func), _) -> body f.body) m.closures;
          List.iter (fun ((f : func), _) -> body f.body) m.method_closures
        | _ -> ()) modules
