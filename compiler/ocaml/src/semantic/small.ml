(* SPDX-License-Identifier: MIT *)
(* The functions of the program the C++ compiler is told to inline (SNK_SMALL, check.hpp, in an
   optimised build with clang). Its inliner counts what a call would add, the slow paths out of
   line too (a big int's operation, an index out of range, a RecursionError), which are most of a
   small function's code and nearly never run: a function that draws a number or reads a tile was
   over its limit for them alone. So the compiler decides, on the program: a function is small
   when its body has at most [limit] expressions and statements, those of the small functions it
   calls counted in it (which bounds what a chain of them adds), and it has no loop, no guard and
   does not call itself. *)
open Hir

let limit = 48

let sizes : (string, int option) Hashtbl.t = Hashtbl.create 64
let reset () = Hashtbl.reset sizes

exception Large

(* a call that stays a call: its arguments, the test after it *)
let call_size = 4

let generic_func (f : func) = f.fast.type_params <> []
let generic_meth (m : meth) = m.mast.type_params <> [] || m.mcls.tparams <> []

(* [generic]: of a generic function or method. In code that is not, a call of one counts as a call: whether such code is
   small does not depend on the generic code it calls *)
let rec body_size ~generic key recursive body : int option =
  match Hashtbl.find_opt sizes key with
  | Some r -> r
  | None ->
    Hashtbl.replace sizes key None;   (* (nothing calls itself here; were it to, it would be large) *)
    let n = ref 0 in
    let add k = n := !n + k; if !n > limit then raise Large in
    let callee is_generic = function Some k when generic || not is_generic -> add k | _ -> add call_size in
    let rec e (x : expr) =
      add 1;
      (match x.e with
       | Comp (b, v) when taken_in v -> List.iter s b   (* (as the function it was) *)
       | Comp _ | Closure _ -> raise Large
       | Call ((Func f | Generic (f, _)), _, _) -> callee (generic_func f) (func_size_ f)
       | Call ((Method m | GenericMethod (m, _) | Super m), _, _) | Operator (_, _, m, _, _) -> callee (generic_meth m) (meth_size_ m)
       | Call _ | CallValue _ -> add call_size
       | _ -> ());
      List.iter e (children x)
    and s (x : stmt) =
      add 1;
      (match x.s with
       | Raise (Some { e = Call (Builtin { bk = Runtime; _ }, [], _); _ }, _) -> add call_size
       | While _ | ForRange _ | ForList _ | ForIter _ | Try _ | With _ | Yield _ | YieldFrom _ | Await _ | Raise _ -> raise Large
       | _ -> ());
      List.iter e (stmt_exprs x);
      List.iter (List.iter s) (stmt_blocks x) in
    let r = match if recursive then raise Large else List.iter s body with () -> Some !n | exception Large -> None in
    Hashtbl.replace sizes key r;
    r

and func_size_ (f : func) =
  if f.extern <> None || Names.is_hidden f.name (* a module's top: run once *) || f.generator <> None then None
  else body_size ~generic:(generic_func f) (func_key f) (Effects.is_recursive_func f) f.body

and meth_size_ (m : meth) =
  if m.mhost <> None || m.mvirtual then None
  else body_size ~generic:(generic_meth m) (meth_key m) (Effects.is_recursive_meth m) m.mbody

(* A function so small that its body stands in the module's header (or interface), where the other modules' calls take it
   in too: about what a call and the test after it cost. It calls only functions of its own module, so that the header
   names no other module for it. *)
let header_limit = 24
let in_header_ (f : func) =
  let rec size (x : expr) = (match x.e with Call _ -> call_size | _ -> 1) + List.fold_left (fun n x -> n + size x) 0 (children x) in
  let rec own (x : expr) =
    (match x.e with
     | Call ((Func g | Generic (g, _)), _, _) -> g.fmod = f.fmod
     | Call (Builtin _, _, _) -> true
     | Call _ | CallValue _ | Operator _ | FuncRef _ | GenericRef _ | BoundMethod _ -> false
     | _ -> true)
    && List.for_all own (children x) in
  f.fast.type_params = [] && func_size_ f <> None
  && List.fold_left (fun n x -> n + size x) 0 (block_exprs f.body) <= header_limit
  && List.for_all own (block_exprs f.body)
let in_header (f : func) =
  let r = in_header_ f in
  Facts.note "small" (Effects.fact_func_key f ^ " in the header") (fun () -> Effects.fact_bool r); r

(* What the lowering reads: a whole-program fact, as it counts the callees *)
let func_size (f : func) =
  let r = func_size_ f in
  Facts.note "small" (Effects.fact_func_key f) (fun () -> Effects.fact_bool (r <> None)); r
let meth_size (m : meth) =
  let r = meth_size_ m in
  Facts.note "small" (meth_key m) (fun () -> Effects.fact_bool (r <> None)); r
