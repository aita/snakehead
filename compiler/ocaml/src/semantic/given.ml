(* SPDX-License-Identifier: MIT *)
(* What typed code does with a list it is given (docs/design/dynamic-speed.md, 4): for each parameter of each
   function and method, whether the function keeps the list (stores, returns or captures it) and whether it
   changes it; and whether other code may see the list while the function runs.

   A list[Any] of dynamic code given where a list[int] is expected is converted to a new list. Where the
   function only reads it that is no difference; where it keeps or changes it, the two lists part. The lowering
   and the VM's code generator read here which of the two a parameter's list needs.

   A list in the list counts as the list itself: `rows[0].append(1)` changes rows. What is not understood is
   taken as kept and changed: the answer may name too much, never too little.

   Whether a list is kept is a rule of the language, since 0.5 (docs/design/list-item-types.md, 2): dynamic code sees it, as the list takes
   no value of another type from then on. Kept: typed code may have it, or anything that is reached from it, after the call. An item of a container is
   kept if the container is, and so is what a closure captures. A list that is given back (`return xs`) is not. *)

open Hir

(* [returned]: the function's result may be it, or a list in it; what the caller does with that, it does with the list *)
type use = { kept : bool; changed : bool; returned : bool }
let nothing = { kept = false; changed = false; returned = false }
let both a b = { kept = a.kept || b.kept; changed = a.changed || b.changed; returned = a.returned || b.returned }

(* A function's parameters (a method's self first), and whether it may run code that sees what the caller
   holds: dynamic code, a host's, a function value; another thread. [anys]: whether it handles a list[Any]
   or an Any, which may be the list it was given a copy of *)
type summary = { uses : use array; seen : bool; anys : bool }

(* Lifetime: one program, from [run] (Passes.analyse) on *)
let by_key : (Callgraph.key, summary) Hashtbl.t = Hashtbl.create 32

(* (a dict and a set as a list: given to typed code, one of dynamic code is copied where it is only read) *)
let rec holds_list (t : ty) =
  match t with
  | TList _ | TAny | TVar _ | TDict _ | TSet _ -> true
  | TTuple ts | TUnion ts -> List.exists holds_list ts
  | TTupleOf t | TOptional t | TIter t | TFrozenSet t -> holds_list t
  | TDictView (_, k, v) -> holds_list k || holds_list v
  | TGen (y, s, r) -> holds_list y || holds_list s || holds_list r
  | _ -> false

let rec holds_any (t : ty) =
  match t with
  | TAny -> true
  | TTuple ts | TUnion ts -> List.exists holds_any ts
  | TList t | TTupleOf t | TOptional t | TIter t | TSet t | TFrozenSet t -> holds_any t
  | TDict (k, v) | TDictView (_, k, v) -> holds_any k || holds_any v
  | _ -> false

let rec has_objects (t : ty) =
  match t with
  | TClass _ | TAny | TVar _ -> true
  | TTuple ts | TUnion ts -> List.exists has_objects ts
  | TList t | TTupleOf t | TOptional t | TIter t | TSet t | TFrozenSet t -> has_objects t
  | TDict (k, v) -> has_objects k || has_objects v
  | _ -> false

let lazy_view (t : ty) = match t with TIter _ | TGen _ | TDictView _ -> true | _ -> false

(* a container whose items may be lists; of the operations that box or read an Any, the value itself *)
let of_lists (t : ty) = match t with
  | TList t | TTupleOf t | TOptional t | TSet t | TFrozenSet t | TDict (_, t) -> holds_list t
  | TTuple _ | TUnion _ | TAny | TVar _ -> true
  | _ -> false

(* An operation of dynamic code that only reads its operands, and gives a new value: of a list whose items are no
   lists, one without a list in it *)
