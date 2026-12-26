(* SPDX-License-Identifier: MIT *)
(* An Any given for a type parameter whose values a generic body compares.

   `[x] == [y]` or `y in xs` of a T is C++ that each instance resolves, and there is no == of two Anys: an == may be
   any class's, which the raise sets of a body checked once do not say. Outside generic code such a comparison is an
   error where it is; in a generic body it is one at the place that gives T an Any, in one step or through other
   generics, and not a C++ that does not compile. A body that compares nothing takes an Any. *)

open Hir
open Ordered_args

(* An Any among the items a comparison of a [t] reaches: not in an object, compared by its class's == *)
let rec holds_any = function
  | TAny -> true
  | TList t | TTupleOf t | TOptional t | TMaybe t -> holds_any t
  | TDict (k, v) | TDictView (_, k, v) -> holds_any k || holds_any v
  | TTuple ts | TUnion ts -> List.exists holds_any ts
  | _ -> false

let rec reaches n = function
  | TVar m -> m = n
  | TList t | TTupleOf t | TOptional t | TMaybe t | TSet t | TFrozenSet t -> reaches n t
  | TDict (k, v) | TDictView (_, k, v) -> reaches n k || reaches n v
  | TTuple ts | TUnion ts -> List.exists (reaches n) ts
  | _ -> false

let type_params = function OFunc f -> f.fast.type_params | OMeth m -> m.mast.type_params | OClass c -> c.tparams
let numbered o tys = List.filteri (fun i _ -> i < List.length tys) (type_params o) |> List.mapi (fun i (p : Syntax.Ast.type_param) -> (p.tname, List.nth tys i))

(* The class [g]'s type arguments in an object of class [c], which is one or derives from one *)
let rec args_of (g : cls) (c : cls) : (string * ty) list =
  if generic_of c == g then
    if c.origin = None then List.map (fun (p : Syntax.Ast.type_param) -> (p.tname, TVar p.tname)) g.tparams else numbered (OClass g) c.targs
  else match c.base with
    | None -> []
    | Some b ->
      (* (the base of a generic class is written in its own parameters) *)
      let own = if c.origin = None then [] else numbered (OClass (generic_of c)) c.targs in
      let rec put t = match t with TVar n when List.mem_assoc n own -> List.assoc n own | t -> Types.map_ty put t in
      List.map (fun (n, t) -> (n, put t)) (args_of g b)

(* What an expression runs of generic code, or may: each body with its type parameters' arguments *)
let runs (x : expr) : (owner * (string * ty) list) list =
  let method_ (m : meth) (r : expr) own =
    let g = generic_of m.mcls in
    let of_class = match r.ty with TClass c | TOptional (TClass c) when g.tparams <> [] -> args_of g c | _ -> [] in
    if of_class = [] && own = [] then [] else [ (OMeth m, of_class @ own) ] in
  match x.e with
  | Call (Generic (f, tys), _, _) | GenericRef (f, tys) -> [ (OFunc f, numbered (OFunc f) tys) ]
  | Call (GenericMethod (m, tys), r :: _, _) -> method_ m r (numbered (OMeth m) tys)
  | Call ((Method m | Super m), r :: _, _) | BoundMethod (r, m) -> method_ m r []
  | Call (Ctor (c, _), _, _) ->
    (* an object made: its class's virtual methods are compiled with it, called or not *)
    let rec up (k : cls) =
      let g = generic_of k in
      (if g.tparams = [] then []
       else List.filter_map (fun (m : meth) ->
           let overrides = match k.base with Some b -> find_method b m.mname <> None | None -> false in
           if m.mvirtual || overrides then Some (OMeth m, args_of g c) else None) g.methods)
      @ (match k.base with Some b -> up b | None -> []) in
    up c
  | _ -> []

let compares n (x : expr) =
  let on = List.exists (fun (y : expr) -> reaches n y.ty) in
  let within s w = let k = String.length w in let rec at i = i + k <= String.length s && (String.sub s i k = w || at (i + 1)) in at 0 in
  match x.e with
  | Compare ((Eq | NotEq | In | NotIn), a, b) -> on [ a; b ]
  | Chain (xs, ops) -> List.exists (function Syntax.Ast.Eq | NotEq | In | NotIn -> true | _ -> false) ops && on xs
  | Call (Builtin { bk = Contains _; _ }, xs, _) | Call (Builtin { info = { bcall = CMethod ("contains" | "index" | "count" | "remove"); _ }; _ }, xs, _) -> on xs
  | Call (Builtin { info = { bcall = CFunc f; _ }; _ }, xs, _) -> List.exists (within f) [ "contains"; "tuple_index"; "py_index"; "py_count"; "py_remove" ] && on xs
  | _ -> false

(* Whether the body of [o] compares values of its type parameter [n], itself or by a generic it gives them to.
   Lifetime: one program (program). *)
let known : ((owner * string) * bool) list ref = ref []

let rec body_compares (o : owner) n =
  match List.find_opt (fun ((p, m), _) -> m = n && same p o) !known with
  | Some (_, b) -> b
  | None ->
    known := ((o, n), false) :: !known;   (* (one met again on a cycle adds nothing) *)
    let found = ref false in
    let see x =
      if not !found then
        found := compares n x || List.exists (fun (p, args) -> List.exists (fun (m, t) -> reaches n t && body_compares p m) args) (runs x) in
    List.iter (iter_all see) (match o with OClass _ -> [] | OFunc _ | OMeth _ -> bodies o);
    known := ((o, n), !found) :: List.filter (fun ((p, m), _) -> not (m = n && same p o)) !known;
    !found

let program (p : program) =
  known := [];
  let see (x : expr) =
    List.iter (fun (o, args) ->
        List.iter (fun (n, t) ->
            if holds_any t && body_compares o n then
              error x.loc "%s with %s for its %s is not supported: its body compares values of %s, and an Any must be narrowed before it is compared (give it values of one type)"
                (name_of o) (if t = TAny then "an Any" else "a " ^ ty_name t) n n) args) (runs x) in
  List.iter (fun (m : module_) ->
      enter_mod m.mod_name;
      List.iter (function
          | IFunc f -> iter_all see f.body
          | IClass c -> List.iter (fun (me : meth) -> iter_all see me.mbody) c.methods
          | IConst _ | IEnum _ -> ()) m.items;
      Option.iter (fun (f : func) -> iter_all see f.body) m.main) p.modules
