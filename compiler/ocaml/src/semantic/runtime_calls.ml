(* SPDX-License-Identifier: MIT *)
(* Which methods of the program the runtime calls on a value: what the effects pass (Effects) and
   the escape analysis (Escape) both ask of a text, a comparison or a hash. *)

open Hir

(* The classes whose objects a value of type [t] may hold, itself or inside: those of its
   items and its type arguments, and of a dataclass's fields (which its generated __repr__,
   __eq__ and __hash__ reach). *)
let classes_in (t : ty) =
  let seen = ref [] in
  let rec go = function
    | TClass c ->
      List.iter go c.targs;
      let g = generic_of c in
      if not (List.memq g !seen) then begin
        seen := g :: !seen;
        if is_protocol g then given ();   (* the objects its values are made from: type arguments of the wrapper (Types.erase) *)
        if g.dataclass then List.iter (fun (f : field) -> go f.fty) g.dfields
      end
    | TList x | TTupleOf x | TOptional x | TMaybe x | TSet x | TFrozenSet x -> go x
    | TDict (k, v) | TDictView (_, k, v) -> go k; go v
    | TTuple xs | TUnion xs -> List.iter go xs
    | TVar _ -> given ()
    | _ -> ()
  and given () =   (* any class the program gives a type parameter *)
    List.iter (fun (c : cls) -> if not (List.memq (generic_of c) !seen) then go (TClass c)) !Type_args.classes in
  go t;
  List.rev !seen

(* Whether the text of a value of type [t] may run code of the program's: a __str__ or a __repr__ *)
let runs_text (t : ty) =
  let rec enum = function
    | TEnum en -> en.estr <> None || en.erepr <> None
    | TList x | TTupleOf x | TOptional x | TMaybe x | TSet x | TFrozenSet x -> enum x
    | TDict (k, v) | TDictView (_, k, v) -> enum k || enum v
    | TTuple xs | TUnion xs -> List.exists enum xs
    | _ -> false in
  Types.mentions_any t || enum t || List.exists (fun (c : cls) -> not c.cbuiltin) (classes_in t)

(* The classes whose methods [names] an operation on a value of type [t] may run: of a type parameter's order,
   those that Ordered admits *)
let classes_for names (t : ty) =
  match t with
  | TVar _ when List.mem "__lt__" names -> List.map generic_of (Types.ordered_classes ())
  | _ -> classes_in t

(* What the runtime runs for the method [name] of an object of class [c] (str(), print and
   f-strings call __str__, __repr__ and __format__; ==, dict keys and set elements __eq__ and
   __hash__): the method [c] has, its own or inherited, as a virtual call; where it has none,
   its subclasses'. *)
let rec runtime_dunder (c : cls) name =
  match find_method c name with
  | Some m -> [ Callgraph.V m ]
  | None -> List.concat_map (fun s -> runtime_dunder s name) (generic_of c).subclasses

(* What a default __format__ or __str__ (Hir.is_default_text) runs: __str__, or __repr__, as
   Callgraph's edges say (raises_and_fails); nothing for another method. *)
let default_runs (m : meth) =
  if not (is_default_text m) then []
  else match m.mcls.dstr with
    | Some d when d == m -> runtime_dunder m.mcls "__repr__"
    | _ -> (match str_method m.mcls with Some s when s != m -> [ Callgraph.V s ] | _ -> [])
