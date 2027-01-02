(* SPDX-License-Identifier: MIT *)
(* What a body does that the order of a module's initialisation is about (Check.check_init_order): the module variables that it
   reads and binds, what it calls, makes and takes as a value, and the imports that it runs, in the order in which its
   code has them. Collected once for a body, however many statements of however many modules come to it: the check follows calls
   through the whole program from each statement of each module's top, and going through the expressions again each time was
   most of the time that `check` took for a program of 400 modules (docs/design/check-cache.md, 2.3). *)
module A = Syntax.Ast
open Hir

type act =
  | Dynamic                         (* an operation of dynamic code: it may call any function that was made a value, or a method *)
  | Reads of var                    (* a module variable *)
  | Sets of var
  | Calls of func
  | Names of ty * func              (* a function as a value of a type *)
  | Closes of ty * func             (* a closure made *)
  | Calls_value of ty               (* a call of a function value of the type *)
  | Calls_method of meth
  | Makes of cls
  | Dunders of string list * bool * ty   (* the methods that an operation on a value of the type calls; true: on what it holds too *)

(* A statement of the body itself: the imports inside its blocks, whose modules have run for what is in it; what it does; the import that
   it is, for what comes after it *)
type part = { inside : func list; acts : act list; import : func option }

let init_name = Names.hidden "init"
let is_init (f : func) = f.name = init_name && f.extern = None
let import_of (s : stmt) = match s.s with ExprStmt { e = Call (Func g, _, _); _ } when is_init g -> Some g | _ -> None

(* The dunder methods CPython may call implicitly on a value of a class: comparisons, hashing,
   `in`, iteration, str(), format(), repr(), len(), truth; and those of each kind of operation. *)
let implicit_dunders =
  [ "__eq__"; "__ne__"; "__lt__"; "__le__"; "__gt__"; "__ge__"; "__hash__"; "__contains__"; "__iter__"; "__next__";
    "__str__"; "__repr__"; "__format__"; "__len__"; "__bool__" ]

let text_dunders = [ "__str__"; "__repr__"; "__format__" ]
let key_dunders = [ "__hash__"; "__eq__" ]
let eq_dunders = [ "__eq__"; "__ne__" ]
let order_dunders = [ "__lt__"; "__gt__"; "__le__"; "__ge__" ]

let cmp_dunders (o : A.cmpop) =
  match o with
  | A.Eq | A.NotEq -> eq_dunders
  | A.Lt | A.LtE | A.Gt | A.GtE -> order_dunders
  | A.In | A.NotIn -> "__contains__" :: key_dunders
  | A.Is | A.IsNot -> []

