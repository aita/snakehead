(* SPDX-License-Identifier: MIT *)
(* What typed code does with a list it is given (docs/design/dynamic-speed.md, 4): for each parameter of each
   function and method, whether the function keeps the list (stores, returns or captures it) and whether it
   changes it; and whether other code may see the list while the function runs.

   A list[Any] of dynamic code given where a list[int] is expected is converted to a new list. Where the
   function only reads it that is no difference; where it keeps or changes it, the two lists part. The lowering
   and the VM's code generator read here which of the two a parameter's list needs.

   A list in the list counts as the list itself: `rows[0].append(1)` changes rows. What is not understood is
   taken as kept and changed: the answer may name too much, never too little. *)

open Hir

type use = { kept : bool; changed : bool }
let nothing = { kept = false; changed = false }
let both a b = { kept = a.kept || b.kept; changed = a.changed || b.changed }

(* A function's parameters (a method's self first), and whether it may run code that sees what the caller
   holds: dynamic code, a host's, a function value; another thread *)
type summary = { uses : use array; seen : bool }

(* Lifetime: one program, from [run] (Passes.analyse) on *)
let by_key : (Callgraph.key, summary) Hashtbl.t = Hashtbl.create 32

let rec holds_list (t : ty) =
  match t with
  | TList _ | TAny | TVar _ -> true
  | TTuple ts | TUnion ts -> List.exists holds_list ts
  | TTupleOf t | TOptional t | TIter t | TSet t | TFrozenSet t -> holds_list t
  | TDict (k, v) | TDictView (_, k, v) -> holds_list k || holds_list v
  | TGen (y, s, r) -> holds_list y || holds_list s || holds_list r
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

(* The locals whose list (or one in it) the value of [e] may be *)
let rec roots (e : expr) : int list =
  if not (holds_list e.ty || lazy_view e.ty) then []
  else match e.e with
    | Local v | Comp (_, v) -> [ v.vid ]
    | Index (x, _) -> roots x
    (* (a slice, sorted(): a new list, of the same lists; an iterator reads the list itself) *)
    | Call (Builtin _, xs, _) -> if lazy_view e.ty || of_lists e.ty then List.concat_map roots xs else []
    | ListLit xs | TupleLit xs -> List.concat_map roots xs
    | Arith (_, a, b) -> if of_lists e.ty then roots a @ roots b else []
    | _ -> List.concat_map roots (Escape.gives_back e)

