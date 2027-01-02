(* SPDX-License-Identifier: MIT *)
(* Types (Types): type parameters with their bounds, the instances of generic classes and of generic Protocols, and
   unions. *)

module A = Syntax.Ast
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

(* A generic class NAME of stdlib/ whose instances differ in more than a type argument (subprocess's Popen, whose
   files are of text or of bytes): the class _snk_class_NAME_str or _snk_class_NAME_bytes of its module, derived from
   Popen[str] or Popen[bytes], is what those names mean, but as its own base ([as_base]). *)
let given_class (g : cls) (tys : ty list) =
  if !as_base || not (Stdmods.is_std_module g.cmod) then None else
  match tys with
  | [ (TStr | TBytes) as t ] -> (
    let n = Printf.sprintf "_snk_class_%s_%s" g.cname (if t = TStr then "str" else "bytes") in
    match Option.bind (Hashtbl.find_opt pctx.module_globals g.cmod) (fun m -> Hashtbl.find_opt m n) with
    | Some (GClass c) -> Some c
    | _ -> None)
  | _ -> None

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

(* Literal[...] of these values of type [b]: each once, in a canonical order. *)
let literal_ty b (ls : lit list) = TLiteral (b, List.sort_uniq compare ls)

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
let union_ann loc (members : (A.loc * ty) list) =
  match List.partition (fun (_, t) -> t = TAny) members with
  | _ :: _, [ (l, t) ] when t <> TNone && (match t with TMaybe _ | TOptional _ -> false | TUnion _ -> false | _ -> true) ->
    ignore (union_ty loc [ (l, t); (loc, TNone) ]);
    TMaybe t
  | _ -> union_ty loc members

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
