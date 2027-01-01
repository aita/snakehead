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

(* A type parameter: the module, the name and the place of its class or function, as many have the name T. [None] as the place: one met
   where the code being checked is of no class or function that has it, which may be any of the name *)
type key = string * string * A.loc option
let key md (p : A.type_param) : key = (md, p.tname, Some p.tloc)
(* ... that [n] is in the code being checked *)
let here n : key = match List.find_opt (fun (p : A.type_param) -> p.tname = n) Context.fctx.type_params with
  | Some p -> key !cur_mod p
  | None -> (!cur_mod, n, None)
(* Those whose values dynamic code makes Anys of (Types.to_any), and those a `T | None` is read as, None being an error (Types.expect_ty): none of
   these may stand for a type that holds None itself. And what each stands for. *)
let boxed : (key * (string * A.loc)) list ref = ref []
let unwrapped : (key * (string * A.loc)) list ref = ref []
let note_use uses loc n = let k = here n in if not (List.mem_assoc k !uses) then uses := (k, (!Syntax.Diag.file, loc)) :: !uses
(* (by the parameter's name: the parameter, a type that it stands for, and the parameter that this is, if it is one) *)
let given : (string, key * ty * key option) Hashtbl.t = Hashtbl.create 32
let give md (ps : A.type_param list) tys =
  List.iter2 (fun (p : A.type_param) t ->
      let of_ = match t with TVar n -> Some (here n) | TOptional (TVar n) | TUnion [ TVar n; TNone ] -> Some (here n) | _ -> None in
      let k = key md p in
      if not (List.exists (fun (k', t', of') -> k' = k && equal_ty t' t && of' = of_) (Hashtbl.find_all given p.tname)) then
        Hashtbl.add given p.tname (k, t, of_)) ps tys
(* ... through the parameters that stand for it in turn (`_Node[K, V]` in a `_RedBlackTree[K, V]`) *)
let stands_for (k : key) =
  let same (m, _, l) (m', _, l') = l = None || l' = None || m = m' && l = l' in
  let rec go seen = function
    | [] -> []
    | k :: rest when List.mem k seen -> go seen rest
    | k :: rest ->
      let (_, n, _) = k in
      let found = List.filter (fun (k', _, _) -> same k k') (Hashtbl.find_all given n) in
      let tys = List.filter_map (fun (_, t, _) -> match t with TVar _ -> None | _ -> Some t) found
      and next = List.filter_map (fun (_, _, of_) -> of_) found in
      tys @ go (k :: seen) (next @ rest) in
  go [] [ k ]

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
  boxed := []; unwrapped := []; Hashtbl.reset given;
  classes := []; compared := false; in_repr := None; showing := []; printed := []
