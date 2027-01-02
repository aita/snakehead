(* SPDX-License-Identifier: MIT *)
(* Types: annotations read into types, unions, type parameters and their bounds, generic
   class instances, what may be a dict key, what a value fits (assignable, expect_ty) and
   matching types with type parameters to infer (unify). *)

module A = Syntax.Ast
module W = Syntax.Ast_walk
open Hir
open Context

let error = Syntax.Diag.error

(* The bound or constraints of type parameter [n], when it has some. *)
let bound_of n = List.assoc_opt n fctx.type_bounds
(* Whether [n] is a type parameter of the source without a bound: one that the inference tries says nothing of what its values may do *)
let written_param n =
  bound_of n = None
  && List.exists (fun (t : A.type_param) -> t.tname = n && not (Hashtbl.mem Type_args.inferred (!cur_mod, t.tloc))) fctx.type_params

(* A value of a bounded type parameter where its bound is needed (a method of the bound, an
   operator of int): read as the bound. In C++ it is still the template parameter, of the
   type a call bound it to: a subclass (a pointer to it converts) or the bound itself. *)
let as_bound (x : expr) =
  match x.ty with
  | TVar n -> ( match bound_of n with Some (TBound b) -> { x with ty = b } | _ -> x)
  | _ -> x

(* A tuple[T, ...] where only reading it is needed (an index, `in`, len(), a loop, sorted()):
   read as a list[T]. In C++ a snakehead::tuple_of<T> is a snakehead::list<T> that no code changes. *)
let as_seq_tuple (x : expr) = match x.ty with TTupleOf t -> { x with ty = TList t } | _ -> x

(* A dict view (d.keys(), d.values(), d.items() as a value) where its elements are taken at once
   (list(), sorted(), sum(), set(), zip()...): the list of them, a snapshot in the dict's order
   (snakehead::dict_keys<K, V>::list()). A lazy consumer (zip(), map(), iter()) of it does not see
   the dict change after the call: a documented difference (COMPILER.md, "Dict views"). *)
let view_list (x : expr) =
  match x.ty with
  | TDictView (w, k, v) ->
    Builtin_facts.call_rt (Builtin_facts.method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "list")
      (TList (dview_elt w k v)) x.loc [ x ]
  | _ -> x

let is_pool_future (c : cls) =
  (match c.origin with Some g -> g | None -> c).cname = "Future" && Hashtbl.find_opt mod_pynames c.cmod = Some "concurrent.futures._base"

(* The same for a dict view: its elements as a list (view_list). *)
let as_seq (x : expr) = match x.ty with
  | TDictView _ -> view_list x
  (* a set of a thread pool's Futures (what wait() gives), which has no other order: CPython's is that of their
     addresses, another at each run *)
  | TSet (TClass c as t) when is_pool_future c ->
    Builtin_facts.call_rt (Builtin_facts.method_fact ~allocates:(Some "allocates a list") ~writes:false ~fails:false "items") (TList t) x.loc [ x ]
  | _ -> as_seq_tuple x

