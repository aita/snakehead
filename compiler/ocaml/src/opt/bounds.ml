(* SPDX-License-Identifier: MIT *)
(* bounds: a loop whose ints have no range is written twice: for ints within a bound, computed on as machine
   integers, and as it is.

       while i < n: total += i * k; i += 1

   becomes

       rest = True
       if -2**B <= i <= 2**B and -2**B <= n <= 2**B and ...:
           rest = False
           i', total' = i, total
           while i' < n:
               if not -2**B <= total' <= 2**B: rest = True; break
               total' += i' * k; i' += 1
           i, total = i', total'
       if rest: the loop

   The conditions are what gives the names their ranges (Ranges, facts from comparisons): the proof is the range
   pass's, and what is not proven is computed as in the loop itself. The bound is the largest power of two with
   which the pass proves as much as with a small one. The guard at the head of the body is for a name that the pass
   finds no range for, a sum under a `while`; the loop goes on from where the copy stopped. An int that a round makes of
   something else (int(x) of a float, an item of a list) is tested where it is made, before the round has done anything
   that is seen: the loop then does that round again from its head.

   Lemma (two copies). The copy runs the body's statements on names of its own, which have the values of the loop's
   at each head of the loop; where it stops, by the guard, they are written back, and the loop, begun at a head
   with the same values, goes on as it would have. Where a round is left at an int it made, all it did was to evaluate
   expressions without effects (level Pure) and to give values to names that no round reads before it sets them; done
   again, it comes to the same place with the same values. Preconditions: the loop's names are the function's own (no
   closure's, no module's); an exception that leaves the loop is caught outside the function (the names it left are
   not seen), so no loop inside a `try` or a `with`; the condition, which the loop asks again where the copy stopped, has no
   effect (`while xs.pop() > 0` has no guard); a name that the loop reads before it gives it a value has one
   before it.

   A loop that is a typed copy itself (Semantic.Typed_loops) is not written a third time: what is beyond the bound
   is the loop's of Anys. *)

open Hir
open Rewrite
module A = Syntax.Ast
module B = Syntax.Bigint
module R = Semantic.Ranges

(* The bounds: up to [widest]; with less than [least] a loop is left as it is *)
let least = 24 and widest = 61

(* What makes a second copy worth its code: so many operations of a round more in 64 bits; and the size of a loop that may have one *)
let least_gain = match Sys.getenv_opt "SNAKEHEAD_TYPED_LOOPS" with Some "all" -> 1 | _ -> 4
let most_nodes = 600
let most_points = 8

let local (v : var) loc = mk (Local v) v.vty loc
let bool_ b loc = mk (Bool b) TBool loc
(* The program's name of one that the compiler named after it and its place ("$v_i_12_4", Semantic.Typed_loops); another is itself *)
let program_name n =
  if not (Semantic.Names.is_hidden n) then n
  else
    let rest s k = String.sub s k (String.length s - k) in
    let without_number s = match String.rindex_opt s '_' with
      | Some i when i > 0 && i + 1 < String.length s && String.for_all (fun c -> c >= '0' && c <= '9') (rest s (i + 1)) -> Some (String.sub s 0 i)
      | _ -> None in
    match Option.bind (without_number n) without_number with
    | Some s -> let s = rest s 1 in if String.starts_with ~prefix:"v_" s then rest s 2 else s
    | None -> rest n 1

(* A new name of the function's: [kind], what the program calls [v], and a place. Two temporaries of one place, or one and a
   parameter, may have the same program's name (part_operand): the second gets a number. [taken]: the names of the body at
   hand, reset by [body] *)
let taken : (string, unit) Hashtbl.t = Hashtbl.create 64
let own_name kind (v : var) (p : A.loc) =
  let rec go k =
    let base = program_name v.vname ^ (if k = 1 then "" else "_" ^ string_of_int k) in
    let n = Semantic.Names.hidden (Printf.sprintf "%s_%s_%d_%d" kind base p.line p.col) in
    if Hashtbl.mem taken n then go (k + 1) else (Hashtbl.replace taken n (); n) in
  go 1

let assign v x at = stmt_at at (Assign (v, x))

(* -2**k <= v <= 2**k *)
let within (v : var) k loc =
  let n x = mk (Int x) TInt loc in
  let b = Int64.shift_left 1L k in
  mk (Chain ([ n (Int64.neg b); local v loc; n b ], [ A.LtE; A.LtE ])) TBool loc

let both xs loc = match xs with [ x ] -> x | _ -> mk (And xs) TBool loc

(* An int local of the function's own, which the range pass follows *)
let int_local (v : var) = v.vty = TInt && plain v

let add t (v : var) = Hashtbl.replace t v.vid v

(* The locals read, and those written, by a block *)
let read_in (b : stmt list) =
  let t = Hashtbl.create 16 in
  iter_exprs (fun x -> match x.e with Local v -> add t v | _ -> ()) b;
  List.iter (iter_stmt (fun s -> match s.s with AugLocal (v, _, _) -> add t v | _ -> ())) b;
  t
let written_in (b : stmt list) =
  let t = Hashtbl.create 16 in
  List.iter (iter_stmt (fun s -> List.iter (add t) (written s))) b;
  t

(* -- what a copy can be made of ------------------------------------------------------ *)

let is_loop (s : stmt) = match s.s with While _ | ForRange _ | ForList _ | ForIter _ -> true | _ -> false

(* A loop whose body holds none, no call of the program's, nor what keeps a name's value for another place *)
let check_loop (loop : stmt) =
  let inner = List.concat (stmt_blocks loop) in
  let nodes = ref 0 in
  let bad (s : stmt) =
    is_loop s || match s.s with
    | Try _ | With _ | Yield _ | YieldFrom _ | Await _ | SuperInit | BaseInit _ -> true
    | _ -> false in
  if List.exists (exists_stmt bad) inner then refuse "it holds a loop, a try, a with or a yield";
  iter_exprs (fun x ->
      incr nodes;
      match x.e with
      | Closure _ -> refuse "it holds a nested function"
      (* (what it does with ints is little beside a call) *)
      | Call ((Func _ | Generic _ | Method _ | GenericMethod _ | Super _ | Ctor _), _, _) | CallValue _ | Operator _ -> refuse "it calls a function"
      | Comp (b, _) -> if List.exists (exists_stmt bad) b then refuse "it holds a comprehension"
      | _ -> ()) [ loop ];
  if !nodes > most_nodes then refuse "it is too large"

(* The names that a round of the loop reads before it gives them a value *)
let live_in (loop : stmt) : (int, var) Hashtbl.t =
  let live = Hashtbl.create 8 in
  let rec expr bound (x : expr) =
    match x.e with
    | Local v -> if not (List.mem v.vid bound) then add live v; bound
    | Comp (b, v) ->
      let bound = block bound b in
      if not (List.mem v.vid bound) then add live v;
      bound
    | And (y :: ys) | Or (y :: ys) -> let bound = expr bound y in ignore (exprs bound ys); bound
    | IfExp (c, a, b) -> let bound = expr bound c in ignore (expr bound a); ignore (expr bound b); bound
    | _ -> ignore (exprs bound (children x)); bound   (* (what an operand gives is not counted on: another may stand before it) *)
  and exprs bound xs = List.iter (fun x -> ignore (expr bound x)) xs
  and block bound b = List.fold_left stmt bound b
  and stmt bound (s : stmt) =
    match s.s with
    | If (c, a, b) ->
      let bound = expr bound c in
      let a' = block bound a and b' = block bound b in
      List.filter (fun v -> List.mem v b') a'
    | AugLocal (v, _, x) ->
      if not (List.mem v.vid bound) then add live v;
      ignore (expr bound x);
      v.vid :: bound
    | _ ->
      let bound = List.fold_left expr bound (stmt_exprs s) in
      List.map (fun (v : var) -> v.vid) (written s) @ bound in
  (match loop.s with
   | While (c, b) -> ignore (block (expr [] c) b)
   | ForRange (v, lo, hi, _, b) -> ignore (exprs [] [ lo; hi ]); ignore (block [ v.vid ] b)
   | ForList (v, xs, b) | ForIter (v, xs, b) -> ignore (expr [] xs); ignore (block [ v.vid ] b)
   | _ -> ());
  live

(* -- a copy --------------------------------------------------------------------------- *)

(* The statements with the names [own] gives in place of theirs, no node shared with them: the analyses tell the
   expressions of a body apart by what they are and where they stand. [after s]: what follows a statement; [made s]: the
   name that takes the int [s] makes first, and what follows that *)
let copy ~(own : (int, var) Hashtbl.t) ~place ~made ~after (b : stmt list) : stmt list =
  let name (v : var) = Option.value (Hashtbl.find_opt own v.vid) ~default:v in
  (* the names that the values last made are still in: the tests are of those *)
  let last : (int, var) Hashtbl.t = Hashtbl.create 8 in
  let read (v : var) = match Hashtbl.find_opt last v.vid with Some w -> w | None -> name v in
  let rec expr (x : expr) =
    let y = map_children expr (block ~after:(fun _ -> [])) x in
    let e = match y.e with
      | Local v -> Local (read v)
      | Comp (b, v) -> Comp (b, name v)
      | e -> e in
    { y with e; loc = place x.loc }
  and block ~after b =
    List.concat_map (fun s ->
        let t = stmt ~after s in
        List.iter (fun (v : var) -> Hashtbl.remove last v.vid) (written s);
        match (t.s, made s) with
        | Assign (v, x), Some ((first : var), guard) ->
          List.iter (fun (v : var) -> Hashtbl.replace last v.vid first) (written s);
          { t with s = Assign (first, x) } :: guard @ ({ t with s = Assign (v, local first t.sloc) } :: after s)
        | _ -> t :: after s) b
  and stmt ~after s =
    let known = Hashtbl.copy last in
    let t = map_stmt expr (fun b ->
        let b = block ~after b in
        Hashtbl.reset last;
        Hashtbl.iter (Hashtbl.replace last) known;
        b) s in
    if stmt_blocks s <> [] then Hashtbl.iter (fun vid _ -> Hashtbl.remove last vid) (written_in [ s ]);
    let sdesc = match t.s with
      | Assign (v, x) -> Assign (name v, x)
      | AugLocal (v, op, x) -> AugLocal (name v, op, x)
      | Unpack (vs, x) -> Unpack (List.map name vs, x)
      | ForRange (v, lo, hi, step, b) -> ForRange (name v, lo, hi, step, b)
      | ForList (v, xs, b) -> ForList (name v, xs, b)
      | ForIter (v, xs, b) -> ForIter (name v, xs, b)
      | d -> d in
    { t with s = sdesc; sloc = place s.sloc } in
  block ~after b

(* The assignments of a round where it may still be left as if it had not begun: nothing before them is seen outside it,
   and no name that a round reads before it sets it has a new value. Of those, the ones that make an int of something else *)
let points (live : (int, var) Hashtbl.t) (loop : stmt) : stmt list =
  let pure x = Semantic.Levels.expr_level x = Pure in
  let found = ref [] in
  let rec block clean b = List.fold_left stmt clean b
  and stmt clean (s : stmt) =
    clean && match s.s with
    | Assign (v, x) ->
      let fine = pure x && not (Hashtbl.mem live v.vid) in
      (match x.e with
       | Int _ | Local _ -> ()
       | _ -> if fine && int_local v then found := s :: !found);
      fine
    | If (c, a, b) ->
      pure c && (let a = block true a and b = block true b in a && b)
    | Pass | Break | Continue | Return _ | Raise _ -> true
    | _ -> false in
  (match loop.s with
   | While (_, b) -> ignore (block true b)   (* (its condition: guardable) *)
   | _ -> ());
  List.rev !found

(* What the range pass leaves out of 64 bits in a block: operations, and ints stored that may be big ones. In all of it, and
   on the way through it that has the most. [r]: the ranges *)
let cost (r : R.result) (b : stmt list) : int * int =
  let is_in_64 x = R.width (R.of_expr r x) = R.H64 in
  (* an int compared with a float: as two floats where it is within 2**53 *)
  let exactly (a : expr) (b : expr) = a.ty = TInt && b.ty = TFloat && not (R.in_double (R.of_expr r a)) in
  let of_expr x =
    let n = ref 0 in
    iter_exprs (fun x -> match x.e with
        | (Arith _ | Neg _) when x.ty = TInt -> if not (is_in_64 x) then incr n
        | Compare (_, a, b) -> if exactly a b || exactly b a then incr n
        | _ -> ()) [ stmt_at x.loc (ExprStmt x) ];
    !n in
  let sum = List.fold_left (fun (all, way) (a, w) -> (all + a, way + w)) (0, 0) in
  let rec block b = sum (List.map stmt b)
  and stmt (s : stmt) =
    let own = List.fold_left (fun n x -> n + of_expr x) 0 (stmt_exprs s)
              + (match s.s with
                  | AugLocal (v, _, _) when v.vty = TInt -> (match R.aug r s with Some range when R.in_small range -> 0 | _ -> 1)
                  | _ -> 0) in
    let blocks = List.map block (stmt_blocks s) in
    let all, way = sum blocks in
    (own + all, own + match s.s with If _ -> List.fold_left (fun m (_, w) -> max m w) 0 blocks | _ -> way) in
  block b

(* Whether the copy may stop at the head of a round, where the loop asks its condition again: one without effects. What a
   `for` has yet to give would be known to the copy alone *)
let guardable (loop : stmt) may_stop = match loop.s with
  | While (c, _) -> may_stop && Semantic.Levels.expr_level c = Pure
  | _ -> false

type bounded = {
  init : stmt list;     (** the copy's names, given the loop's values *)
  test : expr option;   (** of what comes in; None: all of it has a range *)
  loop : stmt;          (** with its guards *)
  back : stmt list;     (** the loop's names, given the copy's values *)
  guarded : bool;       (** whether the copy may stop before the loop's end *)
}

(* The loop for ints within a bound. [again]: the loop itself is kept as well, so the copy has places and
   temporaries of its own. [known]: the ranges of the function as it is; [outside v]: whether a name of the loop's is
   read elsewhere; [may_stop]: whether what follows the copy lets it stop before the loop's end *)
let bounded ~again ~(known : R.result) ~outside ~may_stop ~(rest : var) (loop : stmt) : bounded =
  check_loop loop;
  (match loop.s with
   | While ({ e = Bool true; _ }, _) -> refuse "it ends by a break alone"
   | _ -> ());
  let at = loop.sloc in
  let live = live_in loop and reads = read_in [ loop ] and writes = written_in [ loop ] in
  let all t = List.sort (fun (a : var) (b : var) -> compare a.vid b.vid) (Hashtbl.fold (fun _ v acc -> v :: acc) t []) in
  let assigned = List.filter int_local (all writes) in
  let carried = List.filter (fun (v : var) -> Hashtbl.mem live v.vid) assigned in
  let coming = List.filter (fun (v : var) -> int_local v && not (Hashtbl.mem writes v.vid)) (all reads) @ carried in
  (* (one that has a range already is not asked for it: the bound that range is in; but for one that the loop assigns, whose
     range would come from the copy's name, and that one's from it) *)
  let has (v : var) = if Hashtbl.mem writes v.vid then None else match R.local known v with
    | Some { range; _ } when R.is_full range && R.in_small range -> List.find_opt (fun k -> R.within (B.neg (B.pow2 k)) (B.pow2 k) range) (List.init 63 Fun.id)
    | _ -> None in
  let asked = List.filter (fun v -> has v = None) coming in
  (* names of the copy's own, machine integers: for each int that comes in, and, beside the loop itself, for each it assigns *)
  let own : (int, var) Hashtbl.t = Hashtbl.create 16 in
  let place l = if again then A.copied A.loop_copies l else l in
  (* (named after their place, which C++ does not show: Cpp.Spelling.plain_name) *)
  let rename (v : var) =
    let p = place at in
    Hashtbl.replace own v.vid (Semantic.Context.new_var (own_name "v" v p) v.vty) in
  List.iter rename coming;
  if again then List.iter (fun (v : var) -> if not (Hashtbl.mem own v.vid) then rename v) assigned;
  if again then
    iter_exprs (fun x -> match x.e with
        | Comp (b, _) -> List.iter (fun (v : var) -> if not (Hashtbl.mem own v.vid) then rename v) (all (written_in b))
        | _ -> ()) [ loop ];
  let mine (v : var) = Hashtbl.find own v.vid in
  (* a name that the loop is the first to give a value, read after it: given its value where it gets one *)
  let through (v : var) = again && int_local v && not (Hashtbl.mem live v.vid) && outside v in
  let give (v : var) = assign v (local (mine v) (place at)) (place at) in
  let after s = List.map give (List.filter through (written s)) in
  let head = match loop.s with ForRange (v, _, _, _, _) | ForList (v, _, _) when through v -> [ give v ] | _ -> [] in
  let copied made = match copy ~own ~place ~made ~after:(fun s -> if s == loop then [] else after s) [ loop ] with
    | [ l ] -> l
    | _ -> assert false in
  let with_head h (l : stmt) = match l.s with
    | While (c, b) -> { l with s = While (c, h @ b) }
    | ForRange (v, lo, hi, step, b) -> { l with s = ForRange (v, lo, hi, step, h @ b) }
    | ForList (v, xs, b) -> { l with s = ForList (v, xs, h @ b) }
    | _ -> l in
  let news = if not (guardable loop may_stop) then [] else
      List.map (fun (s : stmt) -> match s.s with
          | Assign (v, _) ->
            let p = place s.sloc in
            (s, Semantic.Context.new_var (own_name "new" v p) TInt)
          | _ -> assert false) (points live loop) in
  if asked = [] && news = [] then refuse "its ints have ranges, or none comes into it";
  if List.length news > most_points then refuse "it makes more than %d ints of its own" most_points;
  let make (bound : var -> int) (guards : var list) =
    let p = place at in
    let bound v = Option.value (has v) ~default:(bound v) in
    let test = if asked = [] then None else Some (both (List.map (fun v -> within v (bound v) p) asked) p) in
    let init = List.map (fun v -> assign (mine v) (local v p) p) coming in
    let stop p tests = stmt_at p (If (mk (Not (both tests p)) TBool p, [ assign rest (bool_ true p) p; stmt_at p Break ], [])) in
    let is_new (v : var) = List.exists (fun (_, (n : var)) -> n.vid = v.vid) news in
    let at_head = List.filter (fun v -> not (is_new v)) guards in
    let guard = if at_head = [] then [] else [ stop p (List.map (fun v -> within (mine v) (bound v) p) at_head) ] in
    let made s = match List.assq_opt s news with
      | Some n when List.exists (fun (v : var) -> v.vid = n.vid) guards -> let p = place s.sloc in Some (n, [ stop p [ within n (bound n) p ] ])
      | _ -> None in
    { test; init; loop = with_head (guard @ head) (copied made); back = List.map give carried; guarded = guards <> [] } in
  let weigh bound b =
    (* (the copy alone: what the function knows of a name is said as a test of it) *)
    let all = both (List.map (fun v -> within v (Option.value (has v) ~default:(bound v)) at) coming) at in
    let alone = [ (if coming = [] then stmt_at at (If (bool_ true at, b.init @ [ b.loop ], [])) else stmt_at at (If (all, b.init @ [ b.loop ], []))) ] in
    cost (R.analyse ~params:[] alone) alone in
  let guardable = (if guardable loop may_stop then carried else []) @ List.map snd news in
  let _, before = cost known [ loop ] in
  let best, still = let bound _ = least in weigh bound (make bound guardable) in
  if before - still < least_gain then refuse "%d of a round's %d operations on ints without a range would be in 64 bits: too few" (before - still) before;
  let same bound guards = fst (weigh bound (make bound guards)) <= best in
  (* the largest bound for all of them, by halves *)
  let largest guards =
    let rec go lo hi = if hi - lo <= 0 then lo else let k = (lo + hi + 1) / 2 in if same (fun _ -> k) guards then go k hi else go lo (k - 1) in
    go least widest in
  (* a guard only where the copy is worse without it at a bound that serves most programs: those in the body are the first to go *)
  let usual = min 30 (largest guardable) in
  let guards = List.fold_left (fun kept (v : var) ->
      let without = List.filter (fun (w : var) -> w.vid <> v.vid) kept in
      if same (fun _ -> usual) without then without else kept) guardable (List.rev guardable) in
  let k = largest guards in
  (* then more for each name that may have it, where that is little *)
  let own_bound = Hashtbl.create 8 in
  let bound (v : var) = Option.value (Hashtbl.find_opt own_bound v.vid) ~default:k in
  if k < 47 then
    List.iter (fun (v : var) ->
        let wider = List.filter (fun w -> w > k) [ widest; 47; 31 ] in
        ignore (List.exists (fun w ->
            Hashtbl.replace own_bound v.vid w;
            same bound guards || (Hashtbl.remove own_bound v.vid; false)) wider)) (asked @ List.filter (fun v -> not (List.memq v asked)) guards);
  make bound guards

(* -- a body --------------------------------------------------------------------------- *)

(* What the copy of a loop is called in the report *)
let what = "ints within a bound"

let body cx (whole : stmt list) : stmt list =
  (* whether the name is read outside the loop: not by another loop that gives it its value in each round *)
  let outside_of (loop : stmt) (v : var) =
    let is (w : var) = w.vid = v.vid in
    let in_expr x = mentions_expr v x > 0 in
    let rec reads (s : stmt) =
      s != loop && match s.s with
      | (ForRange (w, _, _, _, b) | ForList (w, _, b) | ForIter (w, _, b)) when is w && not (List.exists (exists_stmt (fun s -> s == loop)) b) ->
        List.exists in_expr (stmt_exprs s)
      | AugLocal (w, _, _) when is w -> true
      | _ -> List.exists in_expr (stmt_exprs s) || List.exists (List.exists reads) (stmt_blocks s) in
    List.exists reads whole in
  let known = lazy (R.analyse ~params:[] whole) in
  (* the copy where its test holds: as it is, where nothing is asked *)
  let where at (b : bounded) inside other = match b.test with
    | Some test -> [ stmt_at at (If (test, inside, other)) ]
    | None -> inside in
  let rest_of at = Semantic.Context.new_var (Semantic.Names.hidden (Printf.sprintf "rest_%d_%d" at.A.line at.A.col)) TBool in
  let set rest b at = assign rest (bool_ b at) at in
  let rec block b = List.concat_map stmt b
  and stmt (s : stmt) : stmt list =
    match s.s with
    | If (types, typed, [ loop ]) when A.in_loop_copy s.sloc && not (A.in_loop_copy loop.sloc) -> (
      match List.partition is_loop typed with
      | [ copy ], _ ->
        candidate cx ~at:loop.sloc ~what ~keep:[ s ] (fun () ->
            let rec split pre = function
              | l :: post when l == copy -> (List.rev pre, post)
              | x :: tl -> split (x :: pre) tl
              | [] -> assert false in
            let pre, post = split [] typed in
            let may_stop = List.for_all (fun (s : stmt) -> match s.s with Assign (_, { e = Local _ | Call (Builtin { bk = AnyBox; _ }, _, _); _ }) -> true | _ -> false) post in
            let at = s.sloc in
            let rest = rest_of at in
            let b = bounded ~again:false ~known:(Lazy.force known) ~outside:(outside_of copy) ~may_stop ~rest copy in
            [ set rest true at;
              stmt_at at (If (types, pre @ where at b (set rest false at :: b.init @ [ b.loop ] @ b.back @ post) [], []));
              stmt_at at (If (local rest at, [ loop ], [])) ])
      | _ -> [ s ])
    | (While _ | ForRange _ | ForList _) when not (List.exists (exists_stmt is_loop) (List.concat (stmt_blocks s))) ->
      candidate cx ~at:s.sloc ~what ~keep:[ s ] (fun () ->
          let at = A.copied A.loop_copies s.sloc in
          let rest = rest_of s.sloc in
          let b = bounded ~again:true ~known:(Lazy.force known) ~outside:(outside_of s) ~may_stop:true ~rest s in
          if b.guarded then
            (if b.test = None then [] else [ set rest true at ])
            @ where at b (set rest false at :: b.init @ [ b.loop ] @ b.back) []
            @ [ stmt_at at (If (local rest at, [ s ], [])) ]
          else where at b (b.init @ [ b.loop ] @ b.back) [ s ])
    (* (an exception caught there would show the names as they were before the copy) *)
    | Try _ | With _ -> [ s ]
    | _ -> [ map_stmt Fun.id block s ] in
  if !Syntax.Int_mode.bigint && not !Fuse_prints.for_vm then begin
    Hashtbl.reset taken;
    List.iter (Hashtbl.iter (fun _ (v : var) -> Hashtbl.replace taken v.vname ())) [ read_in whole; written_in whole ];
    block whole
  end else whole

let rewrite : Rewrite.t = { name = "bounds"; body }
