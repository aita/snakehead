(* SPDX-License-Identifier: MIT *)
(* How the lowering will write a checked program's C++, where a restriction depends on it:
   decided here on the HIR, read by the restrictions (Restrictions.program rejects what the
   lowering cannot write) and by the lowering itself, so that the two cannot disagree. The
   analyses must have run (Passes.analyse): the shapes read what may raise or error, the
   side-effect levels, the overrides and the classes made in two phases.

   - Evaluation order: which expressions are stable, and whether an expression's C++ needs
     statements before it (needs_pre: temporaries, checks), which a member initialiser, a
     base class initialiser's argument, a constant and a comparison chain's later operands
     cannot have.
   - Where each local is declared (place), which decides whether a with target's C++ can be
     the guard's parameter.
   - Generators: the one a call makes (direct_gen), whether a body suspends, whether closing
     one runs code.
   - The order of a module's definitions (order_items): a generator after the generators it
     makes, a class after its base and its value fields' classes; the C++ names they get.
   - A class's constructor: when __init__ is a C++ constructor with member initialisers. *)

open Hir

(* -- displays of literals ---------------------------------------------------------- *)

(* An int written with literals alone, whose value fits 64 bits and is CPython's. *)
let literal_int (x : expr) =
  let rec literal (x : expr) = match x.e with
    | Int _ -> true
    | Neg a -> literal a
    | Arith (_, a, b) -> literal a && literal b
    | _ -> false in
  if x.ty = TInt && literal x && Types.const_exact x then Types.const_value x else None

(* float("inf") and float("nan"), which Python has no literal of. *)
let literal_special (x : expr) =
  match x.e with
  | Call (Builtin { bk = ParseFloat; _ }, [ { e = Str s; _ } ], _) ->
    List.assoc_opt s [ ("inf", Float.infinity); ("-inf", Float.neg_infinity); ("nan", Float.nan) ]
  | _ -> None

(* Whether an item of a display is a literal the rows of a constant table can hold (docs/design/displays.md):
   a number, a bool, a str without a NUL, a tuple of these. What makes it neither fails nor runs code. *)
let rec literal_item (x : expr) =
  let ty = match x.ty with TLiteral (t, _) -> t | t -> t in
  match x.e, ty with
  | Str s, TStr -> not (String.contains s '\000')
  | Bool _, TBool | Float _, TFloat -> true
  | ToFloat { e = Int _; _ }, TFloat -> true
  | Call _, TFloat -> literal_special x <> None
  | Neg ({ e = Float _ | ToFloat _; _ } as a), TFloat -> literal_item a
  | (Int _ | Neg _ | Arith _), TInt -> literal_int x <> None
  | Call (Builtin { bk = WrapFixed _; _ }, [ a ], _), TFixed _ -> literal_int a <> None
  | TupleLit xs, TTuple ts -> List.length xs = List.length ts && List.for_all literal_item xs
  | _ -> false

(* From how many items a display of literals is a table. *)
let table_from = 8

(* Whether a list, set or dict display is made from a constant table in a loop (Lexpr.table). *)
let is_table (x : expr) =
  let all n xs = List.compare_length_with xs (n * table_from) >= 0 && List.for_all literal_item xs in
  match x.e, x.ty with
  | ListLit xs, TList _ -> all 1 xs
  | Call (Builtin { bk = SetLit; _ }, xs, _), TSet _ -> all 1 xs
  | Call (Builtin { bk = DictLit; _ }, xs, _), TDict _ -> all 2 xs
  | _ -> false

(* -- evaluation order ------------------------------------------------------------- *)

(* An expression whose value cannot be changed by evaluating something else:
   literals, locals (not those in a cell, which a closure called may assign), constants, pure
   arithmetic on them, fields of values. *)
let stable_answers : bool Settled.answers = Settled.answers ()
let rec stable (e : expr) = Settled.ask stable_answers e @@ fun () ->
  match e.e with
  | Local v -> not v.boxed && not (is_rebound v)   (* a call may write either *)
  | Int _ | BigInt _ | Float _ | Bool _ | Str _ | None_ | Const _ | Self | TypeRef _ -> true
  | InstanceOf (x, _) | TypeOf x -> stable x
  | HasField (x, f, opt) -> has_field_static x f && ((not opt) || stable x)   (* else a bit a write may set: as a field *)
  | Field (x, c, _) -> c.value && stable x
  | Neg x | Not x | ToFloat x | Widen x | ToUnion (_, x) | WidenUnion x | UnionCast x | UnionGet (x, _) | IsInstance (x, _) | Truth x | IsNone (x, _) -> stable x
  | Arith (_, a, b) | Compare (_, a, b) -> stable a && stable b
  | And xs | Or xs | Chain (xs, _) -> List.for_all stable xs
  | Operator (_, _, m, a, b) -> Levels.callee_level (Method m) = Pure && stable a && stable b
  | Call (c, xs, _) -> (match c with Ctor (cl, _) -> cl.value | Method m | GenericMethod (m, _) | Super m -> m.mcls.value | _ -> false)
                       && Levels.callee_level c = Pure && List.for_all stable xs
  | IfExp (a, b, c) -> stable a && stable b && stable c
  | _ -> false

let rec has_raising_call (e : expr) =
  let any = List.exists has_raising_call in
  match e.e with
  | Call (_, xs, _) -> Effects.call_raises e <> [] || any xs
  | CallValue (c, xs, _) -> Effects.value_raises c.ty <> [] || any (c :: xs)
  | Comp (b, _) -> any (Hir.own_exprs b)
  | _ -> any (Hir.children e)

(* Operands evaluated in Python's order (the lowering's Lexpr.seq_k): one whose evaluation could
   be reordered against another becomes a named temporary. An operand already evaluated into a
   temporary counts as pure there; here none is, which gives the same answer to whether there
   are statements before the operands: an operand with statements of its own already makes
   some, and one without is a temporary only when it is made of literals, which are pure,
   stable and cannot fail anyway. *)
(* A u64 (or another width whose values an int may not hold, Hir.past_int) read as an int (Hir.Widen), which a comparison or a print takes as the u64 itself
   (Lexpr.is_u64_read, u64_unread). *)
let u64_read (x : expr) = match x.e with Widen { ty = TFixed k; _ } -> past_int k | _ -> false
let u64_unread (x : expr) = match x.e with Widen ({ ty = TFixed k; _ } as y) when past_int k -> y | _ -> x

(* A HasField that needs no test: True, left out of the C++ (Lexpr.static_true) *)
let static_true (x : expr) = match x.e with HasField (y, f, false) -> has_field_static y f | _ -> false

(* A long chain of int arithmetic, n + n + ..., is a call inside a call for each operator in C++
   (snakehead::own::add), and compilers limit how deep brackets nest (clang: 256): every
   [chain_part]-th operator's value goes into a temporary. *)
let chain_part = 100
let depth_answers : int Settled.answers = Settled.answers ()
let rec chain_depth (e : expr) = Settled.ask depth_answers e @@ fun () ->
  match e.e with Arith (_, a, _) when e.ty = TInt && a.ty = TInt -> 1 + chain_depth a | _ -> 0
let chain_cut (e : expr) = match e.e with Arith _ when e.ty = TInt -> chain_depth e mod chain_part = 0 | _ -> false

let needs_pre_answers : bool Settled.answers = Settled.answers ()

(* Whether an argument read twice (an exception's leading ones: its __init__'s parameters and its
   args as well, Hir.exception_sites) is held in a temporary: all but a literal and a constant. The
   lowering asks the same (Lexpr.lcall). *)
let held_twice (x : expr) = match x.e with
  | Int _ | BigInt _ | Float _ | Bool _ | None_ | Self | EnumMember _ -> false
  | Str s | Const { kvalue = { e = Str s; _ }; _ } -> String.contains s '\000'
  | Const _ -> false
  | _ -> true

(* Whether a call of a function of the program's changes something, which gives it a statement of its
   own before the expression it is in, as one that can raise has: C++ says less of when it evaluates
   an operand than Python does (a call spreading xs and then calling grow(xs) read xs after grow() had run). *)
let acts (callee : callee) =
  (match callee with
   | Func { extern = None; generator = None; _ } | Generic ({ extern = None; generator = None; _ }, _)   (* (a generator's only makes it) *)
   | Method { mhost = None; _ } | GenericMethod ({ mhost = None; _ }, _) | Super { mhost = None; _ } -> true
   | _ -> false) && Levels.callee_level callee = Heap

let rec seq_needs_pre (xs : expr list) =
  List.exists needs_pre xs
  || begin
    let arr = Array.of_list xs in
    let n = Array.length arr in
    let level i = Levels.expr_level arr.(i) and stable_ i = stable arr.(i) and fails i = Effects.expr_fails arr.(i) in
    let others i p = let r = ref false in for j = 0 to n - 1 do if j <> i && p j then r := true done; !r in
    let checked i = Effects.has_checked_read arr.(i) in
    let checked_after i = let r = ref false in for j = i + 1 to n - 1 do if checked j then r := true done; !r in
    let hoist = Array.init n (fun i ->
        (level i <> Pure && others i (fun j -> level j <> Pure || fails j))
        || (fails i && others i (fun j -> level j <> Pure))
        || (level i = Heap && others i (fun j -> not (stable_ j)))
        || (checked i && checked_after i)) in
    let later = ref false in
    for i = n - 1 downto 0 do
      if !later && not (stable_ i) then hoist.(i) <- true;
      if hoist.(i) then later := true
    done;
    let r = ref false in
    Array.iteri (fun i (x : expr) -> if hoist.(i) && x.ty <> TNone then r := true) arr;
    !r
  end

(* A method's receiver read through a check, before arguments that read through one too: a
   temporary, so its error comes first (the lowering's Lexpr.lcall_args). *)
and receiver_late order = match order with i :: _ -> i <> 0 && List.mem 0 order | [] -> false

and recv_ordered (r : expr) (rest : expr list) =
  (not (stable r)) && Effects.has_checked_read r && List.exists Effects.has_checked_read rest

(* A call's arguments (the lowering's Lexpr.lcall_args): a method's receiver first, then the
   others in source order; a receiver evaluated after an argument (o in `x in o` and
   `o[k] = v`, which call a method of o) is an operand like the others. *)
and args_need_pre callee (args : expr list) order =
  let args, order = match Host_spans.flatten callee args order with Some (xs, o, _) -> (xs, o) | None -> (args, order) in
  let arr = Array.of_list args in
  match callee with
  | Method _ when receiver_late order -> seq_needs_pre (List.map (fun i -> arr.(i)) order)
  | Method _ | GenericMethod _ | Super _ ->
    let rest = List.map (fun i -> arr.(i)) (List.filter (( <> ) 0) order) in
    seq_needs_pre rest || needs_pre arr.(0) || recv_ordered arr.(0) rest
  | _ -> seq_needs_pre (List.map (fun i -> arr.(i)) order)

(* i32(x) and the other stores into a fixed-width type: checked in statements unless the
   compiler proved the value fits. *)
and store_needs_pre k (x : expr) =
  match k with
  | F64 | I64 -> needs_pre x
  | F32 -> (match x.e with Float _ | Neg { e = Float _; _ } -> needs_pre x | _ -> true)
  | _ when Types.const_value x <> None -> false
  | _ -> true

(* Whether the C++ of an expression inside another (the lowering's Lexpr.lexpr_k, which asserts
   that the two agree) needs statements before it: a comprehension's loops, a call that can
   raise checked in a temporary, an operation that may raise tested in one (Effects.arith_tested),
   Color(v) and i32(x) checked where they are, operands that
   become temporaries to keep Python's order, a conditional or `and` whose later operands
   have statements of their own. *)
and needs_pre (x : expr) = Settled.ask needs_pre_answers x @@ fun () ->
  match x.e with
  | Comp _ -> true
  | _ when is_table x -> false
  (* a local of dynamic code that may not be assigned yet: read through a checked call *)
  | Local v when Hashtbl.mem Defassign.maybe_unbound (v.vid, x.loc) -> true
  (* a u64 compared or printed is the u64 itself, not read as an int (Lexpr) *)
  | Compare (_, a, b) when u64_read a || u64_read b -> seq_needs_pre [ u64_unread a; u64_unread b ]
  | Call ((Builtin { bk = Print _ | StrOf | ReprOf; _ } as callee), args, order) when List.exists u64_read args ->
    needs_pre { x with e = Call (callee, List.map u64_unread args, order) }
  | ToFloat ({ e = Widen ({ ty = TFixed k; _ } as y); _ }) when past_int k -> needs_pre y   (* the u64 itself, rounded once *)
  | _ when Effects.op_tested x || Effects.result_tested x -> true   (* tested where it is (Lexpr.tested_read, tested_result) *)
  | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ | Local _ | Const _ | Self | EnumMember _ | FuncRef _ | GenericRef _ | Closure _
  | TypeRef _ -> false
  | InstanceOf (a, _) | NarrowedAs (a, _, _, _) | TypeOf a | HasField (a, _, _) -> needs_pre a
  | Field (o, _, _) | BoundMethod (o, _) -> needs_pre o
  | Call (Builtin { bk = EnumOf _ | EnumNamed _; _ }, [ _ ], _) -> true
  | Call (Builtin { bk = StoreFixed k; _ }, [ a ], _) -> store_needs_pre k a
  | Call (Builtin { bk = WrapFixed _; _ }, [ a ], _) -> needs_pre a
  | CallValue (c, xs, _) -> Effects.value_raises c.ty <> [] || seq_needs_pre (c :: xs)
  | ToFloat { e = Int _; _ } -> false
  | UnionCast a | WidenUnion a | ToUnion (_, a) | NotNone (a, _) | UnionGet (a, _) | IsInstance (a, _) | Widen a | Neg a | Not a
  | Truth a | IsNone (a, _) | ToFloat a -> needs_pre a
  (* an exception's leading arguments, each read twice *)
  | Call (Ctor (c, site), args, _) when subclass c Exceptions.base_exc
      && (match Hashtbl.find_opt exception_sites site with
          | Some (Leading k) -> List.exists held_twice (List.filteri (fun i _ -> i < k) args)
          | _ -> false) -> true
  | Call (callee, args, order) ->
    args_need_pre callee args order || (x.ty <> TNone && (acts callee || Effects.call_raises x <> []))
  | Arith _ when Types.int_folded x -> false   (* folded, or literal operands *)
  | Arith _ when Effects.arith_tested x || chain_cut x -> true   (* tested, or cut, in a temporary *)
  | Compare (op, a, _) when Effects.compare_raises op a <> [] -> true   (* tested in a temporary *)
  | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) | Operator (_, _, _, a, b) -> seq_needs_pre [ a; b ]
  | Chain (xs, _) ->
    (* the middle operands, read twice, become temporaries unless they are stable *)
    let middles = match List.rev (List.tl xs) with _ :: m -> m | [] -> [] in
    List.exists needs_pre xs || List.exists (fun m -> not (stable m)) middles
  | And xs | Or xs -> List.exists needs_pre (List.filter (fun y -> not (static_true y)) xs)   (* Lexpr: left out *)
  | IfExp (c, a, _) when static_true c -> needs_pre a
  | IfExp (c, a, b) -> needs_pre c || needs_pre a || needs_pre b
  | ListLit xs | TupleLit xs -> seq_needs_pre xs
  | Pack items -> seq_needs_pre (List.map fst items)
  | Format ps -> seq_needs_pre (List.filter_map (function FLit _ -> None | FValue y | FFixed (y, _) -> Some y) ps)

(* The same for an expression that is a declaration's or an assignment's whole value (the
   lowering's Lexpr.lvalue_init): a call there is checked by the statement, not in a
   temporary. *)
let value_needs_pre (x : expr) =
  match x.e with
  | ListLit [] | Call (Builtin { bk = DictLit | SetLit; _ }, [], _) -> false
  | _ when is_table x -> false
  | Call (Builtin { bk = EnumOf _ | EnumNamed _ | StoreFixed _ | WrapFixed _; _ }, _, _) -> needs_pre x
  | Call (callee, args, order) -> args_need_pre callee args order
  | _ -> needs_pre x

(* -- where locals are declared ---------------------------------------------------- *)

(* with the statements of the comprehensions in its expressions *)
let blocks_of = Hir.sub_blocks

let rec vars_in_expr acc (e : expr) =
  match e.e with
  | Local v -> v :: acc
  | Closure f -> List.rev_append f.captures acc   (* read when it is made *)
  (* reflect.method's and find_type's value, set in branches of its block's if chain (the others
     raise): read where the block's statement is, so declared before it *)
  | Comp (_, v) when Context.Hidden.is_reflect_value v.vname -> List.fold_left vars_in_expr (v :: acc) (children e)
  | _ -> List.fold_left vars_in_expr acc (children e)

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

(* The variables a try statement's handlers bind. *)
let own_handler_vars acc (s : stmt) =
  match s.s with
  | Try (_, hs, _, _) -> List.fold_left (fun acc h -> match h.hvar with Some v -> v :: acc | None -> acc) acc hs
  | _ -> acc

(* The variables a body mentions, its handlers' included; not the module variables (declared
   at namespace scope, Hir.var.vglobal). *)
let collect_vars acc (body : stmt list) =
  List.fold_left (fold_stmt (fun acc (s : stmt) ->
      let acc = List.fold_left (fun acc (v : var) ->
          if v.vglobal <> None || List.exists (fun (x : var) -> x.vid = v.vid) acc then acc else v :: acc) acc (own_vars s) in
      own_handler_vars acc s)) acc body

(* Whether the C++ exit_ of an __exit__ takes three Anys, as any method of its signature does: dynamic
   code's, of parameters without annotations, which a call may give any object. The topmost class
   of the chain says: its overrides are one virtual function. *)
let rec exit_takes_anys (me : meth) =
  match Option.bind me.mcls.base (fun b -> find_method b "__exit__") with
  | Some above -> exit_takes_anys above
  | None -> Types.is_dyn_exit me

(* Whether an __exit__ uses its exc_type or tb: its C++ exit_ then takes all three arguments
   (the class's descriptor, the exception and its traceback, pointers), as the runtime passes
   them (detail::call_exit); otherwise the exception alone. One that overrides another or is
   overridden takes all three: they are one virtual function. So does each of the library's where it is compiled apart
   (Library_apart), as a user's may override it. *)
let exit_takes_three (me : meth) =
  me.mvirtual || ((!Stdmods.library_alone || !Stdmods.library_shared) && Stdmods.is_std_module me.mcls.cmod) || exit_takes_anys me || (match me.mcls.base with Some b -> find_method b "__exit__" <> None | None -> false) ||
  match me.msig.params with
  | [ et; _; tb ] ->
    let used = collect_vars [] me.mbody in
    List.exists (fun (v : var) -> v.vid = et.pvar.vid || v.vid = tb.pvar.vid) used
  | _ -> false

(* What the C++ exit_ takes for its argument [i] (0: the class, 1: the exception, 2: the
   traceback) where the parameter is hinted `object`, of the argument [x] of a
   super().__exit__(...): the pointer an object was made of, null for None, or the pointer the
   calling __exit__ was given for that parameter (exit_given), if [x] is that parameter; None:
   an object of any other origin, which has no such pointer. *)
type exit_argument = Pointer of expr | Given of var

let exit_given (v : var) = Names.join v.cname_ "given"

let exit_argument i (x : expr) : exit_argument option =
  let rec pointer = function
    | TOptional t -> pointer t
    | TExcType -> i = 0
    | TType (TClass c) -> i = 0 && subclass c Exceptions.base_exc
    | TClass c -> i = 1 && subclass c Exceptions.base_exc
    | TTraceback -> i = 2
    | _ -> false in
  match x.e with
  | None_ | Call (Builtin { bk = AnyBox; _ }, [ { e = None_; _ } ], _) ->
    Some (Pointer { x with e = None_; ty = TOptional (List.nth [ TExcType; TClass Exceptions.base_exc; TTraceback ] i) })
  | Call (Builtin { bk = AnyBox; _ }, [ y ], _) when pointer y.ty -> Some (Pointer y)
  | Local v when v.vty = TAny -> Some (Given v)
  | _ -> None

(* The locals a function's C++ does not declare where it first assigns them: its parameters
   and what its handlers bind. *)
let place_params ~(params : param list) (body : stmt list) =
  List.map (fun p -> p.pvar) params @ List.fold_left (fold_stmt own_handler_vars) [] body

type decision =
  | Init of int  (** declared by the assignment with this id *)
  | Before of int  (** declared, without a value, before the statement with this id *)
  | Header of int  (** declared by the loop with this id *)
  | Param of int  (** the value parameter of the with statement with this id *)

type placement = { decisions : (int, decision) Hashtbl.t; raw_loops : (int, unit) Hashtbl.t; ranges : Ranges.result Lazy.t }

(* reversed(range(a, z, k)) whose bounds the ranges prove 64-bit: its values are, and they are
   counted on 64 unsigned bits. Any other may pass 64 bits when it runs. *)
let reversed_64 (ranges : Ranges.result Lazy.t) (a : expr) (z : expr) =
  let fits x = Ranges.within Ranges.i64_lo Ranges.i64_hi (Ranges.of_expr (Lazy.force ranges) x) in
  (not !Syntax.Int_mode.bigint) || (fits a && fits z)

(* Whether the stop of a range() loop is proven far enough from the 64-bit limits that a counter on its near
   side plus [step] does not wrap: both below 2**62 *)
let stop_far (ranges : Ranges.result Lazy.t) (stop : expr) (step : int64) =
  !Syntax.Int_mode.bigint
  && Int64.compare (Int64.abs step) (Int64.shift_left 1L 62) < 0
  && Ranges.in_small (Ranges.of_expr (Lazy.force ranges) stop)

(* Whether `a, b = x, y` declares its targets, each a local of its own given its item (`a = x; b = y`): no item names one,
   as none is bound before *)
let declares_apart ~generator (decisions : (int, decision) Hashtbl.t) (s : stmt) (vs : var list) (xs : expr list) =
  (not generator) && List.length xs = List.length vs
  && List.for_all2 (fun (v : var) (x : expr) ->
      Hashtbl.find_opt decisions v.vid = Some (Init s.id) && equal_ty v.vty x.ty && not v.boxed && v.vglobal = None) vs xs

(* Where each local is declared; [raw] (the lowering): also mark the range()-proven counters
   (Hir.var.raw) and their loops. *)
let place ?(raw = true) ?(generator = false) (body : stmt list) ~(params : var list) : placement =
  let occ : (int, (var * (int * int) list) list) Hashtbl.t = Hashtbl.create 32 in
  let stmts : (int, stmt) Hashtbl.t = Hashtbl.create 64 in
  let vars : (int, var) Hashtbl.t = Hashtbl.create 32 in
  (* a module variable is declared at namespace scope, as a parameter is in the head *)
  let is_param (v : var) = v.vglobal <> None || List.exists (fun (p : var) -> p.vid = v.vid) params in
  (* paths: from the outermost statement to the one that mentions the variable, each statement's
     id with the place of its block in the statement holding it (an if's body or its else) *)
  let rec walk path bi (b : stmt list) =
    List.iter (fun (s : stmt) ->
        Hashtbl.replace stmts s.id s;
        let p = path @ [ (s.id, bi) ] in
        List.iter (fun v ->
            if not (is_param v) then begin
              Hashtbl.replace vars v.vid v;
              Hashtbl.replace occ v.vid ((v, p) :: Option.value (Hashtbl.find_opt occ v.vid) ~default:[])
            end) (own_vars s);
        List.iteri (walk p) (blocks_of s)) b
  in
  walk [] 0 body;
  (* a variable with a flag that says whether it is set (Unset_locals) is one all through the function, as the flag is: declared
     where that is first given a value, or a loop's body would have a new one each pass that the flag took for the last pass's *)
  let flagged = List.filter_map (fun (s : stmt) -> match s.s with
      | Assign (f, { e = Bool false; _ }) when Names.is_set_flag f.vname -> Some (f.vname, s.id)
      | _ -> None) body in
  if flagged <> [] then
    Hashtbl.iter (fun vid (v : var) ->
        Option.iter (fun id -> Hashtbl.replace occ vid ((v, [ (id, 0) ]) :: Hashtbl.find occ vid)) (List.assoc_opt (Names.set_flag v.vname) flagged)) vars;
  let decisions = Hashtbl.create 32 and raw_loops = Hashtbl.create 8 in
  let ranges = lazy (if raw then Ranges.analyse ~fields:Field_ranges.range ~given:Field_ranges.param ~result:Field_ranges.result ~params body else Ranges.analyse ~params body) in
  Hashtbl.iter (fun vid occs ->
      let v = Hashtbl.find vars vid in
      let paths = List.map snd occs in
      (* the deepest statement all paths share, or the first sibling where they part; where they
         part into different blocks of one statement (an if's body and its else), that statement *)
      let rec go k =
        let at_k = List.map (fun p -> List.nth_opt p k) paths in
        if List.exists Option.is_none at_k then (fst (List.nth (List.hd paths) (k - 1)), false)
        else
          let es = List.map Option.get at_k in
          if List.for_all (( = ) (List.hd es)) es then go (k + 1)
          else if List.for_all (fun (_, bi) -> bi = snd (List.hd es)) es then (List.fold_left min max_int (List.map fst es), true)
          else (fst (List.nth (List.hd paths) (k - 1)), true)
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
      (* what goes with such a variable too, a def's defaults in locals of their own: in a function with a flag, whatever a
         loop's body has set on some paths alone where it is read *)
      let decision = match decision, flagged with
        | Before _, (_, first) :: _ ->
          let rec in_loop = function
            | (id, _) :: _ when id = d -> false
            | (id, _) :: rest -> (match (Hashtbl.find stmts id).s with While _ | ForRange _ | ForList _ | ForIter _ -> true | _ -> in_loop rest)
            | [] -> false in
          if in_loop (List.hd paths) then Before first else decision
        | _ -> decision in
      Hashtbl.replace decisions vid decision;
      (* a range() counter: only ever the target of range() loops, used only inside them *)
      let in_own_loop p =
        List.exists (fun (id, _) -> match (Hashtbl.find stmts id).s with ForRange (v', _, _, _, _) -> v'.vid = vid | _ -> false) p
      in
      let written_elsewhere =
        List.exists (fun p ->
            let last = Hashtbl.find stmts (fst (List.nth p (List.length p - 1))) in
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
            List.length (List.filter (fun (id, _) -> match (Hashtbl.find stmts id).s with
                | ForRange (v', _, _, _, _) -> v'.vid = vid | _ -> false) p) > 1) paths
      in
      (* with big integers, a counter is the variable itself only where its values are 64-bit:
         a start that I2's ranges prove 64-bit, or reversed()'s last value (outside a generator
         its loop too runs as a RangeLoop where the range is past 64 bits when it starts), and a
         stop that keeps the values 64-bit: one I2 proves inside 64 bits
         (past the last value by a step), or one that only a loop of 2**46 steps or more can
         pass (range(n) of a parameter n), outside a generator: where such a stop is past 64
         bits when the loop starts, the loop runs as a snakehead::RangeLoop instead, the body
         lowered a second time with the variable an int (Lstmt.lfor_range). A stop past 64
         bits that a shorter loop reaches (range(2**63 - 2, 2**63 + 2)) counts from a base, as
         any other loop does. *)
      let values_64 start stop step =
        let r x = Ranges.of_expr (Lazy.force ranges) x in
        let module B = Syntax.Bigint in
        let rs = r start and rt = r stop in
        let far = B.mul (B.of_int64 (Int64.abs step)) (B.pow2 46) in
        if Int64.compare step 0L > 0 then
          (match rt.hi with Ranges.Fin h -> B.compare h (B.pow2 63) <= 0 | _ -> false)
          || (not generator) && (match rs.hi with Ranges.Fin h -> B.compare (B.sub (B.pow2 63) h) far >= 0 | _ -> false)
        else
          (match rt.lo with Ranges.Fin l -> B.compare l (B.pred Ranges.i64_lo) >= 0 | _ -> false)
          || (not generator) && (match rs.lo with Ranges.Fin l -> B.compare (B.sub l (B.pred Ranges.i64_lo)) far >= 0 | _ -> false) in
      let start_64 =
        (not !Syntax.Int_mode.bigint)
        || Hashtbl.fold (fun _ (s : stmt) ok -> ok && match s.s with
            | ForRange (v', start, stop, step, _) when v'.vid = vid -> (
              match start.e with
              | Call (Builtin { bk = RangeLast; _ }, a :: z :: _, _) -> (not generator) || reversed_64 ranges a z
              | _ -> Ranges.within Ranges.i64_lo Ranges.i64_hi (Ranges.of_expr (Lazy.force ranges) start) && values_64 start stop step)
            | _ -> true) stmts true in
      if raw && v.vty = TInt && start_64 && List.for_all in_own_loop paths && not written_elsewhere && not nested_same then begin
        v.raw <- true;
        Hashtbl.iter (fun id (s : stmt) -> match s.s with
            | ForRange (v', _, _, _, _) when v'.vid = vid -> Hashtbl.replace raw_loops id ()
            | _ -> ()) stmts
      end) occ;
  (* C9b (docs/design/integers.md 2.7): with big integers, a local I2 holds as a 64-bit machine
     integer (a range inside int64, every definition held) is a std::int64_t, where it is only
     assigned (`=`) and updated by `+= -= *= &= |= ^=` and `//= %= <<= >>=` (the last tested
     where they raise, before the store) *)
  (* one with values past the small ints makes a big int where an int is wanted, which Effects knows of what the body says by itself
     alone, without the ranges of the program's fields *)
  let alone = lazy (Ranges.analyse ~params body) in
  let by_itself v = match Ranges.local (Lazy.force alone) v with Some { held = Ranges.H64; _ } -> true | _ -> false in
  if raw && !Syntax.Int_mode.bigint then
    Hashtbl.iter (fun vid _ ->
        let v = Hashtbl.find vars vid in
        let defs = Hashtbl.fold (fun _ (s : stmt) acc -> match s.s with
            | Assign (v', _) when v'.vid = vid -> `Ok :: acc
            | AugLocal (v', (Syntax.Ast.Add | Sub | Mult | BitAnd | BitOr | BitXor | FloorDiv | Mod | LShift | RShift | Pow), _) when v'.vid = vid -> `Ok :: acc
            | Assign _ | AugLocal _ -> acc
            | Unpack (vs, { e = TupleLit xs; _ }) when List.exists (fun (x : var) -> x.vid = vid) vs && declares_apart ~generator decisions s vs xs -> `Ok :: acc
            | Unpack (vs, _) when List.exists (fun (x : var) -> x.vid = vid) vs -> `Other :: acc
            | ForRange (v', _, _, _, _) | ForList (v', _, _) | ForIter (v', _, _) | With (_, Some v', _, _, _)
            | Yield (_, Some v') | YieldFrom (_, Some v') | Await (_, Some v') | Raise (_, Some v') when v'.vid = vid -> `Other :: acc
            | _ -> acc) stmts [] in
        if (not v.raw) && v.vty = TInt && (not v.boxed) && v.vglobal = None && v.vforward = None
           && defs <> [] && List.for_all (( = ) `Ok) defs
           && (match Ranges.local (Lazy.force ranges) v with
               | Some { held = Ranges.H64; range; _ } -> Ranges.in_small range || by_itself v
               | _ -> false)
        then v.raw <- true) occ;
  { decisions; raw_loops; ranges }

(* -- generators ------------------------------------------------------------------- *)

(* A call that makes a generator whose function is known: of a generator function, or of a
   generator method no subclass overrides (the call of its generator function Class_method,
   the receiver first). *)
let direct_gen (g : expr) : (func * expr) option =
  (* (of a generic class's method: its own generator function, Class_method, whose type arguments are the class's, as the
     receiver's type has them; not a function of the module that the method calls, which may be private to it) *)
  let made (m : meth) (recv : expr) args order =
    match m with
    | { moverrides = []; mbody = [ { s = Return (Some { e = Call (callee, _, _); _ }); _ } ]; _ } -> (
      match (callee, recv.ty) with
      | Func f, _ when f.generator <> None -> Some (f, { g with e = Call (callee, args, order) })
      | Generic (f, tys), TClass c when f.generator <> None && f.name = (generic_of m.mcls).cname ^ "_" ^ m.mname -> Some (f, { g with e = Call (Generic (f, List.map (Types.member_ty c) tys), args, order) })
      | _ -> None)
    | _ -> None in
  match g.e with
  | Call ((Func f | Generic (f, _)), _, _) when f.generator <> None -> Some (f, g)
  | Call (Method m, recv :: args, order) when is_static_method m ->
    (* a static method's function takes no receiver, which must then be nothing to evaluate *)
    (match recv.e with
     | Local _ | Self | Call (Builtin { bk = ClassObject _; _ }, [], _) ->
       made m recv args (List.filter_map (fun i -> if i = 0 then None else Some (i - 1)) order)
     | _ -> None)
  | Call (Method m, (recv :: _ as args), order) -> made m recv args order
  | _ -> None

(* A block's statements and those nested in them, outermost first. *)
let rec all_stmts (b : stmt list) = List.concat_map (fun (s : stmt) -> s :: List.concat_map all_stmts (blocks_of s)) b

(* Does a block suspend somewhere: a yield, a yield from or an await? *)
let has_yield (b : stmt list) =
  List.exists (fun (s : stmt) -> match s.s with Yield _ | YieldFrom _ | Await _ -> true | _ -> false) (all_stmts b)

(* A generator that closing can make run code: a finally, an `except BaseException`
   or a with around a yield, or a loop over such a generator with a yield in it. *)
let gen_closes (f : func) =
  let seen = Hashtbl.create 4 in
  let rec closes (f : func) =
    f.generator <> None && not (Hashtbl.mem seen (func_key f))
    && (Hashtbl.replace seen (func_key f) (); List.exists region (all_stmts f.body))
  and region (s : stmt) =
    match s.s with
    | Try (b, hs, o, fin) ->
      (fin <> [] || List.exists (fun h -> List.exists (fun (c : cls) -> c.cbuiltin && List.mem c.cname [ "BaseException"; "GeneratorExit" ]) h.hclasses) hs)
      && List.exists has_yield (b :: o :: fin :: List.map (fun h -> h.hbody) hs)
    | With (_, _, _, _, b) -> has_yield b
    | ForIter (_, g, b) -> has_yield b && (match direct_gen g with Some (f, _) -> closes f | None -> true)
    | YieldFrom (g, _) | Await (({ ty = TCoro _; _ } as g), _) -> (match direct_gen g with Some (f, _) -> closes f | None -> true)
    | _ -> false
  in
  closes f

(* A generator's struct holds its locals as members beside its own (next, state, sent,
   returned, type) and is named as the generator: the first of its locals (in order of their
   ids, then its parameters) whose C++ name is one of those (None once unique_generator_locals has run). *)
let generator_members = [ "next"; "state"; "sent"; "returned"; "type" ]
let generator_member_clash (f : func) =
  let pvars = List.map (fun p -> p.pvar) f.fsig.params in
  let locals = List.filter (fun v -> not (List.exists (fun (p : var) -> p.vid = v.vid) pvars)) (collect_vars [] f.body) in
  let locals = List.sort (fun (a : var) b -> compare a.vid b.vid) locals in
  let gname = Context.func_cname f in
  List.find_opt (fun (v : var) -> v.cname_ = gname || List.mem v.cname_ generator_members) (locals @ pvars)

(* A generator's locals become its struct's fields, where two variables of one C++ name and
   different types (two `except E as e` of different exception classes) would be two
   fields named alike. Give the later one a distinct C++ name; its Python name stays the same,
   so reports and the source map do not change. Locals of one name and type stay one field, as
   no two of them are bound at once. *)
(* A type's key for that comparison, without looking into a class (its fields may hold a cycle):
   the name with a class's module, and every type argument. *)
let rec ty_key = function
  | TClass c ->
    let args = match c.targs with
      | [] -> List.map (fun (p : Syntax.Ast.type_param) -> p.tname) c.tparams
      | ts -> List.map ty_key ts in
    c.cmod ^ "." ^ c.cname ^ "[" ^ String.concat "," args ^ "]"
  | TOptional t -> ty_key t ^ "|None"
  | TMaybe t -> ty_key (or_none t)
  | TList t -> "list[" ^ ty_key t ^ "]"
  | TDict (k, v) -> "dict[" ^ ty_key k ^ "," ^ ty_key v ^ "]"
  | TSet t -> "set[" ^ ty_key t ^ "]"
  | TFrozenSet t -> "frozenset[" ^ ty_key t ^ "]"
  | TTuple ts -> "tuple[" ^ String.concat "," (List.map ty_key ts) ^ "]"
  | TTupleOf t -> "tuple[" ^ ty_key t ^ ",...]"
  | TIter t -> "Iterator[" ^ ty_key t ^ "]"
  | TGen (a, b, r) -> "Generator[" ^ ty_key a ^ "," ^ ty_key b ^ "," ^ ty_key r ^ "]"
  | TCoro t -> "Coroutine[" ^ ty_key t ^ "]"
  | TJob t -> "Future[" ^ ty_key t ^ "]"
  | TExecutor -> "InterpreterPoolExecutor"
  | TUnion ts -> "Union[" ^ String.concat "," (List.map ty_key ts) ^ "]"
  | TFunc (a, r) -> "Callable[" ^ String.concat "," (List.map ty_key a) ^ "," ^ ty_key r ^ "]"
  | TType t -> "type[" ^ ty_key t ^ "]"
  | t -> ty_name t

let unique_generator_locals (f : func) =
  if f.generator <> None then begin
    let gname = Context.func_cname f in
    let key (v : var) = ty_key v.vty ^ (if v.raw then "#raw" else "") ^ (if v.boxed then "#boxed" else "") in
    let vars = List.map (fun p -> p.pvar) f.fsig.params
               @ List.sort (fun (a : var) b -> compare a.vid b.vid) (collect_vars [] f.body) in
    (* every C++ name the function's variables have, before any renaming: a new name must be
       none of them (a user's `e_1` beside two `e`s) *)
    let used = Hashtbl.create 16 in
    List.iter (fun (v : var) -> Hashtbl.replace used v.cname_ ()) vars;
    (* a field per C++ name: shared only by variables of the same Python name and type (an
       except clause's `as` name and another clause's of the same class) *)
    let seen = Hashtbl.create 8 in
    let add (v : var) =
      match Hashtbl.find_opt seen v.cname_ with
      | None -> Hashtbl.replace seen v.cname_ (v.vname, key v)
      | Some (n, k) when n = v.vname && k = key v -> ()
      | Some _ ->
        let rec pick i =
          let n = Names.join v.cname_ (string_of_int i) in
          if n = gname || Hashtbl.mem used n then pick (i + 1) else n in
        let n = pick 1 in
        v.cname_ <- n;
        Hashtbl.replace used n ();
        Hashtbl.replace seen n (v.vname, key v) in
    (* (the struct's own members: generator_member_clash) *)
    List.iter (fun n -> Hashtbl.replace seen n ("", "")) (gname :: generator_members);
    List.iter add vars
  end

(* -- the order of a module's definitions ------------------------------------------ *)

(* Generators in an order where one making another comes after it (its struct must be complete
   there); one making itself (recursion) needs nothing. Error: one of two that make each
   other. *)
(* The generators a body makes. *)
let gens_made_in (body : stmt list) =
  let rec made_in_expr (x : expr) =
    (match direct_gen x with Some (g, _) -> [ g ] | None -> [])
    @ List.concat_map made_in_expr (Hir.children x) in
  List.concat_map made_in_expr (Hir.block_exprs body)

(* Generators in an order where one comes after those it makes, as far as it can: of
   generators that make each other, the one met first comes first, and its member functions
   are defined after the others (deferred_generators). Always Ok. *)
let order_generators (gens : func list) : (func list, func) result =
  let gen_order = ref [] and gen_visiting = ref [] in
  let rec place_gen (f : func) =
    if not (List.memq f !gen_order) && not (List.memq f !gen_visiting) then begin
      gen_visiting := f :: !gen_visiting;
      List.iter (fun (g : func) -> if g != f && List.memq g gens then place_gen g) (gens_made_in f.body);
      gen_visiting := List.filter (fun g -> g != f) !gen_visiting;
      gen_order := !gen_order @ [ f ]
    end in
  List.iter place_gen gens;
  Ok !gen_order

(* The generators (in C++ order) that make one defined after them: they are declared with the
   others and their member functions defined after the last generator. *)
let deferred_generators (ordered : func list) =
  let index (g : func) = let rec go i = function [] -> -1 | x :: r -> if x == g then i else go (i + 1) r in go 0 ordered in
  List.filter (fun (f : func) ->
      let i = index f in
      List.exists (fun (g : func) -> g != f && index g > i) (gens_made_in f.body)) ordered

(* Classes in an order where a base or a value field's class comes before its user. Error: one
   of two value classes that contain each other. *)
let order_classes (classes : cls list) : (cls list, cls) result =
  let in_module (d : cls) = List.memq d classes in
  let needs (c : cls) =
    (match c.base with Some b when in_module (generic_of b) -> [ generic_of b ] | _ -> [])
    @ List.concat_map (fun f -> List.filter (fun (d : cls) -> d.value && in_module d) (classes_in_ty [] f.fty)) c.fields
  in
  let sorted = ref [] and visiting = ref [] in
  let exception Cycle of cls in
  let rec place (c : cls) =
    if not (List.memq c !sorted) then begin
      if List.memq c !visiting then raise (Cycle c);
      visiting := c :: !visiting;
      List.iter place (needs c);
      sorted := !sorted @ [ c ]
    end
  in
  match List.iter place classes with
  | () -> Ok !sorted
  | exception Cycle c -> Error c

(* A module's items in C++ order: Enums and constants first, then classes, then generators,
   then functions. *)
let order_items (items : item list) : (item list, [ `Generator of func | `Class of cls ]) result =
  let enums = List.filter (function IEnum _ -> true | _ -> false) items in
  let consts = List.filter (function IConst _ -> true | _ -> false) items in
  let classes = List.filter_map (function IClass c -> Some c | _ -> None) items in
  let gens = List.filter_map (function IFunc f when f.generator <> None -> Some f | _ -> None) items in
  let funcs = List.filter (function IFunc f -> f.generator = None | _ -> false) items in
  match (order_classes classes, order_generators gens) with
  | Error c, _ -> Error (`Class c)
  | _, Error f -> Error (`Generator f)
  | Ok classes, Ok gens -> Ok (enums @ consts @ List.map (fun c -> IClass c) classes @ List.map (fun f -> IFunc f) gens @ funcs)

(* Two of a module's definitions (in C++ order) with one C++ name: the name and the later
   definition. Names.cpp is one to one (_Foo and Foo_ once both became Foo_), so this
   guards the names the compiler makes beside them. *)
let cpp_name_clash (ordered : item list) =
  let cpp_names = List.map (function
      | IConst k -> (Names.cpp k.kname, k.kvalue.loc)
      | IClass c -> (Names.cpp c.cname, c.cloc)
      | IFunc f -> (Context.func_cname f, f.floc_)
      | IEnum en -> (Names.cpp en.ename, en.eloc)) ordered in
  let rec go seen = function
    | [] -> None
    | (n, loc) :: rest -> if List.mem n seen then Some (n, loc) else go (n :: seen) rest
  in
  go [] cpp_names

(* -- constructors ----------------------------------------------------------------- *)

let rec constant_init (x : expr) =
  match x.e with
  | Int _ | BigInt _ | Float _ | Bool _ | Str _ | None_ | Const _ -> true
  | Neg a -> constant_init a
  | ListLit xs -> List.for_all constant_init xs
  | Call (Ctor (c, _), xs, _) -> c.value && List.for_all constant_init xs
  | _ -> false

let rec reads_self (x : expr) =
  match x.e with
  | Self -> true
  | Comp (b, _) -> List.exists reads_self (Hir.own_exprs b)
  | _ -> List.exists reads_self (Hir.children x)

(* A check lowered as statements before the value (i32(x), Color(v)): not in a member
   initialiser. *)
let rec checked_in_place (x : expr) =
  match x.e with
  | Call (Builtin { bk = EnumOf _ | EnumNamed _ | StoreFixed _; _ }, _, _) | Comp _ -> true
  | _ -> List.exists checked_in_place (Hir.children x)

(* -- other modules' names --------------------------------------------------------- *)

(* Whether module [md] does not export the definition the C++ names [name] (Names.cpp of a
   private name: _x, or one not in __all__). *)
(* (asked of every class that a type names, so a large module's names are spelled once. The spelling of a name depends on the
   marks that Syntax.Own_member has met: their number says whether it is still the same) *)
let private_spelled : (string, string list * int * (string, unit) Hashtbl.t) Hashtbl.t = Hashtbl.create 8
let private_in md name =
  match Hashtbl.find_opt mod_private md with
  | None | Some [] -> false
  | Some ps ->
    let marks = Hashtbl.length Syntax.Own_member.names + Hashtbl.length Syntax.Own_member.sought in
    let spelled = match Hashtbl.find_opt private_spelled md with
      | Some (of_, n, t) when of_ == ps && n = marks -> t
      | _ ->
        let t = Hashtbl.create (List.length ps) in
        List.iter (fun p -> Hashtbl.replace t (Names.cpp p) ()) ps;
        Hashtbl.replace private_spelled md (ps, marks, t);
        t in
    Hashtbl.mem spelled name

(* A constant another module keeps private (`_K: Final = 10`), which that module's own code may
   put into this one's (a default argument): written as its value. *)
let constant_by_value (k : const) =
  k.kruntime = None && k.kcls = None && k.kmod <> "" && k.kmod <> !cur_mod && private_in k.kmod (Names.cpp k.kname)
  && (match k.kty with TInt | TFloat | TBool | TStr -> true | _ -> false)