let only_reads spec =
  let op, name = match String.index_opt spec ':' with
    | Some i -> (String.sub spec 0 i, String.sub spec (i + 1) (String.length spec - i - 1))
    | None -> (spec, "") in
  match op with
  | "add" | "mul" | "eq" | "ne" | "lt" | "le" | "gt" | "ge" | "contains" | "notcontains" | "is" | "isnot" | "truth" | "len" | "str" | "repr"
  | "format" | "getitem" | "getslice" | "aslist" | "boxlist" | "unpack" -> true
  | "builtin" -> List.mem name [ "sum"; "min"; "max"; "sorted"; "list"; "tuple"; "set"; "frozenset"; "any"; "all"; "str"; "repr"; "len"; "bool"; "join"; "id"; "type"; "isinstance" ]
  | "callmethod" -> List.mem name [ "index"; "count"; "copy"; "join" ]
  | _ -> false

let rec flat (x : expr) = match (x.e, x.ty) with
  | Call (Builtin { bk = Dyn ("reflist" | "boxlist") | AnyBox; _ }, [ y ], _), _ -> flat y
  | _, (TList t | TOptional (TList t)) -> not (holds_list t)
  | _ -> false

(* Whether a value of type [t] may be a part of one of type [whole]: d.get(k) of a dict[str, list[int]], t[0] of a tuple with a list in it *)
let part_of (t : ty) (whole : ty) =
  let rec parts (t : ty) = match t with
    | TList t | TTupleOf t | TIter t | TGen (t, _, _) | TDict (_, t) -> with_members t
    | TTuple ts -> List.concat_map with_members ts
    | TDictView (_, k, v) -> with_members k @ with_members v
    | TOptional t | TMaybe t -> parts t
    | TUnion ts -> List.concat_map parts ts
    | _ -> []
  and with_members t = (t :: (match t with TOptional u | TMaybe u -> [ u ] | TUnion us -> us | _ -> [])) @ parts t in
  let wanted = match t with TOptional u | TMaybe u -> [ u ] | TUnion us -> us | t -> [ t ] in
  let all = parts whole in
  List.exists (fun u -> holds_list u && List.exists (equal_ty u) all) wanted

(* What a list may come from: a local, by its id, as the function was given it; a local as it is bound in the
   function; the conversion of an Any of dynamic code *)
type source = Var of int | Bound of int | Made of expr

module Ids = Set.Make (Int)

