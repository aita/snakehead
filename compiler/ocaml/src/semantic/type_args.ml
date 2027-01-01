(* SPDX-License-Identifier: MIT *)
(* What generic code does with values whose type is a type parameter, where the runtime may run
   methods of the class the parameter stands for: `x in xs`, xs.index(x), xs.count(x),
   xs.remove(x) and == on a list[T] run its __eq__, and a generic class's __repr__ that shows a
   list[T] runs its __repr__. A generic body is checked once, whatever its parameters stand
   for, so what depends on that is kept here for the whole program: the effects read which
   classes a T may be, and Passes checks each instance. Lifetime: one program (Front). *)

module A = Syntax.Ast
open Hir

(* The program's classes given as type arguments, or inside one (Box[P], first(ps)). *)
let classes : cls list ref = ref []

let note (tys : ty list) =
  let add c = if not (List.memq c !classes) then classes := c :: !classes in
  List.iter (fun t -> List.iter add (classes_in_ty [] t)) tys

(* The type parameters, by name, whose values dynamic code makes Anys of (Types.param_any), and what each name stands for. *)
let boxed : (string * (string * A.loc)) list ref = ref []
let box loc n = if not (List.mem_assoc n !boxed) then boxed := (n, (!Syntax.Diag.file, loc)) :: !boxed
let given : (string * ty) list ref = ref []
let give names tys = List.iter2 (fun n t -> if not (List.exists (fun (m, u) -> m = n && equal_ty t u) !given) then given := (n, t) :: !given) names tys
(* ... and those a `T | None` is read as, None being an error (Types.expect_ty): none may stand for a type that holds None itself *)
let unwrapped : (string * (string * A.loc)) list ref = ref []
let unwrap loc n = if not (List.mem_assoc n !unwrapped) then unwrapped := (n, (!Syntax.Diag.file, loc)) :: !unwrapped
(* ... through the parameters that stand for it in turn (`_Node[K, V]` in a `_RedBlackTree[K, V]`) *)
let stands_for n =
  let rec go seen = function
    | [] -> []
    | n :: rest when List.mem n seen -> go seen rest
    | n :: rest ->
      let tys = List.filter_map (fun (m, t) -> if m = n then Some t else None) !given in
      List.filter (function TVar _ -> false | _ -> true) tys
      @ go (n :: seen) (List.filter_map (function TVar m -> Some m | _ -> None) tys @ rest) in
  go [] [ n ]

(* Whether some generic code compares values of a type parameter by their __eq__. *)
let compared = ref false

(* The class whose __repr__ is being checked, when it is generic: there a value of its type
   parameters may be shown. *)
let in_repr : cls option ref = ref None

let within_repr (c : cls) name f =
  let saved = !in_repr in
  in_repr := if name = "__repr__" && c.tparams <> [] then Some (generic_of c) else None;
  Fun.protect ~finally:(fun () -> in_repr := saved) f

(* The generic classes whose __repr__ shows values of their type parameters. *)
let showing : cls list ref = ref []

let show () =
  match !in_repr with
  | Some c -> if not (List.memq c !showing) then showing := c :: !showing; true
  | None -> false

(* Where an object with a __repr__ of its class's own is printed: the module, the place and the class
   (Passes finds the instances of generic classes whose __repr__ that may run). *)
let printed : (string * A.loc * cls) list ref = ref []

let print loc (c : cls) = printed := (!cur_mod, loc, c) :: !printed

(* The type parameters that the inference gave a function (Infer.apply), by the function's place, which is no written one's *)
let inferred : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 8

let reset () =
  boxed := []; unwrapped := []; given := [];
  classes := []; compared := false; in_repr := None; showing := []; printed := []
