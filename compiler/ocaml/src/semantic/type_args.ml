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

let by_name : (string, cls) Hashtbl.t = Hashtbl.create 64   (* the same *)

let note (tys : ty list) =
  let add (c : cls) = if not (List.memq c (Hashtbl.find_all by_name c.cname)) then (Hashtbl.add by_name c.cname c; classes := c :: !classes) in
  List.iter (fun t -> List.iter add (classes_in_ty [] t)) tys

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

let reset () =
  classes := []; Hashtbl.reset by_name; compared := false; in_repr := None; showing := []; printed := []