let callee_nodes = function
  | Func f | Generic (f, _) when f.extern = None -> Some ([ Callgraph.F f ], 0)
  | Super m when m.mcls.chost = None -> Some ([ M m ], 0)
  | Method m | GenericMethod (m, _) when m.mcls.chost = None ->
    (* (one that a loaded module may override is so by the class that stands for that module's, which hands it on: Driver.Adapters) *)
    let rec all (m : meth) = Callgraph.M m :: List.concat_map all m.moverrides in
    Some (all m, 0)
  | Ctor (c, _) when not (subclass c Exceptions.base_exc) -> (
    match init_source c with `Own m when m.mcls.chost = None && not (is_dinit m) -> Some ([ M m ], 1) | _ -> None)
  | _ -> None

let summary n = Hashtbl.find_opt by_key (Callgraph.key_of n)

(* The sources of the list (or of one in it) that the value of [e] may be *)
let rec roots (e : expr) : source list =
  if not (holds_list e.ty || lazy_view e.ty) then []
  else match e.e with
    | Local v | Comp (_, v) -> [ Var v.vid ]
    | Call (Builtin { bk = DynTo _; _ }, _, _) -> [ Made e ]
    | Index (x, _) -> roots x
    | Call (Builtin { bk = Dyn spec; _ }, xs, _) when only_reads spec -> List.concat_map (fun x -> if flat x then [] else roots x) xs
    (* (a slice, sorted(): a new list, of the same lists; an iterator reads the list itself) *)
    | Call (callee, xs, _) when (match callee with Builtin _ -> false | _ -> true) ->
      (* (what it gives back of what it is given) *)
      (match callee_nodes callee with
       | None -> []   (* (kept) *)
       | Some (ns, first) ->
         let given_back i = List.exists (fun n -> match summary n with
             | Some s -> i + first < Array.length s.uses && s.uses.(i + first).returned
             | None -> false) ns in
         List.concat (List.mapi (fun i x -> if given_back i then roots x else []) xs))
    | Call (Builtin _, xs, _) ->
      if lazy_view e.ty || of_lists e.ty then List.concat_map roots xs
      else List.concat_map roots (List.filter (fun (x : expr) -> part_of e.ty x.ty) xs)
    | ListLit xs | TupleLit xs -> List.concat_map roots xs
    | Arith (_, a, b) -> if of_lists e.ty then roots a @ roots b else []
    | _ -> List.concat_map roots (Escape.gives_back e)

(* whether nothing after these statements runs *)
let rec leaves (ss : stmt list) = match List.rev ss with
  | { s = Return _ | Raise _ | Break | Continue; _ } :: _ -> true
  | { s = If (_, a, b); _ } :: _ -> leaves a && leaves b
  | _ -> false

(* The uses of the locals and of the conversions in a body, and whether it is seen *)
type body_uses = { of_var : var -> use; of_made : expr -> use; other_code : bool; any_lists : bool }
let rec of_body (body : stmt list) =
  let uses = Hashtbl.create 16 and made : (expr * use) list ref = ref [] and edges = ref [] and seen = ref false and anys = ref false in
  (* the locals that are bound again wherever the walk is: what they hold is not what the function was given *)
  let again_bound = ref Ids.empty in
  let bind (v : var) = again_bound := Ids.add v.vid !again_bound in
  let now = function
    | Var v when Ids.mem v !again_bound -> [ Bound v ]
    | Var v -> [ Var v; Bound v ]
    | s -> [ s ] in
  let sources e = List.concat_map now (roots e) in
  let used = function
    | (Var _ | Bound _) as s -> Option.value (Hashtbl.find_opt uses s) ~default:nothing
    | Made x -> Option.value (List.assq_opt x !made) ~default:nothing in
  let set s u = match s with
    | Var _ | Bound _ -> Hashtbl.replace uses s u
    | Made x -> made := (x, u) :: List.filter (fun (y, _) -> y != x) !made in
  let add u s = set s (both u (used s)) in
  (* (who has an iterator over a list has its items, and changes the lists among them alone) *)
  let use u e =
    let u = match e.ty with TIter t when not (holds_list t) -> { u with changed = false } | _ -> u in
    List.iter (add u) (sources e) in
  let kept = { nothing with kept = true } and changed = { nothing with changed = true } and all = { nothing with kept = true; changed = true } in
  let edge e (v : var) = if holds_list v.vty then List.iter (fun r -> edges := (r, Bound v.vid) :: !edges) (sources e) in
  (* a conversion that a local or a loop holds while other statements run *)
  let held e = List.iter (function Made _ as s -> add kept s | Var _ | Bound _ -> ()) (roots e) in
  let nodes callee args =
    match callee_nodes callee with
    | Some (ns, first) ->
      List.iter (fun n -> match summary n with
          | None -> seen := true; List.iter (use all) args
          | Some s ->
            if s.seen then seen := true;
            if s.anys then anys := true;
            List.iteri (fun i a -> use (if i + first < Array.length s.uses then { (s.uses.(i + first)) with returned = false } else all) a) args) ns
    | None -> (
      match callee with
      | Ctor (c, _) when c.chost = None -> List.iter (use kept) args   (* (a dataclass's, an exception's: in its fields) *)
      | _ -> seen := true; List.iter (use all) args) in
  (* a function that captures the lists of locals does with them what its body does; [stays]: whether the function
     value may be there after the expression *)
  let captured ~stays (f : func) =
    if f.captures <> [] then begin
      let u = of_body f.body in
      if u.any_lists then anys := true;
      List.iter (fun (v : var) -> List.iter (add (both { (u.of_var v) with returned = false } (if stays || (u.of_var v).returned then kept else nothing))) (now (Var v.vid))) f.captures
    end in
  (* the function values that a built-in calls and does not keep: the key of sorted() *)
  let called_here = ref [] in
  let rec ex (e : expr) =
    if holds_any e.ty then anys := true;
    (match e.e with
     | Call (Builtin { info; bk; _ }, args, _) ->
       (match bk with Dyn _ | Reflect _ -> seen := true | _ -> ());
       let reads = match bk with Dyn spec -> spec = "reflist" || only_reads spec | _ -> false in
       if info.writes_receiver && not reads then (match args with x :: _ -> use changed x | [] -> ());
       (match info.args_escape with
        | ArgsPrinted -> ()
        | ArgsStored _ ->
          (* (the first is what they go into: a list in it is kept with it) *)
          let makes = match e.ty with TClass c -> subclass c Exceptions.base_exc | _ -> false in
          List.iteri (fun i a -> if i > 0 || makes then use kept a) args
        | ArgsPassed ->
          (* the runtime's own (the default, where nothing else is said): one without effects only reads, but
             may run the methods of the items, or a function it is given *)
          let runs = List.exists (fun (a : expr) -> match (a.e, a.ty) with
              | Closure f, _ when not (lazy_view e.ty) -> called_here := a :: !called_here; (of_body f.body).other_code
              | FuncRef f, _ -> (match summary (F f) with Some s -> s.seen | None -> true)
              | _, TFunc _ -> true
              | _, t -> has_objects t) args in
          if runs then seen := true;
          List.iteri (fun i (a : expr) ->
              if not (info.level = Pure || reads || lazy_view a.ty || i = 0 && info.writes_receiver) then use all a) args);
       if lazy_view e.ty then List.iter (use nothing) args
     | Call (callee, args, _) -> nodes callee args
     | CallValue (_, args, _) -> seen := true; List.iter (use all) args
     | Operator (_, _, m, a, b) -> nodes (Method m) [ a; b ]
     | Closure f -> captured ~stays:(not (List.memq e !called_here)) f
     | BoundMethod (x, _) -> use all x
     | Pack items -> List.iter (fun (x, _) -> use kept x) items
     | Comp (ss, _) -> block ss
     | _ -> ());
    List.iter ex (children e)
  (* (what is bound in a block that may not run is not so after it) *)
  and block ss = let before = !again_bound in List.iter st ss; again_bound := before
  and st (s : stmt) =
    (match s.s with
     | Assign (v, x) when v.boxed || v.vglobal <> None -> use all x
     | Assign (v, x) when Context.Hidden.is_asked v.vname -> edge x v   (* (given back where the function ends: Opt.Lend) *)
     | Assign (v, x) -> held x; edge x v
     | SetIndex (d, k, x) -> use changed d; use kept k; use kept x
     | AugIndex (d, _, _, x) -> use changed d; use kept x
     | AugLocal (v, _, x) ->
       if holds_list v.vty then List.iter (add changed) (now (Var v.vid));
       use kept x
     | AugField (_, _, _, _, x) | SetField (_, _, _, x) | Raise (Some x, _) -> use kept x
     | Return (Some x) -> use (if lazy_view x.ty then kept else { nothing with returned = true }) x
     | Yield (x, _) | YieldFrom (x, _) | Await (x, _) -> seen := true; use all x
     | Unpack (vs, x) -> held x; List.iter (edge x) vs
     | ForList (v, x, _) | ForIter (v, x, _) -> held x; edge x v
     | With (m, _, enter, exit_, _) -> nodes (Method enter) [ m ]; nodes (Method exit_) [ m ]
     | BaseInit (m, xs, _) ->
       if is_dinit m then List.iter (use kept) xs
       else (match summary (M m) with
           | Some s -> if s.seen then seen := true; if s.anys then anys := true; List.iteri (fun i a -> use (if i + 1 < Array.length s.uses then { (s.uses.(i + 1)) with returned = false } else all) a) xs
           | None -> seen := true; List.iter (use all) xs)
     | ExprStmt _ | If _ | While _ | ForRange _ | Try _ | Return None | Raise (None, _) | Break | Continue | Pass | SuperInit -> ());
    List.iter ex (stmt_exprs s);
    (match s.s with
     | Assign (v, _) -> bind v
     | Unpack (vs, _) -> List.iter bind vs
     | If (_, a, b) ->
       let before = !again_bound in
       let after ss = again_bound := before; List.iter st ss; if leaves ss then None else Some !again_bound in
       let a = after a in
       let b = after b in
       again_bound := (match (a, b) with Some a, Some b -> Ids.inter a b | Some x, None | None, Some x -> x | None, None -> before)
     | _ ->
       let before = !again_bound in
       (match s.s with ForList (v, _, _) | ForIter (v, _, _) -> bind v | _ -> ());
       List.iter block (stmt_blocks s);
       again_bound := before) in
  List.iter st body;
  (* what is done with a local is done with what flows into it *)
  let again = ref true in
  while !again do
    again := false;
    List.iter (fun (src, dst) ->
        let old = used src in
        let now = both old (used dst) in
        if now <> old then (set src now; again := true)) !edges
  done;
  { of_var = (fun v -> used (Var v.vid)); of_made = (fun x -> used (Made x)); other_code = !seen; any_lists = !anys }

(* A function's body as a generator runs it: what it is given is held between its steps *)
let of_func (f : func) =
  let u = of_body f.body in
  if f.generator = None then u else { u with of_var = (fun v -> { (u.of_var v) with kept = true }) }

(* What becomes of a list that is converted: [seen] whether dynamic code may run meanwhile; [until]: whether it is an argument, which a
   function that does not keep it has until it returns *)
let lent ~until ~seen (u : use) =
  if u.kept || (u.returned && not until) then LKeep
  (* (one that is only given back is no copy either: dynamic code has the list itself again) *)
  else if u.changed || u.returned then (if until then LBack else LKeep)
  else if seen then (if until then LHold else LKeep)
  else LRead

(* ... for each parameter, where the call does not know the function (a method's without its self) *)
(* Of the program as it was checked, by the parameter's variable: a rewrite of the optimizer (a key's call written
   out) does the same with the list, and says less of it. Lifetime: one program, from [fix] on *)
let fixed : (int, lent) Hashtbl.t = Hashtbl.create 32
let known (ps : param list) = List.map (fun (p : param) -> Hashtbl.find_opt fixed p.pvar.vid) ps
(* (every parameter `data` of a standard module takes what holds bytes, as Check has it for a call that it knows) *)
let of_data home (ps : param list) lents =
  if not (Stdmods.is_std_module home) then lents
  else List.map2 (fun (p : param) l -> if p.pname = "data" && p.pvar.vty = TBytes then LBytes else l) ps lents
let func_lents (f : func) =
  of_data f.fmod f.fsig.params @@
  if f.extern <> None then List.map (fun _ -> LKeep) f.fsig.params
  else let ls = known f.fsig.params in
  if List.for_all Option.is_some ls then List.map Option.get ls
  else let u = of_func f in List.map (fun (q : param) -> lent ~until:true ~seen:u.other_code (u.of_var q.pvar)) f.fsig.params
let rec meth_lents (m : meth) =
  match if Class_consts.is_adapter m.mcls.cmod then Option.bind m.mcls.base (fun b -> find_method b m.mname) else None with
  | Some of_program when List.length of_program.msig.params = List.length m.msig.params -> meth_lents of_program
  | _ ->
  (* (a class of a loaded module may override it, which may keep what it is given) *)
  let rec open_to_all (m : meth) = List.exists (fun (o : meth) -> Class_consts.is_adapter o.mcls.cmod || open_to_all o) m.moverrides in
  of_data m.mcls.cmod m.msig.params @@
  if m.mcls.chost <> None || open_to_all m then List.map (fun _ -> LKeep) m.msig.params
  else let ls = known m.msig.params in
  if List.for_all Option.is_some ls then List.map Option.get ls
  else let u = of_body m.mbody in List.map (fun (q : param) -> lent ~until:true ~seen:u.other_code (u.of_var q.pvar)) m.msig.params
(* What a back end writes of a function for the calls that dynamic code makes: LKeep where no typed list is passed *)
let rec typed_list (t : ty) = match t with
  | TDict _ | TSet _ -> true   (* (one of dynamic code stays as it is where it is only read) *)
  | TList TAny -> false
  | TList _ -> true
  | TTuple ts | TUnion ts -> List.exists typed_list ts
  | TTupleOf t | TOptional t -> typed_list t
  | _ -> false
(* what a document says of a parameter, by its variable (Hirjson.Read), until the program is analysed *)
let read : (int, lent) Hashtbl.t = Hashtbl.create 8
let written (lents : unit -> lent list) (ps : param list) =
  if Hashtbl.length read > 0 then List.map (fun (p : param) -> Option.value (Hashtbl.find_opt read p.pvar.vid) ~default:LKeep) ps
  else if Hashtbl.length Types.dynamic_mods = 0 || not (List.exists (fun (p : param) -> typed_list p.pvar.vty || (p.pname = "data" && p.pvar.vty = TBytes)) ps) then List.map (fun _ -> LKeep) ps
  else List.map2 (fun l (p : param) -> if typed_list p.pvar.vty || l = LBytes then l else LKeep) (lents ()) ps

let fix (p : program) =
  Hashtbl.reset fixed;
  let set (ps : param list) lents = List.map2 (fun (q : param) l -> (q.pvar.vid, l)) ps lents in
  (* (an instance's parameters may be the function's own variables: the one that says the most then) *)
  let rank = function LRead -> 0 | LBytes -> 5 | LHold -> 1 | LBack -> 2 | LKeep -> 3 | LRefuse -> 4 | LLoop -> 0 in
  List.concat_map (fun (f : func) -> enter_mod f.fmod; set f.fsig.params (func_lents f)) (program_funcs p)
  @ List.concat_map (fun (m : meth) -> enter_mod m.mcls.cmod; set m.msig.params (meth_lents m)) (program_meths p)
  |> List.iter (fun (v, l) -> match Hashtbl.find_opt fixed v with
      | Some was when rank was >= rank l -> ()
      | _ -> Hashtbl.replace fixed v l)

let ctor_lents (c : cls) (params : param list) =
  match init_source c with
  | `Own m when not (is_dinit m) && List.length m.msig.params = List.length params -> meth_lents m
  | _ -> List.map (fun _ -> LKeep) params   (* (a dataclass's, an exception's: in its fields) *)

let run (p : program) =
  Hashtbl.reset by_key;
  Hashtbl.reset read;
  let of_params (ps : param list) u = List.map (fun (q : param) -> u.of_var q.pvar) ps in
  let everything n = { uses = Array.make n { nothing with kept = true; changed = true }; seen = true; anys = true } in
  let eval = function
    | Callgraph.F f when f.extern <> None -> everything (List.length f.fsig.params)
    | F f -> let u = of_func f in { uses = Array.of_list (of_params f.fsig.params u); seen = u.other_code; anys = u.any_lists }
    | M me -> let u = of_body me.mbody in { uses = Array.of_list (nothing :: of_params me.msig.params u); seen = u.other_code; anys = u.any_lists }
    | V _ | S _ -> everything 0 in
  let all = List.map (fun f -> Callgraph.F f) (program_funcs p) @ List.map (fun m -> Callgraph.M m) (program_meths p) in
  let size = function Callgraph.F f -> List.length f.fsig.params | M me -> 1 + List.length me.msig.params | V _ | S _ -> 0 in
  List.iter (fun n -> Hashtbl.replace by_key (Callgraph.key_of n) { uses = Array.make (size n) nothing; seen = false; anys = false }) all;
  let again = ref true in
  while !again do
    again := false;
    List.iter (fun n ->
        (match n with Callgraph.F f -> enter_mod f.fmod | M me -> enter_mod me.mcls.cmod | _ -> ());
        let k = Callgraph.key_of n in
        let now = eval n in
        (* (with what was found before: a lambda checked twice is two functions of one key) *)
        let now = match Hashtbl.find_opt by_key k with
          | Some was when Array.length was.uses = Array.length now.uses ->
            { uses = Array.map2 both was.uses now.uses; seen = was.seen || now.seen; anys = was.anys || now.anys }
          | _ -> now in
        if Hashtbl.find_opt by_key k <> Some now then (Hashtbl.replace by_key k now; again := true)) all
  done;
  if Sys.getenv_opt "SNAKEHEAD_GIVEN" <> None then
    List.iter (fun n ->
        let s = Hashtbl.find by_key (Callgraph.key_of n) in
        prerr_endline (Callgraph.key_string n ^ ": " ^ String.concat " " (Array.to_list (Array.map (fun u ->
            (if u.kept || u.changed then (if u.kept then "kept" else "") ^ (if u.changed then "changed" else "") else "read") ^ (if u.returned then "returned" else "")) s.uses))
                       ^ if s.seen then " (seen)" else "")) all
