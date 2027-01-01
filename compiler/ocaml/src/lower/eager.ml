(* SPDX-License-Identifier: MIT *)
(* Eager freeing of big integers (docs/design/integers.md section 7): which values nothing holds
   any more, decided when compiling. Two kinds, and nothing else:

   - an owned temporary: the result of + - * & | ^ or unary - on ints (each makes a new integer,
     never returns an operand's cell: bigint.cpp) standing directly as an operand of another of
     these operations, which gives it back once its own result is made (snakehead::own);
   - an exclusive local: its old value is given back where it is assigned again, after the new
     value is stored (snakehead::replace). It is a tagged int local of an ordinary function (not
     a generator, not shared with a closure, not a parameter or a module variable), every
     definition an operation's result as above or a literal (a small word or a constant outside
     the heap, which release leaves alone), every read an operand of those operations, of a
     comparison, a truth test or `int.bit_length()`, or `return v` in a function with no finally and no with
     (whose clean-up would run after the return took the value).

   Lemma (a comprehension's value is a read). Comp (b, v) gives the value v holds after b: where it
   stands, it is a read of v like Local v. So v is exclusive only where every such place is one of
   the reads above; else the value given is held elsewhere (`n = sum(...)`, whose sum Opt's fuse
   keeps in v) while v's next assignment would give it back. check_given asserts it.

   Never at a return and never at a declaration (a fresh C++ variable, which holds nothing); an
   exclusive local a loop's body would declare is declared before the loop (hoist). *)
open Hir

let enabled () = !Syntax.Int_mode.bigint && !Syntax.Int_mode.eager_free

let safe_op = function Syntax.Ast.(Add | Sub | Mult | BitAnd | BitOr | BitXor) -> true | _ -> false

(* snakehead::own's function for one of them *)
let own_fn = function
  | Syntax.Ast.Add -> "add" | Sub -> "sub" | Mult -> "mul" | BitAnd -> "and_" | BitOr -> "or_" | BitXor -> "xor_"
  | _ -> invalid_arg "Eager.own_fn"

(* An int operation: none keeps an operand or returns an operand's own cell (bigint.cpp: each
   ends in make() or a small word, and int.hpp's fast paths return small words only). *)
let int_op = function
  | Syntax.Ast.(Add | Sub | Mult | BitAnd | BitOr | BitXor | FloorDiv | Mod | Pow | LShift | RShift) -> true
  | _ -> false

(* An expression whose value is a new integer no one else holds: an int operation's result
   (one that raises gives a small word, which nothing needs to give back). *)
let owned (x : expr) =
  x.ty = TInt && (not (Semantic.Types.int_folded x))
  && match x.e with
  | Arith (op, a, b) ->
    int_op op && a.ty = TInt && b.ty = TInt
    && not (op = Syntax.Ast.BitAnd && Semantic.Types.masked_shift x a b <> None)
  | Neg a -> a.ty = TInt
  | _ -> false

let literal (x : expr) =
  x.ty = TInt && (match x.e with Int _ | BigInt _ -> true | _ -> Semantic.Types.int_folded x)

(* -- large texts -------------------------------------------------------------------

   A str or a bytes that an expression makes and that stands as an argument of a built-in is given back once that is
   done with it (snakehead::own::spent), where it is large: `len(s.encode())`, `s.encode().decode()`. The two lists are
   closed, each function read for it: what [fresh_text] makes is an object of its own (or one of static storage, which
   release leaves alone), and none that [spends] names keeps its argument or gives it. An error may hold it, so
   nothing is given back with one pending. *)
let codecs = [ "utf8"; "ascii"; "latin1" ]
let encodes n = List.exists (fun c -> n = "snakehead::encode_" ^ c) codecs
let decodes n = List.exists (fun c -> n = "decode_" ^ c) codecs

let fresh_text (x : expr) = match x.e with
  | Call (Builtin { bk = Runtime; info = { bcall = CFunc n; _ }; _ }, [ { ty = TStr; _ } ], _) -> x.ty = TBytes && encodes n
  | Call (Builtin { bk = Runtime; info = { bcall = CMethod n; _ }; _ }, [ { ty = TBytes; _ } ], _) -> x.ty = TStr && decodes n
  | _ -> false

let spends (b : builtin) (args : expr list) =
  !Syntax.Int_mode.eager_free && match b, args with
  | { bk = Len; _ }, [ x ] -> fresh_text x
  | { bk = Runtime; info = { bcall = CFunc n; _ }; _ }, [ ({ ty = TStr; _ } as x) ] -> encodes n && fresh_text x
  | { bk = Runtime; info = { bcall = CMethod n; _ }; _ }, [ ({ ty = TBytes; _ } as x) ] -> decodes n && fresh_text x
  | _ -> false

(* The exclusive locals, by vid (vids are unique in the program). *)
let exclusive_vars : (int, unit) Hashtbl.t = Hashtbl.create 64

let exclusive (v : var) = Hashtbl.mem exclusive_vars v.vid

(* -- moves -------------------------------------------------------------------------

   `v = w` of an exclusive w that no path reads again before w is assigned anew moves w's value
   into v: w is set to the small word 0 at once (`w = snakehead::Int()`), so that w's next
   assignment gives back nothing, and v owns the value as if an operation had made it. The
   reads after it are found by a liveness pass over the function's structured statements; a
   function with a try or a with has none (a handler or a clean-up could read w after the move,
   where it is 0). *)

module IS = Set.Make (Int)

(* The moves found, by the id of their assignment. *)
let moves : (int, unit) Hashtbl.t = Hashtbl.create 64

let is_move (s : stmt) = Hashtbl.mem moves s.id

(* -- parallel assignments ----------------------------------------------------------

   `a, b = b, a + b` of exclusive locals: every item a new integer (as an assignment's) or
   another target's value, which moves to its new target. Every item is evaluated first, then
   each target stored; a target's old value is given back unless it moved to another target
   (fib's old b goes to a, its old a back to the heap). A value moves to one target only:
   `a, b, c = c, c, a + 1` leaves a and b holding the same integer, so neither is exclusive.
   Exclusive only together: one target that is not makes none of them so. *)
let parallels : (int, unit) Hashtbl.t = Hashtbl.create 16

let is_parallel (s : stmt) = Hashtbl.mem parallels s.id

(* The items of such an assignment, or None: distinct int locals, as many int items *)
let parallel_items (vs : var list) (x : expr) =
  match x.e with
  | TupleLit xs when List.length xs = List.length vs && List.length vs >= 2
                     && List.for_all (fun (v : var) -> v.vty = TInt) vs
                     && List.for_all (fun (x : expr) -> x.ty = TInt) xs
                     && List.length (List.sort_uniq compare (List.map (fun (v : var) -> v.vid) vs)) = List.length vs ->
    Some xs
  | _ -> None

(* A target whose old value an item moves to another target *)
let moved_out (vs : var list) (xs : expr list) (v : var) =
  List.exists2 (fun (t : var) (x : expr) -> match x.e with Local w -> w.vid = v.vid && t.vid <> v.vid | _ -> false) vs xs

(* Every local an expression reads, its comprehensions' statements included. *)
let uses (x : expr) =
  let acc = ref IS.empty in
  let rec go (x : expr) =
    (match x.e with
     | Local v | Comp (_, v) -> acc := IS.add v.vid !acc   (* (the local a comprehension gives is read) *)
     | Closure f -> List.iter (fun (v : var) -> acc := IS.add v.vid !acc) f.captures
     | _ -> ());
    List.iter go (children x);
    List.iter (fun b -> List.iter go (own_exprs b)) (match x.e with Comp (b, _) -> [ b ] | _ -> [])
  in
  go x;
  !acc

(* For each `v = w` of locals (by statement id): whether w is live after it. [all]: every local
   of the function, what a statement this pass does not follow may read. *)
let liveness ~(all : IS.t) (body : stmt list) =
  let dead = Hashtbl.create 16 in
  let exprs s = List.fold_left (fun acc x -> IS.union acc (uses x)) IS.empty (stmt_exprs s) in
  let rec block (b : stmt list) out brk cont = List.fold_right (fun s out -> stmt s out brk cont) b out
  and stmt (s : stmt) out brk cont =
    match s.s with
    | Assign (v, x) ->
      (match x.e with
       | Local w -> Hashtbl.replace dead s.id (not (IS.mem w.vid out))
       | _ -> ());
      IS.union (IS.remove v.vid out) (uses x)
    | AugLocal (v, _, x) -> IS.add v.vid (IS.union out (uses x))
    | Unpack (vs, x) -> IS.union (List.fold_left (fun o (v : var) -> IS.remove v.vid o) out vs) (uses x)
    | ExprStmt _ | SetField _ | SetIndex _ | AugField _ | AugIndex _ | BaseInit _ | Pass | SuperInit ->
      IS.union out (exprs s)
    | If (c, a, b) -> IS.union (uses c) (IS.union (block a out brk cont) (block b out brk cont))
    | While (c, b) ->
      let rec fix l =
        let l' = IS.union (uses c) (IS.union out (block b l out l)) in
        if IS.equal l l' then l else fix l' in
      fix (IS.union (uses c) out)
    | ForRange (v, _, _, _, b) | ForList (v, _, b) | ForIter (v, _, b) ->
      (* the head: leave, or take the next value into v and run the body *)
      let rec fix l =
        let l' = IS.union out (IS.remove v.vid (block b l out l)) in
        if IS.equal l l' then l else fix l' in
      IS.union (exprs s) (fix out)
    | Return _ | Raise _ -> exprs s
    | Break -> brk
    | Continue -> cont
    | Try _ | With _ | Yield _ | YieldFrom _ | Await _ -> all
  in
  ignore (block body IS.empty all all);
  dead

(* A local that is a C++ variable of its own: not a closure's shared cell, a module variable or
   one declared elsewhere, whose stores are lowered another way (a move into one would leave its
   source holding the integer too). *)
let plain (v : var) = (not v.boxed) && v.vglobal = None && v.vforward = None

(* The lemma on comprehensions, seen again on the result, apart from the scan that decides it: an
   exclusive local a comprehension gives is given only to an operation that keeps nothing of it. *)
let check_given (body : stmt list) =
  let rec given ~lent (x : expr) =
    (match x.e with
     | Comp (_, v) when exclusive v && not lent ->
       Cnames.internal "line %d: eager freeing of %s, whose value the comprehension gives away" x.loc.line v.vname
     | _ -> ());
    let lends = match x.e with
      | Arith _ | Neg _ -> x.ty = TInt || x.ty = TFloat
      | Compare _ | Truth _ -> true
      | Call (Builtin { info = { bcall = CFunc "snakehead::int_bit_length"; _ }; _ }, _, _) -> true
      | _ -> false in
    List.iter (given ~lent:lends) (children x) in
  List.iter (iter_stmt (fun (s : stmt) ->
      let lent = match s.s with If _ | While _ | AugLocal _ -> true | _ -> false in
      List.iter (given ~lent) (stmt_exprs s))) body

let compute ~(params : var list) ~generator (body : stmt list) =
  if enabled () && not generator then begin
    let cands = Hashtbl.create 16 and bad = Hashtbl.create 16 in
    let no v = Hashtbl.replace bad v.vid () in
    let cand (v : var) = Hashtbl.replace cands v.vid v in
    let cleanup = List.exists (exists_stmt (fun s -> match s.s with
        | Try (_, _, _, f) -> f <> []
        | With _ -> true
        | _ -> false)) body in
    let guarded = List.exists (exists_stmt (fun s -> match s.s with Try _ | With _ -> true | _ -> false)) body in
    let all = List.fold_left (fold_stmt (fun acc s -> List.fold_left (fun acc x -> IS.union acc (uses x)) acc (stmt_exprs s)
                                                         |> fun acc -> match s.s with
                                                           | Assign (v, _) | AugLocal (v, _, _) -> IS.add v.vid acc
                                                           | _ -> acc)) IS.empty body in
    let dead = if guarded then Hashtbl.create 1 else liveness ~all body in
    (* the moves: (statement, v, w) *)
    let found = ref [] in
    let groups = ref [] in
    (* the reads: a local anywhere but where [ok] says is not exclusive *)
    let rec scan ok (x : expr) =
      (match x.e with
       | Local v -> if not ok then no v
       | Comp (_, v) when Semantic.Hold.reads_as_local v -> no v   (* (v := e): v, read by what is around it *)
       | Comp (_, v) -> if not ok then no v   (* (the local a comprehension gives is read) *)
       | Closure f -> List.iter no f.captures
       | _ -> ());
      let child_ok = match x.e with
        | Arith (op, _, _) -> (int_op op || op = Syntax.Ast.Div) && (x.ty = TInt || x.ty = TFloat)
        | Neg _ -> x.ty = TInt
        | Compare _ | Truth _ -> true
        (* int.bit_length() reads its argument and keeps nothing *)
        | Call (Builtin { info = { bcall = CFunc "snakehead::int_bit_length"; _ }; _ }, _, _) -> true
        | _ -> false in
      List.iter (scan child_ok) (children x)
    in
    List.iter (iter_stmt (fun (s : stmt) ->
        match s.s with
        | Assign (v, ({ e = Local w; _ })) when w.vid <> v.vid && w.vty = TInt && v.vty = TInt
                                               && plain v && Hashtbl.find_opt dead s.id = Some true ->
          (* a move, if w is exclusive (below) *)
          cand v;
          found := (s, v, w) :: !found
        | Assign (v, x) ->
          if owned x || literal x then cand v else no v;
          scan false x
        | AugLocal (v, op, x) ->
          if int_op op && x.ty = TInt then cand v else no v;
          scan (int_op op) x
        | Return (Some ({ e = Local _; _ } as x)) when not cleanup -> scan true x
        | Unpack (vs, x) when parallel_items vs x <> None ->
          let xs = Option.get (parallel_items vs x) in
          let once (w : var) = List.length (List.filter (fun (x : expr) -> match x.e with Local u -> u.vid = w.vid | _ -> false) xs) = 1 in
          List.iter2 (fun (v : var) (x : expr) ->
              match x.e with
              | Local w when w.vid <> v.vid && once w && List.exists (fun (t : var) -> t.vid = w.vid) vs -> cand v
              | _ when owned x || literal x -> cand v; scan false x
              | _ -> no v; scan false x) vs xs;
          groups := (s, vs) :: !groups
        | Unpack (vs, _) -> List.iter no vs; List.iter (scan false) (stmt_exprs s)
        | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) | With (_, Some v, _, _, _)
        | Yield (_, Some v) | YieldFrom (_, Some v) | Await (_, Some v) | Raise (_, Some v) ->
          no v; List.iter (scan false) (stmt_exprs s)
        | If (c, _, _) | While (c, _) -> scan true c   (* a condition: a truth test *)
        | _ -> List.iter (scan false) (stmt_exprs s))) body;
    Hashtbl.iter (fun vid (v : var) ->
        if v.vty = TInt && (not v.raw) && plain v
           && (not (Hashtbl.mem bad vid)) && not (List.exists (fun (p : var) -> p.vid = vid) params)
        then Hashtbl.replace exclusive_vars vid ()) cands;
    (* a move's target is exclusive only where its source is (the value it takes is then no one
       else's), until nothing changes *)
    let rec settle () =
      let changed = List.exists (fun (_, (v : var), (w : var)) ->
          if exclusive v && not (exclusive w) then (Hashtbl.remove exclusive_vars v.vid; true) else false) !found in
      let changed_group = List.exists (fun (_, vs) ->
          if List.exists exclusive vs && not (List.for_all exclusive vs)
          then (List.iter (fun (v : var) -> Hashtbl.remove exclusive_vars v.vid) vs; true) else false) !groups in
      if changed || changed_group then settle () in
    settle ();
    List.iter (fun ((s : stmt), _, (w : var)) -> if exclusive w then Hashtbl.replace moves s.id ()) !found;
    List.iter (fun ((s : stmt), vs) -> if List.for_all exclusive vs then Hashtbl.replace parallels s.id ()) !groups;
    check_given body
  end

(* An exclusive local declared by an assignment inside a loop is declared before the innermost
   loop instead (Cpp_shape.Before), so that each round's assignment gives back the last round's
   value: a declaration in the loop's body would make a fresh C++ variable each round, holding
   nothing, and the value before it would be dropped untouched. The assignment declares it only
   where every use comes after it (Cpp_shape.place), so no round reads the earlier round's value;
   its value after the loop stays until the function ends. Comprehensions are not loops here. *)
let hoist (decisions : (int, Semantic.Cpp_shape.decision) Hashtbl.t) (body : stmt list) =
  if enabled () then begin
    let rec walk loop (b : stmt list) =
      List.iter (fun (s : stmt) ->
          (match (s.s, loop) with
           | Assign (v, _), Some l when exclusive v && Hashtbl.find_opt decisions v.vid = Some (Semantic.Cpp_shape.Init s.id) ->
             Hashtbl.replace decisions v.vid (Semantic.Cpp_shape.Before l)
           | _ -> ());
          let inner = match s.s with
            | While _ | ForRange _ | ForList _ | ForIter _ -> Some s.id
            | _ -> loop in
          List.iter (walk inner) (stmt_blocks s)) b
    in
    walk None body
  end

(* [f ()] with the move at [s] not taken as one: the lowering writes the assignment itself
   through its ordinary cases, then the source's reset. *)
let without_move (s : stmt) f =
  Hashtbl.remove moves s.id;
  Fun.protect ~finally:(fun () -> Hashtbl.replace moves s.id ()) f

(* -- strs that grow -----------------------------------------------------------------

   `s += t` and `s = s + a + b` of a str local make no new str where the local's object is held
   by nothing else: the text goes into the object, which snakehead::own::append makes with room
   to spare, so a loop of appends is linear (CPython does the same where the local holds the only
   reference). Beside the local the function keeps its room (a std::uint64_t, 0 at first): the bytes
   its object may hold, or 0 where the object is not its alone.

   Whether it is, is seen from the reads. A read that lends the object only while its own
   expression runs (an operand of + or *, a piece of an f-string, an operand of a comparison, a truth test, an index or a slice, an
   argument of a built-in that takes and gives plain values: len(), s.find(t), `t in s`) leaves the
   room as it is. Every other read may keep the object (a store, a return, an argument, a loop over
   it): it is lowered as snakehead::own::share, which sets the room to 0, and the next append copies.
   So does an assignment of anything else. The reads not found to lend are shares, so an
   expression this pass does not know is safe.

   Only a statement of a block appends in place, never one inside an expression (`:=`), where the
   rest of the expression may hold what it read before. *)

(* the local's room, by vid; and the reads that lend it *)
let rooms : (int, string) Hashtbl.t = Hashtbl.create 64
let lent : (int, expr) Hashtbl.t = Hashtbl.create 64

let room (v : var) = Hashtbl.find_opt rooms v.vid
let lends (v : var) (x : expr) = List.exists (fun y -> y == x) (Hashtbl.find_all lent v.vid)

(* the operands of a chain of str +, in order *)
let rec pieces (x : expr) =
  match x.e with
  | Arith (Syntax.Ast.Add, a, b) when x.ty = TStr && a.ty = TStr && b.ty = TStr -> pieces a @ pieces b
  | _ -> [ x ]

(* what an append statement adds to its local *)
let appended (s : stmt) =
  match s.s with
  | AugLocal (v, Syntax.Ast.Add, x) when v.vty = TStr && x.ty = TStr -> Some (v, pieces x)
  | Assign (v, x) when v.vty = TStr -> (
    match pieces x with
    | { e = Local w; _ } :: (_ :: _ as rest) when w.vid = v.vid -> Some (v, rest)
    | _ -> None)
  | _ -> None

(* the room a statement sets to 0: it gives its local another object than an append's (s *= 2
   too: the room is the old object's) *)
let resets (s : stmt) =
  match s.s with
  | (Assign (v, _) | AugLocal (v, _, _)) when appended s = None -> room v
  | _ -> None

let grow ~generator ~(name : var -> string) (body : stmt list) =
  if not generator then begin
    let grown = Hashtbl.create 8 and bad = Hashtbl.create 8 in
    let no (v : var) = Hashtbl.replace bad v.vid () in
    let rec find (s : stmt) =
      (match appended s with
       | Some (v, _) when (not v.boxed) && v.vglobal = None && v.vforward = None -> Hashtbl.replace grown v.vid v
       | _ -> ());
      List.iter (List.iter find) (stmt_blocks s) in
    List.iter find body;
    if Hashtbl.length grown > 0 then begin
      let plain (x : expr) = match x.ty with TStr | TInt | TBool | TFloat -> true | _ -> false in
      let lends_children (x : expr) = match x.e with
        | Arith ((Syntax.Ast.Add | Mult), _, _) -> x.ty = TStr
        | Compare (_, a, b) -> plain a && plain b
        | Truth _ -> true
        | Index (a, _) -> a.ty = TStr
        | Call (Builtin { bk = StrSlice; _ }, _, _) -> true
        | Format _ -> List.for_all plain (children x)   (* its text is copied into the f-string's *)
        | Call (Builtin _, xs, _) -> x.ty <> TStr && plain x && List.for_all plain xs
        | _ -> false in
      let rec reads ok (x : expr) =
        (match x.e with
         | Local v when ok && Hashtbl.mem grown v.vid -> Hashtbl.add lent v.vid x
         | Closure f -> List.iter no f.captures
         | Comp (_, v) -> no v   (* read as what the comprehension gives, which may be kept *)
         | _ -> ());
        List.iter (reads (lends_children x)) (children x) in
      let targets (s : stmt) = match s.s with
        | Assign (v, _) | AugLocal (v, _, _) -> [ v ]
        | Unpack (vs, _) -> vs
        | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) | With (_, Some v, _, _, _)
        | Yield (_, Some v) | YieldFrom (_, Some v) | Await (_, Some v) | Raise (_, Some v) -> [ v ]
        | _ -> [] in
      (* [inner]: inside an expression *)
      let rec walk inner (s : stmt) =
        (match s.s with
         | (Assign _ | AugLocal _) when not inner -> ()
         | Try (_, hs, _, _) -> List.iter (fun h -> Option.iter no h.hvar) hs
         | _ -> List.iter no (targets s));
        (match appended s with
         | Some (v, xs) when Hashtbl.mem grown v.vid && not inner -> List.iter (reads true) xs
         | _ -> List.iter (reads false) (stmt_exprs s));
        List.iter (List.iter (walk inner)) (stmt_blocks s);
        List.iter (fun x -> List.iter (List.iter (walk true)) (comp_blocks x)) (stmt_exprs s) in
      List.iter (walk false) body;
      (* (in the order that they were made in: the same whatever their numbers begin from) *)
      List.iter (fun (vid, v) -> if not (Hashtbl.mem bad vid) then Hashtbl.replace rooms vid (name v))
        (List.sort (fun (a, _) (b, _) -> Int.compare a b) (Hashtbl.fold (fun vid v l -> (vid, v) :: l) grown []))
    end
  end
