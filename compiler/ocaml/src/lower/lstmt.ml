(* SPDX-License-Identifier: MIT *)
(* Statements (specification 4.2, 7.5): HIR statements to the C++-shaped tree.

   - Python's int is snakehead::Int; range()-proven counters and folded constants
     are std::int64_t, wrapped in snakehead::Int(...) where arithmetic on them must
     be checked.
   - Evaluation order: C++ leaves the order of operands and arguments open, so
     operands with side effects become named temporaries in Python's order;
     calls that can raise become temporaries followed by a check (Lexpr).
   - try/except/else/finally is snakehead::try_, with is snakehead::with_; leaving them
     by return, break or continue sets a flag acted on after the guard.
   - Generators are switch-based state machines (Genregions); frozen value
     dataclasses are value structs. *)

open Hir
module C = Cppgen.Cpp
module An = Analysis
open Cnames
open Comments
open Lctx
open Temps
open Lexpr_values
open Lexpr_calls
open Lexpr
open Genregions

let raises_call (x : expr) = Semantic.Effects.call_raises x <> []
(* An expression whose value is not read, as statements: a name or a field says nothing, and what is no call is
   cast to void (no -Wunused-value in the user's build). *)
let unread (c : C.expr) =
  let whole = [ C.s (C.ExprS c) ] in
  let rec go (c : C.expr) = match c with
    | C.Id text when String.contains text '(' && not (String.starts_with ~prefix:"std::get<" text) -> whole   (* (code written as text) *)
    | C.Lined (_, c) -> go c
    | _ when rereadable c -> []
    (* (std::get(): MSVC's library wants its result used) *)
    | C.Call (C.Id f, _) when String.starts_with ~prefix:"static_cast<" f || String.starts_with ~prefix:"std::get<" f -> [ C.s (C.ExprS (C.Call (C.Id "static_cast<void>", [ c ]))) ]
    | C.Call _ | C.Bin ("=", _, _) -> whole
    | _ -> [ C.s (C.ExprS (C.Call (C.Id "static_cast<void>", [ c ]))) ] in
  go c
let reenters = function Func { extern = Some { reenters = true; _ }; _ } -> true | _ -> false
let reenters_call (x : expr) = match x.e with Call (c, _, _) -> reenters c | _ -> false

(* Whether an unpacked tuple may be larger than the slot the shadow stack has for a value it bound
   itself (snakehead::shadow::ErasedWide, 64 bytes): it is bound by its type then, whose slot fits *)
let wide_parts (t : ty) =
  let rec size = function
    | TInt | TFloat | TBool | TFixed _ | TList _ | TDict _ | TSet _ -> 8
    | TClass c when not c.value -> 8
    | TClass c -> List.fold_left (fun n (f : field) -> n + size (Semantic.Types.member_ty c f.fty)) 0 (generic_of c).fields   (* a value struct: its fields *)
    | TStr | TBytes -> 16
    | TTuple ts -> List.fold_left (fun n t -> n + size t) 0 ts
    | TOptional t -> 8 + size t
    | TUnion ts -> 8 + List.fold_left (fun n t -> max n (size t)) 0 ts
    | _ -> 32 in
  Shadow.enabled () && size t > 64

(* Python reads the target before it evaluates the value: read it first where
   the value could change it (it writes the heap) or where reading the target can
   error after the value has had effects. *)
let aug_reorder (target_h : expr) (x : expr) =
  let level = An.expr_level x in
  (level = An.Heap && not (An.stable target_h))
  || (level <> An.Pure && (match target_h.e with Index _ -> true | _ -> false))
  (* a target read through a set bit, read before a value that reads through one (item 6) *)
  || (Semantic.Effects.has_checked_read target_h && Semantic.Effects.has_checked_read x)

(* The target appears twice in the C++ (`t = t // v`, or read first). *)
let aug_twice op (target_h : expr) (x : expr) =
  (match op with Syntax.Ast.Add | Sub | Mult | Div -> false | _ -> true) || aug_reorder target_h x

(* An operand evaluated once, into a temporary unless it is stable. *)
let once fx (h : expr) k (c : C.expr) =
  if An.stable h then ([], c)
  else begin
    let t = fresh_temp fx "target" in
    ([ C.s (C.Decl (temp_ty h k, t, C.Eq c)) ], C.Id t)
  end

(* Declarations placed before a statement (locals used across blocks). *)
let before_decls fx (s : stmt) =
  if fx.gen <> None then []
  else
    Hashtbl.fold (fun vid d acc ->
        match d with
        | An.Before id when id = s.id -> vid :: acc
        | _ -> acc) fx.place.decisions []
    |> List.sort compare
    |> List.filter_map (fun vid -> Hashtbl.find_opt var_table vid)
    |> List.filter (fun (v : var) -> not v.boxed)   (* its cell is made first in the body *)
    |> List.map (fun v -> C.s (C.Decl (var_ty v, v.cname_, unset_init v.vty)))

let drop_trailing_return (b : C.stmt list) =
  match List.rev b with
  | { st = C.Return None; _ } :: rest -> List.rev rest
  | _ -> b

(* Lowering `v op= x` once the flag of v, a module variable, is tested (lstmt_). *)
let flag_tested = ref false

(* Whether the statements being lowered are in an outer loop's copy for values past 64 bits (lfor_range) *)
let in_cold_copy = ref false

(* print("a", x, y), where making x's text or y's may run code of the program's, which may print or raise: what is before
   such a text is written first (Check, Hold.values_first), by statements of their own:

     print_with(" ", " ", "a"); str t = <x's text>; print_with(" ", " ", t); print(y);

   They are one here: print_in_turn("a", text_of(x), y), whose arguments' texts the runtime makes in turn (str.hpp), or
   print("a", text_of(x)) where the only such texts are objects'. Only names and constants are given, so nothing is
   evaluated before its time; Shadow keeps those that are references in slots during the call. *)
let print_at_once (xs : C.stmt list) =
  (* an argument whose text is <made>, and whether it is made in its turn by any print() *)
  let late = function
    | C.Call (C.Id "snakehead::exception_str", [ (C.Id _ as e) ]) -> Some (C.Call (C.Id "snakehead::text_of_exception", [ e ]), true)
    | C.Call (C.Id "snakehead::exception_own_str", [ (C.Id _ as e) ]) -> Some (C.Call (C.Id "snakehead::own_text_of_exception", [ e ]), true)
    (* (a mark says how little the method does: without it Shadow takes the most) *)
    | C.Call ((C.Arrow ((C.Id o as e), "str_") | C.Lined (_, C.Arrow ((C.Id o as e), "str_"))), []) when not (String.contains o ':') && o <> "this" ->
      Some (C.Call (C.Id "snakehead::text_of", [ e ]), true)
    | C.Call (C.Id "snakehead::format", [ (C.Id v as e) ]) when v.[0] <> '"' -> Some (e, false)
    | _ -> None in
  let rec atom = function
    | C.Id _ -> true
    | C.Un ("-", a) | C.Lined (_, a) -> atom a
    | _ -> false in
  let after_test (xs : C.stmt list) = match xs with
    | ({ C.st = C.Test (C.TCheck _); _ } as t) :: tl -> Some t, tl
    | _ -> None, xs in
  (* a write: whether to stderr, sep and end (None: a space and a newline), and what is written *)
  let write (x : C.stmt) = match x.st with
    | C.ExprS (C.Call (C.Id "snakehead::print", ys)) -> Some (false, None, ys)
    | C.ExprS (C.Call (C.Id "snakehead::print_stderr", ys)) -> Some (true, None, ys)
    | C.ExprS (C.Call (C.Id "snakehead::print_with", sep :: end_ :: ys)) -> Some (false, Some (sep, end_), ys)
    | C.ExprS (C.Call (C.Id "snakehead::print_stderr_with", sep :: end_ :: ys)) -> Some (true, Some (sep, end_), ys)
    | _ -> None in
  (* the next write with the text made before it: the write's statement, its parts, the test after it, whether its first
     argument is made in its turn by itself, and what follows *)
  let next (xs : C.stmt list) =
    let written made test xs = match xs with
      | x :: tl -> (
        match write x with
        | Some (err, ends, ys) when List.for_all atom ys -> (
          let ys = match made, ys with
            | None, _ -> Some (ys, false)
            | Some (t, (m, by_itself)), C.Id t' :: ys when t = t' && not (List.mem (C.Id t) ys) -> Some (m :: ys, by_itself)
            | _ -> None in
          match ys with
          | Some (ys, by_itself) -> let test', tl = after_test tl in Some (x, err, ends, ys, (if test = None then test' else test), by_itself, tl)
          | None -> None)
        | _ -> None)
      | [] -> None in
    match xs with
    | { C.st = C.Decl ("snakehead::str", t, C.Eq made); _ } :: tl when late made <> None ->
      let test, tl = after_test tl in
      written (Some (t, Option.get (late made))) test tl
    | _ -> written None None xs in
  let blank = C.Id "\" \"" and newline = C.Id "\"\\n\"" in
  let rec go (xs : C.stmt list) = match next xs with
    | None -> (match xs with x :: rest -> x :: go rest | [] -> [])
    | Some (x, err, ends, ys, test, _, rest) ->
      (* [turn]: whether an argument after the first writes is made in its turn, and not by itself *)
      let rec more ends ys test turn rest =
        match ends, next rest with
        | Some (sep, e), Some (_, err', ends', ys', test', by_itself, rest') when e = sep && err' = err
                         && (match ends' with Some (sep', _) -> sep' = sep | None -> sep = blank) ->
          more ends' (ys @ ys') (if test = None then test' else test) (turn || not by_itself) rest'
        | _ -> ends, ys, test, turn, rest in
      let ends, ys, test, turn, rest = more ends ys test false rest in
      let ends = if ends = Some (blank, newline) then None else ends in
      let turn = turn && List.length ys > 1 in
      let name = "snakehead::print" ^ (if err then "_stderr" else "") ^ (if turn then "_in_turn" else "")
                 ^ (if ends <> None || (err && turn) then "_with" else "") in
      let ends = if err && turn && ends = None then Some (blank, newline) else ends in
      let given = match ends with Some (a, b) -> [ a; b ] | None -> [] in
      { x with C.st = C.ExprS (C.Call (C.Id name, given @ ys)) } :: Option.to_list test @ go rest in
  (* (a Comp's value, where nothing was held: a statement reads none) *)
  let xs = match List.rev xs with
    | { C.st = C.Decl ("bool", _, C.Eq (C.Id "true")); _ } :: ({ C.st = C.Test _ | C.ExprS _; _ } :: _ as before) -> List.rev before
    | _ -> xs in
  (* a copy of a local (`Any held = x;`), which only what is written reads: the local itself, where nothing between uses it *)
  let rec named = function
    | ({ C.st = C.Decl ("snakehead::Any", h, C.Eq (C.Id x)); _ } as d) :: rest when not (String.contains x ':') ->
      let rest = named rest in
      let copies (y : C.stmt) = match y.st with C.Decl (_, _, C.Eq (C.Id _)) -> true | _ -> false in
      if List.for_all (fun (y : C.stmt) -> match write y with
          | Some (_, _, ys) -> List.for_all atom ys
          | None -> not (Shadow.stmt_uses h y) && (copies y || not (Shadow.stmt_uses x y))) rest
      then
        let rec put e = match e with C.Id n when n = h -> C.Id x | C.Lined (k, a) -> C.Lined (k, put a) | e -> e in
        List.map (fun (y : C.stmt) -> match y.st with
            | C.ExprS (C.Call (f, ys)) when write y <> None -> { y with C.st = C.ExprS (C.Call (f, List.map put ys)) }
            | _ -> y) rest
      else d :: rest
    | x :: rest -> x :: named rest
    | [] -> [] in
  go (named xs)

(* `raise x` whose exception the try's clause cannot tell from a jump (Semantic.Quiet): the clause's flag *)
let unseen_flag sx (x : expr) =
  match x.ty with
  | TClass c when sx.miss c <> None ->
    Option.bind (Semantic.Quiet.raise_unseen sx.clause x) (fun _ -> sx.miss c)
  | _ -> None

(* A statement, its operands on its later lines placed on lines of their own (lexpr_k). *)
let rec lstmt fx sx (s : stmt) : C.stmt list =
  let saved = (!stmt_lines, !cur_line) in
  stmt_lines := (s.sloc.line, s.sloc.end_line);
  cur_line := s.sloc.line;
  let restore () = stmt_lines := fst saved; cur_line := snd saved in
  match (match quick_value fx sx s with Some r -> r | None -> lstmt_ fx sx s) with
  | r ->
    restore ();
    (* (a list that typed code holds a copy of is not changed: list.hpp, changing; the methods of a key run
       again at the store of d[k] op= v) *)
    if Semantic.Effects.changed_raises s <> [] || Semantic.Effects.stores_key s then r @ [ check_stmt fx sx ] else r
  | exception ex -> restore (); raise ex

(* The statement whose value has a quick way (Twin.expression): the value first, that way or the general one *)
and quick_value fx sx (s : stmt) =
  let with_value = match s.s with
    | Assign (v, x) when not v.boxed && not (Eager.is_move s) -> Some (x, fun x -> Assign (v, x))
    | AugLocal (v, op, x) when not v.boxed -> Some (x, fun x -> AugLocal (v, op, x))
    | SetField (o, c, f, x) when (match o.e with Self | Local _ -> true | _ -> false) -> Some (x, fun x -> SetField (o, c, f, x))
    | Return (Some x) -> Some (x, fun x -> Return (Some x))
    | If (c, a, b) -> Some (c, fun c -> If (c, a, b))
    | _ -> None in
  let names (x : expr) = match lexpr_k fx sx x with
    | [], c, k -> Some (c, k = KRaw)
    | _ -> None
    | exception Syntax.Diag.Error _ -> None in
  let outer (x : expr) = match x.e with Local v when v.vglobal = None && not v.boxed -> names x | _ -> None in
  let quick x ~into ~finished =
    Twin.expression fx fx.m ~global:(fun x -> Option.map fst (names x)) ~outer ~self:(if Hashtbl.mem fx.shadow "this" then None else fx.self_cls) x ~into ~finished in
  let begun finished = C.s (C.Decl ("bool", finished, C.Eq (C.Id "false"))) in
  if not !Twin.expressions || fx.gen <> None || fx.self_via <> None then None
  else match with_value, s.s with
  | Some (x, again), _ when x.ty <> TNone && Twin.weight x >= 2 ->
    let into = fresh fx "value" and finished = fresh fx "quick" in
    (match quick x ~into:(Some into) ~finished with
     | None -> None
     | Some first ->
       let value = { (Semantic.Context.new_var into x.ty) with cname_ = into } in
       let pre, c, k = lexpr_k fx sx x in
       let general = pre @ [ C.s (C.ExprS (C.Bin ("=", C.Id into, (if x.ty = TInt then as_int_k c k else c)))) ] @ (if raises_call x then [ check_stmt fx sx ] else []) in
       (* (where the quick way leaves, the local is in its root with no value yet) *)
       let empty = match x.ty with TAny | TInt | TFloat | TBool -> C.NoInit | t -> unset_value (cty t) in
       let start = with_src s.id
           [ C.s (C.Decl (cty x.ty, into, empty)); begun finished; first; C.s (C.If (C.Un ("!", C.Id finished), general, [])) ] in
       Some (start @ lstmt_ fx sx { s with s = again { x with e = Local value } }))
  (* (a call for what it does, where a loop makes it many times) *)
  | None, ExprStmt ({ e = Call ((Method _ | Builtin { bk = Dyn _; _ }), _, _); _ } as x) when sx.loop <> None && Twin.weight x >= 1 ->
    let finished = fresh fx "quick" in
    (match quick x ~into:None ~finished with
     | None -> None
     | Some first -> Some (with_src s.id [ begun finished; first; C.s (C.If (C.Un ("!", C.Id finished), lstmt_ fx sx s, [])) ]))
  | _ -> None

(* The test at the head of a loop's copy for ints within a bound (Opt.Bounds) *)
and bounds_test (c : expr) =
  match c.e with
  | And xs -> List.for_all bounds_test xs
  | Chain ([ { e = Int lo; _ }; { e = Local _; _ }; { e = Int hi; _ } ], [ LtE; LtE ]) -> Syntax.Ast.in_loop_copy c.loc && lo = Int64.neg hi
  | _ -> false

(* [part]: one of the assignments that a statement is made into, which has the declarations before it *)
and lstmt_ ?(part = false) fx sx (s : stmt) : C.stmt list =
  let src = Some s.id in
  let mark = with_src s.id in
  Shadow.note_makes fx.place.ranges s;
  let comment () = C.s (C.Comment (stmt_comment fx.src s.sloc)) in
  (* statements split into several get the Python line above them *)
  let split pre body =
    let out = mark (pre @ body) in
    let out = if pre <> [] then comment () :: out else out in
    if fx.gen <> None && List.exists (fun (x : C.stmt) -> match x.st with C.Decl _ -> true | _ -> false) pre
    then [ { C.st = C.Block out; src } ] else out
  in
  let decls_before = if part then [] else before_decls fx s in
  (* a str that grows in place (Eager.grow) given another value: not one that may grow *)
  let decls_before = match Eager.resets s with
    | Some room -> decls_before @ mark [ C.s (C.ExprS (C.Bin ("=", C.Id room, C.Id "0"))) ]
    | None -> decls_before in
  (* whether another thread reaches the lists the loop reads, asked once (Analysis.find_asks) *)
  let asks = match Hashtbl.find_opt An.asked s.id with
    | Some vs when fx.gen = None ->
      List.map (fun (v : var) ->
          let own = fresh fx (v.cname_ ^ "_own") in
          Hashtbl.replace fx.asked (s.id, v.vid) own;
          (* (of a list that others reach: where its elements are, which each read makes sure of) *)
          let ty, ask = match v.vty with TList _ -> ("snakehead::ListNote", "look") | _ -> ("const bool", "unshared") in
          C.s (C.Decl (ty, own, C.Eq (C.Call (C.Dot (C.Id (var_id v), ask), []))))) vs
    | _ -> [] in
  decls_before
  @ mark asks
  @ (match s.s with
     (* (Opt.Bounds: a loop written twice) *)
     | If (c, _, other) when bounds_test c ->
       [ C.s (C.Comment [ "ints within these bounds: the loop in 64 bits; " ^ (if other = [] then "what it leaves, or all, is the loop below" else "any other: the loop as written") ]) ]
     | _ -> [])
  @
  match s.s with
  | BaseInit (bm, xs, order) ->
    (* super().__init__(...): the base's init_ on self, where the call is (every class with an
       __init__ is made in two phases) *)
    let arr = Array.of_list xs in
    let copies = Semantic.Levels.callee_level (Method bm) = Heap in   (* (Lexpr_values.may_store) *)
    let pre, cs = seq_k ~copies fx sx (List.map (fun i -> (arr.(i), "", false)) order) in
    let by_param = Array.make (Array.length arr) (C.Id "", KNone) in
    List.iteri (fun k i -> by_param.(i) <- List.nth cs k) order;
    let given = given_args fx (List.map (fun p -> Some (Semantic.Field_ranges.meth_param bm p)) bm.msig.params) (List.combine xs (Array.to_list by_param)) in
    let call = C.Call (C.Id (cls_cpp (match fx.self_cls with Some c -> as_seen_from c bm.mcls | None -> bm.mcls) ^ "::init_"), List.map fst given) in
    (* the order root's __init__: the fields of the classes above it come first in the object's
       order of first assignments, in the order their __init__s assign them (Semantic.Unset) *)
    let above = match fx.self_cls with
      | Some k when Semantic.Unset.order_cap k > 0 -> (
        match Semantic.Unset.above_root_order k with
        | [] -> []
        | is -> [ C.s (C.ExprS (C.Call (C.Arrow (C.Id "this", "fields_order_.mark_each"),
                                        [ C.Braced (None, List.map (fun i -> C.Id (string_of_int i)) is) ]))) ])
      | _ -> [] in
    (* (the one @dataclass generates raises what its __post_init__ does) *)
    let raises = bm.mraises <> [] || (match Semantic.Effects.base_init_runs bm with Some r -> r.mraises <> [] | None -> false) in
    split pre (above @ C.s (C.ExprS call) :: (if raises then [ check_stmt fx sx ] else []))
  | Pass | SuperInit -> []
  | AugLocal (({ vmaybe = true; vglobal = Some md; _ } as v), _, _) when !init_of <> Some md && not !flag_tested ->
    (* a module variable the top may leave unassigned: its flag tested before the operand runs *)
    let test = require_stmt fx sx (Option.get (assigned_test fx v)) in
    flag_tested := true;
    let rest = Fun.protect ~finally:(fun () -> flag_tested := false) (fun () -> lstmt_ fx sx s) in
    split [ test ] rest
  | Assign (v, x) when v.boxed ->
    (* into the cell the function and its closures share *)
    let pre, cx = lexpr fx sx x in
    let cx = store_into v.vty (C.Id (var_id v)) cx in
    split pre (C.s (stores ~refs:(holds_references v.vty) (C.Arrow (C.Id (var_id v), "value")) cx) :: (if raises_call x then [ check_stmt fx sx ] else []))
  | Assign (v, x) when v.vglobal <> None ->
    (* a module variable, at namespace scope: a root of the collector, stored through the barrier
       (and T7's store entry: every thread can read it) *)
    let pre, cx = lexpr fx sx x in
    let cx = store_global_into v cx in
    split pre (C.s (stores_global (C.Id (var_id v)) cx) :: (if raises_call x then [ check_stmt fx sx ] else []))
  | Assign (v, x) when v.raw ->
    (* a local held as a std::int64_t (C9b): the value, proven 64-bit; a call that may raise is
       tested in its temporary before the store (Lexpr_calls.checked_call) *)
    let decl = (Hashtbl.find_opt fx.place.decisions v.vid = Some (An.Init s.id)) && fx.gen = None in
    let pre, c, k = lexpr_k fx sx x in
    let c = match Semantic.Ranges.local (Lazy.force fx.place.ranges) v with
      | Some i -> proven ~line:s.sloc.line i.range (to64 c k) (as_int_k c k)
      | None -> to64 c k in
    split pre [ (if decl then C.s (C.Decl (var_ty v, v.cname_, C.Eq c)) else C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), c)))) ]
  | AugLocal (v, op, x) when v.raw -> aug_machine fx sx s (C.Id (var_id v)) (mk (Local v) v.vty s.sloc) op x [] split
  | Assign (_, { e = Local w; _ }) when Eager.is_move s ->
    (* v = w that moves w's value (Eager): the assignment, then w reset to the small word 0, so
       that w's next assignment gives back nothing *)
    let main = Eager.without_move s (fun () -> lstmt_ fx sx s) in
    main @ [ C.s (C.ExprS (C.Bin ("=", C.Id (var_id w), C.Call (C.Id "snakehead::Int", [])))) ]
  | Assign (v, x) when Eager.exclusive v && not ((Hashtbl.find_opt fx.place.decisions v.vid = Some (An.Init s.id)) && fx.gen = None) ->
    (* an exclusive local assigned again: its old value given back after the new one is stored
       (Eager); the new one cannot raise (an operation of Eager.owned or a literal) *)
    (match x.e with
     | Arith (op, { e = Local v'; _ }, y) when v'.vid = v.vid && Eager.safe_op op ->
       (* v = v op y: as v op= y, the result built in v's cell where it fits (snakehead::own) *)
       let pre, c, k = lexpr_k fx sx y in
       let mask = if Eager.owned y && k = KInt then 3 else 1 in
       split pre [ C.s (C.ExprS (C.Bin ("=", C.Id (var_id v),
                                        C.Call (C.Id (Printf.sprintf "snakehead::own::%s<%d>" (Eager.own_fn op) mask),
                                                [ C.Id (var_id v); as_int_k c k ])))) ]
     | _ ->
       let pre, c, k = lexpr_k fx sx x in
       split pre [ C.s (C.ExprS (C.Call (C.Id "snakehead::replace", [ C.Id (var_id v); as_int_k c k ]))) ])
  | AugLocal (v, op, x) when Eager.exclusive v && not (Eager.safe_op op) ->
    (* v //= x, v %= x, v **= x, v <<= x, v >>= x of an exclusive local: as any local's, its old
       value given back after the new one is stored (not where the operation raised: v keeps it) *)
    let old = fresh fx "old" in
    let keep = C.s (C.Decl ("const snakehead::Int", old, C.Eq (C.Id (var_id v)))) in
    let give = C.s (C.ExprS (C.Call (C.Id "snakehead::drop", [ C.Id old; C.Id (var_id v) ]))) in
    aug fx sx s (C.Id (var_id v)) (mk (Local v) v.vty s.sloc) op x [] (fun pre main -> split (keep :: pre) (main @ [ give ]))
  | AugLocal (v, op, x) when Eager.exclusive v && not (aug_reorder (mk (Local v) v.vty s.sloc) x) ->
    (* v op= x of an exclusive local: v's old value given back, and x's where it is owned *)
    let pre, c, k = match x.e with
      | Call (c, args, order) when raises_call x ->
        (* a call that may raise: its result in a temporary, tested before v changes (as aug) *)
        let pre, cx = lcall fx sx ~top:true x c args order in
        let t = fresh_temp fx (callee_name c) in
        (pre @ [ C.s (C.Decl (cty x.ty, t, C.Eq cx)); check_stmt fx sx ], C.Id t, KInt)
      | _ -> lexpr_k fx sx x in
    let mask = if Eager.owned x && k = KInt then 3 else 1 in
    let value = C.Call (C.Id (Printf.sprintf "snakehead::own::%s<%d>" (Eager.own_fn op) mask), [ C.Id (var_id v); as_int_k c k ]) in
    split pre [ C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), value))) ]
  | Assign (v, x) when raises_call x && x.ty <> TNone && (sx.in_lambda || fx.gen <> None)
                      && not ((Hashtbl.find_opt fx.place.decisions v.vid = Some (An.Init s.id)) && fx.gen = None) ->
    (* a local that outlives a failure here (one a guard's body assigns, a generator's field):
       the call's result in a temporary, tested before the store, so that a failed call leaves
       the local as it was, as CPython does (Lexpr_calls.checked_call) *)
    let pre, cx = lexpr fx sx x in
    split pre [ C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), cx))) ]
  | (Assign (v, _) | AugLocal (v, _, _)) when Eager.room v <> None && Eager.appended s <> None ->
    (* the text of a str local, longer in place where nothing else holds it (Eager.grow) *)
    let _, xs = Option.get (Eager.appended s) in
    let pre, cs = seq fx sx (List.map (fun x -> (x, "", false)) xs) in
    let value = C.Call (C.Id "snakehead::own::append", C.Id (var_id v) :: C.Id (Option.get (Eager.room v)) :: cs) in
    split pre [ C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), value))) ]
  | Assign (v, x) ->
    let decl = (Hashtbl.find_opt fx.place.decisions v.vid = Some (An.Init s.id)) && fx.gen = None in
    let pre, init = lvalue_init fx sx x ~decl in
    let main =
      if decl then C.s (C.Decl ((match init with C.Eq (C.Braced (Some closure, _)) when By_type.is_local v -> closure | _ -> var_ty v), v.cname_, init))
      else match init with
        | C.Eq e -> C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), e)))
        | C.Brace xs -> C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), C.Braced (None, xs))))
        | C.NoInit -> C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), C.Call (C.Id (cty v.vty), []))))
    in
    split pre (main :: (if raises_call x then [ check_stmt fx sx ] else []))
  | SetField (obj, c, f, x) ->
    let pre, xs = seq_k fx sx [ (x, "", false); (obj, "", false) ] in
    let machine = Semantic.Field_ranges.range c f in
    let cx, co = (match (machine, List.nth xs 0) with
        | Some _, (cx, k) when Semantic.Field_ranges.is_counter c f && Semantic.Field_ranges.step_of x <> None
                               && Semantic.Field_ranges.needs_test (Semantic.Ranges.of_expr (Lazy.force fx.place.ranges) x) ->
          counted_value (c.cname ^ "." ^ f.fname) cx k
        | Some r, (cx, k) -> proven ~line:s.sloc.line r (to64 cx k) (as_int_k cx k)
        | None, x' -> fst (int_value fx.place x x')), fst (List.nth xs 1) in
    let references = machine = None && holds_references f.fty in
    let target = field_cpp ~write:true fx co obj f in
    (* the write barrier for a reference not in a member<T> (which shades by itself), and T7's
       store entry (snakehead::stored): the holder, an object's address or the field's *)
    let own = Semantic.Thread_types.own_field obj.ty f in
    let cx = if own || machine <> None then cx else if (not (is_member_field f.fty)) && barrier_needed f.fty cx then stored (stored_field_ty obj f) (field_holder obj co target) cx else cx in
    (* in an __init__, a field of self without a set bit: its first write stamps it in the
       object's order of first assignments, where the class keeps one (Semantic.Unset) *)
    let target = match (obj.e, fx.self_cls) with
      | Self, Some k when !in_init && (not k.value) && bit_field k f.fname = None -> (
        match Semantic.Unset.order_index k f.fname with
        | Some i -> C.Call (C.Id "snakehead::stamp_field", [ target; C.Arrow (co, "fields_order_"); C.Id (string_of_int i) ])
        | None -> target)
      | _ -> target in
    let holder = match field_holder obj co target with
      | C.Un ("&", _) -> None
      | h -> if references && rereadable h then Some h else None in
    let stored_after = match cx with
      (* (in optimised builds: the value is in no register over the call that shades it) *)
      | C.Call (C.Id fn, [ h; v ]) when !Semantic.Direct_fns.on && not (own || !Syntax.Threads.on || Syntax.Threads.atomic_fields () || Syntax.Threads.marked_stores ())
                                        && base_ty f.fty <> TInt && String.starts_with ~prefix:"snakehead::stored<" fn && (match target with C.Arrow _ -> true | _ -> false) ->
        let types = String.sub fn 18 (String.length fn - 18) in
        Some (C.ExprS (C.Call (C.Id ("snakehead::quick_store<" ^ types), [ h; target; v ])))
      | _ -> None in
    split pre [ C.s (match stored_after with
        | Some store -> store
        | None -> if own && references then stores_own f.fty target cx else if own then C.ExprS (C.Bin ("=", target, cx)) else stores ?holder ~refs:references target cx) ]
  | SetIndex (l, i, x) ->
    let pre, xks = seq_k fx sx [ (x, "", false); (l, "", false); (i, "", false) ] in
    let xs = List.map fst xks and ki = snd (List.nth xks 2) in
    let cv, cl, ci = (fst (int_value fx.place x (List.nth xks 0)), List.nth xs 1, List.nth xs 2) in
    (* a list's put(): CPython's message for a store out of range; a bytearray's checks the byte *)
    let store = match l.ty with
      | TList _ when Semantic.Effects.element_tested l -> require_stmt fx sx (put_at ?own:(asked fx l) cl ci cv)
      | TByteArray | TArray _ -> require_stmt fx sx (put_at cl ci cv)
      | _ -> C.s @@ match l.ty with
      | TList _ when asked fx l <> None -> set_asked_at (Option.get (asked fx l)) cl ci cv
      | TList _ when not (unchecked_index l i) -> set_at cl ci cv
      | TList _ -> set_unchecked_at l cl ci ki cv
      | _ ->
        let cv = shaded_store x.ty cv in
        C.ExprS (C.Bin ("=", C.Index (cl, ci), cv)) in
    split pre [ store ]
  (* a cache's count: the read, the addition and the store are one operation *)
  | AugLocal (v, Syntax.Ast.Add, _) when Syntax.Threads.atomic_fields () && v.vglobal <> None && Syntax.Memo.is_count v.vname ->
    split [] [ C.s (C.ExprS (C.Call (C.Id "snakehead::count_lookup", [ C.Id (var_id v) ]))) ]
  | AugLocal (v, op, x) when (Syntax.Threads.atomic_fields () && (v.vglobal <> None || v.boxed))
                             || (Syntax.Threads.marked_stores () && v.boxed && holds_references v.vty) ->
    (* one atomic read, the operation, one atomic store (T7: `n += 1` as a whole is not atomic) *)
    let target = if v.boxed then C.Arrow (C.Id (var_id v), "value") else C.Id (var_id v) in
    let read = if v.boxed then loaded target else loaded_var v target in
    let write cv =
      if v.boxed then stores ~refs:(holds_references v.vty) target (store_into v.vty (C.Id (var_id v)) cv) else stores_global target (store_global_into v cv) in
    aug fx sx s ~read ~write target (mk (Local v) v.vty s.sloc) op x [] split
  | AugLocal (v, op, x) when v.vglobal <> None && holds_references v.vty ->
    (* a module variable holding references: the new value goes through the barrier, as a store does *)
    let reshade = C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), stored_global v (C.Id (var_id v))))) in
    aug fx sx s (C.Id (var_id v)) (mk (Local v) v.vty s.sloc) op x [] (fun pre main -> split pre (main @ [ reshade ]))
  | AugLocal (v, op, x) when v.boxed && holds_references v.vty && new_object_aug v.vty ->
    (* a cell's new value through T7's store entry (a closure may share the cell) *)
    let target = C.Arrow (C.Id (var_id v), "value") in
    let write cv = C.ExprS (C.Bin ("=", target, stored v.vty (C.Id (var_id v)) cv)) in
    aug fx sx s ~write target (mk (Local v) v.vty s.sloc) op x [] split
  | AugLocal (v, op, x) ->
    aug fx sx s (if v.boxed then C.Arrow (C.Id (var_id v), "value") else C.Id (var_id v)) (mk (Local v) v.vty s.sloc) op x [] split
  | AugField (obj, c, f, op, x) when Semantic.Field_ranges.is_machine c f ->
    let target_h = mk (Field (obj, c, f)) f.fty s.sloc in
    let pre, co, ko = lexpr_k fx sx obj in
    let pre', co = if rereadable co then ([], co) else once fx obj ko co in
    let test = if Semantic.Effects.checked obj f then [ require_stmt fx sx (field_test co obj f) ] else [] in
    let atomic = Syntax.Threads.atomic_fields () && not (Semantic.Thread_types.own_field obj.ty f) in
    let target = if atomic then field_cpp ~write:true fx co obj f else field_cpp ~update:true fx co obj f in
    let read = if atomic then Some (field_read fx co obj f) else None in
    let write = if atomic then Some (stores target) else None in
    if Semantic.Field_ranges.is_counter c f then begin
      (* (a constant, added or taken away) *)
      let n = Option.get (Semantic.Types.const_big x) in
      let by = Syntax.Bigint.to_string (if op = Sub then Syntax.Bigint.neg n else n) in
      let value = C.Call (C.Id "snakehead::counted", [ Option.value read ~default:target; C.Id by; C.Id (Printf.sprintf "%S" (c.cname ^ "." ^ f.fname)) ]) in
      split (pre @ pre' @ test) [ C.s (match write with Some w -> w value | None -> C.ExprS (C.Bin ("=", target, value))) ]
    end else
    aug_machine fx sx ?read ?write s target target_h op x (pre @ pre' @ test) split
  | AugField (obj, c, f, op, x) ->
    let target_h = mk (Field (obj, c, f)) f.fty s.sloc in
    let pre, co, ko = lexpr_k fx sx obj in
    (* a target written as `t = t op v` names its object twice: evaluate it once *)
    let pre', co = if aug_twice op target_h x then once fx obj ko co else ([], co) in
    (* a field that may be unset: tested first (Lexpr_values.field_test), its object read again *)
    let pre', co, test =
      if not (Semantic.Effects.checked obj f) then (pre', co, [])
      else
        let pre'', co = if rereadable co then ([], co) else once fx obj ko co in
        (pre' @ pre'', co, [ require_stmt fx sx (field_test co obj f) ]) in
    (* a field some class gives a class default: read (the default where it is not set), then
       recorded as set (snakehead::touch_field) *)
    let own = Semantic.Thread_types.own_field obj.ty f in
    if not own && (Syntax.Threads.atomic_fields () || Syntax.Threads.marked_stores () && holds_references f.fty) && (match obj.ty with TClass c -> not c.value | _ -> true) then
      let target = field_cpp ~write:true fx co obj f in
      let write cv =
        stores ?holder:(if holds_references f.fty && rereadable co then Some co else None) ~refs:(holds_references f.fty) target (if (not (is_member_field f.fty)) && holds_references f.fty then stored (stored_field_ty obj f) co cv else cv) in
      aug fx sx s ~read:(field_read fx co obj f) ~write target target_h op x (pre @ pre' @ test) split
    else
    let target = field_cpp ~update:true fx co obj f in
    let write = if (not (is_member_field f.fty)) && holds_references f.fty && new_object_aug f.fty then
        Some (fun cv -> if own then stores_own f.fty target cv else C.ExprS (C.Bin ("=", target, stored (stored_field_ty obj f) (field_holder obj co target) cv)))
      else None in
    aug fx sx s ?write target target_h op x (pre @ pre' @ test) split
  | AugIndex (l, i, op, x) ->
    (* the target's type is the element's (a list element's `*=` is the list's own, in place),
       not the value's *)
    let elem = match l.ty with TList t -> t | TDict (_, v) -> v | TByteArray -> TInt | TArray t -> t | _ -> x.ty in
    let target_h = mk (Index (l, i)) elem s.sloc in
    let key = u64_key l i in
    let i = Option.value key ~default:i in
    let pre, xs = seq_k fx sx [ (l, "", false); (i, "", false) ] in
    let (cl, kl), (ci, ki) = (List.nth xs 0, List.nth xs 1) in
    (* a list's, a dict's and a bytearray's element is read, combined and stored back with
       set(), as CPython's getitem and setitem: they name the container and the index twice *)
    let by_value = key <> None || (match l.ty with TList _ | TDict _ | TByteArray | TArray _ -> true | _ -> false) in
    let pre', cl, ci =
      if by_value || aug_twice op target_h x then begin
        let p1, cl = once fx l kl cl in
        let p2, ci = once fx i ki ci in
        (p1 @ p2, cl, ci)
      end else ([], cl, ci)
    in
    (* d[k] op= v in one lookup (dict::update), where the combination runs no user code and
       raises nothing (an int's, a float's, a str's) and v is a name or a constant, so that
       evaluating it after the lookup is the same as before *)
    let one_lookup =
      let simple = match x.e with Int _ | Float _ | Bool _ | Str _ -> true | Local _ -> An.stable x | _ -> false in
      (* an object's own __hash__ and __eq__ run at each lookup, which the program may see *)
      let rec runs_code depth (t : ty) =
        match t with
        | TClass c ->
          depth = 0 || find_method c "__hash__" <> None || find_method c "__eq__" <> None
          || List.exists (fun (f : field) -> runs_code (depth - 1) f.fty) c.fields
        | TFrozenSet t | TOptional t -> runs_code depth t
        | TTuple ts | TUnion ts -> List.exists (runs_code depth) ts
        | _ -> false in
      let key_runs_code = match l.ty with TDict (k, _) -> runs_code 3 k | _ -> false in
      let name = match (l.ty, op) with
        | TDict (_, TInt), Syntax.Ast.Add | TDict (_, TFloat), Syntax.Ast.Add | TDict (_, TStr), Syntax.Ast.Add -> Some "add"
        | TDict (_, (TInt | TFloat)), Sub -> Some "sub"
        | TDict (_, (TInt | TFloat)), Mult -> Some "mul"
        | TDict (_, TInt), BitAnd -> Some "and"
        | TDict (_, TInt), BitOr -> Some "or"
        | TDict (_, TInt), BitXor -> Some "xor"
        | _ -> None in
      if name <> None && key = None && simple && equal_ty x.ty elem && not key_runs_code then name else None in
    let unchecked = (match l.ty with TList _ -> unchecked_index l i | _ -> false) in
    let pre_read, read =
      if Semantic.Effects.element_tested l then begin
        let pre_q, cl, ci = twice_for_miss fx sx l i cl ci ki ~u64:(key <> None) in
        let t = fresh_temp fx "item" in
        let before, tests = item_tests fx sx l cl ci ~u64:(key <> None) (C.Id t) (item_at fx l cl ci ki ~u64:(key <> None) (C.Id t)) in
        (pre_q @ before @ unfilled elem t :: tests, C.Id t)
      end else
      ([], match asked fx l with
        | Some own when not unchecked -> asked_at l own cl ci ki
        | _ -> if (match l.ty with TList _ | TByteArray -> true | _ -> false) then index_at l i cl ci ki else C.Index (cl, ci)) in
    begin match one_lookup with
    | Some f ->
      let pre_v, cx = lexpr fx sx x in
      split (pre @ pre' @ pre_v)
        (let update name = C.Call (C.Dot (cl, name), ([ ci; C.Id ("snakehead::aug_" ^ f ^ "{}"); cx ] @ match asked fx l with Some own -> [ asked_arg own ] | None -> [])) in
         match Option.bind (Semantic.Quiet.missing_item l) (fun c -> missed sx c (lazy (update "update_found"))) with
         | Some test -> [ test ]
         | None -> [ require_stmt fx sx (update "update") ])
    | None ->
    if by_value then begin
      let write v =
        if key <> None then C.s (C.ExprS (C.Call (C.Id "snakehead::setitem_u64", [ cl; ci; v ])))
        else if unchecked then C.s (set_unchecked_at l cl ci ki v)
        else match (asked fx l, l.ty) with
          | Some own, TDict _ -> C.s (C.ExprS (C.Call (C.Dot (cl, "set"), [ ci; v; asked_arg own ])))
          | None, TDict _ -> C.s (set_at cl ci v)
          | own, TList _ when Semantic.Effects.element_tested l -> require_stmt fx sx (put_at ?own cl ci v)
          | Some own, _ -> C.s (set_asked_at own cl ci v)
          | None, TList _ -> C.s (set_at cl ci v)
          | None, _ -> require_stmt fx sx (put_at cl ci v) in
      aug fx sx s ~read ~read_first:(pre_read <> []) ~write_stmt:write read target_h op x (pre @ pre' @ pre_read) split
    end else aug fx sx s read target_h op x (pre @ pre') split
    end
  | Unpack (vs, x) when Eager.is_parallel s && fx.gen = None
                       && List.for_all (fun (v : var) -> Hashtbl.find_opt fx.place.decisions v.vid <> Some (An.Init s.id)) vs ->
    (* a parallel assignment of exclusive locals (Eager): the items evaluated in order, then each
       target stored, its old value given back unless it moved to another target *)
    let xs = Option.get (Eager.parallel_items vs x) in
    let items = List.map (fun (x : expr) ->
        let t = fresh fx "item" in
        let pre, c, k = lexpr_k fx sx x in
        (t, pre @ [ C.s (C.Decl ("const snakehead::Int", t, C.Eq (as_int_k c k))) ])) xs in
    let stores = List.map2 (fun (v : var) (t, _) ->
        if Eager.moved_out vs xs v then C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), C.Id t)))
        else C.s (C.ExprS (C.Call (C.Id "snakehead::replace", [ C.Id (var_id v); C.Id t ])))) vs items in
    split (List.concat_map snd items) stores
  | Unpack (vs, { e = TupleLit xs; _ }) when Semantic.Cpp_shape.declares_apart ~generator:(fx.gen <> None) fx.place.decisions s vs xs ->
    List.concat (List.map2 (fun v x -> lstmt_ ~part:true fx sx { s with s = Assign (v, x) }) vs xs)
  | Unpack (vs, x) ->
    need_parts x.ty;
    let all_init = List.for_all (fun v -> Hashtbl.find_opt fx.place.decisions v.vid = Some (An.Init s.id)) vs && fx.gen = None in
    let pre, cx = match x.e with Call (c, a, o) -> lcall fx sx ~top:true x c a o | _ -> lexpr fx sx x in
    let check = if raises_call x then [ check_stmt fx sx ] else [] in
    if all_init then begin
      let names = "[" ^ String.concat ", " (List.map (fun v -> v.cname_) vs) ^ "]" in
      if wide_parts x.ty then
        let v = Shadow.fresh_held () in
        split pre (C.s (C.Decl (cty x.ty, v, C.Eq cx)) :: C.s (C.Decl ("auto&", names, C.Eq (C.Id v))) :: check)
      else split pre (C.s (C.Decl ("auto", names, C.Eq cx)) :: check)
    end
    else begin
      let t = fresh fx "values" in
      let n = List.length vs in
      let get k = if n = 2 then C.Dot (C.Id t, if k = 0 then "first" else "second")
        else C.Call (C.Id (Printf.sprintf "std::get<%d>" k), [ C.Id t ]) in
      (* its type spelled: in a generator the temporary becomes a field, and the shadow stack
         keeps it in a slot of its type (a tuple of Any is wider than an erased slot) *)
      let tt = cty x.ty in
      split (pre @ [ C.s (C.Decl (tt, t, C.Eq cx)) ] @ check)
        (List.mapi (fun k v ->
             if Hashtbl.find_opt fx.place.decisions v.vid = Some (An.Init s.id) && fx.gen = None
             then C.s (C.Decl (var_ty v, v.cname_, C.Eq (get k)))
             else if v.vglobal <> None && holds_references v.vty then
               C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), stored_global v (get k))))   (* a root: the barrier *)
             else C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), get k)))) vs)
    end
  | ExprStmt { e = Widen ({ e = Call _; _ } as x); _ } -> lstmt_ fx sx { s with s = ExprStmt x }   (* the value is not read *)
  | ExprStmt ({ e = Call (Builtin ({ info = { bcall = CMethod "set_slice"; _ } as i; _ } as b),
                         [ ({ ty = TList t; _ } as l); lo; hi;
                           { e = Call (Builtin { info = { bcall = CMethod "slice"; _ }; _ }, ({ ty = TList u; _ } as from) :: a :: z :: step, _); _ } ], _); _ } as x)
    when equal_ty t u && List.for_all still (l :: lo :: hi :: from :: a :: z :: step) ->
    (* xs[a:b] = ys[c:d:k]: without the list between *)
    let step = match step with [ k ] -> k | _ -> { x with e = Int 1L; ty = TInt } in
    let args = [ l; lo; hi; from; a; z; step ] in
    lstmt_ fx sx { s with s = ExprStmt { x with e = Call (Builtin { b with info = { i with bcall = CMethod "set_part" } }, args, List.init 7 Fun.id) } }
  | ExprStmt ({ e = Call (Builtin ({ info = { bcall = CMethod "set_slice"; _ } as i; _ } as b), [ ({ ty = TList t; _ } as l); lo; hi; from ], _); _ } as x)
    when equal_ty from.ty (TList t) && List.for_all still [ l; lo; hi ] && joined_parts from <> None ->
    (* xs[a:b] = ys[c:d] + zs[e:f]: without the lists between *)
    let args = l :: lo :: hi :: snd (Option.get (joined_parts from)) in
    lstmt_ fx sx { s with s = ExprStmt { x with e = Call (Builtin { b with info = { i with bcall = CMethod "set_parts" } }, args, List.init (List.length args) Fun.id) } }
  | ExprStmt x -> (
    match x.e with
    (* (a read alone does nothing, but where it raises UnboundLocalError) *)
    | Local { vglobal = None; vforward = None; vid; _ } when not (Hashtbl.mem Semantic.Defassign.maybe_unbound (vid, x.loc)) -> [ comment () ]
    | Call ((Func { extern = Some { cpp; reenters = true; _ }; _ } as callee), args, order) ->
      (* true: the script code it ran failed; the exception that left it is pending again
         (snakehead::reentry_failed) unless the host handed one on (snakehead_host_raise, SPEC.md
         5.2 B5), and goes on from this frame as after any call *)
      let pre, ce = lcall fx sx ~top:true x callee args order in
      comment () :: mark (pre @ [ C.s (C.Check (ce, C.s (C.ExprS (C.Call (C.Id "snakehead::reentry_failed", []))))); check_stmt fx sx ])
    | Call ((Builtin { bk = JobSubmit; _ } as callee), args, order) ->
      (* a job submitted and its Future not kept: the Future lets go of the job at once, so the job's
         heap is freed when it ends, with no collection (snakehead::drop_job) *)
      let pre, ce = lcall fx sx ~top:true x callee args order in
      split pre (C.s (C.ExprS (C.Call (C.Id "snakehead::drop_job", [ ce ])))
                 :: (if raises_call x then [ check_stmt fx sx ] else []))
    | Call (callee, args, order) ->
      let pre, ce = lcall fx sx ~top:true x callee args order in
      split pre (unread ce @ (if raises_call x then [ check_stmt fx sx ] else []))
    | CallValue (c, _, _) when Semantic.Effects.value_raises c.ty <> [] ->
      let pre, ce, _ = lcall_value fx sx x in
      split pre [ C.s (C.ExprS ce); check_stmt fx sx ]
    | Comp (b, _) ->
      (* a statement's value is not read: a comprehension's loops (or a print() that held its
         arguments before converting them) run for their effects only *)
      (match print_at_once (lblock fx sx b) with
       | [ { C.st = C.ExprS _; _ }; { C.st = C.Test _; _ } ] as one -> split [] one
       | several -> split several [])
    | _ -> (
      let pre, ce = lexpr fx sx x in
      match (pre, unread ce) with
      | [], [] -> [ comment () ]
      | _, rest -> split pre rest))
  | If ({ e = And xs; _ }, b, []) when fx.gen = None && not (List.exists static_true xs) ->
    (* where an operand after the first has statements before it (an element read, a call, each tested): an if in an
       if, not a bool that is set and tested again. (In a generator a yield of the body would jump past them.) *)
    let lowered = List.map (lexpr fx sx) xs in
    let cb = lblock fx sx b in
    let rec nested = function
      | [] -> cb
      | (pre, c) :: rest ->
        let rec joined c = function ([], d) :: rest -> joined (C.Bin ("&&", c, d)) rest | rest -> (c, rest) in
        let c, rest = joined c rest in
        pre @ [ C.s (C.If (c, nested rest, [])) ] in
    if List.for_all (fun (pre, _) -> pre = []) (List.tl lowered) then
      let pre, _ = List.hd lowered in
      split pre (List.filteri (fun i _ -> i >= List.length pre) (nested lowered))
    else comment () :: mark (nested lowered)
  | If (c, b, o) ->
    let pre, cc = lexpr fx sx c in
    let cb = lblock fx sx b and co = lblock fx sx o in
    split pre [ C.s (C.If (cc, cb, co)) ]
  | While (c, b) ->
    let lp = { break_flag = None; cont_flag = None } in
    let sx' = { sx with loop = Some lp; crossed = false } in
    let pre, cc = lexpr fx sx' c in
    let body = lblock fx sx' b in
    let body = loop_flags lp (polled fx sx' s body) in
    if pre = [] then mark [ C.s (C.While (cc, body)) ]
    else comment () :: mark [ C.s (C.While (C.Id "true", pre @ [ C.s (C.Check (C.Un ("!", cc), C.s C.Break)) ] @ body)) ]
  | ForRange (v, start, stop, step, b) -> lfor_range fx sx s v start stop step b
  | ForList (v, l, b) -> (
    let lp = { break_flag = None; cont_flag = None } in
    let sx' = { sx with loop = Some lp; crossed = false } in
    let pre, cl = lexpr fx sx l in
    let cl = match asked fx l with Some own -> C.Call (C.Dot (cl, "each_asked"), [ C.Id own ]) | None -> cl in
    (* for c in s: each str made as the loop comes to it, no list of them first (str::each_char). A generator
       keeps the list, whose iterator its next() resumes. *)
    let rec one_at_a_time = function
      | C.Lined (k, c) -> Option.map (fun c -> C.Lined (k, c)) (one_at_a_time c)
      | C.Call (C.Dot (s, "chars"), []) -> Some (C.Call (C.Dot (s, "each_char"), []))
      | _ -> None in
    let cl = match l.e with
      | Call (Builtin { bk = Runtime; info = { bcall = CMethod "chars"; _ }; _ }, [ { ty = TStr; _ } ], _) when fx.gen = None ->
        Option.value (one_at_a_time cl) ~default:cl
      | _ -> cl in
    (* a dict that may change meanwhile: the loop ends with the RuntimeError pending, tested after it *)
    let after = if Semantic.Effects.loop_may_change l b then [ check_stmt fx sx ] else [] in
    let header = Hashtbl.find_opt fx.place.decisions v.vid = Some (An.Header s.id) in
    if fx.gen <> None then begin
      (* the container and its iterator are fields: next() resumes inside the loop *)
      let seq = fresh fx (v.cname_ ^ "_seq") and it = fresh fx (v.cname_ ^ "_it") in
      let body = loop_flags lp (polled fx sx' s (lblock fx sx' b)) in
      (* d.keys(), d.values(), d.items(): the dict's view *)
      let t = match l.e with
        | Call (Builtin { bk = DictView view; _ }, [ d ], _) ->
          let dt = cty d.ty in
          Printf.sprintf (if has_type_var l.ty then "typename %s::template view<typename %s::%s>" else "%s::view<%s::%s>") dt dt
            (match view with "keys" -> "Key" | "values" -> "Value" | _ -> "Item")
        | Call (Builtin { bk = EnumAll en; _ }, _, _) -> Printf.sprintf "decltype(enum_members_(%s{}))" (enum_cpp en)
        | _ -> cty l.ty in
      split pre
        ([ C.s (C.Decl (t, seq, C.Eq cl));
          C.s (C.Decl ("snakehead::iterator_of<" ^ t ^ ">", it, C.Eq (C.Call (C.Dot (C.Id seq, "begin"), []))));
          C.s (C.While (C.Bin ("!=", C.Id it, C.Call (C.Dot (C.Id seq, "end"), [])),
                        C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), C.Un ("*", C.Id it))))
                        :: C.s (C.ExprS (C.Un ("++", C.Id it))) :: body)) ]
         @ after)
    end else
    (* `for k, v in ...`: the hidden loop variable unpacked first becomes a structured binding *)
    let unpacked = match b with
      | { s = Unpack (vs, { e = Local h; _ }); id; _ } :: rest
        when h.vid = v.vid && String.starts_with ~prefix:"$" v.vname && header   (* (`for t in ...: k, v = t` may read t again) *)
             && List.for_all (fun (x : var) -> Hashtbl.find_opt fx.place.decisions x.vid = Some (An.Init id)) vs ->
        Some (vs, rest)
      | _ -> None
    in
    match unpacked with
    | Some (vs, rest) ->
      need_parts v.vty;
      let body = loop_flags lp (polled fx sx' s (lblock fx sx' rest)) in
      let names = "[" ^ String.concat ", " (List.map (fun (x : var) -> x.cname_) vs) ^ "]" in
      let wide = wide_parts v.vty in
      (* (each value held beside the names: lines that do not read like the Python's) *)
      (if pre = [] && (wide || Shadow.enabled () && Shadow.holds_value body) then [ C.s (C.Comment [ List.hd (stmt_comment fx.src s.sloc) ]) ] else [])
      @ split pre (C.s (
        if wide then
          let t = Shadow.fresh_held () in
          C.ForEach (cty v.vty, t, cl, C.s (C.Decl ("auto&", names, C.Eq (C.Id t))) :: body)
        else C.ForEach ("auto", names, cl, body)) :: after)
    | None ->
      let body = loop_flags lp (polled fx sx' s (lblock fx sx' b)) in
      let elem_ty = match v.vty with
        | TClass c when c.value && not (Analysis.assigns_var b v) -> "const " ^ cls_cpp c ^ "&"
        | t -> cty t in
      if header then split pre (C.s (C.ForEach (elem_ty, v.cname_, cl, body)) :: after)
      else begin
        let it = fresh fx (v.cname_ ^ "_item") in
        split pre (C.s (C.ForEach (cty v.vty, it, cl, C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), C.Id it))) :: body)) :: after)
      end)
  | ForIter (v, g, b) when direct_gen g = None -> lfor_value fx sx s v g b
  | ForIter (v, g, b) when fx.gen <> None && has_yield b && gen_closes (iterated g) -> lgen_for_closing fx sx s v (snd (Option.get (direct_gen g))) b
  | ForIter (v, g0, b) ->
    let g = snd (Option.get (direct_gen g0)) in
    let lp = { break_flag = None; cont_flag = None } in
    let sx' = { sx with loop = Some lp; crossed = false } in
    let fn = iterated g in
    (* the generator object: creating it cannot raise (its next() can) *)
    let pre, cg = match g.e with Call (c, a, o) -> lcall fx sx ~top:true g c a o | _ -> lexpr fx sx g in
    let gv = fresh fx fn.name in
    let decl = C.s (C.Decl (gen_struct g ^ "*", gv, C.Eq cg)) in
    let loop sx'' = C.s (C.While (C.Call (C.Arrow (C.Id gv, hidden_cpp "next"), [ C.Id (var_id v) ]), loop_flags lp (polled fx sx'' s (lblock fx sx'' b)))) in
    if not (gen_closes fn) then begin
      let w = loop sx' in
      let after = after_raising fx sx fn.raises in
      split pre ([ decl; w ] @ after)
    end else begin
      (* CPython closes a generator when the loop lets go of it (break, return,
         an exception, a jump): a generator suspended inside a try then runs its
         finally. The loop runs in a guard whose finally closes it (a no-op once
         the generator has finished). *)
      let inner = { in_lambda = true; crossed = false; loop = Some lp; guard_depth = sx.guard_depth + 1; in_tail = false; miss = no_miss; clause = no_miss } in
      (* next() raising ends the loop: the test in the guard adds this frame's entry at the
         for's line; SNK_PASS after the guard passes on what the body raised *)
      let w = loop inner in
      let w_test = if fn.raises = [] then []
        else if fx.framed then [ C.s (C.Test (C.TCheck s.sloc.line)) ]
        else [ when_ raised (tb_entry fx s.sloc.line @ exit_stmt fx inner) ] in
      let has_return, _, _ = escapes b ~in_loop:true in
      let after =
        after_guard fx sx s
        @ (if has_return then (fx.need_returning <- true; [ when_ (C.Id fx.returning_name) (return_exit fx sx) ]) else [])
      in
      split pre
        ([ decl;
           C.s ~src:s.id (C.TryGuard (w :: w_test, [], None, Some [ C.s (C.ExprS (C.Call (C.Id "snakehead::close_generator", [ C.Id gv ]))) ])) ]
         @ after)
    end
  | Return x -> lreturn fx sx s x split
  | Break -> (
    match sx.loop with
    | Some lp when sx.crossed ->
      let f = match lp.break_flag with Some f -> f | None -> let f = fresh_plain fx "breaking" in lp.break_flag <- Some f; f in
      mark (C.s (C.ExprS (C.Bin ("=", C.Id f, C.Id "true"))) :: exit_stmt fx sx)
    | _ -> mark [ C.s C.Break ])
  | Continue -> (
    match sx.loop with
    | Some lp when sx.crossed ->
      let f = match lp.cont_flag with Some f -> f | None -> let f = fresh_plain fx "continuing" in lp.cont_flag <- Some f; f in
      mark (C.s (C.ExprS (C.Bin ("=", C.Id f, C.Id "true"))) :: exit_stmt fx sx)
    | _ -> mark [ C.s C.Continue ])
  | Raise (None, None) ->
    (* a bare raise outside a named clause: the exception being handled again (no traceback
       entry, as CPython adds none), or RuntimeError raised at this line (reraise() false) *)
    let reraise = C.Call (C.Id "snakehead::reraise", []) in
    let exit = if fx.framed then [ C.s (C.Test (C.TRequire (reraise, s.sloc.line))); C.s (C.Test C.TPass) ]
      else C.s (C.ExprS reraise) :: exit_stmt fx sx in
    comment () :: mark exit
  | Raise (Some x, None) when unseen_flag sx x <> None ->
    comment () :: mark (C.s (C.ExprS (C.Bin ("=", C.Id (Option.get (unseen_flag sx x)), C.Id "true"))) :: exit_stmt fx sx)
  | Raise (x, v) ->
    let pre, ce = match (x, v) with
      | Some x, _ -> lexpr fx sx x
      | None, Some v -> ([], C.Id (var_id v))
      | None, None -> assert false
    in
    (* raise X: SNK_RAISE, which adds this frame's traceback entry; a bare raise (x = None)
       re-raises what the clause took, whose traceback has this frame's entry already: SNK_PASS *)
    let raise_ = C.s (C.ExprS (C.Call (C.Id "snakehead::raise", [ ce ]))) in
    let exit = match x with
      | Some _ when not fx.framed -> (raise_ :: tb_entry fx s.sloc.line) @ exit_stmt fx sx
      | None when not fx.framed -> raise_ :: exit_stmt fx sx
      | Some _ -> [ C.s (C.Test (C.TRaise (ce, s.sloc.line))) ]
      | None -> [ raise_; C.s (C.Test C.TPass) ] in
    comment () :: mark (pre @ exit)
  | Yield (x, v) ->
    let pre, cx = if x.ty = TNone then ([], C.Id "snakehead::NoneType{}") else lexpr fx sx x in
    let g = Option.get fx.gen in
    g.next_state <- g.next_state + 1;
    let k = g.next_state in
    let body = [ C.s (C.ExprS (C.Bin ("=", C.Id "out", cx))); C.s (C.ExprS (C.Bin ("=", C.Id g.state_var, C.Id (string_of_int k))));
                 C.s (C.Return (Some (C.Id "true"))) ] in
    (* throw() and close() resume the generator with an exception pending *)
    let pending = [ { (check_stmt fx sx) with C.src = Some s.id } ] in
    (* what send() passed: the yield's value, an S, taken (the slot None again); where the
       target cannot hold None and next() or send(None) resumed it, TypeError (take_sent) *)
    let take = if not g.shared.sends then []
      else match v with
        | Some v ->
          let holds = holds_none v.vty in
          (* (one that lives elsewhere, stored as an assignment stores it) *)
          let elsewhere = v.boxed || v.vglobal <> None in
          let into = if elsewhere then fresh_plain fx "taken" else var_id v in
          let call = C.Call (C.Id (Printf.sprintf "snakehead::take_sent<%b>" holds),
                             [ C.Id into; C.Id "sent"; C.Id (c_string (ty_name v.vty)) ]) in
          let taken =
            if holds then [ C.s (C.ExprS call) ]
            else if fx.framed then [ C.s (C.Test (C.TRequire (call, s.sloc.line))) ]
            else [ when_ (C.Un ("!", call)) (tb_entry fx s.sloc.line @ exit_stmt fx sx) ] in
          if elsewhere then [ C.s (C.Block (C.s (C.Decl (cty v.vty, into, C.Brace [])) :: taken @ [ C.s (store_var v (C.Id into)) ])) ]
          else taken
        | None -> [ C.s (C.ExprS (C.Bin ("=", C.Id "sent", C.Call (C.Id "snakehead::none_value<decltype(sent)>", [])))) ] in
    comment () :: mark (pre @ body) @ [ C.s (C.Case (Printf.sprintf "case %d:;" k)) ] @ pending @ mark take
  | YieldFrom (x, v) -> ldelegate fx sx s x v ~what:"inner"
  | Await (x, v) when (match x.ty with TCoro _ -> true | _ -> false) -> ldelegate fx sx s x v ~what:"awaited"
  | Await (x, v) -> (
    (* a host awaitable: suspended on it (the task's wait) until it is ready, then its error
       raised or its result read *)
    let g = Option.get fx.gen in
    let pre, cx = lexpr fx sx x in
    let w = fresh fx "awaiting" in
    add_member fx g.shared.regions (C.MField (cty x.ty, w, C.Eq (C.Id "nullptr")));
    g.next_state <- g.next_state + 1;
    let k = g.next_state in
    let suspend = [ C.s (C.ExprS (C.Bin ("=", C.Id "out", C.Id w))); C.s (C.ExprS (C.Bin ("=", C.Id g.state_var, C.Id (string_of_int k))));
                    C.s (C.Return (Some (C.Id "true"))) ] in
    let result = match v with
      | Some v ->
        let r = C.Call (C.Arrow (C.Id w, "result"), []) in
        (* a str result is the host's text (std::string_view), copied into a snakehead::str *)
        let r = if v.vty = TStr then C.Call (C.Id "snakehead::str", [ r ]) else r in
        [ C.s (store_var v r) ]
      | None -> [] in
    comment ()
    :: mark (pre @ [ C.s (C.ExprS (C.Bin ("=", C.Id w, cx)));
                     C.s (C.If (C.Un ("!", C.Call (C.Arrow (C.Id w, "ready"), [])), suspend, [])) ])
    @ [ C.s (C.Case (Printf.sprintf "case %d:;" k)) ]
    @ mark ([ check_stmt fx sx; when_ (C.Call (C.Id "snakehead::await_failed", [ C.Id w ])) (exit_stmt fx sx) ] @ result))
  | Try (b, [ h ], [], []) when Semantic.Effects.idle_handler (Semantic.Effects.block_raises b) h -> split [] (lblock fx sx b)
  | Try (b, hs, o, f) when fx.gen <> None && List.exists has_yield (b :: o :: f :: List.map (fun h -> h.hbody) hs) ->
    lgen_try fx sx s b hs o f
  | Try _ -> lguard fx sx s
  | With (m, v, enter, exit_, b) when fx.gen <> None && has_yield b -> lgen_with fx sx s m v enter exit_ b
  | With _ -> lguard fx sx s

(* t op= x of a std::int64_t (C9b), a local or a field, whose result I2 proves 64-bit: in machine arithmetic where x
   is proven a machine integer too, else on snakehead::Int (x may pass 64 bits: h %= 10**30). // % << >> ** take
   snakehead::floordiv64 and the rest, or the form that raises where x may be zero or a negative count, tested into a
   temporary before the store. With -X assert-ranges, on snakehead::Int and checked against the range (snakehead::proven).
   [read], [write]: as aug's *)
and aug_machine fx sx ?read ?write (s : stmt) (target : C.expr) (target_h : expr) op (x : expr) pre_target split =
  let pre, c, k = lexpr_k fx sx x in
  let source = Option.value read ~default:target in
  let assign v = match write with Some w -> C.s (w v) | None -> C.s (C.ExprS (C.Bin ("=", target, v))) in
  let reorder = aug_reorder target_h x in
  let before, old =
    if reorder then
      let o = fresh fx "old" in
      (pre_target @ (C.s (C.Decl (raw_int (), o, C.Eq source)) :: pre), C.Id o)
    else (pre_target @ pre, source) in
  let range = match Semantic.Ranges.aug (Lazy.force fx.place.ranges) s with
    | Some r when !Syntax.Int_mode.assert_ranges && proven_bounds r <> None -> Some r
    | _ -> None in
  let checked v = Option.map (fun r -> proven ~line:s.sloc.line r target v) range in
  let exact = C.Call (C.Id "snakehead::Int", [ old ]) in
  match op with
  | Syntax.Ast.(FloorDiv | Mod | LShift | RShift | Pow) ->
    let c = proven_operand op x c in
    let name = match op with FloorDiv -> "floordiv" | Mod -> "mod" | LShift -> "lshift" | Pow -> "pow" | _ -> "rshift" in
    let machine = range = None && machine64 fx.place x in
    let f, args, ty =
      if machine then ("snakehead::" ^ name ^ "64", [ old; to64 c k ], raw_int ())
      else ("snakehead::" ^ (if op = Pow then "ipow" else name), [ exact; as_int_k c k ], "snakehead::Int") in
    let result r = match checked r with
      | Some v -> v
      | None -> if machine then r else C.Call (C.Dot (r, "value"), []) in
    if Semantic.Effects.arith_raises op target_h.ty (Some x) <> [] then
      let t = fresh_temp fx "r" in
      split before [ C.s (C.Decl (ty, t, C.Brace [])); require_stmt fx sx (C.Call (C.Id f, args @ [ C.Id t ])); assign (result (C.Id t)) ]
    else
      let value = match (machine, op, args) with
        | false, Mod, [ a; b ] -> C.Bin ("%", a, b)   (* Int's operator% *)
        | _ -> C.Call (C.Id f, args) in
      split before [ assign (result value) ]
  | _ ->
    let machine = k <> KInt || machine64 fx.place x in
    match checked (C.Bin (binop_text op, exact, as_int_k c k)) with
    | Some v -> split before [ assign v ]
    | None when machine && not reorder && write = None -> split before [ C.s (C.ExprS (C.Bin (binop_text op ^ "=", target, to64 c k))) ]
    | None when machine -> split before [ assign (C.Bin (binop_text op, old, to64 c k)) ]
    | None -> split before [ assign (C.Call (C.Dot (C.Bin (binop_text op, exact, c), "value"), [])) ]

(* x op= v, keeping Python's order: the target is read before the value is
   evaluated, which matters when the value writes the heap. *)
and aug fx sx ?read ?(read_first = false) ?write ?write_stmt (s : stmt) (target : C.expr) (target_h : expr) op (x : expr) pre_target split =
  let source = Option.value read ~default:target in
  (* the store of the new value: an assignment to the target, or a container's set() *)
  let write = match write with Some w -> Some (fun v -> C.s (w v)) | None -> write_stmt in
  let assign v = match write with Some w -> w v | None -> C.s (C.ExprS (C.Bin ("=", target, v))) in
  let pre_v, cx =
    match x.e with
    | Call (c, args, order) when raises_call x ->
      let pre, cx = lcall fx sx ~top:true x c args order in
      let t = fresh_temp fx (callee_name c) in
      (pre @ [ C.s (C.Decl (cty x.ty, t, C.Eq cx)); check_stmt fx sx ], C.Id t)
    | _ -> lexpr fx sx x
  in
  (* (a value evaluated in statements of its own, which may raise: an index out of range or a key
     that is missing raises before it) *)
  let reorder = (not read_first) && (aug_reorder target_h x
                || (pre_v <> [] && (match target_h.e with Index _ -> Semantic.Effects.expr_fails target_h | _ -> false))) in
  let float = target_h.ty = TFloat in
  let fixed = match target_h.ty with TFixed k when fixed_int_ty target_h.ty -> Some k | _ -> None in
  (* a shift's count is an int, of any size: past 64 bits it is past every width *)
  let cx =
    if fixed <> None && (op = Syntax.Ast.LShift || op = RShift) then
      C.Call (C.Dot (C.Call (C.Id "snakehead::Int", [ cx ]), if Semantic.Types.const_value x <> None then "value" else "clamped"), [])
    else cx in
  let cx = proven_operand op x cx in
  (* a set, list, dict or bytearray changes in place (an alias sees it: its operator op=); a frozenset or a
     tuple[T, ...] (a list no code changes) has no such operator: a new one is made and stored back,
     as CPython does *)
  let in_place =
    match (target_h.ty, op) with
    | (TSet _, (Syntax.Ast.BitOr | BitAnd | BitXor | Sub)) -> true
    | (TList _ | TByteArray | TArray _), (Add | Mult) -> true
    | TDict _, BitOr -> true
    | _ -> false in
  let frozen = (match target_h.ty with TFrozenSet _ | TTupleOf _ -> true | _ -> false) in
  (* (a text or a list, whose operator copies items and runs no code of the program's) *)
  let copied = (match target_h.ty with TStr | TList _ | TTupleOf _ | TBytes | TByteArray -> true | _ -> false) in
  let combine a b =
    match op with
    | _ when fixed <> None -> fixed_arith (Option.get fixed) op a b   (* wraps modulo the width *)
    | Syntax.Ast.FloorDiv when float -> C.Call (C.Id "snakehead::floordiv", [ a; b ])
    | Syntax.Ast.FloorDiv -> C.Call (C.Id "snakehead::floordiv", [ a; C.Call (C.Id "snakehead::Int", [ b ]) ])
    | Mod when float -> C.Call (C.Id "snakehead::mod", [ a; b ])
    | Mod -> C.Bin ("%", a, b)
    | Pow when float && Semantic.Effects.two x -> C.Call (C.Id "snakehead::fsquare", [ a ])
    | Pow when float -> C.Call (C.Id "snakehead::fpow", [ a; b ])
    | Pow -> C.Call (C.Id "snakehead::ipow", [ a; b ])
    | LShift -> C.Call (C.Id "snakehead::lshift", [ a; C.Call (C.Id "snakehead::Int", [ b ]) ])
    | RShift -> C.Call (C.Id "snakehead::rshift", [ a; C.Call (C.Id "snakehead::Int", [ b ]) ])
    | BitAnd | BitOr | BitXor when (match target_h.ty with TEnum _ -> true | _ -> false) ->
      C.Bin (binop_text op, a, b)   (* Flag values: the enum's own operators *)
    | BitAnd | BitOr | BitXor when target_h.ty = TBool -> C.Call (C.Id "bool", [ C.Bin (binop_text op, a, b) ])   (* b &= c of bools *)
    | BitAnd | BitOr | BitXor when target_h.ty = TInt -> C.Bin (binop_text op, a, C.Call (C.Id "snakehead::Int", [ b ]))
    | _ -> C.Bin (binop_text op, (if target_h.ty = TInt then int_operand a else if copied then copied_operand a else if holds_references target_h.ty then bulk_operand a else a), b)
  in
  let fused = List.mem op Syntax.Ast.[ Div; FloorDiv; Mod; Pow; LShift; RShift ] && Semantic.Effects.arith_raises op target_h.ty (Some x) <> [] in
  (* one that has no such form leaves its exception pending (Effects.result_tested): tested after it *)
  let left = not fused && Semantic.Effects.(arith_raises op target_h.ty (Some x) <> [] || result_tested (mk (Arith (op, target_h, x)) target_h.ty s.sloc)) in
  let after = if left then [ check_stmt fx sx ] else [] in
  if in_place then begin
    let update a = C.s (C.ExprS (C.Bin (binop_text op ^ "=", a, (if copied then copied_operand cx else bulk_operand cx)))) in
    (* a container's element is stored back after it changes in place, as CPython's
       __setitem__ follows __iadd__ *)
    if reorder || write <> None then begin
      (* CPython: old = t; v; old.__ior__(v); t = old: the target, read first, updated, and stored back
         (the value's evaluation may have rebound it) *)
      let old = fresh fx "old" in
      split (pre_target @ [ C.s (C.Decl (cty target_h.ty, old, C.Eq source)) ] @ pre_v)
        (* (a list that may not be changed has left its TypeError pending: nothing is stored) *)
        ([ update (C.Id old) ] @ (if after = [] && Semantic.Effects.changed_raises s <> [] then [ check_stmt fx sx ] else after) @ [ assign (C.Id old) ])
    end else split (pre_target @ pre_v) (update source :: after)
  end else
  (* target = c, c an operation that may raise (Effects.arith_raises): the runtime function that
     says whether it failed, into a temporary tested at once, then the store (as Lexpr.tested_arith) *)
  let store c =
    if left then begin
      let t = fresh_temp fx "r" in
      [ C.s (C.Decl (cty target_h.ty, t, C.Eq c)); check_stmt fx sx; assign (C.Id t) ]
    end
    else if not fused then [ assign c ]
    else
      let f, args = match c with
        | C.Call (C.Id f, args) -> (f, args)
        | C.Bin ("%", a, b) -> ("snakehead::mod", [ a; b ])
        | C.Bin ("/", a, b) -> ("snakehead::div", [ a; b ])
        | _ -> internal "line %d: an operation that may raise lowered as %s" s.sloc.line (Cppgen.Emit.expr c) in
      let t = fresh_temp fx "r" in
      [ C.s (C.Decl (cty target_h.ty, t, C.Brace [])); require_stmt fx sx (C.Call (C.Id f, args @ [ C.Id t ]));
        assign (C.Id t) ] in
  if reorder then begin
    let old = fresh fx "old" in
    split (pre_target @ [ C.s (C.Decl (cty target_h.ty, old, C.Eq source)) ] @ pre_v)
      (store (combine (C.Id old) cx))
  end else begin
    match op with
    | _ when fixed <> None -> split (pre_target @ pre_v) (store (combine source cx))
    | _ when read <> None -> split (pre_target @ pre_v) (store (combine source cx))
    | Syntax.Ast.Div when not (Semantic.Effects.nonzero x) ->
      split (pre_target @ pre_v) (store (C.Call (C.Id "snakehead::div", [ source; cx ])))
    | Syntax.Ast.Add | Sub | Mult | Div when not (op = Div && target_h.ty = TInt) && not frozen && write = None && not left ->
      split (pre_target @ pre_v) [ C.s (C.ExprS (C.Bin (binop_text op ^ "=", target, if target_h.ty = TInt then int_operand cx else cx))) ]
    | _ -> split (pre_target @ pre_v) (store (combine source cx))
  end

and lblock fx sx (b : stmt list) = match b with
  | [] -> []
  | { s = Assign (_, { e = ListLit []; _ }); _ } :: _ when listed_first b <> None ->
    let made, rest = Option.get (listed_first b) in
    lblock fx sx made @ lblock fx sx rest
  | ({ s = Assign (v, { e = ListLit []; _ }); _ } as made) :: loop :: _ when walked v loop <> None ->
    let xs = Option.get (walked v loop) in
    let n = v.cname_ in
    let roomy ty = match lexpr fx sx xs with
      | [], c -> Some (C.Call (C.Id (ty ^ "::with_room"), [ C.Call (C.Id (if xs.ty = TAny then "snakehead::dyn::room_of" else "snakehead::room_of"), [ c ]) ]))
      | _ -> None in
    let code = List.map (fun (s : C.stmt) -> match s.C.st with
        | C.Decl (ty, m, (C.NoInit | C.Eq _)) when m = n -> (match roomy ty with Some c -> { s with C.st = C.Decl (ty, m, C.Eq c) } | None -> s)
        | C.ExprS (C.Bin ("=", C.Id m, C.Call _)) when m = n -> (match roomy (cty v.vty) with Some c -> { s with C.st = C.ExprS (C.Bin ("=", C.Id m, c)) } | None -> s)
        | _ -> s) (lstmt fx sx made) in
    code @ lblock fx sx (List.tl b)
  | s :: rest -> let code = lstmt fx sx s in code @ lblock fx sx rest

(* Whether a loop's body is small enough to be written twice, for a 64-bit counter and for a
   RangeLoop: in dynamic code, where the bounds of a range() are rarely proven, any other has the
   RangeLoop alone, whose step costs two or three instructions more *)
and dynamic_module fx = Hashtbl.mem Semantic.Types.dynamic_mods fx.m.mod_name
and small_body (b : stmt list) =
  let n = ref 0 in
  let count (s : stmt) =
    (match s.s with While _ | ForRange _ | ForList _ | ForIter _ | Try _ | With _ -> n := !n + 1000 | _ -> ());
    List.iter (iter_expr (fun _ -> incr n)) (stmt_exprs s) in
  List.iter (iter_stmt count) b;
  !n <= 24

and lfor_range fx sx (s : stmt) v start stop step b =
  let lp = { break_flag = None; cont_flag = None } in
  let sx' = { sx with loop = Some lp; crossed = false } in
  let raw = Hashtbl.mem fx.place.raw_loops s.id in
  (* A polling loop with no break, outside a generator's machine, is strip-mined (SPEC.md 4.6,
     COMPILER.md "Interrupt checks"): an outer loop with the safe point runs blocks of at most
     snakehead::poll_block_steps steps, each an inner loop without one, which the C++ compiler
     may unroll, vectorise or fold as it would the loop without a check. A break would have to
     leave both loops; a generator would keep the block's end across a yield as a field. *)
  let strip =
    Semantic.Effects.polls s && fx.gen = None && fx.framed
    && (let _, brk, _ = escapes b ~in_loop:false in not brk) in
  (* the indexes proven in range were found by Semantic.Relations (unchecked_index) *)
  let make_body () = loop_flags lp (if strip then lblock fx sx' b else polled fx sx' s (lblock fx sx' b)) in
  (* in the copy of an outer loop for values past 64 bits (in_cold_copy) a loop that would have two
     copies has that one only, so that nested loops do not double the code at each level *)
  let outer_cold = !in_cold_copy in
  let cold_copy = outer_cold || (dynamic_module fx && not (small_body b)) in
  let body = if cold_copy then lazy (make_body ()) else Lazy.from_val (make_body ()) in
  (* reversed(range(a, z, k)) (Check: start RangeLast (a, z, k), stop a - k, step -k): counted
     down by its number of values, taken on 64 unsigned bits, so that a range at either end of
     the 64-bit span runs exactly as CPython's (its exclusive bound a - k would wrap); the stop
     expression is only the range proofs' (An.counter_bounds). One whose bounds are not proven
     64-bit may pass 64 bits when it starts ([past], a bool): a counter that is the variable
     itself then has its RangeLoop beside it (below), any other is a RangeLoop from the last
     value down to that stop *)
  let reversed, may_pass = match start.e with
    | Call (Builtin { bk = RangeLast; _ }, [ a; z; k ], _) ->
      let proven = Semantic.Cpp_shape.reversed_64 fx.place.ranges a z in
      if proven || (raw && fx.gen = None) then (Some (a, z, k), not proven) else (None, false)
    | _ -> (None, false) in
  let past = lazy (fresh fx (v.cname_ ^ "_past")) in
  let reversed_args = ref [] in
  let left = match reversed with Some _ -> Some (fresh fx (v.cname_ ^ "_left")) | None -> None in
  let pre_a, ca, ka =
    match (reversed, left) with
    | Some (a, z, k), Some left ->
      let pre, xs = seq_k fx sx [ (a, "", false); (z, "", false); (k, "", false) ] in
      let decls, args = List.split (List.map2 (fun (c, kc) suffix ->
          let t = fresh fx (v.cname_ ^ suffix) in
          let c = if kc = KInt then c else C.Call (C.Id "snakehead::Int", [ c ]) in
          (C.s (C.Decl ("snakehead::Int", t, C.Eq c)), C.Id t)) xs [ "_from"; "_to"; "_by" ]) in
      reversed_args := args;
      let count = C.s (C.Decl ("std::uint64_t", left, C.Eq (C.Call (C.Id "snakehead::range_count", args)))) in
      (pre @ decls
       @ (if may_pass then [ C.s (C.Decl ("const bool", Lazy.force past, C.Eq (C.Call (C.Id "snakehead::range_past", args)))) ] else [ count ]),
       C.Call (C.Id "snakehead::range_last", args), KInt)
    | _ -> lexpr_k fx sx start in
  (* with big integers, an int bound may be past 64 bits: both are read once, in Python's order,
     and given to the counter by snakehead::range_bounds, which counts a range past 64 bits from
     a base, or, for a counter that is the variable itself, cuts it at the 64-bit edge with a
     flag the loop's condition raises on there (snakehead::range_cut) *)
  let pre_b, cb, kb = if reversed <> None then ([], C.Id "0", KLit) else lexpr_k fx sx stop in
  (* a bound that is an Int and is proven small (a len(), a sum of some) is read as the machine integer it is: one loop *)
  let read_small (x : expr) c k =
    if k = KInt && Semantic.Ranges.in_small (Semantic.Ranges.of_expr (Lazy.force fx.place.ranges) x) then (C.Call (C.Dot (c, "value"), []), KRaw) else (c, k) in
  let ca, ka = if reversed = None && !Syntax.Int_mode.bigint then read_small start ca ka else (ca, ka) in
  let cb, kb = if reversed = None && !Syntax.Int_mode.bigint then read_small stop cb kb else (cb, kb) in
  let cut_name = lazy (fresh fx (v.cname_ ^ "_cut")) in
  let big_bounds = !Syntax.Int_mode.bigint && reversed = None && (ka = KInt || kb = KInt) in
  (* a counter that is not the variable itself, with such a bound: a snakehead::RangeLoop
     (integers.md section 8), whose counter is a machine integer while the values are small and
     whose cold path goes on with big integers, the body written once *)
  let range_loop = if big_bounds && not raw then Some (fresh fx (v.cname_ ^ "_range")) else None in
  (* the bounds' temporaries, for a raw counter's RangeLoop where it is cut (below) *)
  let bound_names = ref None in
  (* the rounds that are of small ints alone, by a loop of their own before it (Quick) *)
  let quick_copy ?machine from upto =
    let header = raw || Hashtbl.find_opt fx.place.decisions v.vid = Some (An.Header s.id) in
    if not (strip && header && step = 1L) then []
    else
      let outer (x : expr) = match lexpr_k fx sx x with [], c, k -> (c, k = KRaw) | _ -> raise Quick.No in
      let ids = List.map (fun (s : stmt) -> s.id) b in
      let inside (v : var) = match Hashtbl.find_opt fx.place.decisions v.vid with Some (An.Init i) -> List.mem i ids | _ -> false in
      Option.value (Quick.copy fx ~outer ~inside ?machine s v ~from ~upto b) ~default:[] in
  let pre_a, ca, ka, pre_b, cb, kb, bounds =
    if not big_bounds then begin
      let from = fresh fx (v.cname_ ^ "_from") and upto = fresh fx (v.cname_ ^ "_to") in
      match if fx.gen <> None || reversed <> None || ka = KInt || kb = KInt then [] else quick_copy ~machine:true from upto with
      | [] -> (pre_a, ca, ka, pre_b, cb, kb, false)
      | code ->
        (pre_a @ [ C.s (C.Decl ("std::int64_t", from, C.Eq ca)) ] @ pre_b @ [ C.s (C.Decl ("const std::int64_t", upto, C.Eq cb)) ] @ code,
         C.Id from, KRaw, [], C.Id upto, KRaw, false)
    end
    else begin
      let from = fresh fx (v.cname_ ^ "_from") and upto = fresh fx (v.cname_ ^ "_to") in
      bound_names := Some (from, upto);
      let lo = fresh fx (v.cname_ ^ "_a") and hi = fresh fx (v.cname_ ^ "_b") in
      let as_int c k = if k = KInt then c else C.Call (C.Id "snakehead::Int", [ c ]) in
      (* a raw counter (the variable itself, a RangeLoop otherwise): cut at the 64-bit edge,
         with a flag its loop's condition raises on there *)
      let base_decl, base_args =
        if range_loop <> None then ([], [])
        else ([ C.s (C.Decl ("bool", Lazy.force cut_name, C.Eq (C.Id "false"))) ], [ C.Id "nullptr"; C.Un ("&", C.Id (Lazy.force cut_name)) ]) in
      (* the start is evaluated first: held while the stop is *)
      let bounds_decls = match range_loop with
        | Some rl ->
          [ C.s (C.Decl (Printf.sprintf "snakehead::RangeLoop<%b>" (Int64.compare step 0L > 0), rl,
                         C.Eq (C.Call (C.Id (Printf.sprintf "snakehead::RangeLoop<%b>" (Int64.compare step 0L > 0)),
                                       [ C.Id from; C.Id upto; C.Id (int_literal step) ])))) ]
        | None ->
          [ C.s (C.Decl (raw_int (), lo, C.Eq (C.Id "0")));
            C.s (C.Decl (raw_int (), hi, C.Eq (C.Id "0"))) ] @ base_decl
          @ [ C.s (C.ExprS (C.Call (C.Id "snakehead::range_bounds", [ C.Id from; C.Id upto; C.Id (int_literal step); C.Id lo; C.Id hi ] @ base_args))) ] in
      (pre_a @ [ C.s (C.Decl ("snakehead::Int", from, C.Eq (as_int ca ka))) ] @ pre_b
       @ [ C.s (C.Decl ("snakehead::Int", upto, C.Eq (as_int cb kb))) ] @ quick_copy from upto @ bounds_decls,
       C.Id lo, KRaw, [], C.Id hi, KRaw, true)
    end in
  (* the counter is a std::int64_t: a snakehead::Int start gives its value (no implicit conversion back) *)
  let ca = if ka = KInt then C.Call (C.Dot (ca, "value"), []) else ca in
  let stop_pre, ca, cb =
    if reversed <> None || bounds || An.stop_is_stable stop b then ([], ca, cb)
    else begin
      (* in a generator these temporaries become fields *)
      (* the stop is evaluated once, before the loop; so is the start, which Python evaluates first *)
      let start_pre, ca =
        if An.stable start then ([], ca)
        else begin
          let t = fresh fx (v.cname_ ^ "_start") in
          ([ C.s (C.Decl (raw_int (), t, C.Eq ca)) ], C.Id t)
        end
      in
      let t = fresh fx (v.cname_ ^ "_stop") in
      (start_pre @ [ C.s (C.Decl (temp_ty stop kb, t, C.Eq cb)) ], ca, C.Id t)
    end
  in
  let e = Cppgen.Emit.expr in
  let cmp = if step > 0L then "<" else ">" in
  (* a step other than 1 or -1 could carry the counter past the 64-bit range when
     the stop is near it, where int arithmetic would wrap (SPEC.md 3.3) and the loop go on:
     plain `i += step` where the stop is known to be far from it (a constant, a length),
     elsewhere snakehead::range_step, which gives the stop where the step would reach or
     pass it (CPython's range ends there) *)
  let far =
    match (stop.e, Semantic.Types.const_value stop) with
    | _, Some v -> if step > 0L then Int64.compare v (Int64.sub (Syntax.Int_mode.max_value ()) step) <= 0 else Int64.compare v (Int64.sub (Syntax.Int_mode.min_value ()) step) >= 0
    (* a length is in [0, 2**62): a counter below it plus a step below 2**62 fits, and a counter
       above it (> 0) plus a negative step fits too *)
    | Call (Builtin { bk = Len; _ }, _, _), _ -> Int64.compare step 0L < 0 || (Int64.compare step (Int64.shift_left 1L 62) < 0 && not (Syntax.Int_mode.narrow ()))
    (* `len(b) - 3`: by its range *)
    | _ -> Semantic.Cpp_shape.stop_far fx.place.ranges stop step
  in
  let incr ?(stop = cb) n =
    let lit v = C.Id (int_literal v) in
    if step = 1L then C.Post ("++", C.Id n)
    else if step = -1L then C.Post ("--", C.Id n)
    else if far then C.Bin ("+=", C.Id n, lit step)
    else C.Bin ("=", C.Id n, C.Call (C.Id "snakehead::range_step", [ C.Id n; lit step; stop ]))
  in
  (* the loop's end: past a cut stop (a raw counter's range past 64 bits), the OverflowError, tested after it *)
  let cond n =
    if raw && bounds && fx.gen <> None then C.Bin ("||", C.Bin (cmp, C.Id n, cb), C.Call (C.Id "snakehead::range_cut", [ C.Id (Lazy.force cut_name) ]))
    else C.Bin (cmp, C.Id n, cb) in
  let head ~ty n =
    match left with
    | Some left ->
      { C.ftype = ty; fvar = n; fstart = ca; fcond = C.Bin ("!=", C.Post ("--", C.Id left), C.Id "0");
        fstep = C.Bin ("=", C.Id n, C.Call (C.Id "snakehead::range_next", [ C.Id n; C.Id (int_literal step) ])) }
    | None -> { C.ftype = ty; fvar = n; fstart = ca; fcond = cond n; fstep = incr n } in
  (* the loop, strip-mined where [strip]: the outer loop polls and takes the next block (the
     steps left, at most poll_block_steps, counted down on the trip count where it is counted;
     elsewhere the block's last value, which snakehead::range_block_end finds without overflow);
     the inner loop runs it *)
  let loop ~ty n inner =
    if not strip then C.s (C.For (head ~ty n, inner))
    else begin
      uses_tests := true;
      let sp = { (C.s (C.Test (C.TSafepoint s.sloc.line))) with C.src = Some s.id } in
      let none = C.Id "" in
      match left with
      | Some left ->
        let blk = fresh fx (n ^ "_block") in
        C.s (C.For ({ C.ftype = ty; fvar = n; fstart = ca; fcond = C.Bin ("!=", C.Id left, C.Id "0"); fstep = none },
                    [ sp;
                      C.s (C.Decl ("std::uint64_t", blk, C.Eq (C.Call (C.Id "snakehead::range_block_steps", [ C.Id left ]))));
                      C.s (C.ExprS (C.Bin ("-=", C.Id left, C.Id blk)));
                      C.s (C.For ({ C.ftype = None; fvar = ""; fstart = none; fcond = C.Bin ("!=", C.Post ("--", C.Id blk), C.Id "0");
                                    fstep = C.Bin ("=", C.Id n, C.Call (C.Id "snakehead::range_next", [ C.Id n; C.Id (int_literal step) ])) },
                                  inner)) ]))
      | None ->
        let e = fresh fx (n ^ "_end") in
        let stop64 = if kb = KInt then C.Call (C.Dot (cb, "value"), []) else cb in
        C.s (C.For ({ C.ftype = ty; fvar = n; fstart = ca; fcond = cond n; fstep = none },
                    [ sp;
                      C.s (C.Decl ("const " ^ raw_int (), e,
                                   C.Eq (C.Call (C.Id "snakehead::range_block_end", [ C.Id n; stop64; C.Id (int_literal step) ]))));
                      C.s (C.For ({ C.ftype = None; fvar = ""; fstart = none; fcond = C.Bin (cmp, C.Id n, C.Id e); fstep = incr ~stop:(C.Id e) n },
                                  inner)) ]))
    end in
  need "cstdint";
  if raw then begin
    let ty = if fx.gen <> None then None else Some (raw_int ()) in   (* a generator's counter is a field *)
    let fast () =
      let out = stop_pre @ [ loop ~ty v.cname_ (Lazy.force body) ] @ (if bounds && fx.gen <> None then [ check_stmt fx sx ] else []) in
      match left with
      | Some left when may_pass ->
        C.s (C.Decl ("std::uint64_t", left, C.Eq (C.Call (C.Id "snakehead::range_count", !reversed_args)))) :: out
      | _ -> out in
    (* a stop or a start past 64 bits when the loop starts (the cut flag; outside a generator):
       the loop is a snakehead::RangeLoop over the same bounds, its body lowered again with the
       variable an int of its own (a std::int64_t cannot hold the values) *)
    let other = match (!bound_names, !reversed_args) with
      | Some (from, upto), _ when bounds && fx.gen = None -> Some (C.Id (Lazy.force cut_name), C.Id from, C.Id upto)
      | _, [ from; upto; by ] when may_pass ->
        Some (C.Id (Lazy.force past), C.Call (C.Id "snakehead::range_last", [ from; upto; by ]), C.Bin ("-", from, by))
      | _ -> None in
    let out = match other with
      | Some (when_past, from, upto) ->
        let out = if cold_copy then [] else fast () in
        let rl = fresh fx (v.cname_ ^ "_range") and big = fresh fx (v.cname_ ^ "_big") in
        let saved = v.cname_ in
        let body2 =
          v.raw <- false;
          Semantic.Settled.forget ();   (* (an operation of v may be tested now) *)
          v.cname_ <- big;
          in_cold_copy := outer_cold || not cold_copy;
          Fun.protect ~finally:(fun () -> v.raw <- true; Semantic.Settled.forget (); v.cname_ <- saved; in_cold_copy := outer_cold) (fun () ->
              let lp2 = { break_flag = None; cont_flag = None } in
              let sx2 = { sx with loop = Some lp2; crossed = false } in
              loop_flags lp2 (if strip then lblock fx sx2 b else polled fx sx2 s (lblock fx sx2 b))) in
        let poll = if strip then begin
            uses_tests := true;
            [ { (C.s (C.Test (C.TSafepoint s.sloc.line))) with C.src = Some s.id } ]
          end else [] in
        let up = Int64.compare step 0L > 0 in
        let ty = Printf.sprintf "snakehead::RangeLoop<%b>" up in
        let cold =
          [ C.s (C.Decl (ty, rl, C.Eq (C.Call (C.Id ty, [ from; upto; C.Id (int_literal step) ]))));
            C.s (C.Decl ("snakehead::Int", big, C.NoInit));
            C.s (C.For ({ C.ftype = None; fvar = ""; fstart = C.Id ""; fcond = C.Call (C.Dot (C.Id rl, "next"), [ C.Id big ]); fstep = C.Id "" },
                        poll @ body2)) ] in
        if cold_copy then [ C.s (C.Block cold) ] else [ C.s (C.If (when_past, cold, out)) ]
      | None -> fast () in
    let pre = pre_a @ pre_b in
    (if pre <> [] || stop_pre <> [] then C.s (C.Comment (stmt_comment fx.src s.sloc)) :: [] else [])
    @ with_src s.id (pre @ out)
  end else if range_loop <> None then begin
    (* while (r.next(i)) { body }: the variable set by next(); one declared in the loop's header
       is declared in a block of its own around it *)
    let rl = Option.get range_loop in
    let header = Hashtbl.find_opt fx.place.decisions v.vid = Some (An.Header s.id) && fx.gen = None in
    let target = if header then C.Id v.cname_ else C.Id (var_id v) in
    let poll = if strip then begin
        uses_tests := true;
        [ { (C.s (C.Test (C.TSafepoint s.sloc.line))) with C.src = Some s.id } ]
      end else [] in
    let none = C.Id "" in
    let loop = C.s (C.For ({ C.ftype = None; fvar = ""; fstart = none; fcond = C.Call (C.Dot (C.Id rl, "next"), [ target ]); fstep = none },
                           poll @ Lazy.force body)) in
    with_src s.id
      (pre_a @ pre_b @ stop_pre
       @ (if header then [ C.s (C.Block [ C.s (C.Decl ("snakehead::Int", v.cname_, C.NoInit)); loop ]) ] else [ loop ]))
  end else begin
    let counter = fresh fx (v.cname_ ^ "_i") in
    let value = C.Id counter in
    let set =
      if Hashtbl.find_opt fx.place.decisions v.vid = Some (An.Header s.id) && fx.gen = None
      then C.s (C.Decl ("snakehead::Int", v.cname_, C.Eq value))
      else C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), value)))
    in
    (* a generator's counter is a field (declared here, hoisted) *)
    let counter_decl, ty =
      if fx.gen <> None then ([ C.s (C.Decl (raw_int (), counter, C.NoInit)) ], None) else ([], Some (raw_int ())) in
    with_src s.id
      (pre_a @ pre_b @ stop_pre @ counter_decl @ [ loop ~ty counter (set :: Lazy.force body) ])
  end

and lreturn fx sx (s : stmt) (x : expr option) split =
  match (fx.gen, x) with
  | Some _, Some v ->
    (* a generator's return value (yield from, await read it): kept in `returned` *)
    let pre, cv = lexpr fx sx v in
    split (pre @ [ C.s (C.ExprS (C.Bin ("=", C.Id "returned", cv))) ]) [] @ lreturn fx sx s None split
  | _ ->
  match fx.gen with
  | Some g when not sx.in_lambda ->
    if g.top then gen_finish (Some s.id)
    else begin
      (* in a region's body: the code after the region acts on the flag *)
      fx.need_returning <- true;
      List.map (fun (x : C.stmt) -> { x with C.src = Some s.id })
        (C.s (C.ExprS (C.Bin ("=", C.Id fx.returning_name, C.Id "true"))) :: exit_stmt fx sx)
    end
  | _ ->
  if not sx.in_lambda then begin
    match x with
    | None -> [ C.s ~src:s.id (C.Return (if fx.is_exit then Some (C.Id "false") else None)) ]
    (* None read from where it is held (d[k] of a dict[str, None]): no value of the function's *)
    | Some ({ e = Index _ | Local _ | Field _ | IfExp _ | Const _; _ } as x) when x.ty = TNone && fx.ret = TNone && not fx.is_exit ->
      let pre, c = lexpr fx sx x in
      split (pre @ [ C.s (C.ExprS (C.Call (C.Id "static_cast<void>", [ c ]))) ]) [] @ lreturn fx sx s None split
    | Some x ->
      let pre, init =
        match x.e with
        | _ when fx.machine_ret <> None ->
          let pre, c, k = lexpr_k fx sx x in
          (pre, machine_arg fx (Option.get fx.machine_ret) (x, (c, k)))
        | Call (Ctor (c, _), _, _) when c.value -> (
          let pre, i = lvalue_init fx sx x ~decl:true in
          match i with C.Brace xs -> (pre, C.Braced (None, xs)) | C.Eq e -> (pre, e) | C.NoInit -> (pre, C.Id ""))
        | TupleLit _ -> (
          let pre, e = lexpr fx sx x in
          match e with C.Braced (_, xs) -> (pre, C.Braced (None, xs)) | e -> (pre, e))
        (* a returned call that can raise is tested too: the test adds this frame's traceback
           entry, at the line of the call (C1 part 4) *)
        | Call (c, a, o) when fx.framed && raises_call x && x.ty <> TNone && not (reenters c) -> lcall fx sx ~top:false x c a o
        | Call (c, a, o) when fx.framed && raises_call x && not (reenters c) ->
          let pre, ce = lcall fx sx ~top:true x c a o in
          (pre @ [ C.s (C.ExprS ce); check_stmt fx sx ], ce)
        | Call (c, a, o) -> lcall fx sx ~top:true x c a o
        | _ -> lexpr_int fx sx x
      in
      (match x.e with
       | Call (_, _, _) when fx.framed && raises_call x && x.ty = TNone && not (reenters_call x) ->
         split pre [ C.s (C.Return (if fx.is_exit then Some (C.Id "false") else None)) ]
       | _ -> split pre [ C.s (C.Return (Some init)) ])
  end else begin
    (* inside a guard's lambda: keep the value, leave the lambda *)
    let pre, value = match x with
      | None -> ([], None)
      | Some x when fx.machine_ret <> None -> let p, c, k = lexpr_k fx sx x in (p, Some (machine_arg fx (Option.get fx.machine_ret) (x, (c, k))))
      | Some x -> let p, e = lexpr_int fx sx x in (p, Some e)
    in
    let set_result = match value with
      | Some v -> fx.need_result <- true; [ C.s (C.ExprS (C.Bin ("=", C.Id fx.result_name, v))) ]
      | None -> []
    in
    let set_flag = if sx.in_tail && sx.guard_depth = 1 then [] else (fx.need_returning <- true; [ C.s (C.ExprS (C.Bin ("=", C.Id fx.returning_name, C.Id "true"))) ]) in
    split pre (set_result @ set_flag @ [ C.s (C.Return None) ])
  end

(* try/except/else/finally and with: guards whose bodies are lambdas. *)
and lguard fx sx (s : stmt) =
  let is_tail = fx.tail_guard = Some s.id && (match s.s with Try (_, _, o, _) -> o = [] | _ -> true) in
  let inner = { sx with in_lambda = true; crossed = (sx.loop <> None); guard_depth = (if is_tail then 1 else sx.guard_depth + 1);
                        in_tail = (is_tail || sx.in_tail); miss = no_miss; clause = no_miss } in
  let branches = ref [] in
  let has_return, has_break, has_cont = escapes [ s ] ~in_loop:false in
  let body_of b = drop_trailing_return (lblock fx inner b) in
  let guard, pre =
    match s.s with
    | Try (b, hs, o, f) ->
      (* the clauses that what is missing goes to without an exception: each a flag, tested after the guard *)
      let unseen = Semantic.Quiet.clause s and flags = ref [] in
      let miss c = Option.map (fun h ->
          match List.assq_opt h !flags with
          | Some flag -> flag
          | None -> let flag = fresh_plain fx "missed" in flags := (h, flag) :: !flags; flag) (unseen c) in
      let body = drop_trailing_return (lblock fx { inner with miss; clause = unseen } b) in
      let flags = List.rev !flags in
      branches := List.map (fun (h, flag) -> (flag, lblock fx sx h.hbody)) flags;
      (* a tail guard returns after it anyway: its return flag needs no clearing *)
      let cancel = if is_tail then [] else cancel_jumps fx sx b in
      let excepts = List.map (fun h ->
          let name c = desc_owner c in   (* a host exception class is its C++ class *)
          let ts = match h.hclasses with [ _ ] -> [ name h.htype ] | cs -> name h.htype :: List.map name cs in
          let body = match List.assq_opt h flags with
            | Some flag -> [ C.s (C.ExprS (C.Bin ("=", C.Id flag, C.Id "true"))) ]
            | None -> body_of h.hbody in
          (ts, Option.map (fun v -> v.cname_) h.hvar, cancel @ body)) hs in
      (* `else` runs only when the body ran to its end: not after it left by
         return, break or continue (each of which set a flag in the body) *)
      let otherwise =
        if o = [] then None
        else begin
          let r, brk, cnt = escapes b ~in_loop:false in
          let flags =
            List.map snd flags
            @ (if r then [ fx.returning_name ] else [])
            @ (match sx.loop with
                | Some lp -> (if brk then Option.to_list lp.break_flag else []) @ (if cnt then Option.to_list lp.cont_flag else [])
                | None -> [])
          in
          let skip = match flags with
            | [] -> []
            | f :: rest -> [ C.s (C.Check (List.fold_left (fun acc g -> C.Bin ("||", acc, C.Id g)) (C.Id f) (List.map (fun g -> g) rest), C.s (C.Return None))) ]
          in
          Some (skip @ body_of o)
        end
      in
      (C.s ~src:s.id (C.TryGuard (body, excepts, otherwise, (if f = [] then None else Some (body_of f)))), [])
    | With (m, v, enter, exit_, b) ->
      let pre, cm = lexpr fx sx m in
      (* a generic class's __enter__ returns its type parameter: the manager's type argument *)
      let t = match m.ty with
        (* (a base's `-> Self`: the base's type, which the body reads as the manager's: Check_control.check_with) *)
        | TClass c when mentions_self enter.msig.ret && generic_of c != generic_of enter.mcls ->
          ret_cty (Semantic.Types.member_ty (as_seen_from c enter.mcls) enter.msig.ret)
        | TClass c -> ret_cty (Semantic.Types.member_ty c enter.msig.ret)
        | _ -> ret_cty enter.msig.ret in
      let name, into_global = match v with
        | Some v when v.vglobal <> None ->
          (* a module variable: the guard's parameter is stored into it first *)
          let p = fresh fx v.cname_ in
          let cx = store_global_into v (C.Id p) in
          (Some p, [ C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), cx))) ])
        | Some v -> (match Hashtbl.find_opt fx.place.decisions v.vid with
            | Some (An.Param id) when id = s.id -> (Some v.cname_, [])
            | _ ->
              (* used after the block too (declared before it): the guard's parameter is stored
                 into it first, as a module variable's is *)
              let p = fresh fx v.cname_ in
              if v.boxed then
                let cx = store_into v.vty (C.Id (var_id v)) (C.Id p) in
                (Some p, [ C.s (C.ExprS (C.Bin ("=", C.Arrow (C.Id (var_id v), "value"), cx))) ])
              else (Some p, [ C.s (C.ExprS (C.Bin ("=", C.Id (var_id v), C.Id p))) ]))
        | None -> (None, [])
      in
      let body = into_global @ body_of b in
      (* __exit__ suppressing what a finally raised cancels the jump the finally interrupted *)
      let suppressed = if exit_returns_truth exit_ && not is_tail then cancel_jumps fx sx b else [] in
      (* the frame's entry, at the with's line, for an exception __enter__ or __exit__ raises *)
      let at = if fx.framed && may_raise fx s then s.sloc.line else 0 in
      let cm = if Shadow.enabled () && !Syntax.Threads.on && Semantic.Effects.virtual_steps enter then C.Lined (C.mark_enter, cm) else cm in
      (C.s ~src:s.id (C.WithGuard (cm, t, name, body, suppressed, at)), pre)
    | _ -> assert false
  in
  let passed = after_guard fx sx s in
  let after = ref (if !branches = [] then passed else []) in
  if has_return && not (is_tail && not sx.in_lambda) then begin
    fx.need_returning <- true;
    after := !after @ [ when_ (C.Id fx.returning_name) (return_exit fx sx) ]
  end;
  if is_tail && not sx.in_lambda then begin
    if fx.ret <> TNone then (fx.need_result <- true; after := !after @ [ C.s (C.Return (Some (C.Id fx.result_name))) ])
  end;
  (match sx.loop with
   | Some lp ->
     if has_break then (match lp.break_flag with Some f -> after := !after @ [ loop_exit fx sx f ~brk:true ] | None -> ());
     if has_cont then (match lp.cont_flag with Some f -> after := !after @ [ loop_exit fx sx f ~brk:false ] | None -> ())
   | None -> ());
  let pre = if pre <> [] then C.s (C.Comment (stmt_comment fx.src s.sloc)) :: pre else pre in
  match !branches with
  | [] -> with_src s.id (pre @ (guard :: !after))
  | bs ->
    let whole = List.map (fun (flag, _) -> C.s (C.Decl ("bool", flag, C.Eq (C.Id "false")))) bs @ (guard :: passed)
                @ List.map (fun (flag, b) -> C.s (C.If (C.Id flag, b, []))) bs in
    (* (a generator's machine jumps to its states past no initialisation: in a block of their own) *)
    with_src s.id (pre @ (if fx.gen <> None then [ C.s (C.Block whole) ] else whole) @ !after)

let () = lblock_ref := lblock
