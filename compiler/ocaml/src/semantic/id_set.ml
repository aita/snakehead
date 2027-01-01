(* SPDX-License-Identifier: MIT *)
(* Sets of ids for an analysis that follows the paths of a function (Defassign): what two of them have in common is found in
   as many steps as they differ in, for they share the rest. (Set.Make goes through both, at each `if` of a function of a thousand
   locals.) Tries by the bits of the id from the lowest (Okasaki and Gill, "Fast Mergeable Integer Maps"): of one set there is one tree. *)

type t =
  | Empty
  | Leaf of int
  | Branch of int * int * t * t  (** the bits below the one in which the two parts differ, that bit, those without it, those with it *)

let empty = Empty

let rec mem k = function
  | Empty -> false
  | Leaf j -> j = k
  | Branch (_, bit, a, b) -> mem k (if k land bit = 0 then a else b)

let below k bit = k land (bit - 1)

(* Two sets of ids that differ in a bit: [p] and [q] are ids, or the prefixes, of each *)
let join p s q t =
  let d = p lxor q in
  let bit = d land (-d) in
  if p land bit = 0 then Branch (below p bit, bit, s, t) else Branch (below p bit, bit, t, s)

let rec add k s = match s with
  | Empty -> Leaf k
  | Leaf j -> if j = k then s else join k (Leaf k) j s
  | Branch (p, bit, a, b) ->
    if below k bit <> p then join k (Leaf k) p s
    else if k land bit = 0 then (let a' = add k a in if a' == a then s else Branch (p, bit, a', b))
    else let b' = add k b in if b' == b then s else Branch (p, bit, a, b')

let branch p bit a b = match a, b with
  | Empty, t | t, Empty -> t
  | _ -> Branch (p, bit, a, b)

let rec remove k s = match s with
  | Empty -> Empty
  | Leaf j -> if j = k then Empty else s
  | Branch (p, bit, a, b) ->
    if below k bit <> p then s
    else if k land bit = 0 then (let a' = remove k a in if a' == a then s else branch p bit a' b)
    else let b' = remove k b in if b' == b then s else branch p bit a b'

(* Of two bits, whether [m] is the lower one (an id has 63, the last of which is below 0) *)
let lower m n = m <> n && n land (m - 1) = 0 && m land (n - 1) <> 0

let rec union s t =
  if s == t then s
  else match s, t with
    | Empty, t -> t
    | s, Empty -> s
    | Leaf k, t -> add k t
    | s, Leaf k -> add k s
    | Branch (p, m, a, b), Branch (q, n, c, d) ->
      if m = n && p = q then begin
        let x = union a c and y = union b d in
        if x == a && y == b then s else if x == c && y == d then t else Branch (p, m, x, y)
      end
      else if lower m n && below q m = p then
        if q land m = 0 then (let x = union a t in if x == a then s else Branch (p, m, x, b))
        else let y = union b t in if y == b then s else Branch (p, m, a, y)
      else if lower n m && below p n = q then
        if p land n = 0 then (let x = union s c in if x == c then t else Branch (q, n, x, d))
        else let y = union s d in if y == d then t else Branch (q, n, c, y)
      else join p s q t

let rec inter s t =
  if s == t then s
  else match s, t with
    | Empty, _ | _, Empty -> Empty
    | Leaf k, t -> if mem k t then s else Empty
    | s, Leaf k -> if mem k s then t else Empty
    | Branch (p, m, a, b), Branch (q, n, c, d) ->
      if m = n then
        if p <> q then Empty
        else begin
          let x = inter a c and y = inter b d in
          if x == a && y == b then s else if x == c && y == d then t else branch p m x y
        end
      else if lower m n then if below q m = p then inter (if q land m = 0 then a else b) t else Empty
      else if below p n = q then inter s (if p land n = 0 then c else d) else Empty

let rec subset s t =
  s == t
  || match s, t with
  | Empty, _ -> true
  | _, Empty -> false
  | Leaf k, t -> mem k t
  | Branch _, Leaf _ -> false
  | Branch (p, m, a, b), Branch (q, n, c, d) ->
    if m = n then p = q && subset a c && subset b d
    else lower n m && below p n = q && subset s (if p land n = 0 then c else d)

let equal s t = subset s t && subset t s
