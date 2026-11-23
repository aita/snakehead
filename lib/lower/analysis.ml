(* Analyses the lowering needs: side-effect levels (for evaluation order),
   stable expressions, where each local is declared, range()-proven counters,
   and whether a statement always returns. *)

open Hir

(* -- side effects ----------------------------------------------------------------- *)

(* Pure < Ordered (output, the random stream: order among themselves matters)
   < Heap (writes state other code can see, or runs code that might). *)
type level = Pure | Ordered | Heap

let max_level a b = match (a, b) with Heap, _ | _, Heap -> Heap | Ordered, _ | _, Ordered -> Ordered | _ -> Pure

let func_levels : (string, level) Hashtbl.t = Hashtbl.create 32

let key_func = func_key
let key_meth = meth_key

let rec callee_level = function
  | Builtin (Print _ | RandomRandom | RandomSeed | PerfCounter) -> Ordered
  | Builtin (Append | DictSet | DelItem) -> Heap
  | Builtin (BMethod (_, true, _)) -> Heap   (* writes its receiver *)
  | Builtin (GenOp _) -> Heap   (* runs the generator *)
  | Builtin _ -> Pure
  | Func f | Generic (f, _) -> if f.extern <> None then Heap else Option.value (Hashtbl.find_opt func_levels (key_func f)) ~default:Heap
  | Method m when m.moverrides <> [] -> Heap   (* a virtual call: any override may run *)
  | Method m | GenericMethod (m, _) -> Option.value (Hashtbl.find_opt func_levels (key_meth m)) ~default:Heap
  | Ctor c -> (
    match find_method c "__init__" with
    | Some m -> Option.value (Hashtbl.find_opt func_levels (key_meth m)) ~default:Heap
    | None -> Pure)

and expr_level (e : expr) : level =
  let sub xs = List.fold_left (fun acc x -> max_level acc (expr_level x)) Pure xs in
  match e.e with
  | Call (Builtin _, xs, _) when List.exists (fun (x : expr) -> match x.ty with TFunc _ -> true | _ -> false) xs ->
    Heap   (* a key function: whatever it does *)
  | Call (c, xs, _) -> max_level (callee_level c) (sub xs)
  | Operator (_, _, m, a, b) -> max_level (callee_level (Method m)) (sub [ a; b ])
  | Field (x, _, _) | Neg x | Not x | ToFloat x | Widen x | ToUnion (_, x) | UnionGet (x, _) | IsInstance (x, _) | Truth x | IsNone (x, _) -> expr_level x
  | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> sub xs
  | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) -> sub [ a; b ]
  | IfExp (a, b, c) -> sub [ a; b; c ]
  | Format parts -> sub (List.filter_map (function FLit _ -> None | FValue x | FFixed (x, _) -> Some x) parts)
  | CallValue _ | Closure _ -> Heap   (* whatever the function value does *)
  | Comp _ -> Heap   (* statements: its loops, the calls in them *)
  | _ -> Pure

(* The level of a body; writes to the object under construction in __init__ do
   not count. *)
let rec body_level ~init (body : stmt list) =
  List.fold_left (fun acc s -> max_level acc (stmt_level ~init s)) Pure body

and stmt_level ~init (s : stmt) =
  let e = expr_level and b = body_level ~init in
  match s.s with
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

(* Levels of one module; those of the modules it imports, lowered before it, stay. *)
let compute_levels (m : module_) =
  let funcs = List.filter_map (function IFunc f -> Some f | _ -> None) m.items in
  let meths = List.concat_map (function IClass c -> c.methods | _ -> []) m.items in
  (* start optimistic, raise to a fixed point *)
  List.iter (fun f -> Hashtbl.replace func_levels (key_func f) (if f.generator <> None then Heap else Pure)) funcs;
  List.iter (fun me -> Hashtbl.replace func_levels (key_meth me) Pure) meths;
  let rank = function Pure -> 0 | Ordered -> 1 | Heap -> 2 in
  let changed = ref true in
  while !changed do
    changed := false;
    let update k l =
      if rank l > rank (Hashtbl.find func_levels k) then (Hashtbl.replace func_levels k l; changed := true)
    in
    List.iter (fun (f : func) -> if f.generator = None then update (key_func f) (body_level ~init:false f.body)) funcs;
    List.iter (fun (me : meth) -> update (key_meth me) (body_level ~init:(me.mname = "__init__") me.mbody)) meths
  done

