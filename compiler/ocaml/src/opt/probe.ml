(* SPDX-License-Identifier: MIT *)
(* probe: a dict's value read and stored again under the same key looks the key up once.

     d[k] = d.get(k, c) + x                          d.add_or(k, c, x)
     if k in d: d[k] += x                            d.add_or(k, 0, x)
     else: d[k] = x                                  (and with `not in`, the other way round)

   Lemma (one lookup). Nothing between the lookup of the read and that of the store changes the
   dict or the key's place in it, so both find the same entry, or both none. Preconditions: d, k, c
   and x do nothing but give their values, and d and k are the same expressions both times;
   looking a key up runs none of the program's code (ints, strs, bools, Enums and tuples of those);
   the values are ints, floats or strs, whose + runs none either. In the second form the dict's
   values are ints, for which 0 + x is x (a float's 0.0 + -0.0 is not -0.0).

   With threads: add_or() is one operation, atomic as d[k] += x is, so it does what the two would with no
   other thread between them, one of the runs the program had. d and k are read once instead of twice, which
   is the run where nobody stored between. x is read before the lookup instead of after it, though: another
   thread's store into the dict could be seen without one it made before into what x reads. So x reads
   nothing that is shared (a local, a constant, arithmetic of those). *)

open Hir
open Rewrite
module A = Syntax.Ast
module B = Semantic.Builtins

(* The same expression, of those a second read of which gives what the first gave *)
let rec same (a : expr) (b : expr) =
  match (a.e, b.e) with
  | Local v, Local w -> v.vid = w.vid
  | Self, Self -> true
  | Field (x, _, f), Field (y, _, g) -> f == g && same x y
  | Int m, Int n -> m = n
  | Str s, Str t -> s = t
  | Bool p, Bool q -> p = q
  | EnumMember (e, i), EnumMember (f, j) -> e == f && i = j
  | TupleLit xs, TupleLit ys -> List.length xs = List.length ys && List.for_all2 same xs ys
  | _ -> false

let rec plain_key = function
  | TInt | TStr | TBool | TEnum _ -> true
  | TTuple ts -> List.for_all plain_key ts
  | _ -> false

let fact = B.method_fact ~allocates:(Some "stores into a dict, which can allocate") ~writes:true ~fails:false "add_or"

(* A store d[k] = x, as either statement makes it *)
let store (s : stmt) =
  match s.s with
  | SetIndex (({ ty = TDict _; _ } as d), k, x) -> Some (d, k, x)
  | ExprStmt { e = Call (Builtin { bk = DictSet; _ }, [ d; k; x ], _); _ } -> Some (d, k, x)
  | _ -> None

let get (x : expr) =
  match x.e with
  | Call (Builtin { bk = Runtime; info = { bcall = CMethod "get"; _ } }, [ ({ ty = TDict _; _ } as d); k; c ], _) -> Some (d, k, c)
  | _ -> None

let one_lookup (d : expr) (k : expr) (c : expr) (x : expr) at =
  let kt, vt = match d.ty with TDict (k, v) -> (k, v) | _ -> refuse "it is no dict" in
  if not (plain_key kt) then refuse "looking up a %s may run code" (ty_name kt);
  if not (List.mem vt [ TInt; TFloat; TStr ] && equal_ty c.ty vt && equal_ty x.ty vt) then refuse "its values are not ints, floats or strs";
  List.iter (fun (what, y) -> if not (quiet y) then refuse "its %s does more than give its value" what)
    [ ("dict", d); ("key", k); ("default", c); ("operand", x) ];
  if !Syntax.Threads.on && reads_shared x then refuse "its operand reads what another thread may change";
  stmt_at at (ExprStmt (B.call_rt fact TNone at [ d; k; c; x ]))

let int_values (d : expr) = match d.ty with TDict (_, TInt) -> true | _ -> false

let body cx (b : stmt list) =
  let rec expr x = map_children expr block x
  and block b = List.map (fun s -> stmt (map_stmt expr block s)) b
  and stmt (s : stmt) =
    let try_ what f = candidate cx ~at:s.sloc ~what ~keep:s f in
    let counted d k present absent =
      match (present, store absent) with
      | { s = AugIndex (d1, k1, A.Add, x); _ }, Some (d2, k2, y)
        when int_values d && same d d1 && same d d2 && same k k1 && same k k2 && same x y ->
        try_ "a key tested, then its value added to" (fun () -> one_lookup d k (mk (Int 0L) TInt s.sloc) x s.sloc)
      | _ -> s in
    let got g x =
      match (store s, g) with
      | Some (d, k, _), Some (d1, k1, c) when same d d1 && same k k1 ->
        Some (try_ "a value got, added to and stored" (fun () -> one_lookup d k c x s.sloc))
      | _ -> None in
    match s.s with
    | If ({ e = Call (Builtin { bk = Contains neg; _ }, [ d; k ], _); _ }, [ a ], [ b ]) -> if neg then counted d k b a else counted d k a b
    | _ -> (
      match store s with
      | Some (d, _, { e = Arith (A.Add, a, b); _ }) -> (
        match got (get a) b with
        | Some s -> s
        | None -> if int_values d then Option.value (got (get b) a) ~default:s else s)
      | _ -> s)
  in
  block b

let rewrite = { name = "probe"; body }
