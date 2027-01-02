(* SPDX-License-Identifier: MIT *)
(* fuse: a list a comprehension (or a generator expression) builds only for sum(), min(), max(),
   len() or sorted(), which takes all of it at once, is not built: the consumer's work is done on
   each element where it was appended; sorted() sorts the list itself instead of a copy.

   Lemma (fusion). Let the comprehension's statements make the list v empty once, before
   its loops, append to it in one place, and name it nowhere else. Then the elements are, in order,
   the values of the appended expression, and the consumer's step on an element may run right
   after the element's evaluation instead of after the last one's, where the step
   - raises nothing and runs none of the program's code (it adds, or compares, ints, floats, strs
     or tuples of those), so that it is seen by no element evaluated after it;
   - reads only what the consumer alone writes (hidden locals).
   Where an element's evaluation raises, the consumer's result is dropped with it, as the list was.
   An argument evaluated before the elements, as the call's order says, is evaluated before the loops.
   What the consumer does besides (its error on an empty list, the start and default values) stays
   after the loops, unless it is a constant.

   sum() of ints: exact (or modulo 2**64 or 2**32, by int in [build]), so the start may be added last.
   sum() of floats: the operations of CPython's compensated sum (snakehead::list_fsum), in its
   order. min(), max(): the first element, replaced by one that compares less (greater), so the
   same one among equals, and a nan only where it is first.

   With threads: every read of the comprehension stays, once and in its order, but for an element that
   len() does not need, a read whose value nothing sees. The list was reached by this thread alone, and
   the consumer's locals are, so what another thread stores between two elements is seen as before. *)

open Hir
open Rewrite
module A = Syntax.Ast
module B = Semantic.Builtins

let int_ n loc = mk (Int n) TInt loc
let float_ f loc = mk (Float (f, Printf.sprintf "%.1f" f)) TFloat loc
let bool_ b loc = mk (Bool b) TBool loc
let local (v : var) loc = mk (Local v) v.vty loc

(* Any value of a type whose < runs none of the program's code: what a local holds before its first
   element (never read). *)
let rec some_value loc (t : ty) =
  match t with
  | TInt -> int_ 0L loc
  | TFloat -> float_ 0.0 loc
  | TStr -> mk (Str "") TStr loc
  | TTuple ts -> mk (TupleLit (List.map (some_value loc) ts)) t loc
  | _ -> refuse "its elements are not ints, floats, strs or tuples of those"

(* The list [v] the statements [b] build, and nothing else of them reads: the block with the
   statements [first] in the place of the one making it, and those [step] makes of each element in
   the place of its append. *)
let replace_list (v : var) (b : stmt list) ~(first : loc -> stmt list) ~(step : loc -> expr -> stmt list) : stmt list =
  if not (plain v) then refuse "the list is shared with a nested function";
  if mentions v b <> 2 then refuse "the list is used for more than its elements";
  let made = ref 0 and appended = ref 0 in
  let rec block b = List.concat_map stmt b
  and stmt (s : stmt) =
    match s.s with
    | ExprStmt { e = Call (Builtin { bk = Append; _ }, [ { e = Local w; _ }; x ], _); _ } when w.vid = v.vid -> 
      incr appended;
      step (if x.loc.line > 0 then x.loc else s.sloc) x   (* (its line, where an error in it is reported) *)
    | _ -> [ map_stmt Fun.id block s ] in
  let b = List.concat_map (fun (s : stmt) ->
      match s.s with
      | Assign (w, { e = ListLit []; _ }) when w.vid = v.vid -> incr made; first s.sloc
      | _ -> stmt s) b in
  if !made <> 1 || !appended <> 1 then refuse "the list is not one comprehension's";
  b

(* A value that is the same whenever it is read while the comprehension [b] runs, and whose
   evaluation does nothing else. *)
let rec settled (b : stmt list) (x : expr) =
  match x.e with
  | Int _ | BigInt _ | Float _ | Str _ | Bool _ | None_ -> true
  | Neg y | ToFloat y -> (match y.e with Int _ | Float _ -> settled b y | _ -> false)
  | Local v -> plain v && not (writes v b)
  | FuncRef _ -> true
  | _ -> false

(* An element as a local the step may read twice: itself, or [item] and the statement that sets it *)
let held (item : var) at (x : expr) =
  match x.e with
  | Local w when plain w -> (x, [])
  | _ -> (local item at, [ stmt_at at (Assign (item, x)) ])

let not_ x = mk (Not x) TBool x.loc