(* An expression whose value cannot be changed by evaluating something else:
   literals, locals, constants, pure arithmetic on them, fields of values. *)
let rec stable (e : expr) =
  match e.e with
  | Int _ | Float _ | Bool _ | Str _ | None_ | Local _ | Const _ | Self -> true
  | Field (x, c, _) -> c.value && stable x
  | Neg x | Not x | ToFloat x | Widen x | ToUnion (_, x) | UnionGet (x, _) | IsInstance (x, _) | Truth x | IsNone (x, _) -> stable x
  | Arith (_, a, b) | Compare (_, a, b) -> stable a && stable b
  | And xs | Or xs | Chain (xs, _) -> List.for_all stable xs
  | Operator (_, _, m, a, b) -> callee_level (Method m) = Pure && stable a && stable b
  | Call (c, xs, _) -> (match c with Ctor cl -> cl.value | Method m | GenericMethod (m, _) -> m.mcls.value | _ -> false)
                       && callee_level c = Pure && List.for_all stable xs
  | IfExp (a, b, c) -> stable a && stable b && stable c
  | _ -> false

(* -- calls that can raise --------------------------------------------------------- *)

let callee_raises = Semantic.Effects.callee_raises

let rec has_raising_call (e : expr) =
  let any = List.exists has_raising_call in
  match e.e with
  | Call (c, xs, _) -> callee_raises c <> [] || any xs
  | Operator (_, _, _, a, b) | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) -> any [ a; b ]
  | Field (x, _, _) | Neg x | Not x | ToFloat x | Widen x | ToUnion (_, x) | UnionGet (x, _) | IsInstance (x, _) | Truth x | IsNone (x, _) -> has_raising_call x
  | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> any xs
  | IfExp (a, b, c) -> any [ a; b; c ]
  | Format parts -> any (List.filter_map (function FLit _ -> None | FValue x | FFixed (x, _) -> Some x) parts)
  | CallValue (c, xs) -> Semantic.Effects.value_raises c.ty <> [] || any (c :: xs)
  | Comp (b, _) -> any (Hir.block_exprs b)
  | _ -> false

(* -- always returns --------------------------------------------------------------- *)

let rec always_returns (body : stmt list) = List.exists stmt_returns body

and stmt_returns (s : stmt) =
  match s.s with
  | Return _ | Raise _ -> true
  | If (_, a, b) -> always_returns a && always_returns b
  | Try (b, hs, o, _) -> (always_returns b || always_returns o) && List.for_all (fun h -> always_returns h.hbody) hs
  | With (_, _, _, exit, b) -> exit.msig.ret <> TBool && always_returns b   (* a True __exit__ may swallow *)
  | _ -> false

(* -- statements: children and variable occurrences -------------------------------- *)

(* with the statements of the comprehensions in its expressions *)
let blocks_of = Hir.sub_blocks

let rec vars_in_expr acc (e : expr) =
  match e.e with
  | Local v -> v :: acc
  | Field (x, _, _) | Neg x | Not x | ToFloat x | Widen x | ToUnion (_, x) | UnionGet (x, _) | IsInstance (x, _) | Truth x | IsNone (x, _) -> vars_in_expr acc x
  | Call (_, xs, _) | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> List.fold_left vars_in_expr acc xs
  | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) | Operator (_, _, _, a, b) -> vars_in_expr (vars_in_expr acc a) b
  | IfExp (a, b, c) -> List.fold_left vars_in_expr acc [ a; b; c ]
  | Format parts -> List.fold_left (fun acc p -> match p with FLit _ -> acc | FValue x | FFixed (x, _) -> vars_in_expr acc x) acc parts
  | CallValue (c, xs) -> List.fold_left vars_in_expr acc (c :: xs)
  | BoundMethod (x, _) | NotNone x -> vars_in_expr acc x
  | Closure f -> List.rev_append f.captures acc   (* read when it is made *)
  | _ -> acc