let callee_nodes = function
  | Func f | Generic (f, _) when f.extern = None -> Some ([ Callgraph.F f ], 0)
  | Super m when m.mcls.chost = None -> Some ([ M m ], 0)
  | Method m | GenericMethod (m, _) when m.mcls.chost = None ->
    let rec all (m : meth) = Callgraph.M m :: List.concat_map all m.moverrides in
    Some (all m, 0)
  | Ctor (c, _) when not (subclass c Exceptions.base_exc) -> (
    match init_source c with `Own m when m.mcls.chost = None && not (is_dinit m) -> Some ([ M m ], 1) | _ -> None)
  | _ -> None

let summary n = Hashtbl.find_opt by_key (Callgraph.key_of n)

(* The uses of the locals in a body, by their ids, and whether it is seen *)
let of_body (body : stmt list) =
  let uses : (int, use) Hashtbl.t = Hashtbl.create 16 and edges = ref [] and seen = ref false in
  let use u e = List.iter (fun v ->
      Hashtbl.replace uses v (both u (Option.value (Hashtbl.find_opt uses v) ~default:nothing))) (roots e) in
  let kept = { kept = true; changed = false } and changed = { kept = false; changed = true } and all = { kept = true; changed = true } in
  let edge e (v : var) = if holds_list v.vty then List.iter (fun r -> edges := (r, v.vid) :: !edges) (roots e) in
  let nodes callee args =
    match callee_nodes callee with
    | Some (ns, first) ->
      List.iter (fun n -> match summary n with
          | None -> seen := true; List.iter (use all) args
          | Some s ->
            if s.seen then seen := true;
            List.iteri (fun i a -> use (if i + first < Array.length s.uses then s.uses.(i + first) else all) a) args) ns
    | None -> (
      match callee with
      | Ctor (c, _) when c.chost = None -> List.iter (use kept) args   (* (a dataclass's, an exception's: in its fields) *)
      | _ -> seen := true; List.iter (use all) args) in
  let rec ex (e : expr) =
    (match e.e with
     | Call (Builtin { info; bk; _ }, args, _) ->
       (match bk with Dyn _ | Reflect _ -> seen := true | _ -> ());
       if info.writes_receiver then (match args with x :: _ -> use changed x | [] -> ());
       (match info.args_escape with
        | ArgsPrinted -> ()
        | ArgsStored _ ->
          (* (the first is what they go into: a list in it is kept with it) *)
          let makes = match e.ty with TClass c -> subclass c Exceptions.base_exc | _ -> false in
          List.iteri (fun i a -> if i > 0 || makes then use kept a) args
        | ArgsPassed ->
          (* the runtime's own (the default, where nothing else is said): one without effects only reads, but
             may run the methods of the items, or a function it is given *)
          let runs = List.exists (fun (a : expr) -> match a.ty with TFunc _ -> true | t -> has_objects t) args in
          if runs then seen := true;
          List.iteri (fun i (a : expr) ->
              if not (info.level = Pure || lazy_view a.ty || i = 0 && info.writes_receiver) then use all a) args);
       if lazy_view e.ty then List.iter (use nothing) args
     | Call (callee, args, _) -> nodes callee args
     | CallValue (_, args, _) -> seen := true; List.iter (use all) args
     | Operator (_, _, m, a, b) -> nodes (Method m) [ a; b ]
     | Closure f -> List.iter (fun (v : var) -> Hashtbl.replace uses v.vid all) f.captures
     | BoundMethod (x, _) -> use all x
     | Pack items -> List.iter (fun (x, _) -> use kept x) items
     | Comp (ss, _) -> List.iter st ss
     | _ -> ());
    List.iter ex (children e)
  and st (s : stmt) =
    (match s.s with
     | Assign (v, x) when v.boxed || v.vglobal <> None -> use all x
     | Assign (v, x) -> edge x v
     | SetIndex (d, k, x) -> use changed d; use kept k; use kept x
     | AugIndex (d, _, _, x) -> use changed d; use kept x
     | AugLocal (v, _, x) ->
       if holds_list v.vty then Hashtbl.replace uses v.vid (both changed (Option.value (Hashtbl.find_opt uses v.vid) ~default:nothing));
       use kept x
     | AugField (_, _, _, _, x) | SetField (_, _, _, x) | Return (Some x) | Raise (Some x, _) -> use kept x
     | Yield (x, _) | YieldFrom (x, _) | Await (x, _) -> seen := true; use all x
     | Unpack (vs, x) -> List.iter (edge x) vs
     | ForList (v, x, _) | ForIter (v, x, _) -> edge x v
     | With (m, _, enter, exit_, _) -> nodes (Method enter) [ m ]; nodes (Method exit_) [ m ]
     | BaseInit (m, xs, _) ->
       if is_dinit m then List.iter (use kept) xs
       else (match summary (M m) with
           | Some s -> if s.seen then seen := true; List.iteri (fun i a -> use (if i + 1 < Array.length s.uses then s.uses.(i + 1) else all) a) xs
           | None -> seen := true; List.iter (use all) xs)
     | ExprStmt _ | If _ | While _ | ForRange _ | Try _ | Return None | Raise (None, _) | Break | Continue | Pass | SuperInit -> ());
    List.iter ex (stmt_exprs s);
    List.iter (List.iter st) (stmt_blocks s) in
  List.iter st body;
  (* what is done with a local is done with what flows into it *)
  let again = ref true in
  while !again do
    again := false;
    List.iter (fun (src, dst) ->
        match Hashtbl.find_opt uses dst with
        | Some u ->
          let old = Option.value (Hashtbl.find_opt uses src) ~default:nothing in
          let now = both old u in
          if now <> old then (Hashtbl.replace uses src now; again := true)
        | None -> ()) !edges
  done;
  ((fun (v : var) -> Option.value (Hashtbl.find_opt uses v.vid) ~default:nothing), !seen)

let run (p : program) =
  Hashtbl.reset by_key;
  let of_params (ps : param list) use = List.map (fun (q : param) -> use q.pvar) ps in
  let everything n = { uses = Array.make n { kept = true; changed = true }; seen = true } in
  let eval = function
    | Callgraph.F f when f.generator <> None || f.extern <> None -> everything (List.length f.fsig.params)
    | F f -> let use, seen = of_body f.body in { uses = Array.of_list (of_params f.fsig.params use); seen }
    | M me -> let use, seen = of_body me.mbody in { uses = Array.of_list (nothing :: of_params me.msig.params use); seen }
    | V _ | S _ -> everything 0 in
  let all = List.map (fun f -> Callgraph.F f) (program_funcs p) @ List.map (fun m -> Callgraph.M m) (program_meths p) in
  let size = function Callgraph.F f -> List.length f.fsig.params | M me -> 1 + List.length me.msig.params | V _ | S _ -> 0 in
  List.iter (fun n -> Hashtbl.replace by_key (Callgraph.key_of n) { uses = Array.make (size n) nothing; seen = false }) all;
  let again = ref true in
  while !again do
    again := false;
    List.iter (fun n ->
        (match n with Callgraph.F f -> enter_mod f.fmod | M me -> enter_mod me.mcls.cmod | _ -> ());
        let k = Callgraph.key_of n in
        let now = eval n in
        if Hashtbl.find_opt by_key k <> Some now then (Hashtbl.replace by_key k now; again := true)) all
  done;
  if Sys.getenv_opt "SNAKEHEAD_GIVEN" <> None then
    List.iter (fun n ->
        let s = Hashtbl.find by_key (Callgraph.key_of n) in
        prerr_endline (Callgraph.key_string n ^ ": " ^ String.concat " " (Array.to_list (Array.map (fun u ->
            match u with { kept = false; changed = false } -> "read" | { kept; changed } -> (if kept then "kept" else "") ^ (if changed then "changed" else "")) s.uses))
                       ^ if s.seen then " (seen)" else "")) all