(* sum() of ints *)
let sum_ints (v : var) b start loc =
  let total = hidden "sum_of" ~of_:v TInt in
  let zero, after = match start with
    | None -> (int_ 0L, None)
    | Some s when settled b s -> ((fun _ -> s), None)
    | Some s -> (int_ 0L, Some s) in
  let b = replace_list v b
      ~first:(fun at -> [ stmt_at at (Assign (total, zero at)) ])
      ~step:(fun at x -> [ stmt_at at (AugLocal (total, A.Add, x)) ]) in
  let sum = mk (Comp (b, total)) TInt loc in
  match after with None -> sum | Some s -> mk (Arith (A.Add, sum, s)) TInt loc

(* Whether the program is compiled for the VM (Opt.run) *)
let for_vm = ref false

(* sum() of floats: Neumaier's sum, as list_fsum *)
let sum_floats (v : var) b start loc =
  if !for_vm then refuse "the VM's own sum of floats takes fewer instructions";
  if not (settled b start) then refuse "its start is evaluated after the elements";
  let var role = hidden role ~of_:v TFloat in
  let f = var "sum_of" and c = var "low_of" and x = var "item_of" and t = var "next_of" in
  let arith op a b = mk (Arith (op, a, b)) TFloat a.loc in
  let abs_ a = B.call Abs TFloat a.loc [ a ] in
  let step at elt =
    let l v = local v at in
    let set v e = stmt_at at (Assign (v, e)) in
    let x, first = held x at elt in
    let low a b = [ stmt_at at (AugLocal (c, A.Add, arith A.Add (arith A.Sub a (l t)) b)) ] in
    first
    @ [ set t (arith A.Add (l f) x);
        stmt_at at (If (mk (Compare (A.GtE, abs_ (l f), abs_ x)) TBool at, low (l f) x, low x (l f)));
        set f (l t) ] in
  let b = replace_list v b ~step
      ~first:(fun at -> [ stmt_at at (Assign (f, start)); stmt_at at (Assign (c, float_ 0.0 at)) ]) in
  let l v = local v loc in
  (* c is not zero, and finite: c - c is 0.0, a nan otherwise *)
  let added = mk (And [ mk (Compare (A.NotEq, l c, float_ 0.0 loc)) TBool loc;
                        mk (Compare (A.Eq, arith A.Sub (l c) (l c), float_ 0.0 loc)) TBool loc ]) TBool loc in
  mk (Comp (b @ [ stmt_at loc (If (added, [ stmt_at loc (AugLocal (f, A.Add, l c)) ], [])) ], f)) TFloat loc

(* min() and max(): [empty] gives the value of an empty list, or its error *)
let extreme ~least (v : var) b elt_ty ~empty loc =
  let best = hidden (if least then "min_of" else "max_of") ~of_:v elt_ty in
  let seen = hidden "seen_of" ~of_:v TBool and item = hidden "item_of" ~of_:v elt_ty in
  let start = some_value loc elt_ty in
  let step at elt =
    let set v e = stmt_at at (Assign (v, e)) in
    let x, first = held item at elt in
    let better = if least then mk (Compare (A.Lt, x, local best at)) TBool at else mk (Compare (A.Lt, local best at, x)) TBool at in
    first @ [ stmt_at at (If (not_ (local seen at), [ set best x; set seen (bool_ true at) ],
                             [ stmt_at at (If (better, [ set best x ], [])) ])) ] in
  let b = replace_list v b ~step
      ~first:(fun at -> [ stmt_at at (Assign (best, { start with loc = at })); stmt_at at (Assign (seen, bool_ false at)) ]) in
  mk (Comp (b @ [ stmt_at loc (If (not_ (local seen loc), [ stmt_at loc (Assign (best, empty)) ], [])) ], best)) elt_ty loc

let count (v : var) b loc =
  let n = hidden "len_of" ~of_:v TInt in
  let step at (x : expr) =
    let one = stmt_at at (AugLocal (n, A.Add, int_ 1L at)) in
    if quiet x then [ one ] else [ stmt_at at (Assign (hidden "item_of" ~of_:v x.ty, x)); one ] in
  let b = replace_list v b ~step ~first:(fun at -> [ stmt_at at (Assign (n, int_ 0L at)) ]) in
  mk (Comp (b, n)) TInt loc

(* The list sorted where it is: what list.sort() is to sorted() *)
let sort_in_place (v : var) b (rest : expr list) order ~by loc =
  let b = replace_list v b
      ~first:(fun at -> [ stmt_at at (Assign (v, mk (ListLit []) v.vty at)) ])
      ~step:(fun at x -> [ stmt_at at (ExprStmt (B.call Append TNone at [ local v at; x ])) ]) in
  let info =
    if by then B.method_fact ~allocates:(Some "sorts a list by a key, which allocates the keys") ~writes:true ~fails:true "sort_by"
    else B.method_fact ~allocates:(Some "sorts a list, which can allocate (the merge area)") ~writes:true ~fails:false "sort" in
  mk (Comp (b @ [ stmt_at loc (ExprStmt (B.call_rt_ info TNone loc (local v loc :: rest) order)) ], v)) v.vty loc

(* The list a comprehension gives; not one the program names (len(xs := [...])) *)
let anonymous (v : var) = not (Semantic.Hold.reads_as_local v)

(* A consumer's call has an order of evaluation: where the source of the elements is an iterator, its other
   arguments run before the elements are taken (Check_comprehensions.taken_after). Those of [args] that [order] puts before
   the first, the list the statements [b] build: the statements that hold in locals what is not settled, and the
   arguments after the first with those locals. *)
let evaluated_first (b : stmt list) (v : var) (args : expr list) order =
  let rec before = function [] | 0 :: _ -> [] | i :: rest -> i :: before rest in
  let first = List.filter (fun i -> i < List.length args) (before order) in
  let holds = List.filter_map (fun i ->
      let x = List.nth args i in
      if settled b x then None
      else begin
        (match x.ty with TFunc _ -> refuse "its key= is made before the elements" | _ -> ());
        Some (i, x, hidden (Printf.sprintf "arg%d_of" i) ~of_:v x.ty)
      end) first in
  (List.map (fun (_, (x : expr), h) -> stmt_at x.loc (Assign (h, x))) holds,
   List.tl (List.mapi (fun i (x : expr) ->
       match List.find_opt (fun (j, _, _) -> i = j) holds with Some (_, _, h) -> local h x.loc | None -> x) args))

let body cx (b : stmt list) =
  let rec expr (x : expr) =
    let x = map_children expr block x in
    let consumer what f = candidate cx ~at:x.loc ~what:(what ^ "() of a comprehension") ~keep:x f in
    match x.e with
    | Call (Builtin { bk = Len; _ }, [ { e = Comp (b, ({ vty = TList _; _ } as v)); _ } ], _) when anonymous v -> consumer "len" (fun () -> count v b x.loc)
    | Call ((Builtin { bk = Runtime; info = { bcall = CFunc name; _ } } as callee), ({ e = Comp (b, ({ vty = TList t; _ } as v)); _ } as list) :: rest, order) when anonymous v -> (
      let consumer what f = consumer what (fun () ->
          let held, rest = evaluated_first b v (list :: rest) order in
          let made = f rest in
          match (held, made.e) with
          | [], _ -> made
          | _, Comp (b, res) -> { made with e = Comp (held @ b, res) }
          | _ -> refuse "its start is evaluated before the elements") in
      let on_empty () = mk (Call (callee, [ { list with e = ListLit [] } ], order)) x.ty x.loc in
      let or_default which d =
        if not (equal_ty x.ty t) then refuse "its default is of another type than the elements";
        if not (settled b d) then refuse "its default is not a constant or a local";
        extreme ~least:(which = `Min) v b t ~empty:d x.loc in
      match (name, rest) with
      | "snakehead::list_sum", ([] | [ _ ]) -> consumer "sum" (fun rest -> sum_ints v b (List.nth_opt rest 0) x.loc)
      | "snakehead::list_fsum", [ _ ] -> consumer "sum" (fun rest -> sum_floats v b (List.hd rest) x.loc)
      | "snakehead::list_min", [] -> consumer "min" (fun _ -> extreme ~least:true v b t ~empty:(on_empty ()) x.loc)
      | "snakehead::list_max", [] -> consumer "max" (fun _ -> extreme ~least:false v b t ~empty:(on_empty ()) x.loc)
      | "snakehead::list_min_or", [ _ ] -> consumer "min" (fun rest -> or_default `Min (List.hd rest))
      | "snakehead::list_max_or", [ _ ] -> consumer "max" (fun rest -> or_default `Max (List.hd rest))
      | ("snakehead::list_min_by" | "snakehead::list_max_by"), _ ->
        consumer (if name = "snakehead::list_min_by" then "min" else "max") (fun _ -> refuse "its key= runs code between the elements")
      | "snakehead::sorted", [ _ ] -> consumer "sorted" (fun rest -> sort_in_place v b rest order ~by:false x.loc)
      | "snakehead::sorted_by", [ _; _ ] -> consumer "sorted" (fun rest -> sort_in_place v b rest order ~by:true x.loc)
      | _ -> x)
    | _ -> x
  and block b = List.map (map_stmt expr block) b in
  block b

let rewrite = { name = "fuse"; body }