(* Variables a statement mentions itself (not in its nested blocks). *)
let own_vars (s : stmt) =
  let e = vars_in_expr [] in
  match s.s with
  | Assign (v, x) | AugLocal (v, _, x) -> v :: e x
  | Unpack (vs, x) -> vs @ e x
  | SetField (o, _, _, x) | AugField (o, _, _, _, x) -> e o @ e x
  | SetIndex (l, i, x) | AugIndex (l, i, _, x) -> e l @ e i @ e x
  | ExprStmt x -> e x
  | Yield (x, v) | YieldFrom (x, v) | Await (x, v) -> Option.to_list v @ e x
  | BaseInit (_, xs, _) -> List.concat_map e xs
  | If (c, _, _) | While (c, _) -> e c
  | ForRange (v, a, b, _, _) -> (v :: e a) @ e b
  | ForList (v, x, _) | ForIter (v, x, _) -> v :: e x
  | Return x -> Option.fold ~none:[] ~some:e x
  | Raise (x, v) -> Option.fold ~none:[] ~some:e x @ Option.to_list v
  | With (m, v, _, _, _) -> e m @ Option.to_list v
  | _ -> []

(* -- where locals are declared ---------------------------------------------------- *)

type decision =
  | Init of int  (** declared by the assignment with this id *)
  | Before of int  (** declared, without a value, before the statement with this id *)
  | Header of int  (** declared by the loop with this id *)
  | Param of int  (** the value parameter of the with statement with this id *)

type placement = { decisions : (int, decision) Hashtbl.t; raw_loops : (int, unit) Hashtbl.t }

