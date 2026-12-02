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

let rec callee_level = function
  | Builtin b -> b.info.level
  | Func f | Generic (f, _) -> if f.extern <> None then Heap else Option.value (Hashtbl.find_opt func_levels (key_func f)) ~default:Heap
  | Method m when m.moverrides <> [] -> Heap   (* a virtual call: any override may run *)
  (* a default __str__ (Hir.cls.dstr): what repr() is; a default __format__: its class's __str__ *)
  | Method m when is_default_text m -> (
    match m.mcls.dstr with
    | Some d when d == m -> Pure
    | _ -> ( match str_method m.mcls with Some s -> callee_level (Method s) | None -> Pure))
  | Method m | GenericMethod (m, _) -> Option.value (Hashtbl.find_opt func_levels (key_meth m)) ~default:Heap
  | Ctor (c, _) -> (
    (* its __init__, or a dataclass's __post_init__ (whose writes to the new object do not
       count there either) *)
    match ctor_meth c with
    | Some m when m.mname = "__post_init__" -> Option.value (Hashtbl.find_opt func_levels (key_post_init m)) ~default:Heap
    | Some m -> Option.value (Hashtbl.find_opt func_levels (key_meth m)) ~default:Heap
    | None -> Pure)

and expr_level (e : expr) : level =
  let sub xs = List.fold_left (fun acc x -> max_level acc (expr_level x)) Pure xs in
  match e.e with
  | Call (Builtin _, xs, _) when List.exists (fun (x : expr) -> match x.ty with TFunc _ -> true | _ -> false) xs ->
    Heap   (* a key function: whatever it does *)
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
  | AugLocal (v, _, x) when (match v.vty with TList _ | TDict _ | TSet _ -> true | _ -> false) -> max_level Heap (e x)
  | Assign (_, x) | AugLocal (_, _, x) | Unpack (_, x) | ExprStmt x | Yield (x, _) -> e x
  | YieldFrom _ | Await _ -> Heap   (* the generator delegated to runs *)
  | SetField ({ e = Self; _ }, _, _, x) when init -> e x
  | SetField (o, _, _, x) | AugField (o, _, _, _, x) -> max_level Heap (max_level (e o) (e x))
  | SetIndex (l, i, x) | AugIndex (l, i, _, x) -> max_level Heap (max_level (e l) (max_level (e i) (e x)))
  | If (c, x, y) -> max_level (e c) (max_level (b x) (b y))
  | While (c, x) -> max_level (e c) (b x)
  | ForRange (_, x, y, _, body) -> max_level (e x) (max_level (e y) (b body))
  | ForList (_, x, body) | ForIter (_, x, body) -> max_level (e x) (b body)
  | Return x -> Option.fold ~none:Pure ~some:e x
  | Raise _ -> Heap
  | Try _ | With _ -> Heap
  | Break | Continue | Pass | SuperInit -> Pure
  | BaseInit (m, xs, _) -> List.fold_left (fun acc x -> max_level acc (e x)) (callee_level (Method m)) xs

(* The levels of the program's module functions and methods (closures are Heap: a call of a
   function value). *)
let compute (p : program) =
  let funcs = List.concat_map (fun m -> List.filter_map (function IFunc f -> Some f | _ -> None) m.items) p.modules in
  let meths = program_meths p in
  Hashtbl.reset func_levels;
  (* start optimistic, raise to a fixed point *)
  List.iter (fun f -> Hashtbl.replace func_levels (key_func f) (if f.generator <> None then Heap else Pure)) funcs;
  List.iter (fun me -> Hashtbl.replace func_levels (key_meth me) Pure) meths;
  List.iter (fun me -> if me.mname = "__post_init__" then Hashtbl.replace func_levels (key_post_init me) Pure) meths;
  let rank = function Pure -> 0 | Ordered -> 1 | Heap -> 2 in
  let changed = ref true in
  while !changed do
    changed := false;
    let update k l =
      if rank l > rank (Hashtbl.find func_levels k) then (Hashtbl.replace func_levels k l; changed := true)
    in
    List.iter (fun (f : func) -> if f.generator = None then update (key_func f) (body_level ~init:false f.body)) funcs;
    List.iter (fun (me : meth) -> update (key_meth me) (body_level ~init:(me.mname = "__init__") me.mbody)) meths;
    List.iter (fun (me : meth) -> if me.mname = "__post_init__" then update (key_post_init me) (body_level ~init:true me.mbody)) meths
  done
