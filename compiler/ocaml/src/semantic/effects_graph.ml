(* SPDX-License-Identifier: MIT *)
(* Effects (Effects): the edges of the call graph (Callgraph), and over it the fixed point of what every function
   raises and whether it fails. *)

open Hir
open Effects_stack
open Effects_raises

(* -- the call graph's edges (Callgraph) -------------------------------------------- *)

let body_of = function Callgraph.F (f : func) -> f.body | M (m : meth) -> m.mbody | V _ | S _ -> []

(* A method and every method that overrides it, directly or not, as nodes; kept per method
   for one analysis (a base class's method may have hundreds of overrides, called from as
   many functions). *)
let overrides_cache : (Callgraph.key, Callgraph.node list) Hashtbl.t = Hashtbl.create 64

let with_overrides (m : meth) =
  let k = Callgraph.key_of (M m) in
  match Hashtbl.find_opt overrides_cache k with
  | Some ns -> ns
  | None ->
    let seen = Hashtbl.create 8 and out = ref [] in
    let rec go (m : meth) =
      let k = Callgraph.key_of (M m) in
      if not (Hashtbl.mem seen k) then begin
        Hashtbl.replace seen k ();
        out := Callgraph.M m :: !out;
        List.iter go m.moverrides
      end in
    go m;
    let ns = List.rev !out in
    Hashtbl.replace overrides_cache k ns;
    ns

(* The recursion test's nodes for callees that are not one function (Callgraph.S), by number:
   what next(), send(), throw() and close() of a generator known only by its type may run (any
   generator, and the function of any map() or filter() iterator); what a loop over an iterator
   known only by its type may run (the function of a map() or filter() iterator: CPython 3.14
   does not count a generator resumed by a loop or by `yield from` as a call, so neither does
   the test; 3.12 does); what a host function that re-enters script code may run (an override
   of a host class's virtual method, a function value passed to the host); and from
   [first_value] on, one per function type called as a value: any function value of a type
   that matches it (ty_match), as for its raise set (fn_raises). *)
let resumed_by_call = 0
let resumed_by_loop = 1
let host_reentry = 2
let first_value = 3

(* A generator made by this very call: what resuming it runs is the call's callee. *)
let direct_generator (g : expr) =
  match g.e with Call ((Func { generator = Some _; _ } | Generic ({ generator = Some _; _ }, _)), _, _) -> true | _ -> false

(* The nodes of what the runtime runs of the program's for an operation on a value of a type: by the operation's methods, whether the
   text is repr()'s, and the type. A body then has an edge to one node, and not to the methods of each class that the value may hold, of
   which a tree of many classes has hundreds: [Callgraph.S]'s from [first_group] on, whose edges go there. [of_class]: those of
   one class and method; None: there are none. *)
let first_group = 1 lsl 28
type groups = { nodes_of : string list -> repr:bool -> ty -> Callgraph.node option; nodes_of_class : cls -> string -> Callgraph.node list; group : int -> Callgraph.node list }
let groups (of_class : cls -> string -> Callgraph.node list) =
  let known : (string list * bool * int, ty * Callgraph.node option) Hashtbl.t = Hashtbl.create 256 in
  let lists : (int, Callgraph.node list) Hashtbl.t = Hashtbl.create 256 in
  let classes : (string * string, cls * Callgraph.node list) Hashtbl.t = Hashtbl.create 256 in
  let group_of l = let k = first_group + Hashtbl.length lists in Hashtbl.replace lists k l; Callgraph.S k in
  (* (a class's too, which many types may hold) *)
  let class_nodes (c : cls) name =
    match List.find_opt (fun (d, _) -> d == c) (Hashtbl.find_all classes (c.cname, name)) with
    | Some (_, l) -> l
    | None ->
      let l = match of_class c name with [] | [ _ ] as l -> l | l -> [ group_of l ] in
      Hashtbl.add classes (c.cname, name) (c, l);
      l in
  let of_type names ~repr t =
    (if List.mem "__repr__" names then List.map (fun f -> Callgraph.F f) (enum_texts ~repr t) else [])
    @ List.concat_map (fun c -> List.concat_map (class_nodes c) names) (classes_for names t) in
  let nodes_of names ~repr t =
    let key = (names, repr, Types.shape 3 t) in
    match List.find_opt (fun (u, _) -> u == t || equal_ty u t) (Hashtbl.find_all known key) with
    | Some (_, n) -> n
    | None ->
      let n = match of_type names ~repr t with
        | [] -> None
        | l -> Some (group_of l) in
      Hashtbl.add known key (t, n);
      n in
  { nodes_of; nodes_of_class = class_nodes; group = (fun k -> Option.value (Hashtbl.find_opt lists k) ~default:[]) }

(* ... without a node for them: the methods, and those that a dataclass generates *)
let run_by_runtime names ~repr t =
  (if List.mem "__repr__" names then List.map (fun f -> Callgraph.F f) (enum_texts ~repr t) else [])
  @ List.concat_map (fun c -> List.concat_map (runtime_runs c) names) (classes_for names t)

(* What a generated method runs on the fields of its class: the same method of each object the
   fields may hold, and for __eq__ the __hash__ of the keys it looks up. *)
let generated_callees groups n =
  let c, name = Hashtbl.find generated_of n in
  let runs (f : field) =
    Option.to_list (groups.nodes_of [ name ] ~repr:true f.fty)
    @ (if name = "__eq__" then List.concat_map (fun k -> groups.nodes_of_class k "__hash__") (hashed_in f.fty) else []) in
  List.concat_map runs (generic_of c).dfields

(* What a body calls, for the recursion test: the functions and methods its calls run (a
   method call as a virtual call: the method and its overrides), a constructor's __init__ (or
   the __post_init__ of a generated one), operators' methods, the __init__ super().__init__()
   runs, a with's __enter__ and __exit__, the methods the runtime calls on the objects it
   prints, formats, compares or hashes, and the synthetic nodes above: a call of a function
   value ([value] of its type), a function value passed to a built-in or to the host (which
   may call it), a generator resumed by next() or a loop, a host function that re-enters. *)
let calls_of ?(logged = true) ?groups ?(direct = fun (_ : var) -> None) ?lends ~(value : ty -> Callgraph.node) body =
  let acc = ref [] in
  let add n = acc := n :: !acc in
  let runtime ?(repr = false) names (x : expr) = match groups with
    | Some g -> Option.iter add (g.nodes_of names ~repr x.ty)
    | None -> List.iter add (run_by_runtime names ~repr x.ty) in
  let text ?repr = runtime ?repr [ "__str__"; "__repr__"; "__format__" ] and keys = runtime [ "__eq__"; "__hash__" ] in
  let callbacks = List.iter (fun (x : expr) -> match x.ty with TFunc _ -> add (value x.ty) | _ -> ()) in
  (* A function value given to a function that calls it through its parameter: what that call runs, as an edge from
     here, where [lends] says that a call of the parameter adds none. (The value was made by, or lent to, a call
     still under way below: a recursion without end repeats one of these functions, with that edge as with the
     other; and one that lends on what it was lent leaves it to whoever lent it.) *)
  let given_out = lends <> None and lends = Option.value lends ~default:(fun _ -> false) in
  let rec lent (x : expr) = match x.ty, x.e with
    | _ when not given_out -> ()   (* (a call of a parameter adds its own) *)
    | _, Widen y -> lent y
    | (TFunc _ | TOptional (TFunc _)), (Closure f | FuncRef f | GenericRef (f, _)) -> add (F f)
    | (TFunc _ | TOptional (TFunc _)), BoundMethod (_, m) -> add (V m)
    | (TFunc _ | TOptional (TFunc _)), Local v when lends v -> ()
    | (TFunc _ | TOptional (TFunc _) as t), Local v -> (match direct v with Some f -> add (F f) | None -> add (value (match t with TOptional t -> t | t -> t)))
    | TFunc _, _ -> add (value x.ty)
    | TOptional (TFunc _ as t), None_ -> ignore t
    | TOptional (TFunc _ as t), _ -> add (value t)
    | _ -> () in
  let rec e (x : expr) =
    (match x.e with
     | Call ((Func f | Generic (f, _)), xs, _) -> (
       match f.extern with
       | None -> add (F f); List.iter lent xs
       | Some ext -> if ext.reenters || Ffi.wrapper_calls_back ext.cpp then add (S host_reentry))
     | Call ((Method m | GenericMethod (m, _)), _, _) -> add (V m)
     | Call (Super m, _, _) -> add (M m)
     | Call (Ctor (c, _), _, _) -> Option.iter (fun m -> add (M m)) (ctor_meth c)
     | Call (Builtin { bk = GenOp _; _ }, _, _) -> add (S resumed_by_call)
     (* gc.collect() and gc.freeze(): the cleanups of the generators that it finds dropped *)
     | Call (Builtin { info = { bcall = CFunc ("snakehead::heap::collect" | "snakehead::heap::freeze"); _ }; _ }, _, _) -> add (S resumed_by_call)
      | Call (Builtin b, _, _) when Builtin_facts.logs b && not logged -> ()
      (* ffi.release: a destructor, which may call the program as any C function *)
      | Call (Builtin { info = { bcall = CFunc "snakehead::ffi::release"; _ }; _ }, _, _) -> if Ffi.may_call_back () then add (S host_reentry)
      | Call (Builtin b, xs, _) when Builtin_facts.shows b -> List.iter (text ~repr:(b.bk = ReprOf)) xs; List.iter (fun m -> add (V m)) (logged_texts b xs)
     | Call (Builtin _, _, _) when exception_texts x <> [] -> List.iter (fun m -> add (V m)) (exception_texts x)
     | Call (Builtin { info = { bcall = CFunc "snakehead::free_var"; _ }; _ }, _, _) -> ()   (* the test of a forward reference: calls nothing *)
     | Call (Builtin _, xs, _) -> callbacks xs; List.iter keys xs
     | Format ps -> List.iter (function FValue y | FFixed (y, _) -> text y | FLit _ -> ()) ps
     | Compare (op, a, _) -> runtime (compare_dunders op a) a
     | Chain (xs, ops) -> List.iter (runtime (chain_dunders ops)) xs
     | Index (({ ty = TDict _; _ }), k) -> keys k
     | Arith (_, ({ ty = TSet _ | TFrozenSet _ | TDict _; _ } as a), _) -> keys a
     | Operator (_, _, m, _, _) -> add (V m)
     | CallValue (c, _, _) -> (
       (* a nested function called by its name (in a closure, maybe through the test of a
          forward reference): that function, not every function value of its type *)
       let callee = match c.e with
         | Local v -> Some v
         | Call (Builtin { info = { bcall = CFunc "snakehead::free_var"; _ }; _ }, { e = Local v; _ } :: _, _) -> Some v
         | _ -> None in
       match Option.bind callee direct with
       | Some f -> add (F f)
       | None -> if not (match c.e with Local v -> lends v | _ -> false) then add (value c.ty));
     | _ -> ());
    (match x.e with CallValue (_, xs, _) -> List.iter lent xs | _ -> ());
    List.iter e (children x)
  in
  let rec st (s : stmt) =
    (match s.s with
     | BaseInit (m, _, _) -> Option.iter (fun r -> add (M r)) (base_init_runs m)
     | With (_, _, enter, exit, _) -> add (V enter); add (V exit)
     | (ForIter (_, g, _) | YieldFrom (g, _)) when not (direct_generator g) -> add (S resumed_by_loop)
     | (SetIndex (({ ty = TDict _; _ }), k, _) | AugIndex (({ ty = TDict _; _ }), k, _, _)) -> keys k
     | _ -> ());
    List.iter keys (combined_keys s);
    List.iter e (stmt_exprs s);
    List.iter (List.iter st) (sub_blocks s)
  in
  List.iter st body;
  !acc

(* What the effects of a body (block_raises, block_fails, block_unsafe) read of other
   functions and methods: every one whose raise set, fail flag or unsafe site they may
   look at, a method with its overrides (as a virtual call: Callgraph.dispatch; a superset is
   safe, it only evaluates a body again); and
   whether they read the program's shared sets, any_generator_raises and fn_raises (resuming
   a generator, a coroutine or a host awaitable, a generator operation, a call of a value). *)
let reads_of groups body =
  let acc = ref [] and shared = ref false and texts = ref [] in
  (* a default __format__'s __str__ too, and what a default __str__ runs, its __repr__ *)
  let rec runs m =
    Callgraph.V m :: List.concat_map (function Callgraph.V r when r != m -> runs r | n -> [ n ]) (default_runs m)
    @ (if is_default_text m then List.map (fun h -> Callgraph.V h) (generated_text_runs m.mcls) @ List.map (fun f -> Callgraph.F f) (enum_texts ~repr:true (TClass m.mcls)) else []) in
  let meth m =
    if not (is_default_text m) then acc := Callgraph.V m :: !acc
    else if not (List.memq m !texts) then (texts := m :: !texts; acc := runs m @ !acc) in
  (* the methods the runtime calls on the objects (runtime_calls_raises) *)
  let dunders ?(repr = false) names (x : expr) = Option.iter (fun n -> acc := n :: !acc) (groups.nodes_of names ~repr x.ty) in
  let rec e (x : expr) =
    (match x.e with
     | Call ((Func f | Generic (f, _)), _, _) -> acc := Callgraph.F f :: !acc
     | Call ((Method m | GenericMethod (m, _)), _, _) | Operator (_, _, m, _, _) -> meth m
     | Call (Super m, _, _) -> acc := Callgraph.M m :: !acc
     | Call (Ctor (c, _), _, _) -> Option.iter meth (ctor_meth c)
     | Call (Builtin { bk = GenOp _ | JobOp _; _ }, _, _) | CallValue _ -> shared := true
     | Call (Builtin b, xs, _) when Builtin_facts.shows b -> List.iter (dunders ~repr:(b.bk = ReprOf) text_dunders) xs; List.iter meth (logged_texts b xs)
     | Call (Builtin _, _, _) when exception_texts x <> [] -> List.iter meth (exception_texts x)
     | Call (Builtin _, xs, _) ->
       List.iter (fun (y : expr) -> dunders key_dunders y; match y.ty with TFunc _ -> shared := true | _ -> ()) xs
     | Format ps -> List.iter (function FValue y | FFixed (y, _) -> dunders text_dunders y | FLit _ -> ()) ps
     | Compare (op, a, _) -> dunders (compare_dunders op a) a
     | Chain (xs, ops) -> List.iter (dunders (chain_dunders ops)) xs
     | Index (({ ty = TDict _; _ }), k) -> dunders key_dunders k
     | Arith (_, ({ ty = TSet _ | TFrozenSet _ | TDict _; _ } as a), _) -> dunders key_dunders a
     | _ -> ());
    List.iter e (children x)
  in
  let rec st (s : stmt) =
    (match s.s with
     | ForIter _ | YieldFrom _ | Await _ -> shared := true
     | With (_, _, enter, exit, _) -> meth enter; meth exit
     | BaseInit (m, _, _) -> meth m; Option.iter meth (base_init_runs m)
     | SetIndex (({ ty = TDict _; _ }), k, _) | AugIndex (({ ty = TDict _; _ }), k, _, _) -> dunders key_dunders k
     | _ -> ());
    List.iter (dunders key_dunders) (combined_keys s);
    List.iter e (stmt_exprs s);
    List.iter (List.iter st) (sub_blocks s)
  in
  List.iter st body;
  (!acc, !shared)

let roots_of (p : program) = List.map (fun f -> Callgraph.F f) (program_funcs p) @ List.map (fun m -> Callgraph.M m) (program_meths p)
let counts_node = function Callgraph.F f -> counts_func f | M me -> counts_meth me | V _ | S _ -> false

(* What a function or a method raises by its body, as far as is known of what it calls, and whether it fails. [counted]: its depth is *)
let raised_by_node ~counted n =
  let of_ params body = with_ranges params body (fun () -> (block_raises body, block_fails body || counted)) in
  let counting r = if counted then union r [ Exceptions.recursion_error ] else r in
  match n with
  | Callgraph.F f ->
    enter_mod f.fmod;
    in_generator := f.generator <> None;
    let r, fl = of_ f.fsig.params f.body in
    let r = counting r in
    let r = if polls_at_entry_func f then union r [ Exceptions.keyboard_interrupt ] else r in
    ((if f.generator <> None then pep479 r else r), fl)
  | M me ->
    enter_mod me.mcls.cmod;
    in_generator := false;
    let r, fl = of_ me.msig.params me.mbody in
    let r = counting r in
    ((if polls_at_entry_meth me then union r [ Exceptions.keyboard_interrupt ] else r), fl)
  | V _ | S _ -> ([], false)

(* The function values that a body makes, with their types, and how much else in it the sets that all functions share are made of (a job, an
   iterator's function, a value the host is given): see raises_and_fails_anew *)
let values_made (body : stmt list) =
  let values = ref [] and others = ref 0 in
  let rec e (x : expr) =
    (match x.e with
     | Closure f | FuncRef f | GenericRef (f, _) -> values := (x.ty, Callgraph.F f) :: !values
     | BoundMethod (_, m) -> values := (x.ty, Callgraph.V m) :: !values
     | Call (Builtin { bk = IterOp ("map" | "filter") | JobSubmit; _ }, _, _) -> incr others
     | Call ((Func { extern = Some _; _ } | Generic ({ extern = Some _; _ }, _) | Method { mhost = Some _; _ }), _, _) -> incr others
     | Comp (b, _) -> List.iter st b
     | _ -> ());
    List.iter e (children x)
  and st (s : stmt) = List.iter e (stmt_exprs s); List.iter (List.iter st) (stmt_blocks s) in
  List.iter st body;
  (!values, !others)

(* What raises_and_fails_anew found last, before it is settled, and of what. Lifetime: one program *)
type last = {
  roots : Callgraph.node array; bodies : stmt list array; mutable found : (cls list * bool) array;
  mutable shared : cls list * cls list * (ty * cls list) list;   (* any_generator_raises, job_raises, fn_raises *)
  called_by : stmt list -> Callgraph.node list;
  graph : Callgraph.t; on_cycles : int array array -> bool array * bool array; cycles : bool array * bool array;   (* of the calls, and without the host's *)
  leaves_then : (string, unit) Hashtbl.t; standard_then : bool;
  resume : int list -> unit }   (* goes on with the fixed point where these have other bodies, which raise no more than they did *)
let found_last : last option ref = ref None
let found_now roots =
  Array.of_list (List.map (function Callgraph.F f -> (f.raises, f.fails) | M m -> (m.mraises, m.mfails) | V _ | S _ -> ([], false)) roots)

(* What the program's functions and methods may raise (the errors of their operations among
   them, by class), which are recursive, and which classes are made in two phases. Before the escape analysis, which reads
   the recursive ones. *)
let raises_and_fails_anew (p : program) =
  let funcs = program_funcs p and meths = program_meths p in
  Hashtbl.reset overrides_cache;
  Hashtbl.reset generated_nodes;
  Hashtbl.reset generated_of;
  Hashtbl.reset kept_enum_texts;
  texted_enums := List.concat_map (fun (m : module_) ->
      List.filter_map (function IEnum en when en.estr <> None || en.erepr <> None -> Some en | _ -> None) m.items) p.modules;
  note_held_texts (List.map (fun (f : func) -> f.body) funcs @ List.map (fun (m : meth) -> m.mbody) meths);
  let roots = roots_of p in
  (* the function values the program makes: their types, and what they may raise *)
  let value_sites = ref [] in
  (* the function types map() and filter() iterators call when they are resumed *)
  let iterator_fns = ref [] in
  (* the functions and methods whose raise sets those values' sets are made of *)
  let value_nodes = ref [] in
  (* what a call of each function value may run (its type, and the function or virtual call) *)
  let value_calls = ref [] in
  (* the functions submitted as jobs (job_raises is made of their raise sets) *)
  let job_fns = ref [] in
  (* the types of the function values passed to the host, which it may call back *)
  let host_fns = ref [] in
  let rec sites_e (x : expr) =
    (match x.e with
     | Call (Builtin { bk = IterOp ("map" | "filter"); _ }, f :: _, _) -> iterator_fns := f.ty :: !iterator_fns
     | Call (Builtin { bk = JobSubmit; _ }, _ :: { e = FuncRef f; _ } :: _, _) -> if not (List.memq f !job_fns) then job_fns := f :: !job_fns
     | Call ((Func { extern = Some _; _ } | Generic ({ extern = Some _; _ }, _) | Method { mhost = Some _; _ }), xs, _) ->
       List.iter (fun (a : expr) -> match a.ty with TFunc _ -> host_fns := a.ty :: !host_fns | _ -> ()) xs
     | _ -> ());
    (match x.e with
     | Closure f | FuncRef f | GenericRef (f, _) ->
       value_sites := (x.ty, fun () -> f.raises) :: !value_sites;
       value_nodes := Callgraph.F f :: !value_nodes;
       value_calls := (x.ty, Callgraph.F f) :: !value_calls
     | BoundMethod (_, m) ->
       value_sites := (x.ty, fun () -> callee_raises (Method m)) :: !value_sites;
       value_nodes := with_overrides m @ !value_nodes;
       value_calls := (x.ty, Callgraph.V m) :: !value_calls
     | Comp (b, _) -> List.iter sites_s b   (* a comprehension's loops *)
     | _ -> ());
    List.iter sites_e (children x)
  and sites_s (s : stmt) = List.iter sites_e (stmt_exprs s); List.iter (List.iter sites_s) (stmt_blocks s) in
  List.iter (fun (f : func) -> List.iter sites_s f.body) funcs;
  List.iter (fun (me : meth) -> List.iter sites_s me.mbody) meths;
  (* functions on a cycle of the call graph count their depth (4.3): a callee is what a call
     runs, the host's not among them but what the host may call back; one Tarjan pass over the
     graph of all of them, with a node for each callee that is not one function (calls_of) *)
  let value_types = Hashtbl.create 8 and value_keys = Hashtbl.create 8 and next_value = ref first_value in
  let value (t : ty) =
    let key = Types.shape 3 t in
    match List.find_opt (fun k -> equal_ty t (Hashtbl.find value_types k)) (Hashtbl.find_all value_keys key) with
    | Some k -> Callgraph.S k
    | None -> let k = !next_value in incr next_value; Hashtbl.replace value_types k t; Hashtbl.add value_keys key k; S k in
  let iterator_values () = List.map value (List.rev !iterator_fns) in
  (* the locals that only ever hold one nested function (its def, assigned once): a call of one
     runs that function (calls_of) *)
  let assigns = Hashtbl.create 16 and defs = Hashtbl.create 16 in
  let rec def_s (s : stmt) =
    (match s.s with
     | Assign (v, { e = Closure f; _ }) -> Hashtbl.replace defs v.vid f; Hashtbl.replace assigns v.vid (1 + Option.value (Hashtbl.find_opt assigns v.vid) ~default:0)
     | Assign (v, _) | AugLocal (v, _, _) -> Hashtbl.replace assigns v.vid 2
     | Unpack (vs, _) -> List.iter (fun (v : var) -> Hashtbl.replace assigns v.vid 2) vs
     | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> Hashtbl.replace assigns v.vid 2
     | With (_, Some v, _, _, _) -> Hashtbl.replace assigns v.vid 2
     | Try (_, hs, _, _) -> List.iter (fun h -> Option.iter (fun (v : var) -> Hashtbl.replace assigns v.vid 2) h.hvar) hs
     | _ -> ());
    List.iter (List.iter def_s) (sub_blocks s) in
  List.iter (fun (f : func) -> List.iter def_s f.body) funcs;
  List.iter (fun (me : meth) -> List.iter def_s me.mbody) meths;
  let direct (v : var) = if v.vglobal = None && Hashtbl.find_opt assigns v.vid = Some 1 then Hashtbl.find_opt defs v.vid else None in
  Closure_frames.find_lending p;
  (* (a function value the host has may come back as an argument of a function's, from no call of the program's) *)
  let lends (v : var) = !host_fns = [] && Hashtbl.mem Closure_frames.lending v.vid && not (v.boxed || Hashtbl.mem assigns v.vid) in
  let called = lazy (Types.by_function (List.rev !value_calls)) in
  let run = groups runtime_runs in
  let called_by = calls_of ~groups:run ~direct ~lends ~value in
  let calls = Callgraph.build ~reach:true roots (fun _ n ->
      match n with
      | S k when k >= first_group -> run.group k
      | V m -> M m :: List.map (fun o -> Callgraph.V o) m.moverrides   (* each override, and theirs *)
      (* a default __str__ (Hir.cls.dstr) runs __repr__, the class's or the one @dataclass
         generates (print(x) of a dataclass on a cycle reached its repr only so); a
         default __format__, __str__ *)
      | M m when is_default_text m -> (
        match m.mcls.dstr with
        | Some d when d == m -> runtime_runs m.mcls "__repr__"
        | _ -> (match str_method m.mcls with Some s -> [ Callgraph.V s ] | None -> []))
      | F _ | M _ -> called_by (body_of n)
      | S k when k < 0 -> generated_callees run k
      | S k when k = resumed_by_call ->
        List.filter_map (fun (f : func) -> if f.generator <> None then Some (Callgraph.F f) else None) funcs @ iterator_values ()
      | S k when k = resumed_by_loop -> iterator_values ()
      | S k when k = host_reentry ->
        List.filter_map (fun (o : meth) ->
            match Option.bind o.mcls.base (fun b -> plain_method b o.mname) with
            | Some bm when bm.mcls.chost <> None -> Some (Callgraph.V o)
            | _ -> None) meths
        @ List.map value (List.rev !host_fns)
        (* what C calls: the functions of extern "Python" (snakehead.ffi) *)
        @ List.filter_map (fun (f : func) ->
            if Ffi.called_by_c f.fmod f.name then Some (Callgraph.F f) else None) funcs
      | S k ->
        let t = Hashtbl.find value_types k in
        Types.matching (Lazy.force called) t) in
  (* a module's initialisation runs once (snk_h_done is set before its top runs): the call an
     import's marker makes is no recursion, though the modules of an import cycle call
     each other's *)
  let inits = Hashtbl.fold (fun _ (f : func) acc -> f :: acc) Context.mod_inits [] in
  let is_init i = match calls.nodes.(i) with Callgraph.F f -> List.memq f inits | _ -> false in
  let on_cycles succ =
    let rsucc = Array.map (fun s -> Array.of_list (List.filter (fun j -> not (is_init j)) (Array.to_list s))) succ in
    let script_succ = Array.mapi (fun i s -> match calls.nodes.(i) with Callgraph.S k when k = host_reentry -> [||] | _ -> s) rsucc in
    (Callgraph.on_cycle_of rsucc, Callgraph.on_cycle_of script_succ) in
  let cyc, scyc = on_cycles calls.succ in
  Hashtbl.reset recursive;
  for i = 0 to calls.roots - 1 do
    if cyc.(i) then Hashtbl.replace recursive (Callgraph.key_string calls.nodes.(i)) ()
  done;
  Hashtbl.iter (fun key n -> if List.exists (fun i -> cyc.(i)) (Callgraph.find calls (S n)) then Hashtbl.replace recursive key ())
    generated_nodes;
  Hashtbl.reset script_recursive;
  for i = 0 to calls.roots - 1 do
    if scyc.(i) then Hashtbl.replace script_recursive (Callgraph.key_string calls.nodes.(i)) ()
  done;
  let update_values () =
    (* the last one met first; each type once *)
    let met = Hashtbl.create 64 and count = ref 0 in
    List.iter (fun (t, rs) ->
        match rs () with
        | [] -> ()
        | rs ->
          incr count;
          let key = Types.shape 3 t in
          match List.find_opt (fun e -> let _, t', _ = !e in equal_ty t t') (Hashtbl.find_all met key) with
          | Some e -> let _, _, old = !e in e := (!count, t, union old rs)
          | None -> Hashtbl.add met key (ref (!count, t, rs))) !value_sites;
    fn_raises := List.map (fun (_, t, rs) -> (t, rs))
        (List.sort (fun (a, _, _) (b, _, _) -> Int.compare b a) (Hashtbl.fold (fun _ e acc -> !e :: acc) met [])) in
  (* A fixed point over the raise sets and fail flags, the program's generators' raise set
     and the function values' (any_generator_raises, fn_raises). It gives what rounds over
     every function, in the order of [roots], would (Callgraph.Worklist): each round first
     makes the two shared sets again, then evaluates the functions whose inputs changed. A
     function's inputs: what its body reads (reads_of), and the shared sets when it reads
     them. A set is replaced when its length changes (or the flag does), as rounds over
     every function would. *)
  let read = groups runtime_dunder in
  let reads = Array.of_list (List.map (fun n -> reads_of read (body_of n)) roots) in
  let deps = Callgraph.dispatch ~group:read.group roots (fun i _ -> fst reads.(i)) in
  let readers = Callgraph.readers deps in
  let nroots = deps.roots in
  let shared_readers = List.filter (fun i -> snd reads.(i)) (List.init nroots Fun.id) in
  Hashtbl.reset polling_loops;
  List.iter (fun (f : func) -> if counts_func f then mark_polling_loops f.body) funcs;
  List.iter (fun (me : meth) -> if counts_meth me then mark_polling_loops me.mbody) meths;
  let rec_ = Array.init nroots (fun i -> counts_node deps.nodes.(i)) in
  (* the nodes the shared sets are made of: the generators, and the function values' *)
  let feeds = Array.make (Callgraph.size deps) false in
  List.iter (fun (f : func) -> if f.generator <> None then List.iter (fun i -> feeds.(i) <- true) (Callgraph.find deps (F f))) funcs;
  List.iter (fun n -> List.iter (fun i -> feeds.(i) <- true) (Callgraph.find deps n)) !value_nodes;
  List.iter (fun (f : func) -> List.iter (fun i -> feeds.(i) <- true) (Callgraph.find deps (F f))) !job_fns;
  let w = ref (Callgraph.Worklist.create nroots) in
  let shared_stale = ref true in
  let same_fn_raises a b =
    List.length a = List.length b
    && List.for_all2 (fun (t, rs) (t', rs') -> equal_ty t t' && List.length rs = List.length rs' && List.for_all2 ( == ) rs rs') a b in
  let round () =
    if !shared_stale then begin
      shared_stale := false;
      let gr = List.fold_left (fun acc (f : func) -> if f.generator <> None then union acc f.raises else acc) [] funcs in
      (* resuming an iterator of map() or filter() runs its function *)
      let gr = List.fold_left (fun acc t -> union acc (value_raises t)) gr !iterator_fns in
      let gr_changed = List.length gr <> List.length !any_generator_raises in
      if gr_changed then any_generator_raises := gr;
      let jr = List.fold_left (fun acc (f : func) -> union acc f.raises) [] !job_fns in
      let jr_changed = List.length jr <> List.length !job_raises in
      if jr_changed then job_raises := jr;
      let gr_changed = gr_changed || jr_changed in
      let before = !fn_raises in
      update_values ();
      let fn_changed = not (same_fn_raises before !fn_raises) in
      if not fn_changed then fn_raises := before;   (* (what value_raises keeps is of the list) *)
      (* the next round's generators' set reads the function values' *)
      if fn_changed then shared_stale := true;
      if List.map (fun (_, rs) -> List.length rs) !fn_raises <> List.map (fun (_, rs) -> List.length rs) before then
        Callgraph.Worklist.again !w;
      if gr_changed || fn_changed then List.iter (Callgraph.Worklist.dirty !w) shared_readers
    end in
  let changed i =
    readers i (Callgraph.Worklist.dirty !w);
    if feeds.(i) then (shared_stale := true; Callgraph.Worklist.again !w) in
  let eval i =
    let r, fl = raised_by_node ~counted:rec_.(i) deps.nodes.(i) in
    match deps.nodes.(i) with
    | F f -> if List.length r <> List.length f.raises || fl <> f.fails then (f.raises <- r; f.fails <- fl; changed i)
    | M me -> if List.length r <> List.length me.mraises || fl <> me.mfails then (me.mraises <- r; me.mfails <- fl; changed i)
    | V _ | S _ -> () in
  fn_raises := [];
  any_generator_raises := [];
  job_raises := [];
  By_body.Table.reset ranges_cache;
  let run () = keeping_answers (fun () -> Callgraph.Worklist.run !w ~round ~eval) in
  run ();
  let resume changed = w := Callgraph.Worklist.create ~only:changed nroots; run () in
  found_last := Some { roots = Array.of_list roots; bodies = Array.of_list (List.map body_of roots); found = found_now roots;
                       shared = (!any_generator_raises, !job_raises, !fn_raises); called_by; graph = calls; on_cycles; cycles = (cyc, scyc);
                       leaves_then = Hashtbl.copy leaves; standard_then = !Relations.standard; resume }

(* ... of a program that it ran on, some of whose bodies are others now (Passes.analyse_again). What it found then is a solution for the new
   bodies too, or one with too much in it, where these raise no more than the old ones did, their calls make the same cycles, and they make the
   same function values: then the fixed point goes on from it, and the few functions are evaluated that it changes for. (What is left is not
   always the least solution: in a recursion an exception that nothing raises any more may stay.) Else, all anew. *)
let raises_as_before (p : program) =
  match !found_last with
  | None -> false
  | Some last ->
    let roots = Array.of_list (roots_of p) in
    let same_leaves () = Hashtbl.length leaves = Hashtbl.length last.leaves_then && Hashtbl.fold (fun k _ same -> same && Hashtbl.mem last.leaves_then k) leaves true in
    let same_root a b = match a, b with Callgraph.F f, Callgraph.F g -> f == g | M m, M n -> m == n | _ -> false in
    let same_body a b =
      let values_a, others_a = values_made a and values_b, others_b = values_made b in
      others_a = 0 && others_b = 0
      && List.length values_a = List.length values_b
      && List.for_all2 (fun (t, n) (t', n') -> equal_ty t t' && Callgraph.key_of n = Callgraph.key_of n') values_a values_b
    in
    (* whether the same functions are on a cycle of calls *)
    let same_cycles changed =
      let succ = Array.copy last.graph.succ in
      List.for_all (fun i ->
          let calls = List.map (Callgraph.find last.graph) (last.called_by (body_of roots.(i))) in
          succ.(i) <- Array.of_list (List.sort_uniq Int.compare (List.concat calls));
          not (List.mem [] calls)) changed
      && last.on_cycles succ = last.cycles in
    let changed = ref [] in
    Array.length roots = Array.length last.roots && last.standard_then = !Relations.standard && Hashtbl.length Types.dynamic_mods = 0 && same_leaves ()
    && begin
      List.for_all2 same_root (Array.to_list roots) (Array.to_list last.roots)
      && begin
        Array.iteri (fun i n -> if body_of n != last.bodies.(i) then changed := i :: !changed) roots;
        List.for_all (fun i -> same_body last.bodies.(i) (body_of roots.(i))) !changed && same_cycles !changed
      end
      && begin
        Array.iteri (fun i n -> let r, fl = last.found.(i) in match n with
            | Callgraph.F f -> f.raises <- r; f.fails <- fl
            | M m -> m.mraises <- r; m.mfails <- fl
            | V _ | S _ -> ()) roots;
        let g, j, v = last.shared in
        any_generator_raises := g; job_raises := j; fn_raises := v;
        keeping_answers (fun () ->
            List.for_all (fun i ->
                let counted = counts_node roots.(i) in
                if counted then mark_polling_loops (body_of roots.(i));
                let r, fl = raised_by_node ~counted roots.(i) and r', fl' = last.found.(i) in
                (fl' || not fl) && List.for_all (fun c -> List.memq c r') r) !changed)
      end
    end
    && begin
      last.resume !changed;
      List.iter (fun i -> last.bodies.(i) <- body_of roots.(i)) !changed;
      last.found <- found_now (Array.to_list roots);
      last.shared <- (!any_generator_raises, !job_raises, !fn_raises);
      true
    end

let forget_raises (p : program) =
  List.iter (fun (f : func) -> f.raises <- []; f.fails <- false) (program_funcs p);
  List.iter (fun (m : meth) -> m.mraises <- []; m.mfails <- false) (program_meths p)

let raises_and_fails ?(again = false) (p : program) =
  converting := true;
  find_leaves p;
  if not (again && raises_as_before p) then begin
    if again then forget_raises p;
    raises_and_fails_anew p
  end
