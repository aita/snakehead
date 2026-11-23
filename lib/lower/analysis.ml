(* Analyses the lowering needs: side-effect levels (for evaluation order),
   stable expressions, where each local is declared, range()-proven counters,
   and whether a statement always returns. *)

open Hir

(* -- side effects ----------------------------------------------------------------- *)

(* The levels, computed for the whole program by Passes.analyse *)
include Semantic.Levels

(* Stable expressions and calls that can raise: Semantic.Cpp_shape, which the restrictions
   read too. *)
let stable = Semantic.Cpp_shape.stable

let callee_raises = Semantic.Effects.callee_raises

let has_raising_call = Semantic.Cpp_shape.has_raising_call

(* -- always returns --------------------------------------------------------------- *)

let rec always_returns (body : stmt list) = List.exists stmt_returns body

and stmt_returns (s : stmt) =
  match s.s with
  | Return _ | Raise _ -> true
  | If (_, a, b) -> always_returns a && always_returns b
  | Try (b, hs, o, _) -> (always_returns b || always_returns o) && List.for_all (fun h -> always_returns h.hbody) hs
  | With (_, _, _, exit, b) -> exit.msig.ret <> TBool && always_returns b   (* a True __exit__ may swallow *)
  | _ -> false

(* -- statements: children, variable occurrences, where locals are declared ----------

   Semantic.Cpp_shape: whether a with target can be the guard's parameter is a restriction
   too. *)

let blocks_of = Semantic.Cpp_shape.blocks_of
let own_vars = Semantic.Cpp_shape.own_vars

type decision = Semantic.Cpp_shape.decision =
  | Init of int  (** declared by the assignment with this id *)
  | Before of int  (** declared, without a value, before the statement with this id *)
  | Header of int  (** declared by the loop with this id *)
  | Param of int  (** the value parameter of the with statement with this id *)

type placement = Semantic.Cpp_shape.placement = { decisions : (int, decision) Hashtbl.t; raw_loops : (int, unit) Hashtbl.t }

let place = Semantic.Cpp_shape.place

(* -- loops: is len(xs) unchanged by the body? -------------------------------------- *)

(* No appends and no calls that could append (through an alias) in the body. *)
let rec body_keeps_lengths (body : stmt list) =
  let rec e (x : expr) =
    match x.e with
    | Call (Builtin { bk = Len | ParseInt | FloatToInt | Abs | MathSqrt | MathSin | MathCos | MathFabs | Print _
                         | RandomRandom | RandomSeed | PerfCounter; _ }, xs, _) -> List.for_all e xs
    | Call (Ctor (c, _), xs, _) when c.value -> List.for_all e xs
    | Call (Method m, xs, _) when m.mcls.value && callee_level (Method m) = Pure -> List.for_all e xs
    | Call _ -> false
    | Operator (_, _, m, a, b) -> m.mcls.value && callee_level (Method m) = Pure && e a && e b
    | _ -> List.for_all e (children x)
  in
  List.for_all (fun (s : stmt) ->
      (* a yield lets the consumer run, and it may append *)
      (match s.s with Try _ | With _ | ForIter _ | Yield _ | YieldFrom _ | Await _ -> false | _ -> true)
      && List.for_all e (Hir.stmt_exprs s)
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
  | Call (Builtin { bk = Len; _ }, [ { e = Local v; _ } ], _) -> not (assigns_var body v) && body_keeps_lengths body
  | Arith (_, a, b) -> stop_is_stable a body && stop_is_stable b body
  | ToFloat a | Widen a | ToUnion (_, a) | WidenUnion a | UnionCast a | UnionGet (a, _) | IsInstance (a, _) | Neg a -> stop_is_stable a body
  | _ -> false