let place (body : stmt list) ~(params : var list) : placement =
  let occ : (int, (var * int list) list) Hashtbl.t = Hashtbl.create 32 in
  let stmts : (int, stmt) Hashtbl.t = Hashtbl.create 64 in
  let vars : (int, var) Hashtbl.t = Hashtbl.create 32 in
  let is_param v = List.exists (fun p -> p.vid = v.vid) params in
  (* paths: statement ids from the outermost statement to the one that mentions the variable *)
  let rec walk path (b : stmt list) =
    List.iter (fun (s : stmt) ->
        Hashtbl.replace stmts s.id s;
        let p = path @ [ s.id ] in
        List.iter (fun v ->
            if not (is_param v) then begin
              Hashtbl.replace vars v.vid v;
              Hashtbl.replace occ v.vid ((v, p) :: Option.value (Hashtbl.find_opt occ v.vid) ~default:[])
            end) (own_vars s);
        List.iter (walk p) (blocks_of s)) b
  in
  walk [] body;
  let decisions = Hashtbl.create 32 and raw_loops = Hashtbl.create 8 in
  Hashtbl.iter (fun vid occs ->
      let v = Hashtbl.find vars vid in
      let paths = List.map snd occs in
      (* the deepest statement all paths share, or the first sibling where they part *)
      let rec go k =
        let at_k = List.map (fun p -> List.nth_opt p k) paths in
        if List.exists Option.is_none at_k then (List.nth (List.hd paths) (k - 1), false)
        else
          let ids = List.map Option.get at_k in
          if List.for_all (( = ) (List.hd ids)) ids then go (k + 1)
          else (List.fold_left min max_int ids, true)
      in
      (* [parted]: later siblings use it too, so a loop header or a with statement,
         whose scope ends with it, cannot declare it; an assignment still can *)
      let d, parted = go 0 in
      let s = Hashtbl.find stmts d in
      let decision =
        match s.s with
        | Assign (v', _) when v'.vid = vid -> Init d
        | Unpack (vs, _) when List.exists (fun (x : var) -> x.vid = vid) vs -> Init d
        | ForRange (v', _, _, _, _) | ForList (v', _, _) when v'.vid = vid && not parted -> Header d
        | With (_, Some v', _, _, _) when v'.vid = vid && not parted -> Param d
        | _ -> Before d
      in
      Hashtbl.replace decisions vid decision;
      (* a range() counter: only ever the target of range() loops, used only inside them *)
      let in_own_loop p =
        List.exists (fun id -> match (Hashtbl.find stmts id).s with ForRange (v', _, _, _, _) -> v'.vid = vid | _ -> false) p
      in
      let written_elsewhere =
        List.exists (fun p ->
            let last = Hashtbl.find stmts (List.nth p (List.length p - 1)) in
            match last.s with
            | Assign (v', _) | AugLocal (v', _, _) -> v'.vid = vid
            | Unpack (vs, _) -> List.exists (fun (x : var) -> x.vid = vid) vs
            | ForList (v', _, _) | ForIter (v', _, _) -> v'.vid = vid
            | With (_, Some v', _, _, _) -> v'.vid = vid
            | _ -> false) paths
      in
      (* range() loops over the same name, one inside the other, share one Python variable *)
      let nested_same =
        List.exists (fun p ->
            List.length (List.filter (fun id -> match (Hashtbl.find stmts id).s with
                | ForRange (v', _, _, _, _) -> v'.vid = vid | _ -> false) p) > 1) paths
      in
      if v.vty = TInt && List.for_all in_own_loop paths && not written_elsewhere && not nested_same then begin
        v.raw <- true;
        Hashtbl.iter (fun id (s : stmt) -> match s.s with
            | ForRange (v', _, _, _, _) when v'.vid = vid -> Hashtbl.replace raw_loops id ()
            | _ -> ()) stmts
      end) occ;
  { decisions; raw_loops }

(* -- loops: is len(xs) unchanged by the body? -------------------------------------- *)

(* No appends and no calls that could append (through an alias) in the body. *)
let rec body_keeps_lengths (body : stmt list) =
  let rec e (x : expr) =
    match x.e with
    | Call (Builtin (Len | ParseInt | FloatToInt | Abs | MathSqrt | MathSin | MathCos | MathFabs | Print _
                    | RandomRandom | RandomSeed | PerfCounter), xs, _) -> List.for_all e xs
    | Call (Ctor c, xs, _) when c.value -> List.for_all e xs
    | Call (Method m, xs, _) when m.mcls.value && callee_level (Method m) = Pure -> List.for_all e xs
    | Call _ -> false
    | Operator (_, _, m, a, b) -> m.mcls.value && callee_level (Method m) = Pure && e a && e b
    | Field (y, _, _) | Neg y | Not y | ToFloat y | Widen y | ToUnion (_, y) | UnionGet (y, _) | IsInstance (y, _) | Truth y | IsNone (y, _) -> e y
    | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> List.for_all e xs
    | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) -> e a && e b
    | IfExp (a, b, c) -> e a && e b && e c
    | Format parts -> List.for_all (function FLit _ -> true | FValue y | FFixed (y, _) -> e y) parts
    | _ -> true
  in
  List.for_all (fun (s : stmt) ->
      (* a yield lets the consumer run, and it may append *)
      (match s.s with Try _ | With _ | ForIter _ | Yield _ | YieldFrom _ | Await _ -> false | _ -> true)
      && List.for_all e (Hir.exprs_of_stmt s)
      && List.for_all body_keeps_lengths (blocks_of s)) body

let rec assigns_var (body : stmt list) (v : var) =
  List.exists (fun (s : stmt) ->
      (match s.s with
       | Assign (x, _) | AugLocal (x, _, _) | ForRange (x, _, _, _, _) | ForList (x, _, _) | ForIter (x, _, _) -> x.vid = v.vid
       | Yield (_, Some x) | YieldFrom (_, Some x) | Await (_, Some x) -> x.vid = v.vid
       | Unpack (xs, _) -> List.exists (fun (x : var) -> x.vid = v.vid) xs
       | _ -> false)
      || List.exists (fun b -> assigns_var b v) (blocks_of s)) body

(* The stop of a range() can stay inline when the body cannot change it. *)
let rec stop_is_stable (e : expr) (body : stmt list) =
  match e.e with
  | Int _ | Const _ -> true
  | Local v -> not (assigns_var body v)
  | Call (Builtin Len, [ { e = Local v; _ } ], _) -> not (assigns_var body v) && body_keeps_lengths body
  | Arith (_, a, b) -> stop_is_stable a body && stop_is_stable b body
  | ToFloat a | Widen a | ToUnion (_, a) | UnionGet (a, _) | IsInstance (a, _) | Neg a -> stop_is_stable a body
  | _ -> false
