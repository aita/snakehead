(* SPDX-License-Identifier: MIT *)
(* Which methods of the program the runtime calls on a value: what the effects pass (Effects) and
   the escape analysis (Escape) both ask of a text, a comparison or a hash. *)

open Hir

(* The fields that the methods @dataclass generates read of an object of [c]: a dataclass's, or, in a class that only
   derives from one and inherits those methods, the nearest dataclass's above it. *)
let rec generated_fields (c : cls) : field list =
  if c.dataclass then c.dfields else match c.base with Some b -> generated_fields (generic_of b) | None -> []

(* The classes whose objects a value of type [t] may hold, itself or inside: those of its
   items and its type arguments, and of a dataclass's fields (which its generated __repr__,
   __eq__ and __hash__ reach). *)
let classes_reached (t : ty) =
  (* (by their names as well: a type of a tree with many classes reaches them all) *)
  let seen = ref [] and names : (string, cls) Hashtbl.t = Hashtbl.create 8 in
  let is_seen (g : cls) = List.memq g (Hashtbl.find_all names g.cname) in
  let rec go = function
    | TClass c ->
      List.iter go c.targs;
      let g = generic_of c in
      if not (is_seen g) then begin
        seen := g :: !seen;
        Hashtbl.add names g.cname g;
        if is_protocol g then given ();   (* the objects its values are made from: type arguments of the wrapper (Types.erase) *)
        List.iter (fun (f : field) -> go f.fty) (generated_fields g)
      end
    | TList x | TTupleOf x | TOptional x | TMaybe x | TSet x | TFrozenSet x -> go x
    | TDict (k, v) | TDictView (_, k, v) -> go k; go v
    | TTuple xs | TUnion xs -> List.iter go xs
    | TVar _ -> given ()
    | _ -> ()
  and given () =   (* any class the program gives a type parameter *)
    List.iter (fun (c : cls) -> if not (is_seen (generic_of c)) then go (TClass c)) !Type_args.classes in
  go t;
  List.rev !seen

(* ... kept by the type within [keeping_classes], where no class changes: the analyses ask it of every expression, again
   at each round *)
let kept_classes : (int, ty * cls list) Hashtbl.t option ref = ref None
let classes_in (t : ty) = match !kept_classes with
  | None -> classes_reached t
  | Some table ->
    let key = Types.shape 3 t in
    match List.find_opt (fun (u, _) -> u == t || equal_ty u t) (Hashtbl.find_all table key) with
    | Some (_, l) -> l
    | None -> let l = classes_reached t in Hashtbl.add table key (t, l); l
let kept_enum_texts : (int * bool, ty * func list) Hashtbl.t = Hashtbl.create 64   (* (enum_texts below, the same) *)
let keeping_classes f =
  let before = !kept_classes in
  kept_classes := Some (Hashtbl.create 256);
  Hashtbl.reset kept_enum_texts;
  Fun.protect ~finally:(fun () -> kept_classes := before; Hashtbl.reset kept_enum_texts) f

(* Whether the text of a value of type [t] may run code of the program's: a __str__ or a __repr__ *)
let runs_text (t : ty) =
  let rec enum = function
    | TEnum en -> en.estr <> None || en.erepr <> None
    | TList x | TTupleOf x | TOptional x | TMaybe x | TSet x | TFrozenSet x -> enum x
    | TDict (k, v) | TDictView (_, k, v) -> enum k || enum v
    | TTuple xs | TUnion xs -> List.exists enum xs
    | _ -> false in
  Types.mentions_any t || enum t || List.exists (fun (c : cls) -> not c.cbuiltin) (classes_in t)

(* The __str__ and __repr__ of the Enums (a function each, no method of a class) that the text of a value of type [t] runs
   besides the classes' methods: the __str__ of a member by itself, or its __repr__ for repr() ([repr]); the __repr__ of
   one inside. A type parameter's value may be a member of any, whose text to_text and repr_text find. *)
let texted_enums : enum_ list ref = ref []   (* those of the program with one of their own (Effects sets it). Lifetime: one program *)
let enum_texts_of ~repr (t : ty) : func list =
  let found = ref [] in
  let add f = if not (List.memq f !found) then found := f :: !found in
  let rec go inside = function
    | TEnum en -> Option.iter add (if inside then en.erepr else en.estr)
    | TOptional x | TMaybe x -> go inside x
    | TUnion xs -> List.iter (go inside) xs
    | TVar _ -> List.iter (fun en -> go inside (TEnum en)) !texted_enums
    | TList x | TTupleOf x | TSet x | TFrozenSet x -> go true x
    | TDict (k, v) | TDictView (_, k, v) -> go true k; go true v
    | TTuple xs -> List.iter (go true) xs
    | _ -> () in
  go repr t;
  let seen : (string, cls) Hashtbl.t = Hashtbl.create 8 in
  let rec fields (c : cls) =
    let g = generic_of c in
    if not (List.memq g (Hashtbl.find_all seen g.cname)) then begin
      Hashtbl.add seen g.cname g;
      List.iter (fun (f : field) -> if f.fopts.frepr then go true f.fty) (generated_fields g);
      List.iter fields g.subclasses
    end in
  List.iter (fun (c : cls) -> List.iter (go true) c.targs; fields c) (classes_in t);
  List.rev !found
let enum_texts ?(repr = false) (t : ty) : func list =
  (* (before the effects have looked for them, texted_enums is not the program's yet) *)
  if !kept_classes = None then enum_texts_of ~repr t
  else
    let key = (Types.shape 3 t, repr) in
    match List.find_opt (fun (u, _) -> u == t || equal_ty u t) (Hashtbl.find_all kept_enum_texts key) with
    | Some (_, l) -> l
    | None -> let l = enum_texts_of ~repr t in Hashtbl.add kept_enum_texts key (t, l); l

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