(* Whether no value of the type is an object of a class or holds one, nor an enum's member: no operation on it calls a method *)
let rec inert = function
  | TInt | TFloat | TFixed _ | TBool | TStr | TBytes | TNone -> true
  | TList t | TSet t | TFrozenSet t | TTupleOf t | TOptional t -> inert t
  | TDict (k, v) -> inert k && inert v
  | TTuple ts | TUnion ts -> List.for_all inert ts
  | _ -> false

let elements (t : ty) = match t with TList e | TSet e | TFrozenSet e | TTupleOf e | TIter e -> e | TDict (k, _) -> k | t -> t

(* [add] is given each act in its order *)
let rec expr add (x : expr) =
  let dunders names ~deep t = if not (inert t) then add (Dunders (names, deep, t)) in
  let callbacks (xs : expr list) = List.iter (fun (y : expr) -> match y.ty with TFunc _ -> add (Calls_value y.ty) | _ -> ()) xs in
  (match x.e with
   | Call (Builtin { bk = Dyn op; _ }, _, _) when not (String.starts_with ~prefix:"builtin:unbound" op) -> add Dynamic
   | Local v -> if v.vglobal <> None then add (Reads v)
   | Call ((Func f | Generic (f, _)), xs, _) ->
     if f.extern <> None then callbacks xs;
     add (Calls f)
   | FuncRef f | GenericRef (f, _) -> add (Names (x.ty, f))
   | Closure f -> add (Closes (x.ty, f))
   | CallValue (c, _, _) -> add (Calls_value c.ty)
   | Call ((Method m | GenericMethod (m, _)), xs, _) -> if m.mhost <> None then callbacks xs; add (Calls_method m)
   | BoundMethod (_, m) -> add (Calls_method m)
   | Call (Ctor (c, _), _, _) -> add (Makes c)
   | Call (Builtin b, xs, _) -> (
     (* map(), filter(), sorted(key=), min(key=), ... call the function values they are given *)
     (match b.bk with IterOp _ | Runtime -> callbacks xs | _ -> ());
     match (b.bk, xs) with
     | Len, _ -> List.iter (fun (y : expr) -> dunders [ "__len__" ] ~deep:false y.ty) xs
     | _ when Builtin_facts.shows b -> List.iter (fun (y : expr) -> dunders text_dunders ~deep:true y.ty) xs
     | Contains _, [ c; y ] ->
       (match c.ty with
        | TSet _ | TFrozenSet _ | TDict _ -> dunders key_dunders ~deep:true y.ty
        | _ -> dunders eq_dunders ~deep:true y.ty);
       dunders ("__contains__" :: eq_dunders) ~deep:true c.ty
     | DictLit, _ -> List.iteri (fun i (y : expr) -> if i mod 2 = 0 then dunders key_dunders ~deep:true y.ty) xs
     | DictMerge, _ :: ({ ty = TDict (k, _); _ } :: _) ->
       (* update() hashes the source's keys again, as CPython's dict display does *)
       dunders key_dunders ~deep:true k
     | (SetLit | Hash _), _ -> List.iter (fun (y : expr) -> dunders key_dunders ~deep:true y.ty) xs
     | (DictSet | DelItem), d :: k :: _ -> (match d.ty with TDict _ -> dunders key_dunders ~deep:true k.ty | _ -> ())
     | FrozenSetOf, _ -> List.iter (fun (y : expr) -> dunders key_dunders ~deep:true (elements y.ty)) xs
     | Sorted, _ -> List.iter (fun (y : expr) -> dunders order_dunders ~deep:true (elements y.ty)) xs
     | Runtime, _ when List.exists (fun (y : expr) -> match y.ty with TFunc _ -> true | _ -> false) xs ->
       (* a key function: its results are compared *)
       List.iter (fun (y : expr) -> match y.ty with TFunc (_, r) -> dunders (order_dunders @ eq_dunders) ~deep:true r | _ -> ()) xs
     | Runtime, _ when (match b.info.bcall with CFunc ("snakehead::sorted" | "snakehead::list_min" | "snakehead::list_max") -> true | _ -> false) ->
       List.iter (fun (y : expr) -> dunders order_dunders ~deep:true (elements y.ty)) xs
     | Runtime, _ -> List.iter (fun (y : expr) -> dunders implicit_dunders ~deep:true y.ty) xs
     | _ -> ())
   | Compare (o, a, b) -> dunders (cmp_dunders o) ~deep:true a.ty; dunders (cmp_dunders o) ~deep:true b.ty
   | Chain (xs, ops) -> List.iter (fun o -> List.iter (fun (y : expr) -> dunders (cmp_dunders o) ~deep:true y.ty) xs) ops
   | Index (({ ty = TDict _; _ }), k) -> dunders key_dunders ~deep:true k.ty
   | Arith (_, ({ ty = TSet e | TFrozenSet e; _ }), _) -> dunders key_dunders ~deep:true e
   | Format ps -> List.iter (function FValue y | FFixed (y, _) -> dunders text_dunders ~deep:true y.ty | FLit _ -> ()) ps
   | Truth y -> dunders [ "__len__"; "__bool__" ] ~deep:false y.ty
   | Operator (_, _, m, _, _) -> add (Calls_method m)
   | _ -> ());   (* (a Comp's statements: [of_statements]) *)
  List.iter (expr add) (children x)

let statement add (st : stmt) =
  let dunders t = if not (inert t) then add (Dunders (key_dunders, true, t)) in
  let sets (v : var) = if v.vglobal <> None then add (Sets v) in
  match st.s with
  | BaseInit (m, _, _) -> add (Calls_method m)
  | With (_, _, enter, exit, _) -> add (Calls_method enter); add (Calls_method exit)
  | SetIndex (({ ty = TDict _; _ }), k, _) | AugIndex (({ ty = TDict _; _ }), k, _, _) -> dunders k.ty
  | Assign (v, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> sets v
  | Unpack (vs, _) -> List.iter sets vs
  | _ -> ()

let collect f = let out = ref [] in f (fun a -> out := a :: !out); List.rev !out
let of_exprs xs = collect (fun add -> List.iter (expr add) xs)
(* [iter]: over a statement and those in its blocks *)
let of_statements iter b = collect (fun add -> List.iter (iter (statement add)) b)

let part (s : stmt) =
  (* (an import inside a try, an if ...: its names are read only after it in its block, Front_scopes.nested_imports) *)
  let rec inside (s : stmt) = List.concat_map (List.concat_map (fun t -> Option.to_list (import_of t) @ inside t)) (stmt_blocks s) in
  { inside = inside s; acts = of_statements iter_own_stmt [ s ] @ of_exprs (own_exprs [ s ]); import = import_of s }

(* By the function's or the method's key, each with the body that it was collected of: another one may be put in its place.
   Lifetime: one check of the program ([start_check]) *)
let kept : (string, stmt list * part list) Hashtbl.t = Hashtbl.create 256
let start_check () = Hashtbl.reset kept

let of_body key (b : stmt list) =
  match Hashtbl.find_opt kept key with
  | Some (b', ps) when b' == b -> ps
  | _ ->
    let ps = List.filter (fun p -> p.inside <> [] || p.acts <> [] || p.import <> None) (List.map part b) in
    Hashtbl.replace kept key (b, ps);
    ps