(* A dict where its keys are taken at once (list(d), sorted(d), tuple(d), set(d), min(d)...): the
   list of its keys, as iterating the dict gives them (its keys view's list, view_list). *)
let dict_keys_list (x : expr) =
  match x.ty with
  | TArray t ->   (* an array's items (Array_check), as a list *)
    let tolist = Builtin_facts.runtime ~allocates:(Some "allocates a list") ~escape:Builtin_facts.in_container (CFunc "snakehead::array_tolist") in
    Builtin_facts.call_rt tolist (TList t) x.loc [ x ]
  | TDict (k, v) ->
    view_list (Builtin_facts.call_rt (Builtin_facts.method_fact ~allocates:Builtin_facts.nothing ~writes:false ~fails:false "keys_view")
                 (TDictView (VKeys, k, v)) x.loc [ x ])
  | _ -> x

(* d.keys() of a dict: the live view of its keys, which iter(d) walks *)
let dict_keys_view (x : expr) =
  match x.ty with
  | TDict (k, v) -> Builtin_facts.call_rt (Builtin_facts.method_fact ~allocates:Builtin_facts.nothing ~writes:false ~fails:false "keys_view") (TDictView (VKeys, k, v)) x.loc [ x ]
  | _ -> x

(* as_seq, also of a dict (its keys) *)
let as_seq_keys (x : expr) = as_seq (dict_keys_list x)

(* The instance of generic class [g] at type arguments [args] (Box[int]): one record each. Its base
   is [g]'s, in the instance's arguments (`class Pair[T](Box[list[T]])`: Pair[int]'s is
   Box[list[int]]). *)
let as_base = ref false

(* A number that types of equal_ty have in common, from their outside alone *)
let rec shape depth = function
  | TMaybe t -> shape depth (or_none t)
  | TClass c when depth = 0 || c.targs = [] -> Hashtbl.hash c.cname
  | _ when depth = 0 -> 0
  | TClass c -> List.fold_left (fun h t -> (31 * h + shape (depth - 1) t) land max_int) (Hashtbl.hash c.cname) c.targs
  | TList t -> 3 + 31 * shape (depth - 1) t
  | TOptional t -> 5 + 31 * shape (depth - 1) t
  | TTuple ts -> List.fold_left (fun h t -> (31 * h + shape (depth - 1) t) land max_int) 7 ts
  | TUnion ts -> List.fold_left (fun h t -> (31 * h + shape (depth - 1) t) land max_int) 11 ts
  | TFunc (ts, r) -> List.fold_left (fun h t -> (31 * h + shape (depth - 1) t) land max_int) (13 + shape (depth - 1) r) ts
  | TDict (k, v) -> (43 + 31 * shape (depth - 1) k + 961 * shape (depth - 1) v) land max_int
  | TSet t -> 47 + 31 * shape (depth - 1) t
  | TEnum e -> Hashtbl.hash e.ename
  | TVar n -> Hashtbl.hash n
  | TInt -> 17 | TBool -> 19 | TStr -> 23 | TBytes -> 29 | TNone -> 37 | TAny -> 41
  | _ -> 1

(* Which of many function types match one (ty_match), without asking each: they are kept by how many parameters they have and by
   the outside of the first and of the result, which two that match have in common ([wild]: one that matches others). *)
let wild = -1
let outside = function
  | TVar _ | TMaybe _ -> wild
  | TClass c -> Hashtbl.hash (generic_of c).cname
  | TList _ -> 3 | TOptional _ -> 5 | TTuple _ -> 7 | TUnion _ -> 11 | TFunc _ -> 13 | TInt -> 17 | TBool -> 19 | TStr -> 23 | TBytes -> 29 | TNone -> 37 | TAny -> 41
  | _ -> 1
let outsides ps r = (List.length ps, (match ps with p :: _ -> outside p | [] -> 1), outside r)
(* What [outsides] gives for those that match [t]; None: for any *)
let alike = function
  | TFunc (ps, r) ->
    (match outsides ps r with
     | _, p, r when p = wild || r = wild -> None
     | n, p, r -> Some [ (n, p, r); (n, wild, r); (n, p, wild); (n, wild, wild) ])
  | _ -> None
type 'a by_function = { all : (ty * 'a) list; kept_by : (int * int * int, int * ty * 'a) Hashtbl.t }
let by_function (all : (ty * 'a) list) =
  let kept_by = Hashtbl.create 64 in
  List.iteri (fun i (t, x) -> match t with TFunc (ps, r) -> Hashtbl.add kept_by (outsides ps r) (i, t, x) | _ -> ()) all;
  { all; kept_by }
(* What those that match [t] have, in the order of them all *)
let matching (b : 'a by_function) (t : ty) =
  let all () = List.filter_map (fun (t', x) -> if ty_match t t' then Some x else None) b.all in
  match alike t with
  | None -> all ()
  | Some keys ->
    let some = List.concat_map (fun k -> Hashtbl.find_all b.kept_by k) keys in
    List.sort (fun (i, _) (j, _) -> Int.compare i j) (List.filter_map (fun (i, t', x) -> if ty_match t t' then Some (i, x) else None) some)
    |> List.map snd

(* pctx.instances by what they are of. What is found here counts where it is among those still: a check that is given up
   puts back those there were. *)
type kept_instance = { icls : cls; mutable live : bool }
let instance_table : (string * int, kept_instance) Hashtbl.t = Hashtbl.create 256
let instance_key (g : cls) (args : ty list) = (g.cname, List.fold_left (fun h t -> (31 * h + shape 3 t) land max_int) 0 args)

(* Which are among pctx.instances: [live], as of the list that [instance_stack] begins with (each with the list as it was once
   it was added). A list that is put back is mostly an earlier one, whose later instances are taken off. *)
let instance_stack : (cls list * kept_instance) list ref = ref []
let sync_instances () =
  let rec off () = match !instance_stack with
    | (l, i) :: rest when l != pctx.instances -> i.live <- false; instance_stack := rest; off ()
    | _ -> () in
  if (match !instance_stack with (l, _) :: _ -> l != pctx.instances | [] -> pctx.instances <> []) then begin
    off ();
    if !instance_stack = [] then begin
      let rec nodes acc = function [] -> acc | _ :: rest as l -> nodes (l :: acc) rest in
      List.iter (fun l ->
          let i = List.hd l in
          let g = Option.value i.origin ~default:i in
          match List.find_opt (fun k -> k.icls == i) (Hashtbl.find_all instance_table (instance_key g i.targs)) with
          | Some k -> k.live <- true; instance_stack := (l, k) :: !instance_stack
          | None -> ()) (nodes [] pctx.instances)
    end
  end

let rec instantiate (g : cls) (args : ty list) : cls =
  let own = List.map (fun (p : A.type_param) -> TVar p.tname) g.tparams in
  if (match fctx.cls with Some c -> c == g | None -> false) && List.length args = List.length own && List.for_all2 equal_ty own args then g   (* Box[T] in Box itself *)
  else
    let key = instance_key g args in
    sync_instances ();
    match List.find_opt (fun k -> k.live && (match k.icls.origin with Some g' -> g' == g | None -> false) && List.for_all2 equal_ty k.icls.targs args)
            (Hashtbl.find_all instance_table key) with
    | Some k -> if List.exists has_type_var args then Type_args.give g.cmod g.tparams args; k.icls
    | None ->
      let i = { g with targs = args; origin = Some g; selfty = None; base = instance_base g args; fields = []; methods = []; tparams = [] } in
      sync_instances ();   (* (its base may be one that is new) *)
      pctx.instances <- i :: pctx.instances;
      let k = { icls = i; live = true } in
      Hashtbl.add instance_table key k;
      instance_stack := (pctx.instances, k) :: !instance_stack;
      Type_args.note args;
      Type_args.give g.cmod g.tparams args;
      i

(* A generic class NAME of stdlib/ whose instances differ in more than a type argument (subprocess's Popen, whose
   files are of text or of bytes): the class _snk_class_NAME_str or _snk_class_NAME_bytes of its module, derived from
   Popen[str] or Popen[bytes], is what those names mean, but as its own base ([as_base]). *)
and given_class (g : cls) (tys : ty list) =
  if !as_base || not (Stdmods.is_std_module g.cmod) then None else
  match tys with
  | [ (TStr | TBytes) as t ] -> (
    let n = Printf.sprintf "_snk_class_%s_%s" g.cname (if t = TStr then "str" else "bytes") in
    match Option.bind (Hashtbl.find_opt pctx.module_globals g.cmod) (fun m -> Hashtbl.find_opt m n) with
    | Some (GClass c) -> Some c
    | _ -> None)
  | _ -> None

and instance_base (g : cls) args =
  let sub = List.combine (List.map (fun (p : A.type_param) -> p.tname) g.tparams) args in
  let rec go = function
    | TVar n as t -> Option.value (List.assoc_opt n sub) ~default:t
    | t -> map_ty go t in
  match g.base with
  | Some ({ origin = Some b; _ } as i) -> Some (instantiate b (List.map go i.targs))
  | b -> b

(* A type with [f] applied to the types directly inside it. *)
and map_ty f = function
  | TClass { cself = true; _ } as t -> t
  | TClass ({ origin = Some g; targs; _ }) -> TClass (instantiate g (List.map f targs))
  | TList t -> TList (f t)
  | TArray t -> TArray (f t)
  | TTupleOf t -> TTupleOf (f t)
  | TSet t -> TSet (f t)
  | TFrozenSet t -> TFrozenSet (f t)
  | TOptional t -> TOptional (f t)
  | TIter t -> TIter (f t)
  | TGen (y, s, r) -> TGen (f y, f s, f r)
  | TCoro t -> TCoro (f t)
  | TJob t -> TJob (f t)
  | TType t -> TType (f t)
  | TMaybe t -> (match f t with (TUnion _ | TOptional _ | TNone) as t -> or_none t | t -> TMaybe t)
  | TDict (a, b) -> TDict (f a, f b)
  | TDictView (w, a, b) -> TDictView (w, f a, f b)
  | TTuple ts -> TTuple (List.map f ts)
  (* (a type parameter's, with a type in its place: one flat union, as an annotation of it is) *)
  | TUnion [ t; TNone ] as u -> (match f t with t' when t' == t -> u | TAny -> TAny | TMaybe t' | t' -> or_none t')
  | TUnion ts -> TUnion (List.map f ts)
  | TFunc (ps, r) -> TFunc (List.map f ps, f r)
  | t -> t

(* -- the instances of generic Protocols ------------------------------------------------
   `Source[int]` is a Protocol of its own, whose members are Source's with int in the place of T: made where a hint first names it,
   and from then on a Protocol as any other (its concept, its erased form, what conforms to it). The generic one stays in the
   checker alone. An instance in type parameters (Source[T] in Source's own members) is only a way to the others.
   One whose arguments name classes of other modules than the Protocol's belongs to the module that first names it, as the Protocol's
   own may not know them. Lifetime: a load of the program. *)
type protocol_instance = { pgeneric : cls; pargs : ty list; pcls : cls; mutable pfilled : bool }
let protocol_instances : protocol_instance list ref = ref []
let protocols_ready : (string * string, unit) Hashtbl.t = Hashtbl.create 8   (* those whose members are known *)
let instance_of_protocol (c : cls) = List.find_opt (fun i -> i.pcls == c) !protocol_instances

let rec protocol_instance ?(written = []) loc (g : cls) (args : ty list) : cls =
  match List.find_opt (fun i -> i.pgeneric == g && List.for_all2 equal_ty i.pargs args) !protocol_instances with
  | Some i -> i.pcls
  | None ->
    let rec classes t = (match t with TClass c when not c.cbuiltin -> [ (generic_of c).cmod ] | TEnum en -> [ en.emod ] | _ -> []) @ parts t
    and parts t = let r = ref [] in ignore (map_ty (fun u -> r := !r @ classes u; u) t); !r in
    let own = List.for_all (fun m -> m = g.cmod || m = "") (List.concat_map classes args) in
    (* (an argument written `object`, an Any here, is shown as written) *)
    let names = List.mapi (fun i t -> match List.nth_opt written i with
        | Some { A.desc = A.Name "object"; _ } when t = TAny -> "object"
        | _ -> ty_name t) args in
    let cname = Printf.sprintf "%s[%s]" g.cname (String.concat ", " names) in
    let cmod = if own then g.cmod else !cur_mod in
    (match List.find_opt (fun i -> i.pcls.cname = cname && i.pcls.cmod = cmod) !protocol_instances with
     | Some _ -> Syntax.Diag.error loc "%s of two classes of one name is not supported yet: import one of them by another name, and derive a class from it" cname
     | None -> ());
    let c = { g with cname; cmod; cloc = (if own then g.cloc else loc); tparams = []; targs = []; origin = None; selfty = None; fields = []; methods = [];
                     subclasses = []; decorators = []; fields_done = true } in
    let i = { pgeneric = g; pargs = args; pcls = c; pfilled = false } in
    protocol_instances := !protocol_instances @ [ i ];
    if Hashtbl.mem protocols_ready (g.cmod, g.cname) then fill_protocol i;
    c

and fill_protocol i =
  if not i.pfilled then begin
    i.pfilled <- true;
    let g = i.pgeneric and c = i.pcls in
    let sub = List.combine (List.map (fun (p : A.type_param) -> p.tname) g.tparams) i.pargs in
    let rec go = function
      | TVar n as t -> Option.value (List.assoc_opt n sub) ~default:t
      | TClass k when k == g -> TClass c
      | TClass k as t -> (match instance_of_protocol k with
          | Some j when List.exists has_type_var j.pargs -> TClass (protocol_instance g.cloc j.pgeneric (List.map go j.pargs))
          | _ -> map_ty go t)
      | t -> map_ty go t in
    let at l = if c.cmod = g.cmod then l else c.cloc in
    c.fields <- List.map (fun (f : field) -> { f with fty = go f.fty; floc = at f.floc }) g.fields;
    c.methods <- List.map (fun (m : meth) ->
        let params = List.map (fun (p : param) -> let ty = go p.pty in { p with pty = ty; pvar = new_var p.pname ty }) m.msig.params in
        { m with mcls = c; mloc = at m.mloc; msig = { params; ret = go m.msig.ret }; moverrides = []; mvirtual = false }) g.methods
  end

(* The members of the Protocol [g] are known: its instances named before get theirs *)
let protocol_ready (g : cls) =
  Hashtbl.replace protocols_ready (g.cmod, g.cname) ();
  List.iter (fun i -> if i.pgeneric == g then fill_protocol i) !protocol_instances

(* typing.Self in class [c]'s body: one record, an instance of [c] deriving from it (so that a Self
   is a [c], and a [c] is no Self), whose fields and methods are [c]'s. *)
let self_class (c : cls) : cls =
  let g = generic_of c in
  match g.selfty with
  | Some s -> s
  | None ->
    let s = { g with targs = List.map (fun (p : A.type_param) -> TVar p.tname) g.tparams; origin = Some g; cself = true;
                     base = Some g; fields = []; methods = []; tparams = [] } in
    g.selfty <- Some s;
    s

(* A type of a generic class's member (a field's, a parameter's) as an instance [c] has it:
   its type parameters replaced by the instance's type arguments. *)
let member_ty (c : cls) (t : ty) =
  (* the instances of the chain: c itself, and the generic classes it derives from *)
  let rec chain (k : cls) = (if is_instance_cls k then [ k ] else []) @ (match k.base with Some b -> chain b | None -> []) in
  let instances = chain c in
  if instances = [] && not (mentions_self t) then t
  else
    let sub = List.concat_map (fun (k : cls) ->
        List.combine (List.map (fun (p : Syntax.Ast.type_param) -> p.tname) (generic_of k).tparams) k.targs) instances in
    let rec go t =
      match t with
      | TVar n -> ( match List.assoc_opt n sub with Some a -> a | None -> t)
      | TClass d when d.cself -> TClass c   (* Self: the class of the object *)
      | TClass d when d.tparams <> [] && List.exists (fun k -> generic_of k == d) instances ->
        (* Box[T] in Box's own members *)
        TClass (List.find (fun k -> generic_of k == d) instances)
      | t -> map_ty go t in
    go t

let is_cdata_class = function TClass { chost = Some h; _ } -> String.starts_with ~prefix:"snakehead::ffi::" h | _ -> false

(* A written union: `T | None` of an object type is a TOptional (a null pointer); any other
   union a TUnion of its members in a canonical order. Members isinstance could not tell apart
   are rejected. *)
let rec union_ty loc (members : (A.loc * ty) list) =
  match members with
  | (_, TLiteral (b, _)) :: _ when List.for_all (fun (_, t) -> match t with TLiteral (b', _) -> equal_ty b b' | _ -> false) members ->
    (* Literal['a'] | Literal['b'] is Literal['a', 'b'] *)
    literal_ty b (List.concat_map (fun (_, t) -> match t with TLiteral (_, ls) -> ls | _ -> []) members)
  | _ when List.exists (fun (_, t) -> match t with TLiteral (_, ls) -> not (List.for_all is_new_type ls) | _ -> false) members ->
    let l = fst (List.find (fun (_, t) -> match t with TLiteral (_, ls) -> not (List.for_all is_new_type ls) | _ -> false) members) in
    Syntax.Diag.error l "a Literal in a union with other types is not supported yet (a union of Literals of one type is)"
  | _ when (let base = function TLiteral (b, _) -> b | t -> t in
            let bs = List.map (fun (_, t) -> base t) members in
            List.exists (fun (_, t) -> (match t with TLiteral _ -> true | _ -> false) && List.length (List.filter (equal_ty (base t)) bs) > 1) members) ->
    Syntax.Diag.error loc "a union of a NewType with its base, or with another of that base beside other types, is not supported yet: they are one type when the program runs"
  | _ ->
  let flat = List.concat_map (fun (l, t) ->
      match t with
      | TUnion ts -> List.map (fun t -> (l, t)) ts
      | TOptional t | TMaybe t -> [ (l, t); (l, TNone) ]
      | _ -> [ (l, t) ]) members in
  let ts = List.fold_left (fun acc (_, t) -> if List.exists (equal_ty t) acc then acc else acc @ [ t ]) [] flat in
  (* Any holds None too: `Any | None` is Any; Any with other members would say nothing more *)
  if List.mem TAny ts then begin
    if List.exists (fun t -> t <> TAny && t <> TNone) ts then
      Syntax.Diag.error loc "a union with Any is not supported: write Any (it holds any of the members), or the union without Any";
    TAny
  end else
  match ts with
  | [ t ] -> t
  | [ t; TNone ] when is_reference t -> TOptional t
  | [ TNone; t ] when is_reference t -> TOptional t
  | [ (TVar _ as t); TNone ] | [ TNone; (TVar _ as t) ] -> TUnion [ t; TNone ]   (* `T | None` of a type parameter *)
  | _ ->
  let constraints_of n = match bound_of n with Some (TConstraints cs) -> Some cs | _ -> None in
  List.iter (fun (l, t) ->
      match t with
      | TVar n when constraints_of n <> None -> ()
      | TLiteral _ -> ()   (* (a NewType's: the others are refused above) *)
      | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TList _ | TDict _ | TSet _ | TFrozenSet _ | TTuple _ | TTupleOf _ | TClass _ | TEnum _ | TFunc _ -> ()
      | _ -> Syntax.Diag.error l "a %s in a union is not supported yet" (ty_name t)) flat;
  let kind = function
    | TList _ -> Some "list" | TDict _ -> Some "dict" | TSet _ -> Some "set" | TFrozenSet _ -> Some "frozenset" | TTuple _ | TTupleOf _ -> Some "tuple" | TFunc _ -> Some "Callable" | _ -> None in
  List.iter (fun a ->
      List.iter (fun b ->
          if a != b then begin
            (match (a, b) with
             | TClass c, TClass d when subclass c d ->
               Syntax.Diag.error loc "%s derives from %s: isinstance could not tell them apart in a union" c.cname d.cname
             | TBool, TInt -> Syntax.Diag.error loc "bool derives from int: isinstance could not tell them apart in a union"
             | _ when is_cdata_class a && is_cdata_class b ->
               Syntax.Diag.error loc "%s and %s in a union: isinstance could not tell two cdata apart (a \"void *\" takes any pointer)" (ty_name a) (ty_name b)
             | _ -> ());
            match (kind a, kind b) with
            | Some k, Some k' when k = k' ->
              Syntax.Diag.error loc "two %s types in a union: isinstance could not tell them apart" k
            | _ -> ()
          end) ts) ts;
  let key t = ((if t = TNone then 1 else 0), ty_name t) in
  let sorted ts = List.sort (fun a b -> compare (key a) (key b)) ts in
  (* A constrained type parameter beside other members (`S | Pattern[S]`): its place among them
     is that of its constraints, the same for each, as the template's variant is written once.
     Each constraint must be a member the others can be told from. *)
  match List.find_map (function TVar n -> Option.map (fun cs -> (n, cs)) (constraints_of n) | _ -> None) ts with
  | None -> TUnion (sorted ts)
  | Some (n, cs) ->
    let rec at c = function TVar m when m = n -> c | t -> map_ty (at c) t in
    let place c =
      match union_ty loc (List.map (fun t -> (loc, at c t)) ts) with
      | TUnion us when List.length us = List.length ts -> List.map (fun u -> List.find (fun t -> equal_ty (at c t) u) ts) us
      | u -> Syntax.Diag.error loc "%s in a union with %s: for %s = %s it is %s, a union of fewer members, which is not supported yet"
               n (String.concat ", " (List.filter_map (fun t -> if t = TVar n then None else Some (ty_name t)) ts)) n (ty_name c) (ty_name u) in
    match List.map place cs with
    | first :: rest when List.for_all (List.for_all2 (fun a b -> equal_ty a b) first) rest -> TUnion first
    | _ -> Syntax.Diag.error loc "a union of %s with these members is not supported yet: its members' order differs with the constraint %s stands for" n n

(* A union as an annotation writes it: `T | Any` of one type T is a TMaybe, typeshed's way to
   type what may be None but seldom is. *)
and union_ann loc (members : (A.loc * ty) list) =
  match List.partition (fun (_, t) -> t = TAny) members with
  | _ :: _, [ (l, t) ] when t <> TNone && (match t with TMaybe _ | TOptional _ -> false | TUnion _ -> false | _ -> true) ->
    ignore (union_ty loc [ (l, t); (loc, TNone) ]);
    TMaybe t
  | _ -> union_ty loc members

(* Literal[...] of these values of type [b]: each once, in a canonical order. *)
and literal_ty b (ls : lit list) = TLiteral (b, List.sort_uniq compare ls)

(* wrap_i32 and the like: the type they wrap to. *)
let wrap_of_name n =
  if String.length n > 5 && String.sub n 0 5 = "wrap_" then
    match fixed_of_name (String.sub n 5 (String.length n - 5)) with
    | Some k when not (fixed_is_float k) -> Some k
    | _ -> None
  else None

(* Whether a type parameter may stand for a class: one without a bound, or bounded by a class. *)
let param_may_be_object n =
  match bound_of n with
  | None | Some (TBound (TClass _)) -> true
  | Some (TConstraints cs) -> List.exists (function TClass _ -> true | _ -> false) cs
  | Some _ -> false

(* The class whose generated method [name] an object of [c] has: [c], or the nearest class above it
   that generates one ([flag]) with none written on the way (a dataclass made with eq=False, a
   plain subclass: it inherits it). *)
let rec generated_by flag name (c : cls) =
  let g = generic_of c in
  if List.exists (fun m -> m.mname = name) g.methods then None
  else if g.dataclass && flag g then Some g
  else match c.base with Some b when (not b.cbuiltin) && b.chost = None -> generated_by flag name b | _ -> None

let has_gen_eq (c : cls) = generated_by (fun g -> g.deq) "__eq__" c <> None

(* The members of a union less those whose values may equal another member's and which the
   runtime's py_eq compares with it (std::variant's == does not): a float beside an int or a bool,
   a bytearray beside bytes *)
let less_met ts =
  List.filter (function
      | TFloat -> not (List.mem TInt ts || List.mem TBool ts)
      | TByteArray -> not (List.mem TBytes ts)
      | _ -> true) ts

(* Whether no value of one member of a union equals a value of another (True == 1, an IntEnum
   member equals its int, a StrEnum member its str), so that == compares the member held. *)
let members_apart ts =
  let one p = List.length (List.filter p ts) <= 1 in
  one (function TInt | TFloat | TBool | TFixed _ | TEnum { ekind = EIntEnum | EIntFlag; _ } -> true | _ -> false)
  && one (function TStr | TEnum { ekind = EStrEnum; _ } -> true | _ -> false)
  (* a NamedTuple equals the tuple of its fields, and another NamedTuple of equal ones *)
  && one (function TTuple _ | TTupleOf _ -> true | TClass c -> is_namedtuple c | _ -> false)
  && one (function TSet _ | TFrozenSet _ -> true | _ -> false)
  && one (function TBytes | TByteArray -> true | _ -> false)

(* A type whose == CPython takes from an __eq__ (a dataclass's or a class's own), where the
   generated code would compare objects by identity: `in`, index(), count() and remove() on a
   list of it call each element's __eq__ in order (snakehead::py_contains). *)
let rec compared_by_eq = function
  | TClass p when is_protocol p -> true   (* the object it was made from, which may have one *)
  | TClass k -> k.dataclass || has_gen_eq k || find_method k "__eq__" <> None
  | TVar n -> param_may_be_object n
  | TTuple ts -> List.exists compared_by_eq ts
  | TOptional t | TMaybe t -> compared_by_eq t
  | TUnion ts -> not (members_apart ts) || List.exists compared_by_eq ts
  (* a container in a list: compared item by item, which only the runtime's py_eq does *)
  | TList _ | TTupleOf _ | TDict _ | TSet _ | TFrozenSet _ -> true
  | _ -> false

(* Whether comparing it may call a class's own __eq__, which may do anything (have effects,
   error): the runtime call comparing it is then ordered as a call and may fail. *)
let rec own_eq = function
  | TClass p when is_protocol p -> true
  | TClass k -> find_method k "__eq__" <> None
  | TVar n -> param_may_be_object n
  | TTuple ts | TUnion ts -> List.exists own_eq ts
  | TOptional t | TMaybe t -> own_eq t
  | TList t | TTupleOf t | TSet t | TFrozenSet t -> own_eq t
  | TDict (k, v) -> own_eq k || own_eq v
  | _ -> false

(* Whether a class has the __eq__ @dataclass generates (its eq_). *)
let gen_eq (c : cls) =
  let c = generic_of c in
  c.dataclass && c.deq && not (List.exists (fun m -> m.mname = "__eq__") (generic_of c).methods)

(* The topmost class above [c] (or [c]) with a generated eq_: the one whose objects eq_ takes,
   virtual there where a dataclass below generates its own. *)
let eq_root (c : cls) =
  let rec up (k : cls) best =
    match k.base with
    | Some b when (not b.cbuiltin) && b.chost = None -> up b (if gen_eq b then b else best)
    | _ -> best in
  up (generic_of c) (generic_of c)

(* [c] and the classes below it. *)
let rec subtree (c : cls) = c :: List.concat_map subtree (generic_of c).subclasses

(* Whether [c] is an adapter (Driver.Adapters) of a dataclass with an __eq__ that overrides the generated eq_ above *)
let replaces_gen_eq (c : cls) =
  Class_consts.is_adapter c.cmod && Option.fold ~none:false ~some:has_gen_eq c.base && List.exists (fun m -> m.mname = "__eq__") c.methods

(* Whether == on a dataclass's static type compares as CPython: no class below it has an
   __eq__ written there, which the generated eq_ would not dispatch to. *)
let dc_eq_dispatches (c : cls) =
  List.for_all (fun (s : cls) -> s == generic_of c || replaces_gen_eq s || not (List.exists (fun m -> m.mname = "__eq__") s.methods)) (subtree c)

(* A union == compares as CPython does: members apart, or those that py_eq compares *)
let union_eq_ok ts = members_apart (less_met ts)

(* A union of ints, strs, bools, None and plain Enum members: a std::variant C++'s == compares
   as it is. *)
let plain_union ts = List.for_all (function TInt | TStr | TBool | TNone | TEnum { ekind = EPlain; _ } -> true | _ -> false) ts

(* The class at the top of [c]'s bases with an __eq__ of its own, which takes an object of that class:
   what two objects of classes below it are compared as, whichever each is of. *)
let rec eq_family (c : cls) =
  let g = generic_of c in
  if g.cbuiltin || g.value || g.chost <> None || g.ckind <> CKPlain || g.tparams <> [] then None
  else match Option.bind g.base eq_family with
    | Some k -> Some k
    | None ->
      List.find_map (fun (m : meth) -> match m.msig.params with
          | [ { pty = TClass k; _ } ] when m.mname = "__eq__" && k == g -> Some g
          | _ -> None) g.methods

(* That class of a union's members, where they are all classes of one such family (and None, [none]) *)
let union_family ?(none = false) ts =
  match List.filter (fun t -> not (none && t = TNone)) ts with
  | TClass c :: rest ->
    (match eq_family c with
     | Some k when List.for_all (function TClass d -> (match eq_family d with Some k' -> k' == k | None -> false) | _ -> false) rest -> Some k
     | _ -> None)
  | _ -> None

(* An object hashed and compared by its fields, as @dataclass generates both. *)
let hashed_by_fields (c : cls) =
  (generic_of c).dhash && find_method c "__hash__" = None && find_method c "__eq__" = None && not (is_namedtuple c)

(* An object hashed and compared by its identity, as CPython does where no class of it has a
   __hash__ or an __eq__: a plain class of the program's, whose subclasses have none either
   (require_hashable). The class at the top of its bases, which has the hash_key of them all. *)
let rec identity_root (c : cls) =
  let g = generic_of c in
  if g.dataclass || g.value || g.cbuiltin || g.chost <> None || g.ckind <> CKPlain
  || List.exists (fun (m : meth) -> m.mname = "__eq__" || m.mname = "__hash__") g.methods then None
  else match g.base with
    | None -> Some g
    | Some b -> identity_root b

let rec hash_or_eq_below (c : cls) =
  List.exists (fun (k : cls) -> k.dataclass || hash_or_eq_below k
                                || List.exists (fun (m : meth) -> m.mname = "__eq__" || m.mname = "__hash__") k.methods) (generic_of c).subclasses

(* What can be a dict key or a set element yet: values whose CPython equality is what the
   runtime compares (a float nan by its bits); a
   tuple of them too, nested or not; an object by its own __hash__ (and __eq__); a union of
   members no value of one compares equal to a value of another (an IntEnum member equals its
   int, as 1 == 1.0). *)
(* (where errors make Anys: one is the error there, and not of the whole program, Passes.check_hashed) *)
let any_fields_unhashed = ref (fun () -> false)
let rec hashable = function
  | TClass c when (generic_of c).dhash && find_method c "__hash__" = None && !any_fields_unhashed () && List.exists (fun (f : field) -> f.fty = TAny) (generic_of c).fields -> false
  | TInt | TFloat | TStr | TBytes | TBool | TEnum _ | TFixed _ -> true
  | TLiteral (b, _) -> hashable b
  | TMaybe t -> hashable (or_none t)
  | TTuple ts ->
    List.for_all (function
        | TTuple _ | TTupleOf _ | TUnion _ | TOptional _ | TMaybe _ as t -> hashable t
        | TClass c -> hashed_by_fields c
        | TInt | TFloat | TStr | TBool | TEnum _ | TFixed _ -> true
        | _ -> false) ts
  | TTupleOf t -> hashable (TTuple [ t ])
  | TFrozenSet _ -> true   (* its elements are hashable already *)
  | TClass c when is_namedtuple c ->
    (* by its fields, as a tuple (snakehead::hash_key of its as_tuple_) *)
    List.for_all (fun f -> match base_ty (member_ty c f.fty) with TInt | TFloat | TStr | TBool | TEnum _ -> true | _ -> false) (generic_of c).fields
  | TClass c -> find_method c "__hash__" <> None || identity_root c <> None || (generic_of c).dhash   (* the __hash__ @dataclass generates *)
  (* of those values and of frozen dataclasses, each hashed by its fields *)
  | TUnion ts ->
    List.for_all (function TClass c -> hashed_by_fields c | t -> plain_union [ t ]) ts
    (* or of classes of one family, by the __eq__ and __hash__ of it *)
    || (union_family ts <> None && List.for_all (function TClass c -> find_method c "__hash__" <> None | _ -> false) ts)
  | TOptional (TClass c) -> hashed_by_fields c
  | _ -> false

(* What [hashable] accepts, for the messages. *)
let hashable_kinds =
  "int, float, str, bool, an Enum, a fixed-width number, a tuple of those, a frozenset, an object by its __hash__ or its identity, or a union of int, str, bool, None, plain Enums and frozen dataclasses, or of classes that share a base's __eq__"

(* a dict key or set element in a generic function: a type parameter too, checked where it is
   called (generic_call) *)
let hashable_decl = function TVar _ -> true | t -> hashable t

(* While an expression of a dynamic module with types inferred but for some names is checked as an ordinary module's
   (Check.typed_first): nothing in it is an Any or becomes one, and an operation known only when it runs is an error, for
   which its caller takes dynamic code's *)
let typed_only = ref false

(* Whether an object of [c] may be of a class with an __eq__ and no __hash__ below one that has a __hash__. An ordinary
   module gives such a class one that raises (Decl.with_no_hash), dynamic code finds that it has none when it runs *)
let may_lose_hash (c : cls) =
  List.exists (fun (k : cls) ->
      let own n = List.exists (fun (m : meth) -> m.mname = n) k.methods in
      own "__eq__" && not (own "__hash__") && (k == c || List.memq c (strict_ancestors k)) && (match find_method k "__hash__" with Some m -> not m.mcls.cbuiltin | None -> false)) !all_classes

(* [t] as a dict key ([`Key]), a set element ([`Elt]) or either: an error where it cannot be
   one yet ([decl]: in a declaration, where a type parameter can be one). *)
let require_hashable ?(decl = false) what loc t =
  (* a dataclass hashed by its fields: its hash_key is generated (its fields checked once the
     module is: Check.check_hashed) *)
  let rec mark = function
    | TClass c as t when (generic_of c).dhash && find_method c "__hash__" = None && hashable t ->
      if not (generic_of c).hashed then Implicit.touch ();
      (generic_of c).hashed <- true
    (* a __hash__ of its own beside the __eq__ @dataclass generates, which finds the key (Passes.check_hashed) *)
    | TClass c when find_method c "__hash__" <> None && has_gen_eq c ->
      if not (generic_of c).hashed then Implicit.touch ();
      (generic_of c).hashed <- true
    | TClass c when find_method c "__hash__" = None && identity_root c <> None ->
      let root = Option.get (identity_root c) in
      if not root.hashed then Implicit.touch ();
      root.hashed <- true;
      Closed_world.check ("identity key:" ^ c.cmod ^ "." ^ c.cname) (fun () ->
          if hash_or_eq_below root then
            error loc "%s as a dict key or a set element, by its identity, is not supported yet where a class of the same family has a __hash__ or an __eq__: write them in %s" c.cname root.cname)
    | TTuple ts | TUnion ts -> List.iter mark ts
    | TTupleOf t | TOptional t | TMaybe t -> mark t
    | _ -> () in
  mark t;
  ignore decl;
  (match t with
   | TClass c when (match find_method c "__eq__" with Some m -> is_host_special m | None -> false) && find_method c "__hash__" = None ->
     error loc "a %s is unhashable (CPython: TypeError: unhashable type: '%s'): the host class has an __eq__ and no __hash__" c.cname c.cname
   | _ -> ());
  (match t with
   | TClass c when !typed_only && may_lose_hash c -> error loc "whether a %s has a __hash__ is known only when it runs" c.cname
   | _ -> ());
  if not (hashable_decl t) then
    match what with
    | `Key -> error loc "dict keys must be %s yet" hashable_kinds
    | `Elt -> error loc "set elements must be %s yet" hashable_kinds
    | `Either -> error loc "dict keys and set elements must be %s yet (here %s)" hashable_kinds (ty_name t)

(* The bounds that are no type of their own: Ordered and Hashable, and a Protocol of the program that names them
   among its bases (`class Key(Ordered, Hashable, Protocol)`): its traits, by module and name *)
type traits = { ordered : bool; hashed : bool; numeric : bool }
let no_traits = { ordered = false; hashed = false; numeric = false }
let protocol_traits : (string * string, traits) Hashtbl.t = Hashtbl.create 8
let traits_of (globals : (string, global) Hashtbl.t) (b : A.expr) =
  match b.desc with
  | A.Name n -> (match Hashtbl.find_opt globals n with
      | Some (GTyping "Ordered") -> { no_traits with ordered = true }
      | Some (GTyping "Hashable") -> { no_traits with hashed = true }
      | Some (GTyping "Numeric") -> { no_traits with numeric = true }
      | Some (GClass c) when is_protocol c -> Option.value (Hashtbl.find_opt protocol_traits (c.cmod, c.cname)) ~default:no_traits
      | _ -> no_traits)
  | A.Tuple [ _; { desc = A.Name n; _ } ] when n = Syntax.Read_params.numeric_mark -> { no_traits with numeric = true }
  | _ -> no_traits
(* The types of snakehead.types.Numeric, a closed list: those of a body checked once for each. Decimal and
   Fraction are two in a program that loads their module (Front has it checked before every module that names Numeric). *)
let numbers = [ TInt; TFloat; TFixed I8; TFixed I16; TFixed I32; TFixed I64; TFixed U8; TFixed U16; TFixed U32; TFixed U64 ]
let numeric = ref numbers
let is_numeric ts = ts == !numeric   (* (the list itself: a program's own list of the same types is not it) *)
let bound_only loc n =
  error loc "%s is a bound, not a type of its own: write def f[T: %s](x: T)" n n

(* The generic types an annotation may name, with the form that gives their arguments. *)
let bare_generics =
  [ ("list", "list[T]"); ("dict", "dict[K, V]"); ("set", "set[T]"); ("tuple", "tuple[A, B]");
    ("Callable", "Callable[[A, B], R]"); ("Iterator", "Iterator[T]"); ("Generator", "Generator[Y, S, R]");
    ("Coroutine", "Coroutine[None, None, T]") ]

(* Whether a type meets a type parameter's bound or constraints: satisfies, defined below
   with the Protocols it checks conformance to. *)
let satisfies_hook : (ty -> tbound -> bool) ref = ref (fun _ _ -> true)

(* Annotated[T, x, ...]: T and the extras (a dataclass field's are its tags). *)
let annotated_parts menv (e : A.expr) =
  match e.desc with
  | A.Subscript ({ desc = A.Name "Annotated"; _ }, args) when Hashtbl.find_opt menv.globals "Annotated" = Some (GTyping "Annotated") -> (
    match args.desc with
    | A.Tuple (t :: (_ :: _ as xs)) -> Some (t, xs)
    | _ -> error e.loc "Annotated takes a type and at least one extra: Annotated[float, Range(0.0, 1.0)]")
  | _ -> None

(* Whether [n] names snakehead.reflect (`from snakehead import reflect`). *)
let is_reflect_module menv n = Hashtbl.find_opt menv.globals n = Some (GTyping "reflect")

(* The class of a cdata's C type by its name (Cdata_check's classes, which come later) *)
let cdata_class : (string -> cls option) ref = ref (fun _ -> None)

(* The type of `Annotated[ffi.CData, "int *"]`, `ffi` a generated module's (its name), from the C
   type's text; and back, the C type of a cdata's class where a generated module's `ffi` can
   name it (Cdata_check) *)
let cdata_annotation : (string -> A.loc -> string -> ty) ref = ref (fun _ _ _ -> TAny)
let cdata_c_type : (string -> cls -> string option) ref = ref (fun _ _ -> None)

(* What the generated module's ffi.dlopen gives, Annotated[Any, ffi.dlopen]; and whether a class is it *)
let library_type : (string -> A.loc -> ty) ref = ref (fun _ _ -> TAny)
let is_library_of : (string -> cls -> bool) ref = ref (fun _ _ -> false)

(* The generated module whose `ffi` a name of the module is *)
let ffi_module menv r = match Hashtbl.find_opt menv.globals r with Some (GModule (MCffi (cm, false))) -> Some cm | _ -> None

(* A cdata where another C type is expected, taken as cffi takes it: a `void *` (ffi.NULL) as
   another pointer type or the other way round, an array as a pointer to its items or as one of
   any length (Cdata_check) *)
let cdata_converted : (ty -> expr -> expr option) ref = ref (fun _ _ -> None)

(* The type an annotation names. *)
(* Whether an annotation or a callee is array.array: `array` of `from array import array`, or
   `array.array` of `import array` *)
let is_array_type menv (e : A.expr) = match e.desc with
  | A.Name n ->
    (match Hashtbl.find_opt menv.globals n with
     | Some g -> g = GTyping "array"
     (* in a type's own text (ty_name's), which the inference reads back, placed on line 1 *)
     | None -> n = "array" && e.loc.line = 1)
  | A.Attribute ({ desc = A.Name m; _ }, ("array" | "ArrayType")) -> Hashtbl.find_opt menv.globals m = Some (GModule MArray)
  | _ -> false

(* typing's names of the built-in types, from before `list[int]`; a LiteralString is a str (which one, a type checker says) *)
let typing_names =
  [ ("List", "list"); ("Dict", "dict"); ("Set", "set"); ("FrozenSet", "frozenset"); ("Tuple", "tuple"); ("Type", "type"); ("Text", "str"); ("LiteralString", "str"); ("SupportsIndex", "int") ]

(* A result of Never or NoReturn: the function does not come back (Decl.never_returns) *)
let is_never menv (e : A.expr) = match e.desc with
  | A.Name (("Never" | "NoReturn") as n) -> Hashtbl.find_opt menv.globals n = Some (GTyping n)
  | _ -> false

(* The T of a result TypeIs[T] *)
let rec type_is_of menv (r : A.expr) = match r.desc with
  | A.Subscript ({ desc = A.Name "TypeIs"; _ }, t) when Hashtbl.find_opt menv.globals "TypeIs" = Some (GTyping "TypeIs") -> Some t
  | A.Constant (A.Str s) when String.starts_with ~prefix:"TypeIs" s -> type_is_of menv (W.parse_string_annotation r.loc s)
  | _ -> None

(* The modules written as dynamic code (`# snakehead: mode=python`, or a REPL chunk): their
   unannotated names are Anys (Dynamic.module_), and an Any is used there without narrowing,
   each use a dynamic operation (Dyn) that only the register VM runs. *)
let dynamic_mods : (string, unit) Hashtbl.t = Hashtbl.create 4
(* What each module is written in (Syntax.Dialect): one of dynamic code whose types are all known is no dynamic_mods'. None said: the default.
   Lifetime: one load *)
let dialects : (string, Syntax.Dialect.t) Hashtbl.t = Hashtbl.create 4
(* The private names of a module, by its C++ name, that a module of dynamic code reads all the same (from m import _x): exported. Lifetime: one load *)
let opened : (string * string, unit) Hashtbl.t = Hashtbl.create 4
let dialect_of m = Option.value (Hashtbl.find_opt dialects m) ~default:Syntax.Dialect.default

(* The keys of TypedDicts that are ReadOnly[...]: the class's module and name, the key. Lifetime: one program *)
let read_only : (string * string * string, unit) Hashtbl.t = Hashtbl.create 8

(* The modules with the marker that are checked as ordinary ones (docs/design/dynamic-speed.md, 1): their
   types are inferred, and an int never becomes a float in a place without a written hint, where an
   ordinary module converts it and CPython does not. *)
let marked_mods : (string, unit) Hashtbl.t = Hashtbl.create 4
(* ... those of them whose functions have all their hints in the source: programs that are no dynamic code but by the marker *)
let hinted_mods : (string, unit) Hashtbl.t = Hashtbl.create 4
(* The dynamic modules with types inferred but for some names (Anys), a part of dynamic_mods. In them a
   conversion that CPython would not make is an error, which makes one of its names an Any: of an Any
   to a type no hint gives, and a copy of a list made into an Any. *)
let mixed_mods : (string, unit) Hashtbl.t = Hashtbl.create 4

(* The class or Enum [n] of a module of dynamic code, where the program has one of the name alone *)
let class_elsewhere n : ty option =
  let found = Hashtbl.fold (fun md g acc ->
      if not (Hashtbl.mem mixed_mods md || Hashtbl.mem marked_mods md) then acc
      else match Hashtbl.find_opt g n with
        | Some (GClass c) when c.cmod = md && c.tparams = [] && c.chost = None && not c.cbuiltin -> TClass c :: acc
        | Some (GEnum en) when en.emod = md -> TEnum en :: acc
        | _ -> acc) pctx.module_globals [] in
  match found with [ t ] -> Some t | _ -> None

let rec ann_ty menv (e : A.expr) : ty =
  let of_typing n = Hashtbl.find_opt menv.globals n = Some (GTyping n) in
  (* a Protocol says nothing in dynamic code, as in CPython (Syntax.Dyn_protocols) *)
  let protocol n = match Hashtbl.find_opt menv.globals n with
    | Some (GClass c) -> Hashtbl.mem Syntax.Dyn_protocols.names (c.cmod, c.cname) || (is_protocol c && not (Stdmods.is_std_module c.cmod))
    | _ -> false in
  match e.desc with
  | (A.Name n | A.Subscript ({ desc = A.Name n; _ }, _)) when Hashtbl.mem dynamic_mods !cur_mod && protocol n -> TAny
  | A.Name n when List.mem_assoc n typing_names && of_typing n -> ann_ty menv { e with desc = A.Name (List.assoc n typing_names) }
  | A.Subscript (({ desc = A.Name n; _ } as g), args) when List.mem_assoc n typing_names && of_typing n ->
    ann_ty menv { e with desc = A.Subscript ({ g with desc = A.Name (List.assoc n typing_names) }, args) }
  | A.Name "NoneType" when of_typing "NoneType" -> TNone
  | A.Name n when is_never menv e -> error e.loc "%s is supported as a function's result alone yet" n
  | A.Name "TypeIs" when of_typing "TypeIs" -> error e.loc "TypeIs needs the type it tells of: TypeIs[T]"
  | A.Subscript ({ desc = A.Name "TypeIs"; _ }, _) when of_typing "TypeIs" ->
    error e.loc "TypeIs[T] is supported as the whole result of a function alone (it tells of the argument)"
  (* (a type checker refuses the writes) *)
  | A.Subscript ({ desc = A.Name "ReadOnly"; _ }, t) when of_typing "ReadOnly" -> ann_ty menv t
  (* (abs() of a number is of its own type) *)
  | A.Subscript ({ desc = A.Name "SupportsAbs"; _ }, t) when of_typing "SupportsAbs" ->
    (match ann_ty menv t with
     | (TInt | TFloat | TFixed _) as t -> t
     | t -> error e.loc "SupportsAbs[%s] is not supported yet (SupportsAbs[int] and SupportsAbs[float] are)" (ty_name t))
  (* (a parameter's: Syntax.Typing_forms) *)
  | A.Name (("SupportsInt" | "SupportsFloat") as n) when of_typing n && not (List.mem n fctx.type_vars) ->
    error e.loc "%s is supported only as the whole type of a parameter of a module's function or a method (not __init__), in typed code: write int, float or int | float" n
  | A.Name n when String.length n > 0 && n.[0] = '?' -> TVar n   (* an inference run's placeholder (Implicit) *)
  | A.Name "int" -> TInt
  | A.Name n when n = Syntax.Decorate.any_name -> TAny
  | A.Name "float" -> TFloat
  | A.Name "bool" -> TBool
  | A.Name "str" -> TStr
  | A.Name "bytes" -> TBytes
  | A.Name "bytearray" -> TByteArray
  | A.Constant A.None_ -> TNone
  | A.Constant (A.Str s) -> ann_ty menv (W.parse_string_annotation e.loc s)
  | A.Name n when List.mem n fctx.type_vars -> TVar n
  | A.Name n when Hashtbl.find_opt menv.globals n = Some (GTyping "Self") -> (
    match (if fctx.self_of <> None then fctx.self_of else fctx.cls) with
    | None -> error e.loc "Self type is only allowed in annotations within class definition (in an Enum's method it is not supported yet)"
    | Some _ when fctx.self_ann = `Static -> error e.loc "Static methods cannot use Self type"
    | Some c when c.ckind = CKProtocol -> error e.loc "Self in a Protocol is not supported yet"
    | Some c -> TClass (self_class c))
  (* array.array[int], array.array[float] (Array_check) *)
  | A.Subscript (a, t) when is_array_type menv a -> (
    match ann_ty menv t with
    | (TInt | TFloat) as t -> TArray t
    | t -> error e.loc "array[%s] is not supported: an array holds ints (array[int]) or floats (array[float])" (ty_name t))
  | _ when is_array_type menv e -> error e.loc "write array[int] or array[float] (mypy --strict: missing type arguments for generic type)"
  (* concurrent.futures's (jobs, SPEC.md 5.3) *)
  | A.Subscript ({ desc = A.Name n; _ }, t) when Hashtbl.find_opt menv.globals n = Some (GTyping "Future") -> TJob (ann_ty menv t)
  | A.Name n when Hashtbl.find_opt menv.globals n = Some (GTyping "Future") ->
    error e.loc "write Future[T], T the type of the job's result (a bare Future has an implicit Any argument, which mypy --strict rejects)"
  | A.Name n when Hashtbl.find_opt menv.globals n = Some (GTyping "InterpreterPoolExecutor") -> TExecutor
  | A.Name n when traits_of menv.globals e <> no_traits -> bound_only e.loc n
  | A.Name n when (match Hashtbl.find_opt menv.globals n with Some (GTyping _) -> fixed_of_name n <> None | _ -> false) ->
    TFixed (Option.get (fixed_of_name n))
  | A.Attribute ({ desc = A.Name "snakehead" | A.Attribute ({ desc = A.Name "snakehead"; _ }, "types"); _ }, n) when fixed_of_name n <> None ->
    TFixed (Option.get (fixed_of_name n))
  | A.Subscript ({ desc = A.Name n; _ }, args)
    when (match Hashtbl.find_opt menv.globals n with Some (GClass c) -> c.tparams <> [] | _ -> false) ->
    (* an instance of a generic class: Box[int] *)
    let g = match Hashtbl.find menv.globals n with GClass c -> c | _ -> assert false in
    let args = match args.desc with A.Tuple ts -> ts | _ -> [ args ] in
    if List.length args <> List.length g.tparams then
      error e.loc "%s takes %d type argument(s), not %d" n (List.length g.tparams) (List.length args);
    let tys = List.map (fun (a : A.expr) ->
        let t = ann_ty menv a in
        (* (a thread pool's Future[None]: a Future[Any], which gives None) *)
        let t = if t = TNone && is_pool_future g then TAny else t in
        if t = TNone then error a.loc "None as a type argument is not supported yet";
        t) args in
    (* each argument meets its parameter's bound or constraints (a type parameter of the code
       naming it is checked where that code is instantiated) *)
    (* (its bounds are names of the module that defines it) *)
    let home = match Hashtbl.find_opt pctx.module_globals g.cmod with Some globals -> { globals } | None -> menv in
    let bounds = type_param_bounds home g.tparams in
    List.iter2 (fun (p : A.type_param) ((a : A.expr), t) ->
        match List.assoc_opt p.tname bounds with
        | Some b when not (has_type_var t) && not (!satisfies_hook t b) ->
          error a.loc "%s[%s]: %s does not meet the bound or constraints of %s" n (ty_name t) (ty_name t) p.tname
        | _ -> ()) g.tparams (List.combine args tys);
    if g.ckind = CKProtocol then begin
      let inside = match fctx.cls with Some c -> c.ckind = CKProtocol | None -> !as_base in
      List.iter2 (fun (a : A.expr) t ->
          if has_type_var t && not inside then
            error a.loc "%s[%s], a Protocol given a type parameter of a function or a class, is not supported yet: give it a type" n (ty_name t)) args tys;
      TClass (if inside && List.for_all2 (fun (p : A.type_param) t -> equal_ty t (TVar p.tname)) g.tparams tys && (match fctx.cls with Some c -> c == g | None -> false) then g else protocol_instance ~written:args e.loc g tys)
    end else
    (match given_class g tys with Some c -> TClass c | None -> TClass (instantiate g tys))
  | A.Name n -> (
    match Hashtbl.find_opt menv.globals n with
    (* a bare generic in dynamic code is one of Anys, as mypy takes it (SPEC.md 3.2) *)
    | Some (GClass c) when c.tparams <> [] && Hashtbl.mem dynamic_mods !cur_mod -> TClass (instantiate c (List.map (fun _ -> TAny) c.tparams))
    | Some (GClass c) when c.tparams <> [] ->
      error e.loc "the generic class %s needs its type arguments here: %s[%s]" n n
        (String.concat ", " (List.map (fun (p : A.type_param) -> p.tname) c.tparams))
    | Some (GClass c) -> TClass c
    | Some (GEnum en) -> TEnum en
    | Some (GAlias t) -> t
    | Some (GTyping "TracebackType") -> TTraceback
    | Some (GTyping "Any") -> TAny
    | None when n = Syntax.Exit_args.traceback -> TTraceback
    | None when n = "object" -> TAny   (* SPEC.md 8.1 item 30: the Any-like top type *)
    | _ when n = "list" && Hashtbl.mem dynamic_mods !cur_mod -> TList TAny
    | _ when n = "tuple" && Hashtbl.mem dynamic_mods !cur_mod -> TTupleOf TAny
    (* (no dict or set has keys of any type but as an Any) *)
    | _ when (n = "dict" || n = "set" || n = "frozenset") && Hashtbl.mem dynamic_mods !cur_mod -> TAny
    | _ when List.mem_assoc n bare_generics ->
      (* mypy --strict (disallow_any_generics): a bare generic type would have Any arguments *)
      error e.loc "%s needs its type arguments: write %s (a bare generic type has implicit Any arguments, which mypy --strict rejects)"
        n (List.assoc n bare_generics)
    (* a cdata's class (Cdata_check), which a program cannot name: only in a type's own text
       (ty_name's), which the inference reads back, placed on line 1 *)
    | None when e.loc.line = 1 && !cdata_class n <> None -> TClass (Option.get (!cdata_class n))
    (* (so is a class of another module of dynamic code, whose objects this one holds without an import of it: the only one of
       the name in the program) *)
    | None when e.loc.line = 1 && (Hashtbl.mem mixed_mods !cur_mod || Hashtbl.mem marked_mods !cur_mod) && class_elsewhere n <> None ->
      Option.get (class_elsewhere n)
    | _ -> (
      (* a class of a module the program reads but this one does not import (a host stub's) *)
      match List.find_opt (fun (c : cls) -> c.cname = n && c.chost <> None) !all_classes with
      | Some c when py_module_of c <> "" -> error e.loc "unknown type %s: import it (from %s import %s)" n (py_module_of c) n
      | _ -> cycle_not_ready e.loc n; error e.loc "unknown type %s" n))
  | A.Subscript ({ desc = A.Name "Literal"; _ }, args) when Hashtbl.find_opt menv.globals "Literal" = Some (GTyping "Literal") ->
    literal_ann menv e.loc (match args.desc with A.Tuple ts -> ts | _ -> [ args ])
  | A.Subscript ({ desc = A.Name n; _ }, base) when String.starts_with ~prefix:Syntax.New_types.form n ->
    let k = String.length Syntax.New_types.form in
    let name = String.sub n k (String.length n - k) in
    (match ann_ty menv base with
     | (TInt | TFloat | TStr | TBytes) as t -> TLiteral (t, [ LStr (Printf.sprintf "%s%s.%s" new_type_mark !Hir.cur_mod name) ])
     | t -> error base.loc "NewType of a %s is not supported yet (of int, float, str and bytes it is)" (ty_name t))
  (* os.PathLike[str]: the Protocol of stdlib/os, which is of strs alone; as are its DirEntry and
     tempfile's TemporaryDirectory, generic in typeshed *)
  | A.Subscript ({ desc = A.Name n; _ }, { desc = A.Name "str"; _ })
    when (match Hashtbl.find_opt menv.globals n with
        | Some (GClass c) -> List.mem c.cname [ "PathLike"; "DirEntry"; "TemporaryDirectory" ] && Stdmods.is_std_module c.cmod | _ -> false) ->
    ann_ty menv { e with desc = A.Name n }
  (* ExceptionGroup[ValueError]: its exceptions are BaseExceptions to the checker *)
  | A.Subscript (({ desc = A.Name n; _ } as c), _)
    when (match Hashtbl.find_opt menv.globals n with Some (GClass c) -> is_group c || is_base_group c | _ -> false) -> ann_ty menv c
  | A.Subscript ({ desc = A.Name "list"; _ }, t) -> TList (ann_ty menv t)
  | A.Subscript ({ desc = A.Name "tuple"; _ }, { desc = A.Tuple [ t; { desc = A.Constant A.Ellipsis; _ } ]; _ }) ->
    TTupleOf (ann_ty menv t)
  | A.Subscript ({ desc = A.Name "tuple"; _ }, args)
    when List.exists (fun (t : A.expr) -> match t.desc with A.Starred _ -> true | _ -> false) (match args.desc with A.Tuple ts -> ts | _ -> [ args ]) ->
    error e.loc "a tuple type with items unpacked in it (*tuple[T, ...]) is not supported yet: write tuple[A, B] of a fixed length, or tuple[T, ...]"
  | A.Subscript ({ desc = A.Name "tuple"; _ }, { desc = A.Tuple ts; _ }) ->
    TTuple (List.map (ann_ty menv) ts)
  | A.Subscript ({ desc = A.Name "tuple"; _ }, t) -> TTuple [ ann_ty menv t ]
  | A.Subscript ({ desc = A.Name "Iterator"; _ }, t) -> TIter (ann_ty menv t)
  | A.Subscript ({ desc = A.Name (("dict_keys" | "dict_values" | "dict_items") as n); _ }, { desc = A.Tuple [ k; v ]; _ })
    when Stdmods.in_std_module () && Hashtbl.find_opt menv.globals n = Some (GTyping n) ->
    (* a standard module's method giving a view of the dict it holds (_collections_abc's names) *)
    TDictView ((match n with "dict_keys" -> VKeys | "dict_values" -> VValues | _ -> VItems), ann_ty menv k, ann_ty menv v)
  | A.Subscript ({ desc = A.Name "Iterable"; _ }, t) when Stdmods.in_std_module () ->
    (* a standard module's parameter: an iterator, which a call makes of a list or a str
       (Check.infer_generic), as CPython's C code calls iter() on what it is given *)
    TIter (ann_ty menv t)
  | A.Subscript ({ desc = A.Name ("Iterable" | "Sequence" | "Mapping" as n); _ }, _) when Hashtbl.find_opt menv.globals n = Some (GTyping n) ->
    error e.loc "%s is supported as the type of a parameter of a module's function or a method, alone or with None, or as its type parameter's bound: write %s here"
      n (match n with "Iterable" -> "list[T] or Iterator[T]" | "Sequence" -> "list[T] or tuple[T, ...]" | _ -> "dict[K, V]")
  | A.Subscript ({ desc = A.Name "Generator"; _ }, { desc = A.Tuple [ y; s; r ]; _ }) ->
    TGen (ann_ty menv y, ann_ty menv s, ann_ty menv r)
  | A.Subscript ({ desc = A.Name "Generator"; _ } as g, args) when (match args.desc with A.Tuple ts -> List.length ts = 2 | _ -> true) ->
    (* (S and R are None where they are left out) *)
    let none = A.mk (A.Constant A.None_) args.loc in
    ann_ty menv { e with desc = A.Subscript (g, { args with desc = A.Tuple (match args.desc with A.Tuple ts -> ts @ [ none ] | _ -> [ args; none; none ]) }) }
  | A.Subscript ({ desc = A.Name "Generator"; _ }, _) -> error e.loc "write Generator[Y, S, R] (from collections.abc)"
  | A.Subscript ({ desc = A.Name "Coroutine"; _ }, { desc = A.Tuple [ { desc = A.Constant A.None_; _ }; { desc = A.Constant A.None_; _ }; t ]; _ }) ->
    TCoro (ann_ty menv t)
  | A.Subscript ({ desc = A.Name "Coroutine"; _ }, _) -> error e.loc "write Coroutine[None, None, T] (from collections.abc)"
  | A.Subscript ({ desc = A.Name "Callable"; _ }, { desc = A.Tuple [ { desc = A.List ps; _ }; r ]; _ })
    when Hashtbl.find_opt menv.globals "Callable" = Some (GTyping "Callable") ->
    TFunc (List.map (ann_ty menv) ps, ann_ty menv r)
  | A.Subscript ({ desc = A.Name "Callable"; _ }, _) -> error e.loc "write Callable[[A, B], R] (from collections.abc)"
  | A.Subscript ({ desc = A.Name "type"; _ }, { desc = A.Name "BaseException"; _ }) -> TExcType
  | A.Subscript ({ desc = A.Name "type"; _ }, t) -> (
    (* a type object (reflection's step 2, SPEC.md 3.6): a class's, an Enum's, a built-in
       scalar's, or any (type[Any]) *)
    match ann_ty menv t with
    | TClass c when c.tparams = [] && c.targs = [] && not (is_protocol c) -> TType (TClass c)
    | (TEnum _ | TInt | TFloat | TBool | TStr | TAny) as b -> TType b
    | TVar _ as b -> TType b   (* def register[T](cls: type[T]) -> type[T] *)
    | b -> error t.loc "type[%s] is not supported yet (a class, an Enum, int, float, bool, str or Any)" (ty_name b))
  | A.Subscript ({ desc = A.Name "Optional"; _ }, t) when Hashtbl.find_opt menv.globals "Optional" = Some (GTyping "Optional") ->
    (* Optional[T] (from typing) is T | None *)
    union_ty e.loc [ (t.loc, ann_ty menv t); (e.loc, TNone) ]
  | A.Subscript ({ desc = A.Name "Union"; _ }, args) when Hashtbl.find_opt menv.globals "Union" = Some (GTyping "Union") ->
    (* Union[A, B] (from typing) is A | B *)
    union_ann e.loc (List.map (fun (x : A.expr) -> (x.loc, ann_ty menv x)) (match args.desc with A.Tuple ts -> ts | _ -> [ args ]))
  | A.BinOp (_, A.BitOr, _) ->
    let rec leaves (x : A.expr) = match x.desc with A.BinOp (a, A.BitOr, b) -> leaves a @ leaves b | _ -> [ x ] in
    let ls = leaves e in
    (* (a dict or a set of dynamic code, held as an Any, beside another type: an Any holds either) *)
    let held (x : A.expr) = match x.desc with
      | A.Name ("dict" | "set" | "frozenset") -> Hashtbl.mem dynamic_mods !cur_mod && ann_ty menv x = TAny
      | _ -> false in
    let none (x : A.expr) = x.desc = A.Constant A.None_ in
    if List.exists held ls && List.exists (fun x -> not (held x || none x)) ls then (List.iter (fun x -> if not (none x) then ignore (ann_ty menv x)) ls; TAny)
    else union_ann e.loc (List.map (fun (x : A.expr) -> (x.loc, ann_ty menv x)) ls)
  | A.Subscript ({ desc = A.Name n; _ }, { desc = A.Tuple [ k; v ]; _ }) when n = Syntax.Memo.table ->
    (* functools.cache's: a tuple of the arguments, each of a type that can be a key itself *)
    let kt = ann_ty menv k in
    (match kt with
     | TTuple ts ->
       List.iter (fun t ->
           if not (hashable t) then
             error k.loc "a cached function's parameters are its key, and a %s is not hashable or not supported in one yet" (ty_name t);
           require_hashable `Key k.loc t) ts
     | _ -> ());
    TDict (kt, ann_ty menv v)
  | A.Subscript ({ desc = A.Name "dict"; _ }, { desc = A.Tuple [ k; v ]; _ }) ->
    let kt = ann_ty menv k in
    require_hashable ~decl:true `Key k.loc kt;
    TDict (kt, ann_ty menv v)
  | A.Subscript ({ desc = A.Name "set"; _ }, t) ->
    let et = ann_ty menv t in
    require_hashable ~decl:true `Elt t.loc et;
    TSet et
  | A.Subscript ({ desc = A.Name "frozenset"; _ }, t) ->
    let et = ann_ty menv t in
    require_hashable ~decl:true `Elt t.loc et;
    TFrozenSet et
  | A.Subscript ({ desc = A.Name "dict"; _ }, _) -> error e.loc "write dict[K, V] or set[T]"
  | A.Subscript ({ desc = A.Name "Annotated"; _ }, _) when annotated_parts menv e <> None -> (
    match Option.get (annotated_parts menv e) with
    (* a cdata: the first extra says its C type (docs/ffi.md, "snakehead.ffi") *)
    | { desc = A.Attribute ({ desc = A.Name r; _ }, "CData"); _ }, x :: _ when ffi_module menv r <> None -> (
      match x.desc with
      | A.Constant (A.Str text) -> !cdata_annotation (Option.get (ffi_module menv r)) x.loc text
      | _ -> error x.loc "Annotated[%s.CData, ...] takes the C type as a literal string: Annotated[%s.CData, \"int *\"]" r r)
    (* a library that ffi.dlopen opened *)
    | { desc = A.Name "Any"; _ }, [ { desc = A.Attribute ({ desc = A.Name r; _ }, "dlopen"); loc } ] when ffi_module menv r <> None ->
      !library_type (Option.get (ffi_module menv r)) loc
    | t, _ -> ann_ty menv t)
  | A.Attribute ({ desc = A.Name r; _ }, "Kind") when is_reflect_module menv r -> TEnum Reflect_types.kind_enum
  | A.Attribute ({ desc = A.Name r; _ }, "FieldInfo") when is_reflect_module menv r -> TClass Reflect_types.field_info
  | A.Subscript ({ desc = A.Attribute ({ desc = A.Name r; _ }, ("Method0" | "Method1" | "Method2" | "Method3" | "Method4" as m)); _ }, args)
    when is_reflect_module menv r ->
    (* reflect.MethodN[R, A1, ..., An]: a method read by name (step 3), a function value of that signature *)
    let ts = List.map (fun (t : A.expr) -> match t.desc with A.Constant A.None_ -> TNone | _ -> ann_ty menv t)
        (match args.desc with A.Tuple xs -> xs | _ -> [ args ]) in
    let n = Char.code m.[6] - Char.code '0' in
    if List.length ts <> n + 1 then
      error e.loc "reflect.%s takes the return type and %s" m
        (match n with 0 -> "no parameter type" | 1 -> "one parameter type" | n -> string_of_int n ^ " parameter types");
    TFunc (List.tl ts, List.hd ts)
  | A.Attribute ({ desc = A.Name r; _ }, n) when is_reflect_module menv r -> error e.loc "snakehead.reflect has no type %s" n
  | A.Attribute ({ desc = A.Name r; _ }, "CData") when ffi_module menv r <> None ->
    error e.loc "%s.CData alone does not say the C type: write Annotated[%s.CData, \"int *\"] (from typing import Annotated)" r r
  | A.Attribute _ when W.dotted_name e <> None ->
    (* module.Class (in a string annotation: the module loader rewrote the others) *)
    ann_ty menv { e with desc = A.Name (Option.get (W.dotted_name e)) }
  | A.Subscript (({ desc = A.Attribute _; _ } as f), args) when W.dotted_name f <> None ->
    (* module.Class[T], as inference may write a generic class that `import module` gives *)
    ann_ty menv { e with desc = A.Subscript ({ f with desc = A.Name (Option.get (W.dotted_name f)) }, args) }
  | A.List [ _ ] -> error e.loc "[...] is not a type: write list[T] for a list"
  | A.List _ -> error e.loc "[...] is not a type: write list[T] for a list, tuple[A, B] for a tuple"
  | _ -> error e.loc "unsupported type annotation"

(* Literal[v, ...]: ints, strs, bools or members of one Enum, all of one type (mypy would
   read Literal[1, 'a'] as a union, which the subset does not have yet). *)
and literal_ann menv loc (args : A.expr list) =
  let one (a : A.expr) =
    match a.desc with
    | A.Constant (A.Int s) -> (
      match Int64.of_string_opt s with
      | Some n when Syntax.Int_mode.fits n -> (TInt, LInt n)
      | _ -> error a.loc "integer literal beyond %d bits" (Syntax.Int_mode.word_bits ()))
    | A.UnaryOp (A.USub, { desc = A.Constant (A.Int s); _ }) -> (
      match Int64.of_string_opt ("-" ^ s) with
      | Some n when Syntax.Int_mode.fits n -> (TInt, LInt n)
      | _ -> error a.loc "integer literal beyond %d bits" (Syntax.Int_mode.word_bits ()))
    | A.Constant (A.Str s) -> (TStr, LStr s)
    | A.Constant (A.Bool v) -> (TBool, LBool v)
    | A.Attribute ({ desc = A.Name n; _ }, m) -> (
      match Hashtbl.find_opt menv.globals n with
      | Some (GEnum en) -> (
        match List.find_index (fun (x, _) -> x = m) en.members with
        | Some k -> (TEnum en, LEnum k)
        | None -> (
          match List.assoc_opt m en.ealiases with
          | Some k -> (TEnum en, LEnum k)
          | None -> error a.loc "%s has no member %s" en.ename m))
      | _ -> error a.loc "a Literal value must be an int, a str, a bool or an Enum member")
    | A.Constant A.None_ -> error a.loc "Literal[None] is not supported yet: write None"
    | _ -> error a.loc "a Literal value must be an int, a str, a bool or an Enum member" in
  match List.map one args with
  | [] -> error loc "Literal[] needs a value"
  | ((b, _) :: _) as vs ->
    List.iter2 (fun (a : A.expr) (t, _) ->
        if not (equal_ty t b) then
          error a.loc "a Literal of values of different types (%s and %s) is not supported yet" (ty_name b) (ty_name t)) args vs;
    literal_ty b (List.map snd vs)

(* The bounds and constraints of type parameters: `T: Shape` (a class, or int, float, str,
   bool) and `T: (int, str)`. *)
and type_param_bounds ?home menv (tps : A.type_param list) =
  match home with
  (* (another module's: its hints are read as there, where a class is no Any that dynamic code has) *)
  | Some m when m <> !cur_mod ->
    let was = !cur_mod in
    cur_mod := m;
    Fun.protect ~finally:(fun () -> cur_mod := was) (fun () -> type_param_bounds menv tps)
  | _ ->
  let plain (b : A.expr) =
    let t = ann_ty menv b in
    if has_type_var t then error b.loc "a bound that names a type parameter is not supported yet";
    let rec one = function
      | TInt | TFloat | TStr | TBool | TBytes | TByteArray | TClass _ -> true
      | TTuple (_ :: _ as ts) -> List.for_all one ts
      | _ -> false in
    (match t with
     | t when one t -> ()
     | t -> error b.loc "a bound of type %s is not supported yet (a class, int, float, str, bool, bytes, bytearray or a tuple of those is)" (ty_name t));
    t in
  List.filter_map (fun (t : A.type_param) ->
      match t.tbound with
      | None -> None
      | Some b when traits_of menv.globals b <> no_traits -> (
          match b.desc with
          | _ when (traits_of menv.globals b).ordered -> Some (t.tname, TOrdered)
          | _ when (traits_of menv.globals b).numeric -> Some (t.tname, TConstraints !numeric)
          (* (what is given for one that is hashed: Passes.hashed_type_args) *)
          | A.Name n -> (match Hashtbl.find_opt menv.globals n with
              | Some (GClass p) when p.fields <> [] || p.methods <> [] -> Some (t.tname, TBound (TClass p))
              | _ -> None)
          | _ -> None)
      | Some { desc = A.Tuple cs; loc } ->
        if List.length cs < 2 then error loc "a type parameter needs two constraints or more";
        let ts = List.map plain cs in
        List.iter (fun a -> if List.length (List.filter (equal_ty a) ts) > 1 then error loc "%s is given twice" (ty_name a)) ts;
        if List.length (List.filter is_cdata_class ts) > 1 then
          error loc "two cdata as constraints of a type parameter are not supported: write one function for each C type (an array is taken where a pointer to its items is)";
        Some (t.tname, TConstraints ts)
      | Some b -> Some (t.tname, TBound (plain b))) tps

(* Whether a value of type [t] may be stored where a [target] is expected as it is. *)
(* A `T | Any` (TMaybe) as the `T | None` it is held as *)
let held = function TMaybe t -> or_none t | t -> t

let rec assignable ~target (t : ty) =
  equal_ty target t
  ||
  match (held target, held t) with
  | TOptional _, TNone -> true
  | TOptional a, TOptional b -> assignable ~target:a b   (* Sub | None where Base | None *)
  | TOptional a, b -> assignable ~target:a b
  | TClass d, TClass c -> subclass c d   (* a subclass where its base is expected *)
  | TType (TClass d), TType (TClass c) -> subclass c d   (* type[Sub] where type[Base] is *)
  | TType (TClass d), TType (TVar n) -> (match bound_of n with Some (TBound (TClass c)) -> subclass c d | _ -> false)
  | TType TAny, TType _ -> true
  | TIter a, TGen (b, _, _) -> equal_ty a b   (* a generator is an iterator *)
  | TExcType, TType (TClass c) ->
    (* an exception class's type object where a type[BaseException] is expected *)
    let rec root (k : cls) = match k.base with Some b -> root b | None -> k in
    let r = root c in
    r.cbuiltin && r.cname = "BaseException"
  | TLiteral (b, ls), TLiteral (b', ms) -> equal_ty b b' && List.for_all (fun m -> List.mem m ls) ms
  | b, TLiteral (b', _) -> equal_ty b b'   (* Literal['a'] where a str is expected *)
  | _ -> false

(* Whether a value of type [t] is stored in the union [target] as it is: a member's value (or a
   subclass's), or a union of some of the members. *)
let member_of_union ~target (t : ty) =
  match (held target, held t) with
  | TUnion ts, TUnion us -> List.for_all (fun u -> List.exists (fun m -> assignable ~target:m u) ts) us
  | TUnion ts, _ -> List.exists (fun m -> assignable ~target:m t) ts
  | _ -> false

(* -- Protocols ------------------------------------------------------------------------ *)

(* The methods of classes of dynamic code whose objects a Protocol of typed code takes, with other types than the Protocol's: by the class's module,
   its name and the method, the Protocol's module and name, and the signature where that names no class. The program is loaded again, with a
   bridge of the Protocol's signature over each (Decl.protocol_bridges). Lifetime: one program *)
let wanted_bridges : (string * string * string, string * string * signature option) Hashtbl.t = Hashtbl.create 4
let want_bridge (c : cls) (p : cls) (pm : meth) (cm : meth) =
  let c = generic_of c and key = (cm.mcls.cmod, cm.mcls.cname, cm.mname) in
  let open_ (s : signature) = List.exists Implicit.open_param s.params || Implicit.is_placeholder s.ret in
  let rec plain = function
    | TInt | TFloat | TBool | TStr | TBytes | TNone | TAny -> true
    | TList t | TOptional t | TTupleOf t | TSet t -> plain t
    | TTuple ts | TUnion ts -> List.for_all plain ts
    | TDict (k, v) -> plain k && plain v
    | _ -> false in
  if (Hashtbl.mem dynamic_mods c.cmod || Hashtbl.mem mixed_mods c.cmod) && Hashtbl.mem dynamic_mods cm.mcls.cmod && not (Hashtbl.mem wanted_bridges key)
     && not (open_ pm.msig || open_ cm.msig) then begin
    let shape = if List.for_all (fun (q : param) -> plain q.pty && q.pdefault = None) pm.msig.params && plain pm.msig.ret then Some pm.msig else None in
    Hashtbl.replace wanted_bridges key (p.cmod, p.cname, shape);
    raise Class_consts.Load_again
  end

(* Why class [c] does not conform to Protocol [p] (None when it does): every attribute of p is
   one of c's of the same type (mypy's invariance), every method of p one of c's taking the same
   types and giving the same type (or a subclass of a class). A class conforms by its members
   alone (structural subtyping); each check that passes makes c's methods implementations of
   p's, which a call through p may run (the effects and escape analyses read them as
   overrides). *)
(* Whether an object of [c] may have a value of its own, or of a class below, where [c] has the method [name] (Dynamic.given) *)
let own_value_over ?(known = false) (c : cls) name =
  (* (a name of the compiler's: no program stores it) *)
  not (String.starts_with ~prefix:own_prefix name) &&
  let dynamic (c : cls) = Hashtbl.mem dynamic_mods c.cmod in
  let rec above (c : cls) = dynamic c || (match c.base with Some b -> above b | None -> false) in
  Hashtbl.length dynamic_mods > 0 && Dynamic.is_stored name
  (* (a private one of a standard module's that CPython's class has not: what a program stores by that name is a member of its own) *)
  && not (has_ours c name || String.starts_with ~prefix:"_snk_" name)
  (* (nor the method behind a bridge, whose name no program has: the bridge calls it, Decl.is_bridge) *)
  && not (String.starts_with ~prefix:Hir.own_prefix name)
  && Dynamic.given ~first:(above c) ~known c.cname name

let rec conform_error (c : cls) (p : cls) : string option =
  if c == p then None
  else if c.value then Some (c.cname ^ " is a value struct (a frozen dataclass or NamedTuple of values), which cannot be used as a Protocol yet")
  else if c.chost <> None || c.cbuiltin then Some (c.cname ^ " is a host or built-in class, which cannot be used as a Protocol yet")
  else begin
    !ensure_fields_hook (generic_of c);
    let field_err (pf : field) =
      match find_field c pf.fname with
      | None when (match find_method c pf.fname with Some m -> is_property m | None -> false) ->
        Some (Printf.sprintf "its %s is a property, where %s's is an attribute, which can be assigned too (declare it in %s as a property to read it only)" pf.fname p.cname p.cname)
      | None -> Some (Printf.sprintf "it has no attribute %s" pf.fname)
      | Some _ when has_class_value c pf.fname -> Some (Printf.sprintf "its attribute %s is the class's where the object has none, which is not supported yet" pf.fname)
      | Some f ->
        let t = member_ty c f.fty in
        if equal_ty t pf.fty then None
        else Some (Printf.sprintf "its attribute %s is of type %s, where %s's is of type %s" pf.fname (ty_name t) p.cname (ty_name pf.fty)) in
    let sig_text ps r = "(" ^ String.concat ", " (List.map ty_name ps) ^ ") -> " ^ ty_name r in
    let gives t u = equal_ty t u || (match (u, t) with TClass b, TClass d -> not (is_protocol b) && subclass d b | _ -> false) in
    (* (what is only read: an object where one or None is expected too, the same pointer) *)
    let reads t u = gives t u || (match (u, t) with TOptional (TClass _ as b), (TClass _ as d | TOptional (TClass _ as d)) -> gives d b | _ -> false) in
    (* (a bridge of the Protocol's types over a method of dynamic code is what the call through the Protocol takes) *)
    let method_of n = match plain_method c n with Some m when List.mem_assq m !Hir.bridges -> Some m | _ -> find_method c n in
    let meth_err (pm : meth) =
      match method_of pm.mname with
      (* a property is only read: a property of the class or a field gives it, of its type or of a class below it *)
      | found when is_property pm ->
        let had what t =
          if reads t pm.msig.ret then None
          else Some (Printf.sprintf "its %s %s is of type %s, where %s's is of type %s" what pm.mname (ty_name t) p.cname (ty_name pm.msig.ret)) in
        (match found, find_field c pm.mname with
         | Some cm, _ when is_property cm -> had "property" (member_ty c cm.msig.ret)
         | Some _, _ -> Some (Printf.sprintf "its %s is a method, where %s's is a property" pm.mname p.cname)
         | None, Some _ when has_class_value c pm.mname ->
           Some (Printf.sprintf "its attribute %s is the class's where the object has none, which is not supported yet" pm.mname)
         | None, Some f -> had "attribute" (member_ty c f.fty)
         | None, None when const_owner c pm.mname <> None ->
           Some (Printf.sprintf "its %s is a value of the class, which is not supported as a Protocol's property yet" pm.mname)
         | None, None -> Some (Printf.sprintf "it has no attribute %s" pm.mname))
      | None -> Some (Printf.sprintf "it has no method %s" pm.mname)
      | Some _ when own_value_over ~known:true c pm.mname ->
        Some (Printf.sprintf "an object may have another value for its method %s, which dynamic code of the program stores: a call through a Protocol does not look it up yet" pm.mname)
      | Some cm ->
        let cps = List.map (fun q -> member_ty c q.pty) cm.msig.params and cr = member_ty c cm.msig.ret in
        let pps = List.map (fun q -> q.pty) pm.msig.params in
        let ret_ok = not (is_property cm) && gives cr pm.msig.ret in
        (* (whether the values are the same: Decl.check_protocol_calls, of the calls that leave one out) *)
        let other_default = if List.length cps <> List.length pps then None else
            List.find_opt (fun ((q : param), (r : param)) -> match q.pdefault, r.pdefault with
                | Some _, None -> true
                | _ -> false) (List.combine pm.msig.params cm.msig.params) in
        (* how a caller through the Protocol may give each: what the names are is asked where one is given by its name *)
        let kind_ok (q : param) (r : param) = match q.pkind, r.pkind with
          | (VarArgs | KwArgs), _ | _, (VarArgs | KwArgs) -> q.pkind = r.pkind
          | KwOnly, k -> k <> PosOnly
          | (Positional | PosOnly), k -> k <> KwOnly in
        let other_kind = if List.length cps <> List.length pps then None else
            List.find_opt (fun (q, r) -> not (kind_ok q r)) (List.combine pm.msig.params cm.msig.params) in
        if other_kind <> None then
          let q, r = Option.get other_kind in
          let kind (p : param) = match p.pkind with VarArgs | KwArgs -> "one of any number" | KwOnly -> "taken by keyword alone" | PosOnly -> "taken by position alone" | Positional -> "taken by position too" in
          Some (Printf.sprintf "the parameter %s of its method %s is %s, where %s's %s is %s" r.pname pm.mname (kind r) p.cname q.pname (kind q))
        else if List.length cps = List.length pps && List.for_all2 equal_ty cps pps && ret_ok then
          Option.map (fun ((q : param), (r : param)) ->
              Printf.sprintf "the parameter %s of its method %s has no default value, where %s's %s has one" r.pname pm.mname p.cname q.pname) other_default
        else begin
          want_bridge c p pm cm;
          Some (Printf.sprintf "its method %s is %s, where %s's is %s" pm.mname (sig_text cps cr) p.cname (sig_text pps pm.msig.ret))
        end in
    match List.find_map field_err p.fields with
    | Some e -> Some e
    | None -> (
      match List.find_map meth_err p.methods with
      | Some e -> Some e
      | None ->
        List.iter (fun (pm : meth) ->
            Implicit.touch ();
            pm.mvirtual <- true;
            (* (none: a field, which gives a property) *)
            Option.iter (fun cm -> if not (List.memq cm pm.moverrides) then pm.moverrides <- pm.moverrides @ [ cm ]) (method_of pm.mname)) p.methods;
        None)
  end

(* The class a value of type [t] is, for a conformance check: a class, or a type parameter's
   class bound (a Protocol parameter's own Protocol). *)
and class_of_value t =
  match t with
  | TClass c -> Some c
  | TVar n -> (match bound_of n with Some (TBound (TClass b)) -> Some b | _ -> None)
  | _ -> None

(* Protocol [p]'s wrapper P_of[T]: a heap object holding a T that conforms (its field obj),
   deriving from P; made once per Protocol. *)
let wrapper_name (p : cls) =
  match String.index_opt p.cname '[' with
  | Some i -> String.sub p.cname 0 i ^ "[of, " ^ String.sub p.cname (i + 1) (String.length p.cname - i - 1)   (* (Source_of_int_ in C++) *)
  | None -> p.cname ^ "_of"

let wrapper_of (p : cls) =
  match Hashtbl.find_opt erased (p.cmod, p.cname) with
  | Some w -> w
  | None ->
    let obj = { fname = "obj"; fty = TVar "T"; fdefault = None; floc = p.cloc; fopts = plain_fopts () } in
    let w = { (builtin_class (wrapper_name p) (Some p)) with
              cbuiltin = false; cloc = p.cloc; cmod = p.cmod; dataclass = true; ckind = CKErased p;
              tparams = [ { A.tname = "T"; tbound = None; tloc = p.cloc } ];
              fields = [ obj ]; dfields = [ obj ] } in
    Hashtbl.replace erased (p.cmod, p.cname) w;
    w

(* A value [e] of a class that conforms to Protocol [p], stored as a P: a new P_of[T] holding it
   (an allocation, which the escape analysis may put in the frame). *)
let erase (p : cls) (e : expr) =
  let i = instantiate (wrapper_of p) [ e.ty ] in
  mk (Call (Ctor (i, fresh_site ()), [ e ], [ 0 ])) (TClass p) e.loc

(* The types snakehead.Ordered admits: those sorted() orders without a key (Builtins.sortable),
   which C++ orders as CPython does. *)
let ordered = function
  | TInt | TFloat | TStr | TBool | TFixed _ | TLiteral ((TInt | TFloat | TStr), _) -> true
  | TTuple ts -> List.for_all (function TInt | TFloat | TStr | TBool -> true | _ -> false) ts
  | _ -> false

(* A class of the program whose objects snakehead.types.Ordered admits: one with the four order methods, each of
   an object of its own class or of one above it, or the order of @dataclass(order=True) or of a
   NamedTuple. *)
let order_methods = [ "__lt__"; "__le__"; "__gt__"; "__ge__" ]
let ordered_class (c : cls) =
  not (c.cbuiltin || c.chost <> None || is_protocol c || is_typeddict c) && c.targs = [] && c.tparams = []
  && (is_namedtuple c || c.dorder
      || List.for_all (fun n -> match find_method c n with
          | Some { msig = { params = [ { pty = TClass k; _ } ]; ret = TBool; _ }; mhost = None; _ } -> subclass c k
          | _ -> false) order_methods)

(* Those the program gives a type parameter *)
let ordered_classes () = List.filter ordered_class !Type_args.classes

(* Whether == or != (or, with [order], an order) of two values of a type parameter may run a method of such a class *)
let param_methods ?(order = false) () =
  ordered_classes () <> []
  || not order && List.exists (fun c -> has_gen_eq c || find_method c "__eq__" <> None || find_method c "__ne__" <> None) !Type_args.classes

(* Whether a type a call binds a type parameter to meets its bound or constraints: a subclass
   of a class bound; exactly int, float, str or bool for those (a bool for `T: int` would be a
   C++ bool where the body computes with ints); one of the constraints. A type parameter of the
   caller meets them through its own. *)
let rec satisfies (t : ty) (b : tbound) =
  match t with
  | TVar n -> (
    match bound_of n with
    | Some (TBound tb) -> satisfies tb b
    | Some (TConstraints cs) -> List.for_all (fun c -> satisfies c b) cs
    | Some TOrdered -> b = TOrdered
    | None -> false)
  | _ -> (
    match (t, b) with
    | TClass c, TOrdered -> ordered_class c
    | _, TOrdered -> ordered t
    | TClass c, TBound (TClass d) when is_protocol d -> conform_error c d = None
    | TClass c, TBound (TClass d) -> subclass c d
    | _, TBound b -> equal_ty t b
    | _, TConstraints cs -> List.exists (equal_ty t) cs)

let () = satisfies_hook := satisfies

(* An IntEnum or StrEnum member as its value (an int or a str); other values as they are. *)
let enum_as_value (e : expr) =
  match e.ty with
  | TEnum ({ ekind = EIntEnum | EStrEnum | EIntFlag; _ } as en) ->
    let ty = if en.ekind = EStrEnum then TStr else TInt in
    Builtin_facts.call_ EnumValue ty e.loc [ e ] [ 0 ]
  | _ -> e

(* -- Any ----------------------------------------------------------------------------- *)

(* Using an Any before narrowing it: an error (specification 3.2: stricter than mypy, by design). *)
let any_use_text = "an Any value must be narrowed before "   (* (Unchecked says it of dynamic code) *)
let any_use loc what =
  error loc "%s%s: test isinstance(x, T) first, as for object (Snakehead is stricter than mypy here)" any_use_text what

let no_any (x : expr) what = if x.ty = TAny then any_use x.loc what

(* Whether a type mentions Any (a list[Any], a tuple holding one). *)
let rec mentions_any = function
  | TAny -> true
  | TList t | TSet t | TOptional t | TMaybe t | TIter t | TCoro t | TJob t -> mentions_any t
  | TGen (y, s, r) -> List.exists mentions_any [ y; s; r ]
  | TDict (a, b) -> mentions_any a || mentions_any b
  | TTuple ts | TUnion ts -> List.exists mentions_any ts
  | TFunc (ps, r) -> List.exists mentions_any (r :: ps)
  | TClass c -> List.exists mentions_any c.targs
  | _ -> false

(* What a box holds: None, a bool, an int, a float, a str, a list[Any], a dict[str, Any], or an
   object of a (non-generic, script) class, which keeps its own type (its descriptor). (In the
   REPL a generic class's instance too: a variable there is an Any, whose methods the VM finds by
   the object's class.) A value of
   another type could not be narrowed back to its type ([None]: boxable; [Some why]: not). A
   Literal's value is boxed as its type's (an int, a str, a bool). *)
let rec unboxable (t : ty) =
  (* a value class of a program with dynamic code: its values go into an Any in a box, a copy *)
  let boxed_value (c : cls) = Hashtbl.length dynamic_mods > 0 && c.tparams = [] && c.targs = [] && not c.cbuiltin && c.chost = None in
  let class_problem (c : cls) =
    if is_protocol c then
      Some (c.cname ^ " is a Protocol, whose values are not held as objects of their own class (a stored one is a wrapper): isinstance() could not give them back")
    else if is_typeddict c then
      Some (c.cname ^ " is a TypedDict: a dict at run time in CPython, where isinstance(x, dict) holds, but an object of its own type here")
    else if c.value && not (boxed_value c) then
      Some (c.cname ^ " is a value (a frozen dataclass or a NamedTuple whose fields are all values), a C++ value without a type of its own")
    else if (is_instance_cls c || c.tparams <> []) && not !Class_consts.open_ended then Some "an instance of a generic class could not be narrowed back (isinstance names no type arguments)"
    else if c.chost <> None then Some "a host class's object as Any is not supported yet"
    else None in
  match t with
  | TNone | TBool | TInt | TFloat | TStr | TBytes | TByteArray | TAny -> None
  | TArray _ | TTraceback | TOptional TTraceback when Hashtbl.length dynamic_mods > 0 -> None
  | TLiteral (b, _) -> unboxable b
  | TMaybe t -> unboxable t
  | TVar n when Hashtbl.mem protocol_tvars n -> class_problem (Hashtbl.find protocol_tvars n)   (* a Protocol parameter *)
  | TList TAny | TDict (TStr, TAny) -> None
  | TList _ -> Some "only a list[Any] can be stored as Any (isinstance(x, list) narrows to list[Any]): build the list as a list[Any]"
  | TDict _ -> Some "only a dict[str, Any] can be stored as Any (isinstance(x, dict) narrows to dict[str, Any]): build the dict as a dict[str, Any]"
  | TClass c | TOptional (TClass c) -> class_problem c
  | TType _ | TOptional (TType _) -> None   (* a type object (Any::of_type) *)
  | TUnion ts -> List.find_map unboxable ts
  | TEnum en when Enum_twins.has_twin en -> None   (* the member of its twin *)
  | TTuple ts -> List.find_map unboxable ts   (* a tuple of its items boxed: isinstance(x, tuple) narrows to tuple[Any, ...] *)
  | TTupleOf t -> unboxable t
  | t -> Some (Printf.sprintf "a %s cannot be stored as Any yet (None, bool, int, float, str, bytes, bytearray, tuples of those, list[Any], dict[str, Any] and objects of classes can)" (ty_name t))

(* The locals of dynamic code that begin as a T and are given a `T | None` or None by a later assignment, by the place of the first one:
   declared as `T | None` in the next load of the program (Front.load_program). mypy asks for a hint there; CPython reads none. The flow
   of types finds the same of a class without type parameters, whose types it can write. *)
module Later_none = struct
  let known : (string * (int * int) * string, unit) Hashtbl.t = Hashtbl.create 8
  let asked = ref false   (* whether this load added one *)
  let sites : (int, string * (int * int) * string) Hashtbl.t = Hashtbl.create 16   (* by the variable. Lifetime: one check *)
  let reset () = Hashtbl.reset known; Hashtbl.reset sites; asked := false
  let site (loc : Syntax.Ast.loc) name = let l = Syntax.Ast.written loc in (!cur_mod, (l.line, l.col), name)
  let is loc name = Hashtbl.length known > 0 && Hashtbl.mem known (site loc name)
  let declared (v : var) loc = Hashtbl.replace sites v.vid (site loc v.vname)
  let add (v : var) = match Hashtbl.find_opt sites v.vid with
    | Some k when not (Hashtbl.mem known k) -> Hashtbl.replace known k (); asked := true
    | _ -> ()
end

(* Whether an Any can be read back as a [t] with its tag checked (snakehead::unbox_int ...), as a narrowed
   one is: an int, a float, a bool, a str, a bytes, a bytearray, a list[Any], a dict[str, Any] or a boxable object. *)
let any_reads_as (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TList TAny | TTupleOf TAny | TDict (TStr, TAny) -> true
  | TClass _ -> unboxable t = None
  | _ -> false

(* -- dynamic code (docs/design/microcontroller.md, 9.8) ----------------------------------- *)


(* Whether a hint of the source gives its type to the place the value being checked goes to. What is not
   known to be hinted counts as not: a marked module then falls back to Anys, which is always right. *)
type place = Unknown | Hinted | Inferred of name option
(* the parameter (its module, its place) or the field a value is given to, where that is known: the name an
   error makes an Any (Anys) *)
and name = Param of string * Syntax.Ast.loc | Attr of string
let into_hinted : place ref = ref Unknown
let param_places : (int, string * Syntax.Ast.loc) Hashtbl.t = Hashtbl.create 16
(* (a parameter of the __init__ that a dataclass generates: its field) *)
let field_params : (int, string) Hashtbl.t = Hashtbl.create 16
let param (v : var) = match Hashtbl.find_opt param_places v.vid with
  | Some (m, l) -> Some (Param (m, l))
  | None -> Option.map (fun f -> Attr f) (Hashtbl.find_opt field_params v.vid)
(* the hint itself, or the part of it that says the type of the value being checked, and that type *)
let hint_there : (Wider_hints.hint * ty) option ref = ref None
(* whether what is checked is a part of that value of whose type the hint says nothing: an item of a display with no type expected, what a
   comprehension goes over *)
let part_unsaid = ref false
let into_ ?hint h f =
  if !into_hinted = h && !hint_there = None && hint = None then f () else begin
    let saved = !into_hinted and there = !hint_there and unsaid = !part_unsaid in
    into_hinted := h; hint_there := hint; part_unsaid := false;
    Fun.protect ~finally:(fun () -> into_hinted := saved; hint_there := there; part_unsaid := unsaid) f
  end
let unsaid ?(by = true) f =
  let was = !part_unsaid in
  if was = by then f () else begin
    part_unsaid := by;
    Fun.protect ~finally:(fun () -> part_unsaid := was) f
  end
let into ?who ?hint hinted f = into_ ?hint:(if hinted then hint else None) (if hinted then Hinted else Inferred who) f

(* Whether an object of dynamic code may be an int or a str: an IntEnum's member, one of a class below int (stdlib/_dyn_values.py) *)
let objects_as_prims () = Hashtbl.mem dynamic_mods "_enum" || Hashtbl.mem dynamic_mods "_dyn_values"
let suspect () = match !into_hinted with
  | Inferred (Some (Param (m, l))) -> Anys.suspect := Option.map (fun f -> Anys.Param_at (f, l)) (Hashtbl.find_opt mod_files m)
  | Inferred (Some (Attr f)) -> Anys.suspect := Some (Anys.Attr f)
  | _ -> ()
(* Set while the container is checked that make() gives dynamic code (Check.snakehead_make): typed code in a module of dynamic code *)
let made_here = ref false
let as_made_here f = let was = !made_here in made_here := true; Fun.protect ~finally:(fun () -> made_here := was) f
let mixed_mod () = Hashtbl.length mixed_mods > 0 && not !typed_only && not !made_here && Hashtbl.mem mixed_mods !cur_mod
(* ... and the statement being checked is none that is left to dynamic code's ways (Anys.left_stmts) *)
let left_now = ref false
let mixed_now () = not !left_now && mixed_mod ()
let () = any_fields_unhashed := mixed_mod

(* Whether a run of the inference goes on past what it records there *)
let runs_on () = !typed_only || mixed_mod ()

(* In a module with the marker, whether what an expression is worth is known only when it runs ([hinted]: but
   for operands whose types the source gives, which keep the rule of typed code): true where it is taken as
   dynamic code; one checked as an ordinary module so far is then taken again (Front.load_program) *)
(* A marked program that dynamic code does not compile either is typed code's, whose rules it then has (Front.load_program):
   the int converted, with its warning. [typed_takes]: whether one of the rules said otherwise. Lifetime: one program *)
let typed_rules = ref false and typed_takes = ref false
let as_typed () = !typed_rules || (typed_takes := true; false)
let known_when_run ?(hinted = false) loc what =
  if !typed_only then (if hinted then false else error loc "%s is known only when it runs" what)
  else if Hashtbl.mem mixed_mods !cur_mod then true
  else if hinted then false
  else if Hashtbl.mem dynamic_mods !cur_mod then true
  else if Hashtbl.mem marked_mods !cur_mod && not (as_typed ()) then error loc "%s is known only when it runs" what
  else false

(* The hints inference wrote into the modules' trees, by module and place (Infer.apply). Lifetime: one
   program (Front.load_program). *)
let inferred_anns : (string * Syntax.Ast.loc, unit) Hashtbl.t = Hashtbl.create 16
let written_ann (a : Syntax.Ast.expr) = not (Hashtbl.mem inferred_anns (!cur_mod, a.loc))

(* What the source's hints give a type: variables (parameters too), functions' results by the module and
   their bodies' first statements, fields by their class's module, place and name. Lifetime: one run of
   the checker (Front). *)
let hinted_vars : (int, unit) Hashtbl.t = Hashtbl.create 16
let hinted_rets : (string * Syntax.Ast.loc, unit) Hashtbl.t = Hashtbl.create 16
let hinted_fields : (string * Syntax.Ast.loc * string, unit) Hashtbl.t = Hashtbl.create 16
(* (the place of a function's body, from its first statement to its last: the one that gives a nested function its default may have the place of
   the nested one's own first) *)
let body_place (body : H1.Tree.stmt list) = match body with
  | [] -> None
  | st :: _ -> let last = List.nth body (List.length body - 1) in Some { st.sloc with end_line = last.sloc.end_line; end_col = last.sloc.end_col }
let ret_written md body = match body_place body with Some l -> Hashtbl.mem hinted_rets (md, l) | None -> false
(* ... and the hints themselves (Wider_hints) *)
let var_hints : (int, Wider_hints.hint) Hashtbl.t = Hashtbl.create 16
let ret_hints : (string * Syntax.Ast.loc, Wider_hints.hint) Hashtbl.t = Hashtbl.create 16
let field_hints : (string * Syntax.Ast.loc * string, Wider_hints.hint) Hashtbl.t = Hashtbl.create 16
let keep_hint t k (a : Syntax.Ast.expr option) =
  if Hashtbl.length marked_mods > 0 || Hashtbl.length dynamic_mods > 0 then Option.iter (Hashtbl.replace t k) (Option.bind a (Wider_hints.of_hint !cur_mod))
let ret_hint_of md body = Option.bind (body_place body) (fun l -> Hashtbl.find_opt ret_hints (md, l))
let note_var ?ann (v : var) = Hashtbl.replace hinted_vars v.vid (); keep_hint var_hints v.vid ann
let note_param (v : var) (x : Syntax.Ast.arg) =
  Hashtbl.replace param_places v.vid (!cur_mod, x.aloc);
  match x.annotation with Some a when written_ann a -> note_var ~ann:a v | _ -> ()
let note_ret (f : H1.Tree.funcdef) = match (f.returns, body_place f.body) with
  | Some r, Some l when written_ann r -> Hashtbl.replace hinted_rets (!cur_mod, l) (); keep_hint ret_hints (!cur_mod, l) (Some r)
  | _ -> ()
(* ... the fields' of the whole program's loads, for an __init__ that a later one replays *)
let hinted_sites : (string * Syntax.Ast.loc * string, unit) Hashtbl.t = Hashtbl.create 16
let note_field ?ann md (f : field) =
  List.iter (fun t -> Hashtbl.replace t (md, f.floc, f.fname) ()) [ hinted_fields; hinted_sites ];
  keep_hint field_hints (md, f.floc, f.fname) ann
let () = Implicit.map_ty := map_ty
let note_replayed md (f : field) = if Hashtbl.mem hinted_sites (md, f.floc, f.fname) then note_field md f
let hinted_var (v : var) = Hashtbl.mem hinted_vars v.vid
let hinted_field (c : cls) (f : field) = match field_owner c f.fname with
  | Some g -> Hashtbl.mem hinted_fields (g.cmod, f.floc, f.fname)
  | None -> false
(* a parameter's copy of a combination of type arguments *)
let same_hint (from : var) (v : var) =
  Option.iter (Hashtbl.replace param_places v.vid) (Hashtbl.find_opt param_places from.vid);
  if hinted_var from then note_var v;
  Option.iter (Hashtbl.replace var_hints v.vid) (Hashtbl.find_opt var_hints from.vid); v
(* the place an expression reads, or the container it is *)
let rec hinted_place (e : expr) = match e.e with
  | Local v -> hinted_var v
  | Field (_, c, f) -> hinted_field c f
  | Index (x, _) | NotNone (x, _) | UnionGet (x, _) | NarrowedAs (x, _, _, _) -> hinted_place x
  | _ -> false
let var_hint (v : var) ty = Option.map (fun h -> (h, ty)) (Hashtbl.find_opt var_hints v.vid)
let field_hint (c : cls) (f : field) = match field_owner c f.fname with
  | Some g -> Hashtbl.find_opt field_hints (g.cmod, f.floc, f.fname)
  | None -> None
let rec place_hint (e : expr) = match e.e with
  | Local v -> Hashtbl.find_opt var_hints v.vid
  | Field (_, c, f) -> field_hint c f
  | Index (x, _) -> Option.bind (place_hint x) Wider_hints.item
  | NotNone (x, _) | UnionGet (x, _) | NarrowedAs (x, _, _, _) | Widen x -> place_hint x
  | _ -> None
let with_type ty h = Option.map (fun h -> (h, ty)) h
(* A hint that a `T | None` comes to, a T there: read with the None in the next load *)
let widen_hint (h : Wider_hints.hint) =
  if Hashtbl.mem marked_mods h.md || Hashtbl.mem dynamic_mods h.md then ignore (Wider_hints.add h)
(* The parts of a hint of type [ty], each with its type *)
let hint_parts h ty =
  let part f t = Option.to_list (Option.map (fun h -> (h, t)) (f h)) in
  match ty with
  | TOptional t | TUnion [ t; TNone ] -> [ (h, t) ]
  | TList t | TSet t | TDict (_, t) -> part Wider_hints.item t
  | TTupleOf t -> part (Wider_hints.component 0) t
  | TTuple ts -> List.concat (List.mapi (fun i t -> part (Wider_hints.component i) t) ts)
  | TFunc (ps, r) -> part Wider_hints.result r @ List.concat (List.mapi (fun i t -> part (Wider_hints.parameter i) t) ps)
  | _ -> []
(* (the value, or an item of it in a display) *)
let hint_too_narrow target =
  let rec go (h, t) =
    if equal_ty t target then widen_hint h
    else match t with TFunc _ -> () | _ -> List.iter go (hint_parts h t) in
  Option.iter go !hint_there
(* A hint [h] of type [a] where a type [b] meets it that is the same but for a None that some part of it has *)
let rec widen_as h a b =
  if not (equal_ty a b) then
    if equal_ty (or_none a) b then widen_hint h
    else
      match a, b with
      | (TOptional a | TUnion [ a; TNone ]), (TOptional b | TUnion [ b; TNone ]) -> widen_as h a b
      | _ ->
        let xs = hint_parts h a and ys = hint_parts h b in
        if List.length xs = List.length ys then List.iter2 (fun (h, a) (_, b) -> widen_as h a b) xs ys
(* into a container of that type *)
let into_elements (x : expr) f = match x.ty with
  | TList t | TDict (_, t) | TSet t -> into ?hint:(with_type t (Option.bind (place_hint x) Wider_hints.item)) (hinted_place x) f
  | _ -> into_ Hinted f   (* (of a built-in type: what its method takes) *)

(* An __exit__ of dynamic code's: its parameters Anys, not (exc_type, exc, tb) as the C++'s with
   passes them *)
let is_dyn_exit (m : meth) =
  Hashtbl.mem dynamic_mods m.mcls.cmod && m.mname = "__exit__" && List.for_all (fun p -> p.pty = TAny || p.pkind = VarArgs) m.msig.params

(* Set while a typed module's argument is boxed for a function of dynamic code *)
let boxing_for_dynamic = ref false

let dynamic_now () = Hashtbl.length dynamic_mods > 0 && not !typed_only && not !made_here && (!boxing_for_dynamic || Hashtbl.mem dynamic_mods !cur_mod)

(* The parameters of dynamic modules' functions (their variables): an Any one takes what dynamic code
   boxes, a tuple or a function too, from a typed caller *)
let dynamic_params : (int, unit) Hashtbl.t = Hashtbl.create 16
(* (one that became an Any in this run, after its function's signature was made, too) *)
let is_dynamic_any (p : param) = p.pty = TAny
                                 && (Hashtbl.mem dynamic_params p.pvar.vid
                                     || match Hashtbl.find_opt param_places p.pvar.vid with Some (m, _) -> Hashtbl.mem dynamic_mods m | None -> false)
let for_dynamic f = boxing_for_dynamic := true; Fun.protect ~finally:(fun () -> boxing_for_dynamic := false) f

(* A field of a typed tuple that dynamic code boxes (the VM's box_as) *)
let rec dyn_tuple_item (t : ty) =
  match t with
  | TTuple ts -> List.for_all dyn_tuple_item ts
  | TTupleOf TAny -> true
  | TList e -> unboxable e = None
  | TOptional e -> dyn_tuple_item e
  | TMaybe e -> dyn_tuple_item (or_none e)
  | t -> unboxable t = None

(* A typed dict or set that dynamic code takes by reference (docs/design/typed-tables.md): its keys and values are what it reads *)
let rec table (t : ty) =
  let part t = dyn_tuple_item t || table t || (match t with TList e -> dyn_tuple_item e || table e | _ -> false) in
  match t with
  | TDict (TStr, TAny) -> false   (* (dynamic code's own) *)
  | TDict (k, v) -> part k && part v
  | TSet t | TFrozenSet t -> part t
  | _ -> false

(* [e] stored where an Any is expected: boxed. *)
(* Whether that makes a copy, of it or of what is taken out of it: a change of the one is then not one of the
   other. (A function has a rule of its own, to_any; one held in another value is called through it.) *)
let rec copied (t : ty) =
  let held t = copied t || (match t with TFunc _ -> true | _ -> false) in
  match t with
  | TList t -> t <> TAny
  | TDict (k, v) -> not (k = TStr && v = TAny)
  | TDictView _ | TSet _ | TFrozenSet _ -> true
  | TTuple ts | TUnion ts -> List.exists held ts
  | TTupleOf t | TOptional t | TMaybe t | TIter t | TCoro t | TJob t -> held t
  | TGen (y, s, r) -> held y || held s || held r
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TNone | TClass _ | TExecutor | TExcType | TTraceback | TEnum _ | TFixed _
  | TFunc _ | TVar _ | TAny | TType _ | TLiteral _ -> false
(* made here, so that nothing else holds it, nor a list in it *)
let rec fresh (e : expr) =
  let flat = match e.ty with TList t | TDict (_, t) -> not (copied t) | _ -> false in
  match e.e with
  | _ when (match e.ty with TIter _ | TGen _ | TDictView _ -> true | _ -> false) -> false   (* (it gives what another list holds) *)
  | ListLit xs -> flat || List.for_all fresh xs
  (* (what struct's unpack() gives, a tuple made at the end of its reads: Struct_expand) *)
  | Comp (b, r) when (match e.ty, List.rev b with
      | (TTuple _ | TTupleOf _), { s = Assign (r', ({ e = TupleLit _ | Call (Builtin _, _, _); _ } as x)); _ } :: _ -> r' == r && Names.is_hidden r.vname && fresh x
      | _ -> false) -> true
  | Call (Builtin { bk = DynTo (TTuple _, _); _ }, [ { e = Call (Builtin { bk = AnyBox; _ }, [ { e = Call (Func f, _, _); _ } ], _); _ } ], _) ->
    Stdmods.is_std_module f.fmod && not (copied e.ty)
  (* (statements before a value that is there already, `d[k]` of an Any k or of a d that may be None: no comprehension, whose last
     statement is its loop) *)
  | Comp (b, r) when (match List.rev b with { s = Assign (r', _); _ } :: _ -> r' == r | _ -> false) ->
    (match List.rev b with { s = Assign (_, x); _ } :: _ -> fresh x | _ -> false)
  | Comp _ | Arith _ -> flat
  | Local v when Hidden.is_comp v.vname -> flat   (* (a comprehension whose loops come before the statement, read this once) *)
  | Or xs | And xs -> List.for_all (fun (x : expr) -> fresh x || not (copied x.ty)) xs
  | IfExp (_, a, b) -> fresh a && fresh b
  | TupleLit xs -> List.for_all (fun (x : expr) -> fresh x || not (copied x.ty)) xs
  | Call (Builtin _, xs, _) ->
    (* a new list of a list's items (xs[a:b], sorted(xs)); not a list out of one that holds it *)
    let rec holds t = equal_ty t e.ty || match t with
      | TList t | TDict (_, t) | TTupleOf t | TOptional t | TIter t | TSet t -> holds t
      | TTuple ts | TUnion ts -> List.exists holds ts
      | TInt | TFloat | TStr | TBool | TBytes | TNone -> false
      | _ -> true in
    List.for_all (fun (x : expr) -> (match x.ty with TInt | TFloat | TStr | TBool | TBytes -> true | t -> (equal_ty t e.ty && flat) || not (holds t))) xs
  | _ -> false
(* ... or of a type that a hint gives (a typed module's result too): copied, as docs/differences.md says *)
let hinted_temps : (int, unit) Hashtbl.t = Hashtbl.create 16   (* the compiler's own names that hold one for a moment: an item of a loop, a part of an unpacking *)
let rec hinted_value (e : expr) = hinted_place e || match e.e with
  | Local v -> Hashtbl.mem hinted_temps v.vid
  | Index (x, _) -> hinted_value x
  | Call (Func f, _, _) ->
    (not (Hashtbl.mem mixed_mods f.fmod)) || ret_written f.fmod f.fast.body
  | Call (Method m, _, _) ->
    (not (Hashtbl.mem mixed_mods m.mcls.cmod)) || ret_written m.mcls.cmod m.mast.body
  | _ -> false
(* a number whose type the source gives: a hint's, a literal's, or what is counted of such *)
let rec hinted_number (e : expr) = hinted_value e || match e.e with
  | Int _ | Float _ | Bool _ | Const _ -> true
  | Neg x -> hinted_number x
  | Arith (_, a, b) -> hinted_number a && hinted_number b
  | _ -> false
(* Whether a function's parameters take whatever a call of dynamic code gives, and the variables of the nested defs
   that do (assigned once: Check.nested_def) *)
let takes_anys (ps : param list) =
  List.for_all (fun p -> match p.pkind with VarArgs -> p.pty = TTupleOf TAny | KwArgs -> p.pty = TDict (TStr, TAny) | _ -> p.pty = TAny) ps
let any_defs : (int, unit) Hashtbl.t = Hashtbl.create 8
(* ... and whether each that does not has its type from a hint of the source: a call of dynamic code then reads its argument as that
   type, or raises a TypeError. (One that inference gave may be too narrow for what such a call gives.) *)
let hinted_params : (param list -> bool) ref = ref (fun _ -> false)
let hinted_defs : (int, unit) Hashtbl.t = Hashtbl.create 8
let def_params : (int, param list) Hashtbl.t = Hashtbl.create 8   (* (of each def in a function, by its name's variable) *)

(* Whether the program asks which object a value is, `x is y` or id(x), of values that may be tuples (once seen, so for
   all later loads), and whether this load made typed tuples into Anys because it was not known to: a new
   object each time, which nothing else shows of a tuple of plain values *)
let identity_asked = ref false
(* Whether what an expression at a place of a module gives may be a tuple: false where the flow of types has seen that it is none (Flow) *)
let holds_tuple : (string -> A.loc -> bool) ref = ref (fun _ _ -> true)
(* ... and whether the loads since it was first asked that have noted what they ask *)
let identity_solved = ref false
let tuples_made = ref false
let note_identity () =
  if not !identity_asked && not (Stdmods.is_std_module !cur_mod && not (String.ends_with ~suffix:"_dyn_operator" !cur_mod)) then begin
    identity_asked := true;
    if !tuples_made then Anys.imports_asked := true
  end
let rec may_be_tuple = function
  | TAny | TTuple _ | TTupleOf _ -> true
  | TOptional t | TMaybe t -> may_be_tuple t
  | TUnion ts -> List.exists may_be_tuple ts
  | _ -> false
(* (int | float: see numbers_kept) *)
let num_union = function TUnion [ TFloat; TInt ] | TUnion [ TInt; TFloat ] -> true | _ -> false
(* (not one that may hold a container, whose repr could lead back to the tuple) *)
let rec plain_tuple = function
  | TTuple ts -> List.for_all plain_tuple ts
  | TTupleOf t | TOptional t -> plain_tuple t
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TEnum _ -> true
  | t -> num_union t
let loop_over : expr option ref = ref None   (* what the loop being checked iterates over *)
(* `a = b = (1, x)`: the held tuple, the Any that every target of an Any takes (CPython has one
   tuple there: `a is b`), and how many took it *)
let one_box : (var * var * int ref) option ref = ref None
let note_temp (v : var) (from : expr) =
  (* (`_dyn_` ones are Dynamic's) *)
  if (String.starts_with ~prefix:"$" v.vname || String.starts_with ~prefix:"_dyn_" v.vname) && hinted_value from then Hashtbl.replace hinted_temps v.vid ()
(* Whether the flow of types has proved that all that is ever put into the list which the expression at a place gives, by whatever
   name, is of its items' type (Flow): an Any then holds that very list, by reference, and what dynamic code puts in it fits *)
(* SNAKEHEAD_HELD_TABLES=0: a dict or a set with a type that inference found is none that an Any holds *)
let held_tables = Sys.getenv_opt "SNAKEHEAD_HELD_TABLES" <> Some "0"
let contents_proved : (string -> A.loc -> ty -> bool) ref = ref (fun _ _ _ -> false)
(* (list[int] | None and list[int] | str: the member that it holds, the list by reference) *)
let list_member = function TList t -> t <> TAny && unboxable t = None | _ -> false
let with_lists (t : ty) = match t with
  | TOptional t -> list_member t
  | TUnion ts -> List.exists list_member ts && List.for_all (fun t -> list_member t || t = TNone || unboxable t = None) ts
  | _ -> false
(* The dicts and sets that an Any holds so: of keys whose hash and == are not the program's own, which typed code asks at other times than
   dynamic code (set(d) of a dict), and of values that the register VM reads by their types too *)
let held_table (t : ty) =
  let rec key = function
    | TInt | TFloat | TBool | TStr | TBytes | TNone -> true
    | TTuple ts -> List.for_all key ts
    | TClass c | TOptional (TClass c) ->
      let rec own (c : cls) = Dunders.find (TClass c) "__hash__" <> None || Dunders.find (TClass c) "__eq__" <> None || List.exists own c.subclasses in
      unboxable (TClass c) = None && not c.value && not (own c)
    | t -> num_union t in
  let rec value t = key t || (match t with
      | TByteArray -> true
      | TClass c | TOptional (TClass c) -> unboxable (TClass c) = None && not c.value
      | TTuple ts -> List.for_all (function TTuple _ as t -> value t | t -> key t || t = TByteArray) ts
      | TList (TInt | TFloat | TBool | TStr | TBytes | TClass _ as e) -> value e
      | t -> table_ t)
  and table_ = function
    | TDict (TStr, TAny) -> false
    | TDict (k, v) -> key k && value v
    | TSet e | TFrozenSet e -> key e
    | _ -> false in
  table_ t && table t
let held_as_it_is (e : expr) = (list_member e.ty || with_lists e.ty || held_tables && held_table e.ty) && !contents_proved !cur_mod e.loc e.ty

(* Whether the flow of types has seen a key that is no str put into a dict that the expression at a place of a module gives, or looked for in it *)
let other_keys : (string -> A.loc -> bool) ref = ref (fun _ _ -> false)

let rec to_any loc (e : expr) =
  (* (a number, a str, an object: the box is what an ordinary module makes too, for an exception's argument) *)
  if !typed_only && not (match e.ty with TInt | TFloat | TBool | TStr | TBytes | TNone -> true | TClass _ -> (match e.e with BoundMethod _ | TypeRef _ -> false | _ -> unboxable e.ty = None && not (Dynamic.is_enum_class (match e.ty with TClass c -> c | _ -> assert false))) | _ -> false) then
    error loc "a %s made into an Any" (ty_name e.ty);
  match (e.e, !one_box) with
  | Local v, Some (held, box, taken) when v == held -> incr taken; { e with e = Local box; ty = TAny }
  | _ ->
  if mixed_mod () then begin
    (* (a function that a name holds, or whose parameters have types, is never left: Anys.widen_at) *)
    let takes_types = match e.e, e.ty with
      | (Closure _ | FuncRef _ | BoundMethod _), TFunc (ps, _) -> List.exists (fun p -> p <> TAny && p <> TTupleOf TAny && p <> TDict (TStr, TAny)) ps
      | _, TFunc _ -> true
      | _ -> false in
    let error loc text = Printf.ksprintf (fun m -> if not (!left_now && not takes_types || Anys.is_left !Syntax.Diag.file loc m) then error loc "%s" m) text in
    if copied e.ty && not (fresh e || hinted_value e || held_as_it_is e) then error loc "a %s made into an Any would be copied" (ty_name e.ty);
    (match e.ty with
     | TDict (TStr, TAny) | TOptional (TDict (TStr, TAny)) when not (fresh e || hinted_value e) && !other_keys !cur_mod e.loc ->
       error loc "a dict[str, Any] made into an Any would be copied, as other keys are put into it"
     | _ -> ());
    match (e.e, e.ty) with
    (* (the star parameter's tuple in dynamic code: the box holds that one) *)
    | _, TTupleOf TAny -> ()
    (* (its identity: `is`, and a repr that leads back to it, see a new one each time) *)
    | _, (TTuple _ | TTupleOf _) when not (fresh e || hinted_value e) && plain_tuple e.ty && not !identity_asked -> tuples_made := true
    | _, (TTuple _ | TTupleOf _) when not (fresh e || hinted_value e) -> error loc "a %s made into an Any would be another object" (ty_name e.ty)
    (* (a zip() or an iter() that typed code made is a generator there: one that a name holds is made as dynamic code's) *)
    | (Local _ | Field _), TIter _ when not (hinted_value e) -> error loc "a %s made into an Any would be a generator" (ty_name e.ty)
    (* (what a hint gives is copied, as docs/differences.md says) *)
    | FuncRef f, TFunc _ when not (Hashtbl.mem mixed_mods f.fmod) -> ()
    | BoundMethod (_, m), TFunc _ when not (Hashtbl.mem mixed_mods m.mcls.cmod) -> ()
    | _, TFunc (_, r) when copied r ->
      error loc "a function of %s made into an Any" (ty_name e.ty);
      (match e.e with FuncRef f -> Anys.reach (Value f.name) | BoundMethod (_, m) -> Anys.reach (Called m.mname) | _ -> ())
    | FuncRef f, _ -> Anys.reach (Value f.name)
    | BoundMethod (_, m), _ -> Anys.reach (Called m.mname)
    | TypeRef (TClass c), _ -> Anys.reach (Value c.cname)
    (* (its parameters' names and defaults are known where it is made) *)
    | (Local _ | Field _ | Index _ | Call _ | CallValue _ | IfExp _ | Or _ | And _ | NotNone _ | UnionGet _), TFunc _ when not (hinted_value e) ->
      error loc "a %s made into an Any" (ty_name e.ty)
    (* (star parameters of Anys are what any call gives them) *)
    | Closure { fsig; _ }, _ when takes_anys fsig.params || !hinted_params fsig.params -> ()
    | Local v, _ when Hashtbl.mem any_defs v.vid || Hashtbl.mem hinted_defs v.vid -> ()
    | _, TFunc (ps, _) when List.exists (fun p -> p <> TAny) ps -> error loc "a function of %s made into an Any" (ty_name e.ty)
    | _ -> ()
  end;
  match (e.e, e.ty) with
  | _, TAny -> e
  (* a method as a value: the one dynamic code reads, equal to another read of it *)
  | BoundMethod (o, m), _ when dynamic_now () && unboxable o.ty = None ->
    (* (one behind a bridge, Decl.make_bridge, by the name that the program has for it) *)
    let name = if String.starts_with ~prefix:Hir.own_prefix m.mname then Option.value (Hashtbl.find_opt Syntax.Diag.shown_names m.mname) ~default:m.mname else m.mname in
    Builtin_facts.call (Dyn ("getattr:" ^ name)) TAny loc [ Builtin_facts.call_ AnyBox TAny o.loc [ o ] [ 0 ] ]
  (* an Any narrowed by isinstance, stored as Any again: its box as it is (a bool narrowed to int
     stays a bool, an object keeps its own class) *)
  | Call (Builtin { bk = AnyGet _; _ }, [ y ], _), _ -> y
  (* (1, [2, 3]) written in dynamic code: each part as it would be alone, a list made there a list[Any] and not one that holds ints alone *)
  | TupleLit xs, TTuple _ when mixed_mod () && List.exists (fun (x : expr) -> copied x.ty) xs ->
    to_any loc { e with e = TupleLit (List.map (to_any loc) xs); ty = TTuple (List.map (fun _ -> TAny) xs) }
  (* (... and a list with lists in it) *)
  | ListLit xs, TList _ when mixed_mod () && List.exists (fun (x : expr) -> copied x.ty) xs ->
    { e with e = ListLit (List.map (to_any loc) xs); ty = TList TAny } |> to_any loc
  (* a typed list in dynamic code: one made here (str.split()'s) as a list[Any] of its elements, one that
     something else holds by reference *)
  | _, TList (TTuple ts) when dynamic_now () && List.for_all dyn_tuple_item ts && not (fresh e) -> Builtin_facts.call (Dyn "reflist") TAny loc [ e ]
  (* (made here, of typed tuples: a list[Any] of tuples of Anys, a copy (box_as) *)
  | _, TList (TTuple ts) when dynamic_now () && List.for_all dyn_tuple_item ts -> Builtin_facts.call_ AnyBox TAny e.loc [ e ] [ 0 ]
  | _, TList t when dynamic_now () && t <> TAny && unboxable t = None -> Builtin_facts.call (Dyn (if fresh e then "boxlist" else "reflist")) TAny loc [ e ]
  | _, t when dynamic_now () && with_lists t -> Builtin_facts.call (Dyn "reflist") TAny loc [ e ]
  (* a typed dict or set, or a list of them, whose type a hint gives: the one it is. (Of another its type is the compiler's
     guess, which what dynamic code puts in it may prove wrong.) *)
  | _, (TDict _ | TSet _ | TFrozenSet _ | TList (TDict _ | TSet _ | TFrozenSet _))
    when dynamic_now () && (match e.ty with TList t -> table t | t -> table t) && (hinted_value e || not (mixed_now ()) || held_as_it_is e) ->
    Builtin_facts.call (Dyn "reflist") TAny loc [ e ]
  (* a typed tuple in dynamic code: a tuple of Anys, each field boxed (box_as) *)
  | _, TTuple ts when dynamic_now () && List.for_all dyn_tuple_item ts -> Builtin_facts.call_ AnyBox TAny e.loc [ e ] [ 0 ]
  (* *args of dynamic code: the tuple it is *)
  | _, TTupleOf TAny when dynamic_now () -> Builtin_facts.call_ AnyBox TAny e.loc [ e ] [ 0 ]
  (* a function or a generator in dynamic code: an object, as it is *)
  | _, (TFunc _ | TGen _ | TIter _) when dynamic_now () -> Builtin_facts.call_ AnyBox TAny e.loc [ e ] [ 0 ]
  | _, (TVar n | TOptional (TVar n) | TUnion [ TVar n; TNone ]) when dynamic_now () && written_param n && unboxable e.ty <> None ->
    Type_args.(note_use boxed) loc n;
    Builtin_facts.call_ AnyBox TAny e.loc [ e ] [ 0 ]
  | _, t -> (
    match unboxable t with
    | Some why -> error loc "%s where Any is expected: %s" (ty_name t) why
    | None -> (
      let x = Builtin_facts.call_ AnyBox TAny e.loc [ e ] [ 0 ] in
      match (t, x.e) with
      | TClass c, Call (Builtin b, xs, order) when c.value ->
        let info = { b.info with balloc = Some (Printf.sprintf "puts a %s into a box, which allocates" c.cname) } in
        { x with e = Call (Builtin { b with info }, xs, order) }
      | _ -> x))

(* The types that to_any takes in dynamic code *)
let boxed_in_dynamic (t : ty) =
  match t with
  | TList (TTuple ts) when List.for_all dyn_tuple_item ts -> true
  | TList e -> unboxable e = None
  | TTuple ts when List.for_all dyn_tuple_item ts -> true
  | TFunc _ | TGen _ | TIter _ -> true
  | t -> table t || unboxable t = None

(* The standard modules that compute a name of an attribute, for what is not the program's: argparse does it for the
   namespace, which is its own unless the program gives it one (Flow.gives_namespace), copy for what it copies (Flow.call_fn), dataclasses' functions
   for objects of decorated classes, which are not followed. tempfile and configparser only have parameters called dir and vars *)
let own_names = [ "argparse"; "copy"; "_dyn_dataclasses"; "tempfile"; "configparser" ]
(* (what the dict that vars(o) is does, the program does; so does what object.__setattr__(o, n, v) is) *)
let () = Anys.origin := (fun () -> if Stdmods.in_std_module () && !cur_mod <> "_dyn_vars" && !cur_mod <> "_dyn_attributes" then !cur_mod else "")

(* What a dynamic operation may reach that the compiler does not see (Anys.close) *)
let note_reach op (args : expr list) =
  (match String.index_opt op ':' with
   | Some i when String.starts_with ~prefix:"setattr:" op -> Hashtbl.replace Whose.given (String.sub op (i + 1) (String.length op - i - 1)) ()
   | _ -> (match op, args with "builtin:setattr", _ :: { e = Str n; _ } :: _ -> Hashtbl.replace Whose.given n () | _ -> ()));
  if Hashtbl.length mixed_mods > 0 then begin
    let after p = if String.starts_with ~prefix:p op then
        let n = String.sub op (String.length p) (String.length op - String.length p) in
        Some (List.hd (String.split_on_char '/' n))
      else None in
    let note r = Anys.reach r; Anys.reach (Called "__getattr__") in   (* (asked where the object has no such attribute) *)
    match (after "getattr:", after "setattr:", after "callmethod:") with
    | Some n, _, _ -> note (Read n)
    | _, Some n, _ -> note (Set n)
    | _, _, Some n ->
      note (Called n);
      (* (what the built-ins getattr() and setattr() do) *)
      (match n with "__getattribute__" -> note Any_read | "__setattr__" | "__delattr__" -> note Any_set | _ -> ())
    | _ -> (
      match (op, args) with
      | ("builtin:getattr" | "builtin:method_held"), _ :: { e = Str n; _ } :: _ -> note (Read n)
      | "builtin:type", _ -> Anys.reach Class_asked
      | "builtin:method_there", _ -> ()   (* (the call itself is noted) *)
      | "builtin:setattr", _ :: { e = Str n; _ } :: _ -> note (Set n)
      | ("getattr" | "builtin:getattr"), _ -> note Any_read
      | ("setattr" | "builtin:setattr"), _ -> note Any_set
      | "builtin:__put__", _ when !cur_mod = "_dyn_attributes" -> note Any_set
      | _ -> ())
  end

(* A dynamic operation on [args] (each boxed), of result type [ty]. *)
let dyn op ty loc (args : expr list) =
  if !typed_only then error loc "%s is known only when it runs" op;
  note_reach op args;
  Builtin_facts.call (Dyn op) ty loc (List.map (fun (a : expr) -> to_any a.loc a) args)

(* The same, its arguments evaluated in [order] (indices into [args]) *)
let dyn_ordered op ty loc (args : expr list) order =
  note_reach op args;
  Builtin_facts.call_ (Dyn op) ty loc (List.map (fun (a : expr) -> to_any a.loc a) args) order

(* The dynamic operations' names of Python's operators *)
let dyn_binop : Syntax.Ast.binop -> string = function
  | Add -> "add" | Sub -> "sub" | Mult -> "mul" | MatMult -> "matmul" | Div -> "truediv" | Mod -> "mod"
  | Pow -> "pow" | LShift -> "lshift" | RShift -> "rshift" | BitOr -> "or" | BitXor -> "xor"
  | BitAnd -> "and" | FloorDiv -> "floordiv"

let dyn_cmpop : Syntax.Ast.cmpop -> string = function
  | Eq -> "eq" | NotEq -> "ne" | Lt -> "lt" | LtE -> "le" | Gt -> "gt" | GtE -> "ge"
  | Is -> "is" | IsNot -> "isnot" | In -> "contains" | NotIn -> "notcontains"

(* Whether dynamic code uses one of these values: an Any among them, in a dynamic module *)
let dyn_any (xs : expr list) = dynamic_now () && List.exists (fun (x : expr) -> x.ty = TAny) xs

(* A value of a type parameter without a bound whose attribute dynamic code reads (`self.key.compare_to(key)` of a `_Node[K, V]`):
   an Any, as what K stands for says what it has. Passes.boxed_params looks at the types that it stands for *)
(* Set where a module checked as an ordinary one reads such an attribute: it is taken as dynamic code, none of its names an Any for that *)
let param_asked = ref false
let param_any (x : expr) = match (match x.ty with TOptional (TVar _ as t) | TUnion [ (TVar _ as t); TNone ] -> t | t -> t) with
  | TVar n when Hashtbl.mem marked_mods !cur_mod && not (dynamic_now ()) && not !typed_only && written_param n && not (Implicit.is_placeholder x.ty) ->
    param_asked := true;
    error x.loc "what a value of the type parameter %s has is known only when it runs" n
  | TVar n when dynamic_now () && written_param n && not (Implicit.is_placeholder x.ty) -> to_any x.loc x
  | _ -> x

(* The union int | float, whose arithmetic dynamic code has: what a name holds that the program gives ints and floats
   and nothing else. An int stays an int in it. The operations are dynamic code's on the two boxed (so the VM runs them as
   any other), the result read as the type it is known to have; the C++ calls snakehead::num's (Lexpr.number_operation).
   SNAKEHEAD_NUMBERS=0 is without it: such a name is an Any. *)
let numbers_kept = Sys.getenv_opt "SNAKEHEAD_NUMBERS" <> Some "0"
let number t = t = TInt || t = TFloat || num_union t
(* ... or None, whose use as a number is the TypeError that dynamic code raises *)
let number_or_none t = number t || (match t with TUnion ts -> List.length ts = 3 && List.for_all (fun t -> t = TNone || t = TInt || t = TFloat) ts | _ -> false)
let known_as ty (e : expr) = Builtin_facts.call (DynTo (ty, LKeep)) ty e.loc [ e ]
(* an operation of dynamic code on numbers, wherever it is written *)
let dyn_number op ty loc (args : expr list) = for_dynamic (fun () -> dyn op ty loc args)

(* An object of a plain class in dynamic code: an operator on it is its dunder method's *)
let dyn_object (x : expr) = dynamic_now () && (match x.ty with TClass _ -> unboxable x.ty = None | _ -> false)

(* In typed code, an object of a dynamic module's class: its operators are run as dynamic code's,
   their result an Any (a Fraction + an int) *)
let of_dynamic_class (x : expr) =
  not (dynamic_now ()) && (match x.ty with TClass c -> Hashtbl.mem dynamic_mods c.cmod && c.ckind = CKPlain && unboxable x.ty = None | _ -> false)

(* Whether dynamic code can run an operation on these typed values as Anys (one the types
   refuse, as CPython's TypeError when it runs): each can be boxed. *)
let dyn_boxable (xs : expr list) =
  dynamic_now () && List.for_all (fun (x : expr) -> match x.ty with TList _ | TTuple _ | TTupleOf _ -> dyn_tuple_item x.ty | TFunc _ | TGen _ | TIter _ -> true | t -> with_lists t || unboxable t = None) xs

(* Whether an Any made of a list, a dict or a set (or of a union with a list) holds the very one *)
let by_reference (x : expr) =
  dynamic_now () && (held_as_it_is x || hinted_value x && (list_member x.ty || with_lists x.ty || (match x.ty with TDict _ | TSet _ | TFrozenSet _ -> table x.ty | _ -> false)))

(* The class of dynamic code beside a typed module's Enum (Enum_twins), and the Enum of such a class *)
let twin_class (en : enum_) : cls option =
  if not (Enum_twins.has_twin en) then None
  else Hashtbl.fold (fun twin md acc ->
      if md <> en.emod then acc
      else match Option.bind (Hashtbl.find_opt Context.pctx.module_globals twin) (fun g -> Hashtbl.find_opt g en.ename) with
        | Some (Context.GClass c) -> Some c
        | _ -> acc) Enum_twins.mods None

let twin_enum (t : ty) : enum_ option =
  match t with
  | TClass c when Hashtbl.length Enum_twins.mods > 0 -> (
    match Hashtbl.find_opt Enum_twins.mods c.cmod with
    | Some md -> (
      match Option.bind (Hashtbl.find_opt Context.pctx.module_globals md) (fun g -> Hashtbl.find_opt g c.cname) with
      | Some (Context.GEnum en) -> Some en
      | _ -> None)
    | None -> None)
  | _ -> None

(* An Any of dynamic code where a [target] is expected: read as one, checked when it runs. *)
let rec dyn_reads_as (t : ty) =
  match t with
  | TAny | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TArray _ | TList TAny | TTupleOf TAny | TDict (TStr, TAny) | TNone -> true
  | TOptional t -> dyn_reads_as t
  | TMaybe t -> dyn_reads_as (or_none t)
  | TList e -> dyn_reads_as e && (match held e with TDict _ | TOptional _ -> false | _ -> true)   (* (the list itself, and a list in it; a copy where it is only read) *)
  (* a function or an iterator of dynamic code takes and gives Anys, which typed code would read as
     its own types' values *)
  | TFunc (ps, r) -> List.for_all (fun p -> p = TAny) ps && (r = TAny || r = TNone)
  | TIter t | TGen (t, _, _) -> t = TAny
  | TClass _ | TEnum _ | TTraceback -> unboxable t = None
  | TTuple ts -> List.for_all dyn_reads_as ts   (* a copy *)
  (* (it becomes the typed one, or a copy where that is only read: Semantic.Given) *)
  | TDict (k, v) -> table t && dyn_reads_as k && dyn_reads_as v
  | TSet e | TFrozenSet e -> table t && dyn_reads_as e
  | TUnion ts -> List.for_all dyn_union_member ts
  | _ -> false

(* A member of a union an Any is read as: a type its value tells *)
and dyn_union_member (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TList TAny | TTupleOf TAny | TDict (TStr, TAny) -> true
  | TClass _ | TEnum _ -> unboxable t = None
  | _ -> false

(* Values that no copy tells apart: a deep copy leaves a field of them as it is *)
let rec immutable (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TNone | TBytes | TEnum _ | TFixed _ | TLiteral _ | TFunc _ | TType _ -> true
  | TTuple ts | TUnion ts -> List.for_all immutable ts
  | TTupleOf t | TOptional t | TMaybe t | TFrozenSet t -> immutable t
  | _ -> false

(* Whether copy.deepcopy copies a field of type [t]: dynamic code reads it and writes it back *)
let rec deep_copied (t : ty) =
  has_type_var t   (* not inferred yet *)
  || immutable t
  || match t with
     | TAny | TByteArray | TArray _ | TList TAny | TTupleOf TAny | TDict (TStr, TAny) -> true
     | TClass _ | TOptional (TClass _) -> unboxable t = None
     | TMaybe t -> deep_copied (or_none t)
     | TList e -> (match held e with TList _ | TDict _ | TOptional _ | TUnion _ -> false | _ -> dyn_reads_as e && deep_copied e)
     | TTuple ts -> List.for_all deep_copied ts
     | TUnion _ -> dyn_reads_as t
     | _ -> false

(* how that error begins (Dropped_hints.unreadable) *)
let any_unread = "an Any value of dynamic code"

(* An Any where a type is expected, and the test that narrows it (Unchecked too) *)
let any_place_text target = Printf.sprintf "an Any value where %s is expected" (ty_name target)
let any_test target =
  Printf.sprintf "isinstance(x, %s)" (match target with TList _ -> "list" | TDict _ -> "dict" | TClass c -> c.cname | t -> ty_name t)

(* Whether some value may be an item of a list[t] and of a list[u]: they have a member in common, or one of them is a class below the other's *)
let may_hold_alike t u =
  let members (t : ty) = match t with TUnion ts -> ts | TOptional t -> [ t; TNone ] | t -> [ t ] in
  let alike a b = equal_ty a b || match a, b with TClass a, TClass b -> subclass a b || subclass b a | _ -> false in
  List.exists (fun a -> List.exists (alike a) (members u)) (members t)

let dyn_to loc ~target (e : expr) =
  (* a union: the value checked to be of one of its members' types first *)
  let e = match target with
    | TUnion ts when dyn_reads_as target ->
      let type_of t = mk (TypeRef (match t with TTupleOf _ -> TTuple [] | TEnum en -> TClass (Option.get (twin_class en)) | t -> t)) (TType t) loc in
      dyn "builtin:union" TAny loc (e :: mk (Str (ty_name target)) TStr loc :: List.map type_of ts)
    | _ -> e in
  (* (a list that the flow of types gave several types, where typed code takes one of them: what it holds when it is given says whether it goes,
     as of a list of any values, which its name is made then) *)
  (match target, e.e with
   | (TList t | TOptional (TList t)), Call (Builtin { bk = AnyBox | Dyn "reflist"; _ }, [ { ty = TList u | TOptional (TList u); _ } as x ], _)
     when dynamic_now () && not (equal_ty t u) && may_hold_alike t u && not (fresh x || hinted_value x) ->
     error loc "a %s made into an Any would be copied" (ty_name x.ty)
   | _ -> ());
  if dyn_reads_as target then Builtin_facts.call (DynTo (target, if Syntax.Ast.in_loop_copy loc then LLoop else LKeep)) target loc [ e ]
  else if (match target with TFunc _ | TOptional (TFunc _) -> true | _ -> false) then
    error loc "a function held in an untyped name of dynamic code where %s is expected is not supported yet: it takes and gives Anys (write it there, as a lambda or as the name of a def with hints)" (ty_name target)
  else error loc "%s where %s is expected: only None, bool, int, float, str, lists of them, dict[str, Any] and objects of classes are converted (narrow it with isinstance)" any_unread (ty_name target)

let () = hinted_params := List.for_all (fun p -> p.pkind = Positional && p.pdefault = None && (p.pty = TAny || (hinted_var p.pvar && dyn_reads_as p.pty)))

(* The Literal value a constant expression is: an int, str or bool literal, -n, an Enum member,
   or a constant of one of them. *)
let rec lit_of_expr (e : expr) =
  match e.e with
  | Int n -> Some (TInt, LInt n)
  | Neg { e = Int n; _ } -> Some (TInt, LInt (Int64.neg n))
  | Str s -> Some (TStr, LStr s)
  | Bool v -> Some (TBool, LBool v)
  | EnumMember (en, k) -> Some (TEnum en, LEnum k)
  | Const k -> lit_of_expr k.kvalue
  | _ -> None

(* A NamedTuple's fields as a tuple (its as_tuple_, generated next to it): for unpacking it
   and where a tuple is expected. *)
and as_tuple (e : expr) =
  match e.ty with
  | TClass c ->
    let ts = List.map (fun f -> member_ty c f.fty) (generic_of c).fields in
    Builtin_facts.call_rt (Builtin_facts.runtime ~allocates:Builtin_facts.nothing (CFunc "as_tuple_")) (TTuple ts) e.loc [ e ]
  | _ -> invalid_arg "as_tuple"

(* Whether NamedTuple [c]'s fields are of types [ts] *)
and nt_fits c ts =
  let fs = List.map (fun f -> member_ty c f.fty) (generic_of c).fields in
  List.length fs = List.length ts && List.for_all2 equal_ty ts fs

(* In an inference run (Implicit): a value where a placeholder is expected, or of one. A result
   or a generator's element being inferred takes the value's type (joined with what it had:
   T | None, a common base class); a partial type is settled by it (the run starts over); a
   function value whose types are inferred, where a function type is expected, is checked for
   those argument types. *)
let rec same_container (a : ty) (b : ty) = match a, b with
  | TList _, TList _ | TSet _, TSet _ | TDict _, TDict _ -> true
  | TTuple xs, TTuple ys -> List.length xs = List.length ys && List.for_all2 (fun x y -> equal_ty x y || Implicit.is_placeholder x || Implicit.is_placeholder y || same_container x y) xs ys
  | TClass { origin = Some g; _ }, TClass { origin = Some h; _ } -> g == h
  | _ -> false

let rec expect_placeholder (loc : A.loc) ~target (e : expr) : expr =
  let bind what (cur : ty option) (set : ty -> unit) =
    let t = match e.e with Widen x -> x.ty | _ -> e.ty in
    match cur with
    | None -> set t; e
    | Some c when equal_ty c t -> e
    (* (`return []` and a filled one elsewhere: the empty one's type is the other's) *)
    | Some c when not (runs_on ()) && Implicit.mentions_placeholder c <> Implicit.mentions_placeholder t && same_container c t ->
      if Implicit.mentions_placeholder c then (settle loc c t; set t) else settle loc t c;
      e
    | Some c -> (
      match Implicit.join c t with
      | Some j -> set j; e
      | None ->
        let fix = match (c, t) with
          | (TInt, TFloat) | (TFloat, TInt) -> ": int and float do not join (write a float literal, 0.0, or float(x))"
          | _ -> "" in
        error loc "cannot infer one type for %s: %s here, %s before%s; add a hint" what (ty_name t) (ty_name c) fix) in
  match target with
  | TVar n when Hashtbl.mem Implicit.placeholders n -> (
    match Hashtbl.find Implicit.placeholders n with
    | Implicit.PRet i -> bind ("the result of " ^ Implicit.short i.fkey) i.binding (fun t -> i.binding <- Some t)
    | Implicit.PYield i -> bind ("what " ^ Implicit.short i.fkey ^ " yields") i.yields (fun t -> i.yields <- Some t)
    | Implicit.PPartial _ -> settle loc target e.ty; e
    | Implicit.PFunc _ -> (match e.ty with TVar m when m <> n -> ignore (Implicit.grouped n m) | _ -> ()); e)
  | TFunc (ps, r) when Implicit.is_placeholder e.ty -> (
    match e.ty with
    | TVar n -> (
      match Hashtbl.find_opt Implicit.placeholders n with
      | Some (Implicit.PFunc k) -> (
        match Hashtbl.find_opt Implicit.fvalues k with
        | Some fv ->
          let got = fv.fv_call loc ps in
          if not (Implicit.is_placeholder r) && not (equal_ty got r) && not (Implicit.mentions_placeholder got) then
            error loc "%s returns %s where a function returning %s is expected" fv.fv_name (ty_name got) (ty_name r);
          { e with ty = target }
        | None -> { e with ty = target })
      | _ -> { e with ty = target })
    | _ -> e)
  | _ when Implicit.mentions_placeholder target -> settle loc target e.ty; e
  | _ when Implicit.is_placeholder e.ty -> e
  (* (a container that nothing is in yet, `h = []`, given where a list[int] is expected) *)
  | _ ->
    (match target, e.ty with
     | (TList _ | TDict _ | TSet _), (TList _ | TDict _ | TSet _) -> settle loc e.ty target
     | TClass { origin = Some _; _ }, TClass { origin = Some _; _ } -> settle loc e.ty target
     | TOptional (TClass { origin = Some _; _ } as t), TClass { origin = Some _; _ } -> settle loc e.ty t
     | TOptional ((TList _ | TDict _ | TSet _) as t), (TList _ | TDict _ | TSet _) -> settle loc e.ty t
     | TUnion ts, (TList _ | TDict _ | TSet _) -> (
       match List.filter (same_container e.ty) ts with
       | [ t ] -> settle loc e.ty t
       | _ -> ())
     | _ -> ());
    e

(* A partial type in [target] settled by [t] (its first use): recorded, and the run starts over. *)
and settle loc (target : ty) (t : ty) =
  let rec go (p : ty) (t : ty) =
    match (p, t) with
    | TVar n, t -> (
      match Hashtbl.find_opt Implicit.placeholders n with
      | Some (Implicit.PPartial (key, kind)) when not (Implicit.mentions_placeholder t) && t <> TNone ->
        (* (a list of `list[Any] | None` would be copied to become an Any, as a function that fills one with what it gives itself
           makes it do: a list of Anys) *)
        let nested = match t with TList TAny | TDict (_, TAny) | TTupleOf TAny -> mixed_now () | _ -> false in
        let t = if kind = "none" then if nested then TAny else union_ty loc [ (loc, t); (loc, TNone) ] else t in
        if runs_on () then begin
          (* (settled by an earlier use of this run: at what both are, as a common base class, not at the last one's type) *)
          let t = match Hashtbl.find_opt Implicit.settled_as key with
            | Some was -> (match Implicit.join was t with Some TAny | None -> t | Some j -> j)
            | None -> t in
          Hashtbl.replace Implicit.settled_as key t;
          Implicit.set_partial key (ty_name t); Implicit.settled_some := true; raise Implicit.Settled
        end;
        Implicit.set_partial key (ty_name t);
        Implicit.settled_fields key t;
        Implicit.changed key
      (* (a function whose types are inferred, by its key) *)
      | Some (Implicit.PPartial (key, kind)) when not (runs_on ()) && Implicit.function_key t <> None ->
        Implicit.set_partial key ((if kind = "none" then "@fn?:" else "@fn:") ^ Option.get (Implicit.function_key t)); raise Implicit.Restart
      | Some (Implicit.PPartial (key, kind)) when not (runs_on ()) && Implicit.nests key && Implicit.mentions_placeholder t && not (List.mem key (Implicit.waits_on t)) -> (
        match (match t with TList _ -> Some "@list" | TSet _ -> Some "@set" | TDict _ -> Some "@dict" | _ -> None) with
        | Some text -> Implicit.set_partial key (if kind = "none" then text ^ "?" else text); raise Implicit.Restart
        | None -> ())
      | _ -> ())
    | (TList a, TList b | TSet a, TSet b | TOptional a, TOptional b | TIter a, TIter b | TJob a, TJob b) -> go a b
    | TOptional a, b when b <> TNone -> go a b   (* (an Iterable[T] | None given an Iterable[str]) *)
    | TUnion [ a; TNone ], t when t <> TNone -> go a (match t with TUnion [ b; TNone ] -> b | b -> b)
    | TDict (a, b), TDict (c, d) -> go a c; go b d
    | TTuple xs, TTuple ys when List.length xs = List.length ys -> List.iter2 go xs ys
    | TClass { origin = Some g; targs = xs; _ }, TClass { origin = Some h; targs = ys; _ } when g == h -> List.iter2 go xs ys
    | _ -> () in
  go target t

let settle_part = settle

(* The value [e] where a [target] is expected: an error when it does not fit. A fixed-width
   value read as an int (Widen) is stored as it is where the same type is expected. *)
(* An int where a float is expected (mypy's numeric promotion): a float,
   and a warning, since CPython keeps the int (2 prints as 2, not 2.0). *)
let int_as_float_text = "an int where a float is expected is converted to a float, which prints as one (2.0 where CPython keeps the int and prints 2)"
(* [f ()], checking [a], whose value (or each item, of a list) CPython converts to a C double too: no
   warning of that conversion *)
let to_c_double (a : A.expr) f =
  let rec items (a : A.expr) = match a.desc with
    | A.List xs | A.Tuple xs -> xs
    | A.ListComp (x, _) | A.GeneratorExp (x, _) -> [ x ]
    | A.BinOp (a, _, b) -> (a :: items a) @ (b :: items b)
    | A.IfExp (_, b, c) -> items b @ items c
    | _ -> [ a ] in
  let places = a.loc :: List.map (fun (x : A.expr) -> x.A.loc) (items a) in
  let before = !Syntax.Diag.warnings in
  let r = f () in
  Syntax.Diag.warnings := List.filter (fun (w : Syntax.Diag.warning) ->
      List.memq w before || not (w.what = int_as_float_text && List.mem w.wloc places)) !Syntax.Diag.warnings;
  r

(* Where a value of one type was last found where another is expected, that type and the value: what Int_literals asks of an error *)
let mismatch : (A.loc * ty * expr) option ref = ref None
(* What the names whose int literals are floats (Int_literals) are given beside them: an int there is the error that it was before they
   were, its file, place and text. By the module and the place *)
let only_literals : (string * A.loc, string * A.loc * string) Hashtbl.t = Hashtbl.create 8
(* The built-in, by a name no program has, that a literal decided to be a float is written in *)
let literal_float = "<literal float>"

let warn_int_as_float ~hint loc =
  if !into_hinted <> Hinted && (Hashtbl.mem marked_mods !cur_mod || !typed_only || mixed_mod ()) && not (as_typed ()) then begin
    suspect ();
    error loc "an int where only floats were seen: CPython keeps the int"
  end;
  Syntax.Diag.warn Syntax.Diag.Diff loc ~hint "%s" int_as_float_text

(* An int literal, or an operation of nothing but them, that no float is (2**53 + 1) has no conversion in typed code: the float would be
   another number *)
let const_value_of : (expr -> Syntax.Bigint.t option) ref = ref (fun _ -> None)   (* (const_big, below) *)
let no_such_float (e : expr) =
  let module B = Syntax.Bigint in
  let rec literals (e : expr) = match e.e with
    | Int _ | BigInt _ -> true
    | Neg x -> literals x
    | Arith (_, a, b) -> literals a && literals b
    | _ -> false in
  (* (53 bits from its first to its last that is set) *)
  let is_float b =
    let b = B.abs b in
    let low = B.bit_length b - 53 in
    low <= 0 || B.bit_length b <= 1024 && B.equal (B.shift_left (B.shift_right b low) low) b in
  if literals e && not (dynamic_now () || !typed_only || mixed_mod () || Hashtbl.mem marked_mods !cur_mod) then
    match !const_value_of e with
    | Some b when not (is_float b) && (!Syntax.Int_mode.bigint || B.fits_int64 b) ->
      error e.loc "this int is no float: %s. Write the float that is meant, or keep it an int"
        (let f = B.to_float b in if Float.is_integer f then Printf.sprintf "the nearest is %.0f.0" f else "it is past the largest")
    | _ -> ()

let int_as_float (e : expr) =
  no_such_float e;
  let hint = match e.e with
    | Int n -> Printf.sprintf "write %Ld.0 (a float literal)" n
    | Neg { e = Int n; _ } -> Printf.sprintf "write -%Ld.0 (a float literal)" n
    | _ -> "write float(x) where the int becomes a float" in
  if Hashtbl.length only_literals > 0 then
    Option.iter (fun (file, l, msg) -> Syntax.Diag.file := file; raise (Syntax.Diag.Error (l, msg))) (Hashtbl.find_opt only_literals (!cur_mod, e.loc));
  warn_int_as_float ~hint e.loc;
  mk (ToFloat e) TFloat e.loc

(* A real number where a complex one is expected (the promotion of int and float to complex): snakehead_complex's for it, and a warning,
   since CPython keeps what it is given. None where [target] is no complex number or the program has none *)
let is_complex (c : cls) = c.cname = "complex" && c.cmod = Syntax.Complex_forms.module_name && Stdmods.is_std_module c.cmod
let as_complex target (e : expr) =
  match target, e.ty with
  | TClass c, (TInt | TFloat | TBool) when is_complex c ->
    Option.bind (Hashtbl.find_opt pctx.module_globals c.cmod) (fun g ->
        match Hashtbl.find_opt g "snk_real_complex" with
        | Some (GFunc g) ->
          let x = match e.ty with
            | TFloat -> e
            | TBool -> mk (IfExp (e, mk (Float (1.0, "1.0")) TFloat e.loc, mk (Float (0.0, "0.0")) TFloat e.loc)) TFloat e.loc
            | _ -> mk (ToFloat e) TFloat e.loc in
          Some (mk (Call (Func g, [ x ], [ 0 ])) target e.loc)
        | _ -> None)
  | _ -> None
let real_as_complex target (e : expr) =
  let r = as_complex target e in
  if r <> None then begin
    if !into_hinted <> Hinted && (Hashtbl.mem marked_mods !cur_mod || !typed_only || mixed_mod ()) && not (as_typed ()) then begin
      suspect ();
      error e.loc "a real number where only complex ones were seen: CPython keeps it as it is"
    end;
    Syntax.Diag.warn Syntax.Diag.Diff e.loc ~hint:"write complex(x) where it becomes one"
      "%s where a complex is expected is converted to a complex number, which prints as one ((2+0j) where CPython keeps what it is given and prints 2)"
      (match e.ty with TFloat -> "a float" | TBool -> "a bool" | _ -> "an int")
  end;
  r

(* A bool where an int is expected (mypy accepts it, bool deriving from int): an int cannot
   hold a bool, which CPython keeps (it prints True), so it is rejected, saying how to write it. *)
let bool_as_int_hint (target : ty) (t : ty) =
  let rec takes_int = function
    | TInt -> true
    | TOptional t -> takes_int t
    | TUnion ts -> List.exists takes_int ts
    | _ -> false in
  if t = TBool && takes_int target then
    ": a bool where an int is expected is not supported yet (a compiled int cannot hold a bool, which CPython keeps and prints as True); write int(x), or annotate it bool"
  else ""

(* A file open() has just made that the program gives no name: what the expression does with it is
   all that is ever done, so it is closed then, where CPython's last reference goes
   (docs/design/files.md, 4). A method that uses it up has a twin in stdlib/io.py that closes the
   file after, by any way out *)
let rec unnamed_file (e : expr) =
  match e.e with
  | Call (Func f, _, _) -> Stdmods.is_std_module f.fmod && List.mem f.name [ "open"; "_snk_method_open" ]
  | Call (Builtin _, [ x ], _) -> (match e.ty with TClass _ -> unnamed_file x | _ -> false)   (* (open()'s union read as its member) *)
  | _ -> false

(* The overloaded function _snk_new_NAME of stdlib/ that a call of its generic class NAME means, in every
   other module: its overloads choose the type arguments from the arguments, as typeshed's overloads of
   __init__ do *)
let maker (c : cls) =
  if c.tparams = [] || not (Stdmods.is_std_module c.cmod) || !Hir.cur_mod = c.cmod then None else
  match Option.bind (Hashtbl.find_opt pctx.module_globals c.cmod) (fun g -> Hashtbl.find_opt g ("_snk_new_" ^ c.cname)) with
  | Some (GFunc f) -> Some f
  | _ -> None

let then_close name = "_snk_then_close_" ^ name

(* An object of a class with a __next__ as the iterator compiled code walks: a call of the
   generator method Syntax.Iterclass gave the class *)
let iterate_object (e : expr) : expr option =
  match e.ty with
  | TClass c when unnamed_file e && find_method c (then_close "iterate") <> None ->
    let m = Option.get (find_method c (then_close "iterate")) in
    Some (mk (Call (Method m, [ e ], [ 0 ])) (member_ty c m.msig.ret) e.loc)
  | TClass c when not (is_protocol c) -> (
    match find_method c Syntax.Iterclass.iterate_name with
    | Some m -> Some (mk (Call (Method m, [ e ], [ 0 ])) (member_ty c m.msig.ret) e.loc)
    | None -> None)
  | _ -> None
(* Whether the module's names without hints have types that are looked for: a dynamic module that is not all Anys *)
let types_looked_for () = !typed_only || mixed_mod () || Hashtbl.mem marked_mods !cur_mod

(* A `T | None` of dynamic code, whose operations are T's behind one test of None *)
let but_none = function TOptional t | TUnion [ t; TNone ] -> Some t | _ -> None
let may_be_none (e : expr) = types_looked_for () && but_none e.ty <> None

(* A value of type `T | Any` (TMaybe), read as the `T | None` it is held as *)
let maybe_none (e : expr) = match e.e with Widen { ty = TMaybe _; _ } -> true | _ -> false

(* ... where a T is needed: None there raises what [use] says. Another value as it is. *)
let settle (use : none_use) (e : expr) =
  match e.e with
  | Widen ({ ty = TMaybe t; _ } as x) -> mk (NotNone ({ x with ty = or_none t }, use)) t e.loc
  | _ -> match but_none e.ty with
    | Some t when may_be_none e -> mk (NotNone (e, use)) t e.loc
    | _ -> e

(* The scope being checked, for what expect_ty makes of a value there (settled_items) *)
let scope : fscope option ref = ref None

(* A container of `T | Any`s where one of Ts is expected, or the other way round (Check sets it) *)
let settled_items : (A.loc -> ty -> expr -> expr option) ref = ref (fun _ _ _ -> None)

(* Whether an Any read where another type is expected is read as one, its type tested when the
   program runs: in the items of a list[Any] a standard module's function gives (settled_items) *)
let any_checked = ref false

let std_result : (expr -> bool) ref = ref (fun _ -> false)

(* What an Any item is read as there *)
let rec any_item (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TBytes -> true
  | TTuple ts -> List.for_all any_item ts
  | TTupleOf t | TMaybe t -> any_item t
  | _ -> false

(* Whether [t] is a container [target] is but for a `T | Any` in one where the other has a T *)
let rec items_settle ~target (t : ty) =
  let one a b = equal_ty a b || (match (a, b) with
      | TMaybe x, y | x, TMaybe y -> equal_ty x y
      | _ -> items_settle ~target:a b) in
  match (target, t) with
  | TList a, TList b | TTupleOf a, TTupleOf b -> (not (equal_ty a b)) && one a b
  | TTupleOf a, TTuple bs -> bs <> [] && (not (List.for_all (equal_ty a) bs)) && List.for_all (one a) bs
  | TTuple a, TTuple b -> List.length a = List.length b && (not (List.for_all2 equal_ty a b)) && List.for_all2 one a b
  | TDict (k, a), TDict (k', b) -> equal_ty k k' && (not (equal_ty a b)) && one a b
  | _ -> false

(* Whether a tuple of type [t] is one of type [target] whose items are held otherwise: a tuple[int, int] where a
   tuple[object, ...] is expected, a tuple[Dog, ...] where a tuple[Animal, ...] is. A tuple never changes, so a tuple
   of the converted items stands for it. (Not an int's as a float: CPython keeps the int.) *)
(* A tuple of numbers where dynamic code holds one of int | floats: each item the value it was *)
let widens_numbers ~target (t : ty) = match target, t with
  | TTuple ts, TTuple us -> List.length ts = List.length us && List.for_all2 (fun t u -> equal_ty t u || num_union t && number u) ts us
  | _ -> false

let rec tuple_fits ~target (t : ty) =
  let item a b =
    equal_ty a b || assignable ~target:a b || tuple_fits ~target:a b
    || (match a with
        | TAny -> b <> TAny && unboxable b = None
        | TOptional a -> b = TNone || assignable ~target:a b || tuple_fits ~target:a b
        | TUnion ts -> List.exists (fun a -> assignable ~target:a b || tuple_fits ~target:a b) ts
        | _ -> false) in
  match (target, t) with
  | TTupleOf a, TTupleOf b -> item a b
  | TTupleOf a, TTuple bs -> List.for_all (item a) bs
  | TTuple a, TTuple b -> List.length a = List.length b && List.for_all2 item a b
  | _ -> false

(* Whether a value of type [t] may be a [u] and no other type to a type checker too, for assert_type(). What the two
   do not tell apart alike is let through: an Any and an object are one type here, and a Literal or an Enum's member is
   its base where mypy's inference may have either. *)
let rec same_to_a_checker (t : ty) (u : ty) =
  let all a b = List.length a = List.length b && List.for_all2 same_to_a_checker a b in
  let members = function
    | TUnion ts -> Some ts
    | TOptional t -> Some [ t; TNone ]
    | TMaybe t -> Some [ t; TAny ]
    | _ -> None in
  equal_ty t u
  || match (t, u) with
  | TLiteral (a, xs), TLiteral (b, ys) -> equal_ty a b && List.for_all (fun x -> List.mem x ys) xs && List.for_all (fun y -> List.mem y xs) ys
  | TLiteral (a, _), b | b, TLiteral (a, _) when (match b with TUnion _ | TOptional _ -> false | _ -> true) -> same_to_a_checker a b
  | (TUnion _ | TOptional _ | TMaybe _), _ | _, (TUnion _ | TOptional _ | TMaybe _) ->
    let ts = Option.value (members t) ~default:[ t ] and us = Option.value (members u) ~default:[ u ] in
    List.for_all (fun t -> List.exists (same_to_a_checker t) us) ts && List.for_all (fun u -> List.exists (fun t -> same_to_a_checker t u) ts) us
  | TClass a, TClass b -> generic_of a == generic_of b && all a.targs b.targs
  | TList a, TList b | TSet a, TSet b | TFrozenSet a, TFrozenSet b | TTupleOf a, TTupleOf b | TIter a, TIter b | TType a, TType b
  | TCoro a, TCoro b | TJob a, TJob b -> same_to_a_checker a b
  | TDict (a, b), TDict (c, d) -> all [ a; b ] [ c; d ]
  | TTuple a, TTuple b -> all a b
  | TFunc (a, r), TFunc (b, s) -> all (r :: a) (s :: b)
  | (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TAny | TClass _ | TEnum _ | TList _ | TSet _ | TFrozenSet _ | TDict _
    | TTuple _ | TTupleOf _ | TFunc _), (TInt | TFloat | TBool | TStr | TBytes | TByteArray | TNone | TAny | TClass _ | TEnum _ | TList _
    | TSet _ | TFrozenSet _ | TDict _ | TTuple _ | TTupleOf _ | TFunc _) -> false
  | _ -> true

(* Whether None may be stored where a [target] is expected. *)
let takes_none t = match base_ty t with
  | TNone | TOptional _ | TMaybe _ | TAny -> true
  | TUnion ts -> List.mem TNone ts
  | _ -> false

(* A value held as the Protocol [p] (a wrapper of its object) where the union [ts] also has a class
   that conforms to it: what the object is of is not known here, and isinstance(x, C) of the union
   would answer by its member, False. [known]: the classes it was asked about before. *)
let good_as_text (c : cls) = c.cname = "PurePath" && Stdmods.is_std_module c.cmod

let no_hidden_member loc (ts : ty list) ?(known = []) (p : cls) =
  List.iter (function
      (* (a pure path is as good as its text, but for the separators of the other system's: pathlib,
         which alone asks what it is: may_be_hidden) *)
      | TClass c when good_as_text c -> ()
      | TClass c when not (is_protocol c) && not (List.exists (equal_ty (TClass c)) known) && conform_error c p = None ->
        error loc "a value held as the Protocol %s where %s is expected is not supported yet: it may be a %s, which isinstance() would not see"
          p.cname (ty_name (TUnion ts)) c.cname
      | _ -> ()) ts

(* isinstance() or narrow() of a value of the union [ts] with its member [c], or a class below it, in a program:
   an error where no_hidden_member let such an object be held as a Protocol of the union's *)
let may_be_hidden ?(what = "isinstance()") loc (ts : ty list) (c : cls) =
  if good_as_text c && not (Stdmods.in_std_module ()) then
    List.iter (function
        | TClass p when is_protocol p && conform_error c p = None ->
          error loc "%s of a %s with a %s is not supported yet: one may be held there as the Protocol %s, which it would not see"
            what (ty_name (TUnion ts)) c.cname p.cname
        | _ -> ()) ts

(* The members [us] of a union as [ts], which has more *)
let widened_union loc ts us =
  List.iter (function TClass p when is_protocol p -> no_hidden_member loc ts ~known:us p | _ -> ()) us

(* Whether items of type [u] can be spread into an *args of [t]: its own, or objects of a class below
   it. The items are read, each into an array or a tuple of the call's, so a list[Derived] is no
   list[Base] by it. *)
let spreads_as t u =
  equal_ty t u || (match (t, u) with TClass c, TClass d -> subclass d c | _ -> false)

(* (docs/design/flow-types.md, 10; SNAKEHEAD_FLOW_CONVERT=0: without it.) Whether the flow of types has proved that the
   expression at a place of a module gives nothing but values of a type (Flow). An Any there is then read as that type
   where only the type was seen, in place of making an Any of the name it goes to. *)
let proved : (string -> A.loc -> ty -> bool) ref = ref (fun _ _ _ -> false)
let converted = ref 0
(* Whether the expression at a place of a module may be an object to which a computed name that may be a given one is stored (setattr(o, n, v), vars(o)), as the flow of
   types has it *)
let stored_to_by_names : (string -> A.loc -> string -> bool) ref = ref (fun _ _ _ -> true)
(* What the solver says of a class below list: whether no class of its line, nor one below it, has another method of the name *)
let lists_own : (string -> string -> string -> bool) ref = ref (fun _ _ _ -> false)
(* The classes, each by its module and its name, that a local is ever an object of, and whether it is None too: by the place
   of its name as the variable of a for or among a tuple's targets. None: another value, or not known *)
let target_objects : (string -> A.loc -> ((string * string) list * bool) option) ref = ref (fun _ _ -> None)
(* Whether nothing comes to the expression at a place of a module: the side of `if x.is_point():` for what x never is *)
let never_comes : (string -> A.loc -> bool) ref = ref (fun _ _ -> false)
(* Whether None is among what the flow of types found that the expression there gives *)
let none_comes : (string -> A.loc -> ty -> bool) ref = ref (fun _ _ _ -> false)
let proved_why : (string -> A.loc -> string) ref = ref (fun _ _ -> "")   (* what is there, for SNAKEHEAD_DYNAMIC_WHY=1 *)
(* (the read is exact, an int is no float and a bool no int, and gives the object itself: a value that is not of the
   type, which would be a fault of the proof, is a TypeError, never another value) *)
let plain_class = function TClass c -> c.ckind = CKPlain && not c.value && c.chost = None && unboxable (TClass c) = None | _ -> false
let plain_object = function TOptional t | t -> plain_class t
(* The call of a function that gives nothing, of its None as a value of dynamic code (Check.none_of_call, check_expr_), for a place that
   wants no value: the return of another such function *)
let call_alone (e : expr) = match e.e with
  | Comp ([ { s = ExprStmt ({ ty = TNone; _ } as x); _ }; { s = Assign (v, _); _ } ], r)
    when v == r && (v.vname = Context.Hidden.none_result e.loc || v.vname = Context.Hidden.shorter_value e.loc) -> x
  | _ -> e
let read_as_proved ~target (e : expr) =
  let same_object = plain_class in
  let bk = match target with
    | TInt | TFloat | TBool | TStr | TBytes -> Some (AnyGet target)
    | TArray _ -> Some (DynTo (target, LKeep))
    | (TClass _ as t) | TOptional (TClass _ as t) when same_object t -> Some (DynTo (target, LKeep))
    | t when num_union t -> Some (DynTo (target, LKeep))
    (* (a new tuple, which only its identity would tell) *)
    | TTuple ts when List.for_all num_union ts && not !identity_asked -> tuples_made := true; Some (DynTo (target, LKeep))
    | TUnion ts when dyn_reads_as target && List.for_all (fun t -> t = TNone || t = TInt || t = TFloat || t = TStr || t = TBytes || same_object t) ts -> Some (DynTo (target, LKeep))
    | TByteArray | TOptional (TInt | TFloat | TStr | TBytes | TByteArray) -> Some (DynTo (target, LKeep))
    | (TTuple _ | TOptional (TTuple _)) when dyn_reads_as target && plain_tuple target && not !identity_asked -> tuples_made := true; Some (DynTo (target, LKeep))
    | _ -> None in
  (* (a parameter's default is no place for a read with a test: the variable of one that its def computes) *)
  let default = !Def_defaults.checking <> None
                || (match e.e with Local v -> Def_defaults.is_hidden v.vname || String.starts_with ~prefix:Syntax.Made.dyn_default v.vname | _ -> false) in
  match bk with
  | Some bk when not default && !proved !cur_mod e.loc target ->
    incr converted;
    if (match target with TUnion _ -> true | _ -> false) then Some (dyn_to e.loc ~target e) else
    (* (in a program with Enums of dynamic code the read takes an IntEnum's member as its int, a StrEnum's as its str) *)
    let e = match target with
      | (TInt | TStr) when objects_as_prims () -> dyn "builtin:exact" TAny e.loc [ e; mk (Str (ty_name target)) TStr e.loc ]
      | _ -> e in
    Some (Builtin_facts.call_ bk target e.loc [ e ] [ 0 ])
  (* (what the solver finds no way to: a base's __init__ that every class below replaces. Any type will do, and the test says one that comes) *)
  | None when not default && (match target with TList _ -> dyn_reads_as target | _ -> false) && !never_comes !cur_mod e.loc -> incr converted; Some (dyn_to e.loc ~target e)
  | _ -> (if !Dynamic.why then prerr_endline (Printf.sprintf "flow: not proved a %s at %s:%d:%d: %s" (ty_name target) !cur_mod e.loc.line (e.loc.col + 1) (!proved_why !cur_mod e.loc))); None

(* The number that a read is proved to be; none where it never runs: any type is proved of that, and it is wanted as one it is not *)
let read_as_number (e : expr) =
  if !proved !cur_mod e.loc TInt && !proved !cur_mod e.loc TFloat then None
  else List.find_map (fun target -> read_as_proved ~target e) [ TInt; TFloat ]

(* A value of python mode of which no hint that it is given to can be true, and no name of the program could make it an Any: a literal, or any
   value once every name of the module is an Any. CPython runs that far too: the value is tested, a TypeError (Hint_conflicts warns of it) *)
let rec literal (e : expr) = match e.e with
  | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ -> true
  | TupleLit xs | ListLit xs | Call (Builtin { bk = DictLit | SetLit; _ }, xs, _) -> List.for_all literal xs
  | Widen x -> literal x
  | _ -> false
(* ... and that value in an Any: a list's items each in one, as an Any holds a list[Any] *)
let rec in_any loc (e : expr) = match e.e with
  | ListLit xs when e.ty <> TList TAny && List.for_all (fun (x : expr) -> unboxable x.ty = None || (match x.e with ListLit _ -> true | _ -> false)) xs ->
    to_any loc { e with e = ListLit (List.map (in_any loc) xs); ty = TList TAny }
  | _ -> to_any loc e
let tested_misfit ~target (e : expr) =
  not !Syntax.Diag.probing && !Syntax.Plain_hints.on && dialect_of !cur_mod = Syntax.Dialect.Python && !into_hinted = Hinted && not !part_unsaid
  && dyn_reads_as target && (unboxable e.ty = None || (match e.e with ListLit _ -> literal e | _ -> false))
  && (literal e || (match Hashtbl.find_opt mod_files !cur_mod with Some f -> Hashtbl.mem Anys.whole f | None -> false))
(* Whether a value of type [t] may be an object of [target], a class below its own *)
let below ~target (t : ty) = match t with
  | TClass c ->
    let plain (k : cls) = not k.cbuiltin && k.tparams = [] && k.targs = [] && k.chost = None && not k.value && k.ckind = CKPlain in
    plain c && plain target && c != target && subclass target c
  | _ -> false

(* A module's variable of dynamic code whose hint says `C | None` and that never holds anything but None (`_NO_WORK: _Packet | None = None`), as
   the None it is: by what the flow of types found *)
let only_none : (string -> string -> bool) ref = ref (fun _ _ -> false)
let as_none (x : expr) = match x.e with
  | Local { vglobal = Some m; vname; vty = TOptional (TClass _); _ } when types_looked_for () && !only_none m vname -> mk None_ TNone x.loc
  | _ -> x

(* None where a [target] is expected *)
let none_where target = Printf.sprintf "expected %s, got NoneType" (ty_name target)

(* A `T | None` whose T is a [target], which None is not *)
let fits_but_none ~target (e : expr) =
  may_be_none e && not (takes_none target) && assignable ~target (Option.get (but_none e.ty))

let rec expect_ty (loc : A.loc) ~target (e : expr) =
  (* (a container of dynamic code under two hints, one of which has its items None by what came to them) *)
  (match target, e.ty with
   | (TList _ | TDict _ | TSet _ | TTuple _ | TTupleOf _ | TOptional _ | TUnion [ _; TNone ]), (TList _ | TDict _ | TSet _ | TTuple _ | TTupleOf _ | TOptional _ | TUnion [ _; TNone ])
     when Wider_hints.any () && not (equal_ty target e.ty) ->
     (match !hint_there with Some (h, t) when equal_ty t target -> widen_as h t e.ty | _ -> ());
     (* (the value's own hint by its items alone: a list goes where a list or None is expected as it is) *)
     let bare t = match but_none t with Some t -> t | None -> t in
     Option.iter (fun h -> widen_as h (bare e.ty) (bare target)) (place_hint e)
   | _ -> ());
  (* (an Any that the flow of types knows to be None at times; in a module whose every name is an Any, a `T | None` too, of which only an
     Any can be used there) *)
  (* (a None that is written there, as a default or an argument, also where the module may be an ordinary one yet) *)
  if e.ty = TNone && (!into_hinted = Hinted || !hint_there <> None) && (dynamic_now () || Hashtbl.mem marked_mods !cur_mod) && not (takes_none target) then (Wider_hints.note_written (); hint_too_narrow target);
  if !into_hinted <> Hinted && !hint_there <> None && dynamic_now () && fits_but_none ~target e && not (!proved !cur_mod e.loc target) then hint_too_narrow target;
  if !into_hinted = Hinted && !hint_there <> None && dynamic_now () && not (takes_none target)
     && (if e.ty = TAny then !none_comes !cur_mod e.loc target else but_none e.ty <> None && not (mixed_now ())) then hint_too_narrow target;
  if !Implicit.active && (Implicit.mentions_placeholder target || Implicit.mentions_placeholder e.ty) then expect_placeholder loc ~target e
  else
  match (target, e.e) with
  | TMaybe _, _ when (match e.ty with TMaybe _ -> true | _ -> false) -> e
  (* (a variable that is None and nothing else: a read of it stays, which may find it without a value yet) *)
  | TOptional _, Local _ when e.ty = TNone -> mk (Widen e) target e.loc
  | TMaybe _, Widen ({ ty = TMaybe _; _ } as x) -> x
  | TMaybe t, _ -> mk (Widen (expect_ty loc ~target:(or_none t) e)) target e.loc
  | TAny, _ -> to_any loc e
  (* a value of typing.NewType's type, read as its base, where it or None is expected *)
  | TUnion ts, Widen ({ ty = TLiteral (_, ls); _ } as x) when List.exists is_new_type ls && List.exists (equal_ty x.ty) ts -> expect_ty loc ~target x
  (* `return self` of a class with __next__ where an Iterator[T] is declared *)
  | TIter t, _ when (match iterate_object e with Some { ty = TIter u; _ } -> equal_ty t u | _ -> false) -> Option.get (iterate_object e)
  | _ when maybe_none e && not (takes_none target) ->
    if !into_hinted = Hinted && dynamic_now () then hint_too_narrow target;   (* (an ordinary program has the TypeError) *)
    expect_ty loc ~target (settle (Raises (none_where target)) e)
  (* a `T | None` of dynamic code where a hint says T: None there is found when it runs, as of an Any *)
  (* (... or where a name without one is given what the flow of types has proved to be no None) *)
  | _ when fits_but_none ~target e && (!into_hinted = Hinted || !proved !cur_mod e.loc target) ->
    if not (!proved !cur_mod e.loc target) then hint_too_narrow target;
    (match target with TVar n -> Type_args.(note_use unwrapped) loc n | _ -> ());
    expect_ty loc ~target (settle (Raises (none_where target)) e)
  (* (an int | None where a hint says float: the float that the int is, or None) *)
  | TOptional TFloat, _ when !into_hinted = Hinted && may_be_none e && e.ty = TOptional TInt && dynamic_now () -> dyn_to loc ~target (to_any loc e)
  | TFloat, _ when !into_hinted = Hinted && may_be_none e && e.ty = TOptional TInt && dynamic_now () ->
    if not (!proved !cur_mod e.loc TInt) then hint_too_narrow target;
    expect_ty loc ~target (to_any loc e)
  | (TClass c | TOptional (TClass c)), _ when e.ty = TAny && (is_protocol c || is_typeddict c) ->
    error loc "an Any value where %s is expected: an Any cannot become a %s (isinstance() with one is not supported); narrow it to a class first"
      (ty_name target) (if is_protocol c then "Protocol" else "TypedDict")
  | TInt, Widen { ty = TFixed k; _ } when not (fixed_is_float k) ->
    (* CPython would keep the object, an int whose arithmetic wraps, where Snakehead keeps an int *)
    error loc "%s %s where an int is expected: write int(x) (CPython would keep the %s, whose arithmetic wraps)"
      (match k with I8 | I16 | I32 | I64 -> "an" | _ -> "a") (fixed_name k) (fixed_name k)
  | (TInt | TFloat), _ when num_union e.ty && dynamic_now () -> expect_ty loc ~target (to_any loc e)
  | _ when e.ty = TAny && !into_hinted <> Hinted && mixed_mod () ->
    (match read_as_proved ~target e with
     | Some x -> x
     | None ->
       suspect ();
       error loc "an Any value where only %s was seen" (ty_name target))
  (* an object where a hint of dynamic code says a class below its own: tested when it runs, as an Any is *)
  | TClass d, _ when !into_hinted = Hinted && types_looked_for () && not !typed_only && below ~target:d e.ty -> mk (NarrowedAs (e, d, None, Passed)) target e.loc
  (* (an object of another class than the one that the solver found, where it found that nothing comes: read as that one, with the test) *)
  | (TClass _ | TOptional (TClass _)), _
    when (match e.ty with TClass _ -> true | _ -> false) && !into_hinted <> Hinted && (mixed_now () || dynamic_now ()) && unboxable e.ty = None
         && not (assignable ~target e.ty) && !never_comes !cur_mod e.loc -> expect_ty loc ~target (to_any loc e)
  (* a path of dynamic code, where a function takes a str or an os.PathLike[str]: a str, what else
     it takes (a file, None), or the str that an object's __fspath__ gives *)
  | TUnion ts, _ when e.ty = TAny && dynamic_now () && List.mem TStr ts
                      && List.exists (function TClass c -> c.cname = "PathLike" && Stdmods.is_std_module c.cmod | _ -> false) ts ->
    let tested = List.filter (function TClass c -> not (is_protocol c) | _ -> true) ts in
    expect_ty loc ~target (dyn_to loc ~target:(match tested with [ t ] -> t | ts -> TUnion ts) (dyn "builtin:fspath" TAny loc [ e ]))
  (* a union with a Protocol among its members (Fraction(x)): one of the others, else a TypeError as it runs *)
  | TUnion ts, _ when e.ty = TAny && dynamic_now () && not (dyn_reads_as target)
                      && (let tested = List.filter (function TClass c -> not (is_protocol c) | _ -> true) ts in
                          List.length tested < List.length ts && tested <> [] && List.for_all dyn_union_member tested) ->
    let tested = List.filter (function TClass c -> not (is_protocol c) | _ -> true) ts in
    expect_ty loc ~target (dyn_to loc ~target:(match tested with [ t ] -> t | ts -> TUnion ts) e)
  | (TIter TAny | TOptional (TIter TAny)), _ when e.ty = TAny && dynamic_now () && !scope <> None ->
    (match !settled_items loc target e with Some x -> x | None -> dyn_to loc ~target e)
  | _ when e.ty = TAny && dynamic_now () -> dyn_to loc ~target e
  (* an IntEnum's or a StrEnum's member of a dynamic module where an int or a str is expected *)
  | (TInt | TFloat | TStr), _ when (match e.ty with TClass c -> Hashtbl.mem dynamic_mods c.cmod && Dynamic.is_value_enum c | _ -> false) ->
    dyn_to loc ~target (to_any loc e)
  (* an Enum's member of typed code and of dynamic code (Enum_twins), where the other is expected *)
  | TEnum _, _ when twin_enum e.ty <> None -> dyn_to loc ~target (to_any loc e)
  | TUnion ts, _ when (match e.ty with TClass _ | TOptional (TClass _) -> true | _ -> false)
                      && (match twin_enum (match e.ty with TOptional t -> t | t -> t) with Some en -> List.exists (equal_ty (TEnum en)) ts | None -> false) ->
    dyn_to loc ~target (to_any loc e)
  | (TClass _ | TOptional (TClass _)), _
    when (match twin_enum (match target with TOptional t -> t | t -> t) with
        | Some en -> (match e.ty with TEnum x -> x == en | TUnion ts -> List.for_all (function TEnum x -> x == en | TNone -> true | _ -> false) ts | _ -> false)
        | None -> false) ->
    dyn_to loc ~target (to_any loc e)
  | (TTuple _ | TTupleOf _), _ when e.ty = TAny && !any_checked && target <> TTupleOf TAny ->
    expect_ty loc ~target (Builtin_facts.call_ (AnyGet (TTupleOf TAny)) (TTupleOf TAny) loc [ e ] [ 0 ])
  | _ when e.ty = TAny && !any_checked && any_reads_as target -> Builtin_facts.call_ (AnyGet target) target loc [ e ] [ 0 ]
  | _ when e.ty = TAny ->
    error loc "%s: narrow it first (%s); Any never flows into a typed place unchecked" (any_place_text target) (any_test target)
  | TClass { chost = Some _; _ }, _ when (match e.ty with TClass { chost = Some _; _ } -> not (equal_ty target e.ty) && !cdata_converted target e <> None | _ -> false) ->
    Option.get (!cdata_converted target e)
  | TOptional (TClass { chost = Some _; _ } as t), _ when (match e.ty with TClass { chost = Some _; _ } -> not (equal_ty t e.ty) && !cdata_converted t e <> None | _ -> false) ->
    expect_ty loc ~target (Option.get (!cdata_converted t e))
  | TOptional (TClass { chost = Some _; _ } as t), _
    when (match e.ty with TOptional (TClass { chost = Some _; _ } as u) -> not (equal_ty t u) && !cdata_converted t { e with ty = u } <> None | _ -> false) ->
    (* None stays None: both are the same nullable reference *)
    let u = match e.ty with TOptional u -> u | u -> u in
    { (Option.get (!cdata_converted t { e with ty = u })) with ty = target }
  | (TClass p | TOptional (TClass p)), _
    when is_protocol p && (match e.ty with TClass c -> c != p | TVar _ -> class_of_value e.ty <> None | _ -> false) -> (
    (* a value of a class (or a type parameter of one) that conforms, stored as the Protocol *)
    let c = Option.get (class_of_value e.ty) in
    match conform_error c p with
    | None -> expect_ty loc ~target (erase p e)
    | Some why -> error loc "%s does not conform to the Protocol %s: %s" (ty_name e.ty) p.cname why)
  | TUnion ts, _ when (match (e.ty, class_of_value e.ty) with
      | TVar _, Some p -> is_protocol p && List.exists (equal_ty (TClass p)) ts
      | _ -> false) ->
    (* a Protocol parameter's value (of the class the call gave) as the union's Protocol *)
    let p = Option.get (class_of_value e.ty) in
    no_hidden_member loc ts p;
    expect_ty loc ~target (erase p e)
  | _ when (match e.ty with TVar n -> not (equal_ty target e.ty) && not (equal_ty target (or_none e.ty)) && (match bound_of n with Some (TBound _) -> true | _ -> false) | _ -> false) ->
    expect_ty loc ~target (as_bound e)   (* a bounded type parameter's value where its bound is expected *)
  | (TInt | TStr), _ when (match e.ty with TEnum { ekind = EIntEnum | EStrEnum | EIntFlag; _ } -> true | _ -> false)
                          && equal_ty target (enum_as_value e).ty ->
    enum_as_value e
  | TFixed k, Widen x when x.ty = TFixed k -> x
  | (TList _ | TTupleOf _ | TTuple _ | TDict _), _
    when items_settle ~target e.ty || (match (target, e.ty) with
        | TList t, TList TAny -> any_item t && !std_result e
        | TList (TTuple ts), TList (TTupleOf t) -> List.for_all (equal_ty t) ts && !std_result e
        | TTuple ts, TTupleOf t -> !any_checked && (t = TAny || List.for_all (equal_ty t) ts)
        | TTupleOf _, TTupleOf TAny -> !any_checked
        | _ -> false) ->
    (match !settled_items loc target e with Some x -> x | None -> error loc "expected %s, got %s" (ty_name target) (ty_name e.ty))
  | TUnion ts, _ when (not (List.exists (equal_ty e.ty) ts)) && List.exists (fun t -> items_settle ~target:t e.ty) ts ->
    expect_ty loc ~target (expect_ty loc ~target:(List.find (fun t -> items_settle ~target:t e.ty) ts) e)
  | TTuple ts, TupleLit xs
    when List.length ts = List.length xs && not (equal_ty target e.ty)
         && List.for_all2 (fun t (x : expr) -> equal_ty t x.ty || (t = TFloat && x.ty = TInt)) ts xs ->
    (* (1, 2) where a tuple[float, float] is expected: each int converted *)
    mk (TupleLit (List.map2 (fun t x -> expect_ty loc ~target:t x) ts xs)) target e.loc
  (* a tuple[int, ...] of dynamic code where a hint says a tuple of anything *)
  | TTupleOf TAny, _ when dynamic_now () && (match e.ty with TTupleOf t -> t <> TAny | _ -> false) -> expect_ty loc ~target (to_any loc e)
  (* ... an iterator of ints or of what else where a hint says one of anything: one that walks it *)
  | TIter TAny, _ when dynamic_now () && (match e.ty with TIter t | TGen (t, _, _) -> t <> TAny | _ -> false) -> expect_ty loc ~target (to_any loc e)
  | TTupleOf t, TupleLit xs ->
    (* (1, 2) where a tuple[int, ...] is expected *)
    mk (Pack (List.map (fun x -> (expect_ty loc ~target:t x, false)) xs)) target e.loc
  | TTupleOf t, _ when (match e.ty with TTuple us -> List.for_all (equal_ty t) us | _ -> false) ->
    mk (Pack [ (e, true) ]) target e.loc
  | TTuple ts, TupleLit xs when (not (dynamic_now ()) || widens_numbers ~target e.ty) && not (equal_ty target e.ty) && tuple_fits ~target e.ty ->
    mk (TupleLit (List.map2 (fun t x -> expect_ty loc ~target:t x) ts xs)) target e.loc
  | (TTuple _ | TTupleOf _), _ when (not (dynamic_now ()) || widens_numbers ~target e.ty && not !identity_asked) && not (equal_ty target e.ty) && tuple_fits ~target e.ty ->
    if dynamic_now () then tuples_made := true;
    (match !settled_items loc target e with Some x -> x | None -> error loc "expected %s, got %s" (ty_name target) (ty_name e.ty))
  | TOptional t, _ when not (dynamic_now ()) && not (equal_ty t e.ty) && tuple_fits ~target:t e.ty ->
    expect_ty loc ~target (expect_ty loc ~target:t e)
  | TUnion ts, _ when not (dynamic_now ()) && not (List.exists (equal_ty e.ty) ts) && List.exists (fun t -> tuple_fits ~target:t e.ty) ts ->
    expect_ty loc ~target (expect_ty loc ~target:(List.find (fun t -> tuple_fits ~target:t e.ty) ts) e)
  | TLiteral (b, ls), _ -> (
    (* a value of a Literal type where one is expected: a constant among its values, or a value
       of a Literal type of some of them (read where a test narrowed it) *)
    match e.e with
    | Widen x when assignable ~target x.ty -> x
    | _ when assignable ~target e.ty -> { e with ty = target }
    | IfExp (c, a, b') -> mk (IfExp (c, expect_ty loc ~target a, expect_ty loc ~target b')) target e.loc
    | _ -> (
      match lit_of_expr e with
      | _ when List.exists is_new_type ls -> error loc "expected %s, got %s: write %s(...) of it" (ty_name target) (ty_name (match e.e with Widen x -> x.ty | _ -> e.ty)) (ty_name target)
      | Some (t, l) when equal_ty t b && List.mem l ls -> { e with ty = target }
      | Some (t, l) when equal_ty t b -> error loc "expected %s, got %s" (ty_name target) (ty_name (TLiteral (t, [ l ])))
      | _ -> error loc "expected %s, got %s" (ty_name target) (ty_name e.ty)))
  | TFixed _, IfExp (c, a, b) when (match (a.e, b.e) with Widen _, Widen _ -> true | _ -> false) ->
    mk (IfExp (c, expect_ty loc ~target a, expect_ty loc ~target b)) target e.loc
  | TUnion ts, _ when (match e.ty with
      | TClass c when not (is_protocol c) ->
        not (List.exists (function TClass d -> not (is_protocol d) && subclass c d | _ -> false) ts)
        && List.exists (function TClass d -> is_protocol d && conform_error c d = None | _ -> false) ts
      | _ -> false) ->
    (* an object where a union with a Protocol it conforms to is expected (str | os.PathLike[str]) *)
    let c = match e.ty with TClass c -> c | _ -> assert false in
    let p = List.find (function TClass d -> is_protocol d && conform_error c d = None | _ -> false) ts in
    expect_ty loc ~target (expect_ty loc ~target:p e)
  | TUnion _, UnionGet (({ e = Local { boxed = false; _ }; _ } as x), _) when equal_ty x.ty target -> x   (* a member of it, passed on as the union it is in *)
  | TUnion ts, _ when (match e.ty with TUnion us -> List.for_all (fun u -> List.exists (equal_ty u) ts) us && not (equal_ty target e.ty) | _ -> false) ->
    widened_union loc ts (match e.ty with TUnion us -> us | _ -> []);
    mk (WidenUnion e) target e.loc   (* a union of some of the members *)
  | TUnion ts, _ when (match List.assq_opt e fctx.narrowed_reads with
      | Some (TUnion us) -> List.for_all (fun u -> List.exists (equal_ty u) ts) us && not (equal_ty target e.ty)
      | _ -> false) ->
    (* narrowed to some members, which the union expected has: as that union *)
    let us = match List.assq_opt e fctx.narrowed_reads with Some (TUnion us) -> us | _ -> assert false in
    if List.for_all (fun t -> List.exists (equal_ty t) us) ts then mk (UnionCast e) target e.loc
    else begin
      widened_union loc ts us;
      mk (WidenUnion (mk (UnionCast e) (TUnion us) e.loc)) target e.loc
    end
  | TTuple ts, _ when (match e.ty with TClass c -> is_namedtuple c && nt_fits c ts | _ -> false) ->
    (* mypy allows it, but CPython keeps the NamedTuple (its repr is Point(x=1, y=2)), which a
       compiled tuple would not be *)
    error loc "a %s where a %s is expected is not supported: CPython keeps it a %s (printed as one), a compiled tuple would not be; build the tuple from its fields, or unpack it"
      (ty_name e.ty) (ty_name target) (ty_name e.ty)
  | TUnion ts, _ when not (equal_ty target e.ty) -> (
    (* a member's value (or a subclass's): as that member *)
    let rec find i = function
      | [] -> None
      | m :: rest -> if assignable ~target:m e.ty then Some (i, m) else find (i + 1) rest in
    (* (1, 2) where a tuple[float, float] | None is expected: its items converted, as above *)
    let converts = function
      | TTuple us -> (match e.e with
          | TupleLit xs -> List.length us = List.length xs && List.for_all2 (fun u (x : expr) -> equal_ty u x.ty || (u = TFloat && x.ty = TInt)) us xs
          | _ -> false)
      | TTupleOf u -> (match e.ty with TTuple us -> List.for_all (equal_ty u) us | _ -> false)
      | _ -> false in
    match find 0 ts with
    | Some (k, m) ->
      (match m with TClass p when is_protocol p -> no_hidden_member loc ts p | _ -> ());
      mk (ToUnion (k, expect_ty loc ~target:m e)) target e.loc
    | None when List.exists converts ts ->
      let k = Option.get (List.find_index converts ts) in
      mk (ToUnion (k, expect_ty loc ~target:(List.nth ts k) e)) target e.loc
    | None when e.ty = TInt && List.mem TFloat ts ->
      (* an int where float | ... is expected: converted, as below *)
      let k = Option.get (List.find_index (fun t -> t = TFloat) ts) in
      mk (ToUnion (k, int_as_float e)) target e.loc
    | None when List.exists (fun t -> as_complex t e <> None) ts ->
      let k = Option.get (List.find_index (fun t -> as_complex t e <> None) ts) in
      mk (ToUnion (k, Option.get (real_as_complex (List.nth ts k) e))) target e.loc
    | None when tested_misfit ~target e -> dyn_to loc ~target (in_any loc e)
    | None -> mismatch := Some (loc, target, e); error loc "expected %s, got %s%s" (ty_name target) (ty_name e.ty) (bool_as_int_hint target e.ty))
  | TClass _, _ when as_complex target e <> None -> Option.get (real_as_complex target e)
  | TOptional t, _ when as_complex t e <> None -> expect_ty loc ~target (Option.get (real_as_complex t e))
  | _ when not (assignable ~target e.ty) && not (target = TFloat && e.ty = TInt) && tested_misfit ~target e -> dyn_to loc ~target (in_any loc e)
  | _ ->
    if not (assignable ~target e.ty) then begin
      if not (target = TFloat && e.ty = TInt) then mismatch := Some (loc, target, e);
      match target with
      | TInt when e.ty = TFloat && !Implicit.active ->
        error loc "a float where an int is expected: int and float do not join; if it holds both, write its first value as a float (0.0) or float(x)"
      | TFloat when e.ty = TInt -> ()
      | TFixed k when equal_ty e.ty (widened k) ->
        error loc "a plain %s where %s is expected: write %s(x), which keeps x modulo the width" (ty_name e.ty) (fixed_name k)
          (fixed_name k)
      | _ when mentions_any target && not (mentions_any e.ty) ->
        error loc "expected %s, got %s: a container of Any holds boxes, so build it as %s (mypy would accept this, Snakehead does not)"
          (ty_name target) (ty_name e.ty) (ty_name target)
      | _ -> error loc "expected %s, got %s%s" (ty_name target) (ty_name e.ty) (bool_as_int_hint target e.ty)
    end;
    (* an int where a float is expected (mypy's promotion): converted to a float, which prints
       as one (2.0 where CPython, keeping the int, prints 2): COMPILER.md, differences *)
    if target = TFloat && e.ty = TInt then int_as_float e else e

(* A fixed-width value as what it reads as, and back where the type is inferred. *)
let widen (x : expr) =
  match x.ty with
  | TFixed k -> mk (Widen x) (widened k) x.loc
  | TLiteral (b, _) -> mk (Widen x) b x.loc   (* a Literal's value as its type's *)
  | TMaybe t -> mk (Widen x) (or_none t) x.loc
  | _ -> x

(* A widened fixed-width value as itself; int(u8(3)), a Widen of a widened value of the same
   type (Builtins.int_of), stays the plain int it reads as *)
let unwiden (x : expr) = match x.e with
  | Widen ({ ty = TMaybe _; _ } as y) -> y   (* (which equal_ty takes for the `T | None` it is held as) *)
  | Widen y when not (equal_ty y.ty x.ty) -> y
  | _ -> x

let to_float (e : expr) = match e.ty with TInt -> mk (ToFloat e) TFloat e.loc | _ -> e

(* [p], a type with type parameters to infer, matched against [t]: where [p] has one of them
   ([unknown n]) [bind n t] (which binds it, or checks what it is bound to); where the two
   differ otherwise, [leaf p t]. Instances of a generic class match by their type arguments,
   and the class itself (in its own methods) by its own type parameters. *)
let rec unify ~unknown ~bind ~leaf (p : ty) (t : ty) =
  let unify = unify ~unknown ~bind ~leaf in
  match (p, t) with
  | TVar n, _ when unknown n -> bind n t
  | (TList p, TList t | TTupleOf p, TTupleOf t | TSet p, TSet t | TFrozenSet p, TFrozenSet t | TOptional p, TOptional t | TMaybe p, TMaybe t | TIter p, TIter t | TJob p, TJob t | TType p, TType t) -> unify p t
  | TIter p, TGen (t, _, _) -> unify p t   (* a generator is an iterator *)
  | TDict (p, q), TDict (t, u) -> unify p t; unify q u
  | TDictView (w, p, q), TDictView (w', t, u) when w = w' -> unify p t; unify q u
  | (TTuple ps, TTuple ts | TUnion ps, TUnion ts) when List.length ps = List.length ts -> List.iter2 unify ps ts
  | TFunc (ps, r), TFunc (ts, s) when List.length ps = List.length ts -> List.iter2 unify ps ts; unify r s
  | TClass { origin = Some g; targs = ps; _ }, TClass ({ targs = ts; _ } as j)
    when generic_of j == g && List.length ps = List.length ts -> List.iter2 unify ps ts
  | (TMaybe _, _ | _, TMaybe _) when not (equal_ty p t) -> unify (match p with TMaybe p | p -> or_none p) (held t)
  | TClass { origin = Some g; targs = ps; _ }, TClass j when j == g ->
    List.iter2 unify ps (List.map (fun (p : A.type_param) -> TVar p.tname) g.tparams)
  (* an object of a class below an instance of it: IntBox(Box[int]) for Box[T] *)
  | TClass { origin = Some g; cself = false; _ }, TClass j when generic_of j != g && is_instance_cls (as_seen_from j g) ->
    unify p (TClass (as_seen_from j g))
  | _ -> leaf p t

(* -- constants ---------------------------------------------------------------------- *)

(* An int known when compiling: a literal, an int constant, or minus one. *)
let rec const_int (e : expr) =
  match e.e with
  | Int n -> Some n
  | Const { kint = Some n; _ } -> Some n
  | Neg x -> Option.map (fun n -> Syntax.Int_mode.wrap (Int64.neg n)) (const_int x)
  | _ -> None

(* a op b of constants, as compiled code computes it: wrapped modulo 2**N, as int arithmetic of N
   bits is (SPEC.md 3.3, 8.1 item 20; 64 with an int of any size, whose caller drops a wrapped one),
   with whether CPython's value differs (it does not fit in N bits: CPython's int is unbounded). A zero divisor is an error; a negative shift count or
   exponent is left to the run (ValueError; a float for a negative constant exponent). *)
let rec fold_int_wrapped loc op a b : (int64 * bool) option =
  if Syntax.Int_mode.narrow () then fold_int_narrow loc op a b else fold_int_64 op a b

(* ... on 64 bits *)
and fold_int_64 op a b : (int64 * bool) option =
  let open Int64 in
  match op with
  | A.Add -> let r = add a b in Some (r, logand (logxor a r) (logxor b r) < 0L)
  | A.Sub -> let r = sub a b in Some (r, logand (logxor a b) (logxor a r) < 0L)
  | A.Mult ->
    let r = mul a b in
    Some (r, a <> 0L && (div r a <> b || (a = -1L && b = min_int)))
  | A.Mod when b = -1L -> Some (0L, false)   (* min_int % -1 too, as CPython gives *)
  | A.FloorDiv | A.Mod ->
    if b = 0L then None   (* a fault when it runs *)
    else if a = min_int && b = -1L then Some (min_int, true)   (* -(min_int) wraps to itself *)
    else begin
      let q = div a b and r = rem a b in
      let adjust = r <> 0L && (r < 0L) <> (b < 0L) in
      Some ((if op = A.FloorDiv then (if adjust then sub q 1L else q) else (if adjust then add r b else r)), false)
    end
  (* & | ^ (~a is a ^ -1) and shifts: `(1 << 32) - 1` is a constant *)
  | A.BitAnd -> Some (logand a b, false)
  | A.BitOr -> Some (logor a b, false)
  | A.BitXor -> Some (logxor a b, false)
  | (A.LShift | A.RShift) when b < 0L -> None
  | A.RShift -> Some ((if b >= 63L then (if a < 0L then -1L else 0L) else shift_right a (to_int b)), false)
  | A.LShift ->
    if b >= 64L then Some (0L, a <> 0L)
    else let r = shift_left a (to_int b) in Some (r, shift_right r (to_int b) <> a)
  (* a constant exponent that is not negative (2 ** 10): a negative one is a float's *)
  | A.Pow when b < 0L ->
    None
  | A.Pow ->
    (* the wrapped power by squaring; CPython's value fits only for a base of 0, 1 or -1 or an
       exponent below 64 whose every partial product fits *)
    let rec wrapped r x k = if k = 0L then r else wrapped (if logand k 1L = 1L then mul r x else r) (mul x x) (shift_right_logical k 1) in
    let v = wrapped 1L a b in
    let exact =
      a = 0L || a = 1L || a = -1L
      || (b < 64L && (let rec go r k = k = 0 || (let m = mul r a in div m a = r && not (a = -1L && r = min_int) && go m (k - 1)) in go 1L (to_int b))) in
    Some (v, not exact)
  | _ -> None

(* ... on 32 bits, from the 64-bit result, whose low bits are the narrow one's *)
and fold_int_narrow _loc op a b =
  let narrowed (v, wrapped) = let w = Syntax.Int_mode.wrap v in (w, wrapped || not (Int64.equal w v)) in
  Option.map narrowed (fold_int_64 op a b)

let fold_int loc op a b = Option.map fst (fold_int_wrapped loc op a b)

(* The value of a constant int expression, folded (wrapped modulo 2**N). *)
let rec const_value (e : expr) : int64 option =
  match e.e with
  | _ when (match e.ty with TFixed _ -> true | _ -> false) -> None   (* wraps: not an int's value *)
  | Int n -> Some n
  | Const k -> k.kint
  | Neg x when !Syntax.Int_mode.bigint -> (match const_value x with Some v when v <> Int64.min_int -> Some (Int64.neg v) | _ -> None)
  | Neg x -> Option.map (fun v -> Syntax.Int_mode.wrap (Int64.neg v)) (const_value x)   (* -(min_int) wraps to itself *)
  | Arith (op, a, b) -> (
    (* (the right operand first: in a chain, n + m + ..., it is the short one, and one that is no
       constant ends the walk) *)
    let y = const_value b in
    match ((if y = None then None else const_value a), y) with
    | Some x, Some y when !Syntax.Int_mode.bigint -> (
      (* with big integers a value past 64 bits is not folded: computed when the program runs *)
      match fold_int_wrapped e.loc op x y with Some (v, false) -> Some v | _ -> None)
    | Some x, Some y -> fold_int e.loc op x y
    | _ -> None)
  | _ -> None

(* A constant int expression's exact value, of any size (big integers on: docs/design/integers.md
   section 1, rule 7; C9c): None where it is not a constant, a zero divides, a shift count or
   exponent is negative, or the value would pass [big_fold_bits] (computed when the program
   runs instead). *)
let big_fold_bits = 1_000_000

let rec const_big (e : expr) : Syntax.Bigint.t option =
  let module B = Syntax.Bigint in
  match e.e with
  | _ when (match e.ty with TFixed _ -> true | _ -> false) -> None
  | BigInt b -> Some b
  | Int n -> Some (B.of_int64 n)
  | Const k -> (match (k.kint, k.kvalue.e) with Some n, _ -> Some (B.of_int64 n) | None, BigInt b -> Some b | _ -> None)
  | Neg x -> Option.map B.neg (const_big x)
  | Arith (op, a, b) -> (
    let y = const_big b in   (* (first, as const_value's) *)
    match ((if y = None then None else const_big a), y) with
    | Some x, Some y -> (
      (* (compared so that no count overflows: 3 ** (2**62 - 1)) *)
      let small_count y = match B.to_int y with Some k when k >= 0 -> Some k | _ -> None in
      match op with
      | A.Add -> Some (B.add x y)
      | A.Sub -> Some (B.sub x y)
      | A.Mult -> if B.bit_length x + B.bit_length y > big_fold_bits then None else Some (B.mul x y)
      | A.FloorDiv -> if B.is_zero y then None else Some (B.fdiv x y)
      | A.Mod -> if B.is_zero y then None else Some (B.fmod x y)
      | A.BitAnd -> Some (B.logand x y)
      | A.BitOr -> Some (B.logor x y)
      | A.BitXor -> Some (B.logxor x y)
      | A.LShift -> (
        match small_count y with
        | Some k when B.is_zero x -> ignore k; Some B.zero
        | Some k when k <= big_fold_bits - B.bit_length x -> Some (B.shift_left x k)
        | _ -> None)
      | A.RShift -> (
        match small_count y with
        | Some k -> Some (B.shift_right x (min k (B.bit_length x + 1)))
        | None when B.sign y > 0 -> Some (if B.sign x < 0 then B.minus_one else B.zero)
        | None -> None)
      | A.Pow -> (
        match small_count y with
        | Some k when B.is_zero x || B.equal (B.abs x) B.one || k <= big_fold_bits / B.bit_length x -> Some (B.pow x k)
        | _ -> None)
      | _ -> None)
    | _ -> None)
  | _ -> Option.map B.of_int64 (const_value e)

(* A constant int expression as the value it folds to: an Int where it fits 64 bits, else a
   BigInt (big integers on); None where it does not fold. *)
let exact_int_const (x : expr) : expr option =
  match const_big x with
  | Some b -> (
    match Syntax.Bigint.to_int64 b with
    | Some n -> Some { x with e = Int n }
    | None -> Some { x with e = BigInt b })
  | None -> None

(* Whether an int expression is a constant the compiler folds: a 64-bit value, or with big
   integers one of any size (the lowering writes it as a literal, Lexpr's BigInt case), so it
   cannot raise where the program runs. *)
let int_folded (e : expr) =
  e.ty = TInt && (const_value e <> None || (!Syntax.Int_mode.bigint && const_big e <> None))

(* Whether a constant int expression's folding wrapped nowhere: its value is CPython's, and
   C++ can compute it as written (std::int64_t arithmetic, whose overflow is undefined). *)
let rec const_exact (e : expr) =
  match e.e with
  | Neg x -> const_exact x && const_value x <> Some (Syntax.Int_mode.min_value ())
  | Arith (op, a, b) -> (
    const_exact a && const_exact b
    && match (const_value a, const_value b) with
    | Some x, Some y -> (match fold_int_wrapped e.loc op x y with Some (_, wrapped) -> not wrapped | None -> true)
    | _ -> true)
  | _ -> true

(* What the checker knows of a constant int expression against CPython's value of it: its
   wrapped value [w], [f] a float near CPython's value, and whether [w] is CPython's value modulo
   2**N ([consistent]: + - * << ** & | ^ and unary minus keep that; // % >> of a value past N
   bits lose it). Where it is consistent and [f] is nearer [w] than any other value congruent to
   it, [w] is CPython's value itself: `2**63 - 1` wraps on the way and is exact at the end. *)
type folded = { w : int64; f : float; consistent : bool }

let exact_fold (k : folded) =
  k.consistent && Float.abs k.f < 0x1p100 && Float.abs (k.f -. Int64.to_float k.w) < (if Syntax.Int_mode.narrow () then 0x1p30 else 0x1p62)

let rec folded (e : expr) : folded option =
  let known w = Some { w; f = Int64.to_float w; consistent = true } in
  match e.e with
  | _ when (match e.ty with TFixed _ -> true | _ -> false) -> None
  | Int n -> known n
  | Const { kint = Some n; _ } -> known n   (* a constant's own declaration was warned about *)
  | Neg x -> Option.map (fun k -> { w = Syntax.Int_mode.wrap (Int64.neg k.w); f = -.k.f; consistent = k.consistent }) (folded x)
  | Arith (op, a, b) -> (
    match (folded a, folded b, const_value e) with
    | Some x, Some y, Some w ->
      let both = exact_fold x && exact_fold y in
      let ring f = Some { w; f; consistent = x.consistent && y.consistent } in
      (match op with
       | A.Add -> ring (x.f +. y.f)
       | A.Sub -> ring (x.f -. y.f)
       | A.Mult -> ring (x.f *. y.f)
       | A.Pow -> ring (Float.pow x.f y.f)
       | A.LShift -> ring (Float.ldexp x.f (Int64.to_int (Int64.min y.w 4096L)))
       | A.FloorDiv when both -> Some { w; f = Float.floor (x.f /. y.f); consistent = true }   (* min_int // -1 *)
       | A.BitAnd when (exact_fold x && Int64.compare x.w 0L >= 0) || (exact_fold y && Int64.compare y.w 0L >= 0) ->
         known w   (* a mask that is not negative bounds it *)
       | (A.BitAnd | A.BitOr | A.BitXor) when both -> known w
       | (A.BitAnd | A.BitOr | A.BitXor) -> Some { w; f = Float.nan; consistent = x.consistent && y.consistent }
       | _ when both -> known w   (* % and >> of values that fit *)
       | _ -> Some { w; f = Float.nan; consistent = false })
    | _ -> None)
  | _ -> None

let wrapped_what () = Printf.sprintf "this constant does not fit in %d bits" (Syntax.Int_mode.word_bits ())

(* Where the checker makes a constant int operation [e] (of operands [xs]): a cpython-diff
   warning if its wrapped value is not CPython's, and none left at its operands, whose own
   warnings this one replaces (`2**63 - 1` is exact, though 2**63 wraps): only the outermost
   operation of a constant expression keeps one. *)
let warn_wrapped (e : expr) (xs : expr list) =
  (* (a standard module knows the int's size: sys.maxsize + 1 < 0 asks it) *)
  if not !Syntax.Int_mode.bigint && not (Stdmods.in_std_module ()) then begin
  let wrapped_what = wrapped_what () in
  let prefix = String.length wrapped_what in
  let mine (w : Syntax.Diag.warning) =
    w.wtag = Syntax.Diag.Diff && String.length w.what >= prefix && String.sub w.what 0 prefix = wrapped_what
    && List.exists (fun (x : expr) -> x.loc = w.wloc) xs in
  (* only where [e] folds too: `x + 2**64` keeps its operand's warning *)
  if folded e <> None then
    Syntax.Diag.warnings := List.filter (fun w -> not (mine w)) !Syntax.Diag.warnings;
  match folded e with
  | Some k when not (exact_fold k) ->
    Syntax.Diag.warn Syntax.Diag.Diff e.loc ~hint:(Printf.sprintf "keep the value within %d bits, or write the wrapped value itself" (Syntax.Int_mode.word_bits ()))
      "%s: int arithmetic wraps it to %Ld, where CPython gives another int" wrapped_what k.w
  | _ -> ()
  end

(* `(x << n) & mask` or `mask & (x << n)` on ints, the mask a constant that is not negative and
   the shift not a constant itself: x, n and the mask. Lexpr lowers it unchecked
   (snakehead::lshift_masked), and Effects knows it fails only on a negative count. *)
let masked_shift (e : expr) (a : expr) (b : expr) =
  let shift (s : expr) (m : expr) =
    match (s.e, const_value m) with
    | Arith (A.LShift, x, n), Some mask
      when s.ty = TInt && x.ty = TInt && n.ty = TInt && m.ty = TInt && Int64.compare mask 0L >= 0
           && const_value s = None ->
      Some (x, n, mask)
    | _ -> None in
  if e.ty <> TInt then None else match shift a b with Some r -> Some r | None -> shift b a

let () =
  const_value_of := const_big;
  Implicit.equal_hook := equal_ty;
  Implicit.joins_functions := (fun () -> !Implicit.active);
  (* (asked between the modules too, of what their runs found) *)
  Implicit.joins_hinted := (fun () -> Hashtbl.length marked_mods > 0 || Hashtbl.length mixed_mods > 0);
  Implicit.union_hook := (fun ts -> union_ty A.no_loc (List.map (fun t -> (A.no_loc, t)) ts))
