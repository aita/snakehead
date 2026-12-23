(* SPDX-License-Identifier: MIT *)
(* Side-effect levels (Hir.level) of calls, expressions and bodies, for the lowering's
   evaluation order: a fixed point over the program's functions and methods. *)

open Hir

(* Pure < Ordered < Heap (Hir.level) *)
type level = Hir.level = Pure | Ordered | Heap

let max_level a b = match (a, b) with Heap, _ | _, Heap -> Heap | Ordered, _ | _, Ordered -> Ordered | _ -> Pure

let func_levels : (string, level) Hashtbl.t = Hashtbl.create 32

let key_func = func_key
let key_meth = meth_key

(* a __post_init__ run by the generated __init__, on the object under construction *)
let key_post_init m = meth_key m ^ "#init"

let level_answers : level Settled.answers = Settled.answers ()

let rec callee_level = function
  | Builtin b -> b.info.level
  | Func f | Generic (f, _) -> if f.extern <> None then Heap else Option.value (Hashtbl.find_opt func_levels (key_func f)) ~default:Heap
  | Method m when m.moverrides <> [] -> Heap   (* a virtual call: any override may run *)
  (* a default __str__ (Hir.cls.dstr): what repr() is; a default __format__: its class's __str__ *)
  | Method m when is_default_text m -> (
    match m.mcls.dstr with
    | Some d when d == m -> Pure
    | _ -> ( match str_method m.mcls with Some s -> callee_level (Method s) | None -> Pure))
  | Method m | GenericMethod (m, _) | Super m -> Option.value (Hashtbl.find_opt func_levels (key_meth m)) ~default:Heap
  | Ctor (c, _) -> (
    (* its __init__, or a dataclass's __post_init__ (whose writes to the new object do not
       count there either) *)
    match ctor_meth c with
    | Some m when m.mname = "__post_init__" -> Option.value (Hashtbl.find_opt func_levels (key_post_init m)) ~default:Heap
    | Some m -> Option.value (Hashtbl.find_opt func_levels (key_meth m)) ~default:Heap
    | None -> Pure)

(* The methods the runtime runs in the operation [e] itself on the objects its operands (or its
   result) hold: text, comparison and hash (Effects.runtime_calls_raises names the same). *)
and run_by_runtime (e : expr) : meth list =
  let of_ names (x : expr) =
    List.concat_map (fun c -> List.concat_map (fun n ->
        List.filter_map (function Callgraph.M m | V m -> Some m | F _ | S _ -> None) (Effects.runtime_dunder c n)) names)
      (Effects.classes_in x.ty) in
  let text = of_ Effects.text_dunders and keys = of_ ("__ne__" :: Effects.key_dunders) in
  match e.e with
  | Call (Builtin { bk = Print _ | StrOf | ReprOf; _ }, xs, _) -> List.concat_map text xs
  | Call (Builtin _, xs, _) -> List.concat_map keys (e :: xs)
  | Format ps -> List.concat_map (function FValue y | FFixed (y, _) -> text y | FLit _ -> []) ps
  | Compare (_, a, b) -> keys a @ keys b
  | Chain (xs, _) -> List.concat_map keys xs
  | Index (({ ty = TDict _; _ }), k) -> keys k
  | Arith (_, ({ ty = TSet _ | TFrozenSet _ | TDict _; _ } as a), _) -> keys a
  | _ -> []

and expr_level (e : expr) : level = Settled.ask level_answers e (fun () -> level_of_expr e)

and level_of_expr (e : expr) : level =
  List.fold_left (fun acc m -> max_level acc (callee_level (Method m))) (own_level e) (run_by_runtime e)

and own_level (e : expr) : level =
  let sub xs = List.fold_left (fun acc x -> max_level acc (expr_level x)) Pure xs in
  match e.e with
  | Call (Builtin _, xs, _) when List.exists (fun (x : expr) -> match x.ty with TFunc _ -> true | _ -> false) xs ->
    Heap   (* a key function: whatever it does *)
  | Call (Builtin _, _, _) when Effects.exception_texts e <> [] -> Heap   (* a __str__ of the program's *)
  | Call (c, xs, _) -> max_level (callee_level c) (sub xs)
  | Operator (_, _, m, a, b) -> max_level (callee_level (Method m)) (sub [ a; b ])
  | CallValue _ | Closure _ -> Heap   (* whatever the function value does *)
  | Comp _ -> Heap   (* statements: its loops, the calls in them *)
  | _ -> sub (children e)

(* The level of a body; writes to the object under construction in __init__ do
   not count. *)
let rec body_level ~init (body : stmt list) =
  List.fold_left (fun acc s -> max_level acc (stmt_level ~init s)) Pure body

and stmt_level ~init (s : stmt) =
  let e = expr_level and b = body_level ~init in
  match s.s with
  (* xs += ys, xs *= n, d |= e change the container itself, which other names may hold *)
  | AugLocal (v, _, x) when (match v.vty with TList _ | TDict _ | TSet _ | TByteArray -> true | _ -> false) -> max_level Heap (e x)
  (* A write to a module variable some function rebinds changes what a read of it sees, so the
     body is not pure: a call of it can change such a read, which Python's order reads first.
     Only a rebound variable: one assigned at the top alone cannot change after it. *)
  | Assign (v, x) | AugLocal (v, _, x) when v.vglobal <> None && is_rebound v -> max_level Heap (e x)
  | Unpack (vs, x) when List.exists (fun (v : var) -> v.vglobal <> None && is_rebound v) vs -> max_level Heap (e x)
  | Assign (_, x) | AugLocal (_, _, x) | Unpack (_, x) | ExprStmt x | Yield (x, _) -> e x
  | YieldFrom _ | Await _ -> Heap   (* the generator delegated to runs *)
  | SetField ({ e = Self; _ }, _, _, x) when init -> e x
  | SetField (o, _, _, x) | AugField (o, _, _, _, x) -> max_level Heap (max_level (e o) (e x))
  | SetIndex (l, i, x) | AugIndex (l, i, _, x) -> max_level Heap (max_level (e l) (max_level (e i) (e x)))
  | If (c, x, y) -> max_level (e c) (max_level (b x) (b y))
  | While (c, x) -> max_level (e c) (b x)
  | ForRange (v, x, y, _, body) when v.vglobal <> None && is_rebound v -> max_level Heap (max_level (e x) (max_level (e y) (b body)))
  | ForList (v, x, body) | ForIter (v, x, body) when v.vglobal <> None && is_rebound v -> max_level Heap (max_level (e x) (b body))
  | ForRange (_, x, y, _, body) -> max_level (e x) (max_level (e y) (b body))
  | ForList (_, x, body) | ForIter (_, x, body) -> max_level (e x) (b body)
  | Return x -> Option.fold ~none:Pure ~some:e x
  | Raise _ -> Heap
  | Try _ | With _ -> Heap
  | Break | Continue | Pass | SuperInit -> Pure
  | BaseInit (m, xs, _) -> List.fold_left (fun acc x -> max_level acc (e x)) (callee_level (Method m)) xs

(* The keys of func_levels a body's level reads (callee_level's lookups; a superset does no
   harm: it only evaluates a body again). *)
let reads_of (body : stmt list) =
  let acc = ref [] in
  let meth (m : meth) =
    acc := key_meth m :: !acc;
    (* a default __format__ is its class's __str__ *)
    if is_default_text m then Option.iter (fun (s : meth) -> acc := key_meth s :: !acc) (str_method m.mcls) in
  let callee = function
    | Func f | Generic (f, _) -> acc := key_func f :: !acc
    | Method m | GenericMethod (m, _) | Super m -> meth m
    | Ctor (c, _) -> (
      match ctor_meth c with
      | Some m when m.mname = "__post_init__" -> acc := key_post_init m :: !acc
      | Some m -> meth m
      | None -> ())
    | Builtin _ -> () in
  let rec e (x : expr) =
    (match x.e with
     | Call (c, _, _) -> callee c
     | Operator (_, _, m, _, _) -> meth m
     | _ -> ());
    List.iter meth (run_by_runtime x);
    List.iter e (children x) in
  let rec st (s : stmt) =
    (match s.s with BaseInit (m, _, _) -> meth m | _ -> ());
    List.iter e (stmt_exprs s);
    List.iter (List.iter st) (sub_blocks s) in
  List.iter st body;
  !acc

(* The levels of the program's module functions and methods (closures are Heap: a call of a
   function value): the least fixed point from Pure (a generator: Heap), each level raised to
   its body's. The bodies are evaluated in the callees-first order of their strongly
   connected components (Callgraph.sccs), and again only when a level they read rose
   (Callgraph.Worklist): one pass where there is no recursion, linear in the program. The
   levels only rise, and a body's level only rises with its callees', so the order finds the
   same fixed point as rounds over every body did. *)
let compute (p : program) =
  let funcs = List.concat_map (fun m -> List.filter_map (function IFunc f -> Some f | _ -> None) m.items) p.modules in
  let meths = program_meths p in
  Hashtbl.reset func_levels;
  (* the keys, each with the bodies that raise it (a generator: none, it stays Heap) and its
     start *)
  let ids = Hashtbl.create 64 and keys = ref [] and count = ref 0 in
  let add k start body =
    match Hashtbl.find_opt ids k with
    | Some (_, bodies) -> Option.iter (fun b -> bodies := b :: !bodies) body
    | None ->
      Hashtbl.replace ids k (!count, ref (Option.to_list body));
      Hashtbl.replace func_levels k start;
      keys := k :: !keys;
      incr count in
  List.iter (fun (f : func) ->
      if f.generator <> None then add (key_func f) Heap None else add (key_func f) Pure (Some (false, f.body))) funcs;
  List.iter (fun (me : meth) -> add (key_meth me) Pure (Some (me.mname = "__init__", me.mbody))) meths;
  List.iter (fun (me : meth) -> if me.mname = "__post_init__" then add (key_post_init me) Pure (Some (true, me.mbody))) meths;
  let keys = Array.of_list (List.rev !keys) in
  let n = Array.length keys in
  let bodies = Array.map (fun k -> List.rev !(snd (Hashtbl.find ids k))) keys in
  let succ = Array.map (fun bs ->
      Array.of_list (List.sort_uniq compare (List.concat_map (fun (_, b) ->
          List.filter_map (fun k -> Option.map fst (Hashtbl.find_opt ids k)) (reads_of b)) bs))) bodies in
  (* positions in callees-first order, and each position's readers *)
  let order = Array.of_list (List.concat (Callgraph.sccs_of succ)) in
  let pos = Array.make n 0 in
  Array.iteri (fun p i -> pos.(i) <- p) order;
  let readers = Array.make n [] in
  Array.iteri (fun i ss -> Array.iter (fun j -> readers.(pos.(j)) <- pos.(i) :: readers.(pos.(j))) ss) succ;
  let rank = function Pure -> 0 | Ordered -> 1 | Heap -> 2 in
  let w = Callgraph.Worklist.create n in
  Callgraph.Worklist.run w ~round:ignore ~eval:(fun p ->
      let i = order.(p) in
      let k = keys.(i) in
      let l = List.fold_left (fun acc (init, b) -> max_level acc (body_level ~init b)) Pure bodies.(i) in
      if rank l > rank (Hashtbl.find func_levels k) then begin
        Hashtbl.replace func_levels k l;
        List.iter (Callgraph.Worklist.dirty w) readers.(p)
      end)
