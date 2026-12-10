
(** val negb : bool -> bool **)

let negb = function
| true -> false
| false -> true

(** val fst : ('a1 * 'a2) -> 'a1 **)

let fst = function
| (x, _) -> x

(** val snd : ('a1 * 'a2) -> 'a2 **)

let snd = function
| (_, y) -> y

(** val length : 'a1 list -> int **)

let rec length = function
| [] -> 0
| _ :: l' -> Stdlib.Int.succ (length l')

(** val app : 'a1 list -> 'a1 list -> 'a1 list **)

let rec app l m =
  match l with
  | [] -> m
  | a :: l1 -> a :: (app l1 m)

type comparison =
| Eq
| Lt
| Gt

module Coq__1 = struct
 (** val add : int -> int -> int **)

 let rec add = (+)
end
include Coq__1

(** val eqb : bool -> bool -> bool **)

let eqb b1 b2 =
  if b1 then b2 else if b2 then false else true

module Nat =
 struct
  (** val ltb : int -> int -> bool **)

  let ltb n0 m =
    (<=) (Stdlib.Int.succ n0) m
 end

module Pos =
 struct
  (** val succ : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec succ x =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p -> (fun p -> Big_int_Z.shift_left_big_int p 1) (succ p))
      (fun p ->
      (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
      p)
      (fun _ -> (fun p -> Big_int_Z.shift_left_big_int p 1)
      Big_int_Z.unit_big_int)
      x

  (** val add :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec add x y =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q -> (fun p -> Big_int_Z.shift_left_big_int p 1)
        (add_carry p q))
        (fun q ->
        (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        (add p q))
        (fun _ -> (fun p -> Big_int_Z.shift_left_big_int p 1) (succ p))
        y)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q ->
        (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        (add p q))
        (fun q -> (fun p -> Big_int_Z.shift_left_big_int p 1)
        (add p q))
        (fun _ ->
        (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        p)
        y)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q -> (fun p -> Big_int_Z.shift_left_big_int p 1)
        (succ q))
        (fun q ->
        (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        q)
        (fun _ -> (fun p -> Big_int_Z.shift_left_big_int p 1)
        Big_int_Z.unit_big_int)
        y)
      x

  (** val add_carry :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  and add_carry x y =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q ->
        (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        (add_carry p q))
        (fun q -> (fun p -> Big_int_Z.shift_left_big_int p 1)
        (add_carry p q))
        (fun _ ->
        (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        (succ p))
        y)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q -> (fun p -> Big_int_Z.shift_left_big_int p 1)
        (add_carry p q))
        (fun q ->
        (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        (add p q))
        (fun _ -> (fun p -> Big_int_Z.shift_left_big_int p 1) (succ p))
        y)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q ->
        (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        (succ q))
        (fun q -> (fun p -> Big_int_Z.shift_left_big_int p 1)
        (succ q))
        (fun _ ->
        (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        Big_int_Z.unit_big_int)
        y)
      x

  (** val pred_double : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec pred_double x =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p ->
      (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
      ((fun p -> Big_int_Z.shift_left_big_int p 1) p))
      (fun p ->
      (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
      (pred_double p))
      (fun _ -> Big_int_Z.unit_big_int)
      x

  (** val pred_N : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let pred_N x =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p -> ((fun p -> Big_int_Z.shift_left_big_int p 1) p))
      (fun p -> (pred_double p))
      (fun _ -> Big_int_Z.zero_big_int)
      x

  (** val mul :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec mul x y =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p ->
      add y ((fun p -> Big_int_Z.shift_left_big_int p 1) (mul p y)))
      (fun p -> (fun p -> Big_int_Z.shift_left_big_int p 1)
      (mul p y))
      (fun _ -> y)
      x

  (** val iter : ('a1 -> 'a1) -> 'a1 -> Big_int_Z.big_int -> 'a1 **)

  let rec iter f x n0 =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun n' -> f (iter f (iter f x n') n'))
      (fun n' -> iter f (iter f x n') n')
      (fun _ -> f x)
      n0

  (** val div2 : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let div2 p =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p0 -> p0)
      (fun p0 -> p0)
      (fun _ -> Big_int_Z.unit_big_int)
      p

  (** val div2_up : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let div2_up p =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p0 -> succ p0)
      (fun p0 -> p0)
      (fun _ -> Big_int_Z.unit_big_int)
      p

  (** val compare_cont :
      comparison -> Big_int_Z.big_int -> Big_int_Z.big_int -> comparison **)

  let rec compare_cont r x y =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q -> compare_cont r p q)
        (fun q -> compare_cont Gt p q)
        (fun _ -> Gt)
        y)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q -> compare_cont Lt p q)
        (fun q -> compare_cont r p q)
        (fun _ -> Gt)
        y)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun _ -> Lt)
        (fun _ -> Lt)
        (fun _ -> r)
        y)
      x

  (** val compare : Big_int_Z.big_int -> Big_int_Z.big_int -> comparison **)

  let compare =
    compare_cont Eq

  (** val eqb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool **)

  let rec eqb p q =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q0 -> eqb p0 q0)
        (fun _ -> false)
        (fun _ -> false)
        q)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun _ -> false)
        (fun q0 -> eqb p0 q0)
        (fun _ -> false)
        q)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun _ -> false)
        (fun _ -> false)
        (fun _ -> true)
        q)
      p

  (** val coq_Nsucc_double : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let coq_Nsucc_double x =
    (fun fO fp n -> if Big_int_Z.sign_big_int n <= 0 then fO () else fp n)
      (fun _ -> Big_int_Z.unit_big_int)
      (fun p ->
      ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
      p))
      x

  (** val coq_Ndouble : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let coq_Ndouble n0 =
    (fun fO fp n -> if Big_int_Z.sign_big_int n <= 0 then fO () else fp n)
      (fun _ -> Big_int_Z.zero_big_int)
      (fun p -> ((fun p -> Big_int_Z.shift_left_big_int p 1) p))
      n0

  (** val coq_lor :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec coq_lor p q =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q0 ->
        (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        (coq_lor p0 q0))
        (fun q0 ->
        (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        (coq_lor p0 q0))
        (fun _ -> p)
        q)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q0 ->
        (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        (coq_lor p0 q0))
        (fun q0 -> (fun p -> Big_int_Z.shift_left_big_int p 1)
        (coq_lor p0 q0))
        (fun _ ->
        (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        p0)
        q)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun _ -> q)
        (fun q0 ->
        (fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        q0)
        (fun _ -> q)
        q)
      p

  (** val coq_land :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec coq_land p q =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q0 -> coq_Nsucc_double (coq_land p0 q0))
        (fun q0 -> coq_Ndouble (coq_land p0 q0))
        (fun _ -> Big_int_Z.unit_big_int)
        q)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q0 -> coq_Ndouble (coq_land p0 q0))
        (fun q0 -> coq_Ndouble (coq_land p0 q0))
        (fun _ -> Big_int_Z.zero_big_int)
        q)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun _ -> Big_int_Z.unit_big_int)
        (fun _ -> Big_int_Z.zero_big_int)
        (fun _ -> Big_int_Z.unit_big_int)
        q)
      p

  (** val ldiff :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec ldiff p q =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q0 -> coq_Ndouble (ldiff p0 q0))
        (fun q0 -> coq_Nsucc_double (ldiff p0 q0))
        (fun _ -> ((fun p -> Big_int_Z.shift_left_big_int p 1) p0))
        q)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q0 -> coq_Ndouble (ldiff p0 q0))
        (fun q0 -> coq_Ndouble (ldiff p0 q0))
        (fun _ -> p)
        q)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun _ -> Big_int_Z.zero_big_int)
        (fun _ -> Big_int_Z.unit_big_int)
        (fun _ -> Big_int_Z.zero_big_int)
        q)
      p

  (** val coq_lxor :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec coq_lxor p q =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q0 -> coq_Ndouble (coq_lxor p0 q0))
        (fun q0 -> coq_Nsucc_double (coq_lxor p0 q0))
        (fun _ -> ((fun p -> Big_int_Z.shift_left_big_int p 1) p0))
        q)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q0 -> coq_Nsucc_double (coq_lxor p0 q0))
        (fun q0 -> coq_Ndouble (coq_lxor p0 q0))
        (fun _ ->
        ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        p0))
        q)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q0 -> ((fun p -> Big_int_Z.shift_left_big_int p 1) q0))
        (fun q0 ->
        ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
        q0))
        (fun _ -> Big_int_Z.zero_big_int)
        q)
      p

  (** val iter_op : ('a1 -> 'a1 -> 'a1) -> Big_int_Z.big_int -> 'a1 -> 'a1 **)

  let rec iter_op op p a =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p0 -> op a (iter_op op p0 (op a a)))
      (fun p0 -> iter_op op p0 (op a a))
      (fun _ -> a)
      p

  (** val to_nat : Big_int_Z.big_int -> int **)

  let to_nat x =
    iter_op Coq__1.add x (Stdlib.Int.succ 0)

  (** val of_succ_nat : int -> Big_int_Z.big_int **)

  let rec of_succ_nat n0 =
    (fun fO fS n -> if n=0 then fO () else fS (n-1))
      (fun _ -> Big_int_Z.unit_big_int)
      (fun x -> succ (of_succ_nat x))
      n0
 end

module Coq_Pos =
 struct
  (** val succ : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec succ = Big_int_Z.succ_big_int

  (** val size : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec size p =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p0 -> succ (size p0))
      (fun p0 -> succ (size p0))
      (fun _ -> Big_int_Z.unit_big_int)
      p
 end

module N =
 struct
  (** val succ_pos : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let succ_pos n0 =
    (fun fO fp n -> if Big_int_Z.sign_big_int n <= 0 then fO () else fp n)
      (fun _ -> Big_int_Z.unit_big_int)
      (fun p -> Pos.succ p)
      n0

  (** val coq_lor :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let coq_lor n0 m =
    (fun fO fp n -> if Big_int_Z.sign_big_int n <= 0 then fO () else fp n)
      (fun _ -> m)
      (fun p ->
      (fun fO fp n -> if Big_int_Z.sign_big_int n <= 0 then fO () else fp n)
        (fun _ -> n0)
        (fun q -> (Pos.coq_lor p q))
        m)
      n0

  (** val coq_land :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let coq_land n0 m =
    (fun fO fp n -> if Big_int_Z.sign_big_int n <= 0 then fO () else fp n)
      (fun _ -> Big_int_Z.zero_big_int)
      (fun p ->
      (fun fO fp n -> if Big_int_Z.sign_big_int n <= 0 then fO () else fp n)
        (fun _ -> Big_int_Z.zero_big_int)
        (fun q -> Pos.coq_land p q)
        m)
      n0

  (** val ldiff :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let ldiff n0 m =
    (fun fO fp n -> if Big_int_Z.sign_big_int n <= 0 then fO () else fp n)
      (fun _ -> Big_int_Z.zero_big_int)
      (fun p ->
      (fun fO fp n -> if Big_int_Z.sign_big_int n <= 0 then fO () else fp n)
        (fun _ -> n0)
        (fun q -> Pos.ldiff p q)
        m)
      n0

  (** val coq_lxor :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let coq_lxor n0 m =
    (fun fO fp n -> if Big_int_Z.sign_big_int n <= 0 then fO () else fp n)
      (fun _ -> m)
      (fun p ->
      (fun fO fp n -> if Big_int_Z.sign_big_int n <= 0 then fO () else fp n)
        (fun _ -> n0)
        (fun q -> Pos.coq_lxor p q)
        m)
      n0
 end

module Z =
 struct
  (** val double : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let double x =
    (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
      (fun _ -> Big_int_Z.zero_big_int)
      (fun p -> ((fun p -> Big_int_Z.shift_left_big_int p 1) p))
      (fun p -> Big_int_Z.minus_big_int
      ((fun p -> Big_int_Z.shift_left_big_int p 1) p))
      x

  (** val succ_double : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let succ_double x =
    (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
      (fun _ -> Big_int_Z.unit_big_int)
      (fun p ->
      ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
      p))
      (fun p -> Big_int_Z.minus_big_int (Pos.pred_double p))
      x

  (** val pred_double : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let pred_double x =
    (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
      (fun _ -> Big_int_Z.minus_big_int Big_int_Z.unit_big_int)
      (fun p -> (Pos.pred_double p))
      (fun p -> Big_int_Z.minus_big_int
      ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
      p))
      x

  (** val pos_sub :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec pos_sub x y =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q -> double (pos_sub p q))
        (fun q -> succ_double (pos_sub p q))
        (fun _ -> ((fun p -> Big_int_Z.shift_left_big_int p 1) p))
        y)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q -> pred_double (pos_sub p q))
        (fun q -> double (pos_sub p q))
        (fun _ -> (Pos.pred_double p))
        y)
      (fun _ ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun q -> Big_int_Z.minus_big_int
        ((fun p -> Big_int_Z.shift_left_big_int p 1) q))
        (fun q -> Big_int_Z.minus_big_int (Pos.pred_double q))
        (fun _ -> Big_int_Z.zero_big_int)
        y)
      x

  (** val add :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let add = Big_int_Z.add_big_int

  (** val opp : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let opp = Big_int_Z.minus_big_int

  (** val sub :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let sub = Big_int_Z.sub_big_int

  (** val mul :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let mul = Big_int_Z.mult_big_int

  (** val pow_pos :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let pow_pos z0 =
    Pos.iter (mul z0) Big_int_Z.unit_big_int

  (** val pow :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let pow x y =
    (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
      (fun _ -> Big_int_Z.unit_big_int)
      (fun p -> pow_pos x p)
      (fun _ -> Big_int_Z.zero_big_int)
      y

  (** val compare : Big_int_Z.big_int -> Big_int_Z.big_int -> comparison **)

  let compare = (fun x y -> let s = Big_int_Z.compare_big_int x y in
  if s = 0 then Eq else if s < 0 then Lt else Gt)

  (** val leb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool **)

  let leb x y =
    match compare x y with
    | Gt -> false
    | _ -> true

  (** val ltb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool **)

  let ltb x y =
    match compare x y with
    | Lt -> true
    | _ -> false

  (** val eqb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool **)

  let eqb = Big_int_Z.eq_big_int

  (** val to_nat : Big_int_Z.big_int -> int **)

  let to_nat z0 =
    (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
      (fun _ -> 0)
      (fun p -> Pos.to_nat p)
      (fun _ -> 0)
      z0

  (** val of_nat : int -> Big_int_Z.big_int **)

  let of_nat n0 =
    (fun fO fS n -> if n=0 then fO () else fS (n-1))
      (fun _ -> Big_int_Z.zero_big_int)
      (fun n1 -> (Pos.of_succ_nat n1))
      n0

  (** val of_N : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let of_N = (fun p -> p)

  (** val pos_div_eucl :
      Big_int_Z.big_int -> Big_int_Z.big_int ->
      Big_int_Z.big_int * Big_int_Z.big_int **)

  let rec pos_div_eucl a b =
    (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
      (fun a' ->
      let (q, r) = pos_div_eucl a' b in
      let r' =
        add
          (mul ((fun p -> Big_int_Z.shift_left_big_int p 1)
            Big_int_Z.unit_big_int) r)
          Big_int_Z.unit_big_int
      in
      if ltb r' b
      then ((mul ((fun p -> Big_int_Z.shift_left_big_int p 1)
              Big_int_Z.unit_big_int) q),
             r')
      else ((add
              (mul ((fun p -> Big_int_Z.shift_left_big_int p 1)
                Big_int_Z.unit_big_int) q)
              Big_int_Z.unit_big_int),
             (sub r' b)))
      (fun a' ->
      let (q, r) = pos_div_eucl a' b in
      let r' =
        mul ((fun p -> Big_int_Z.shift_left_big_int p 1)
          Big_int_Z.unit_big_int) r
      in
      if ltb r' b
      then ((mul ((fun p -> Big_int_Z.shift_left_big_int p 1)
              Big_int_Z.unit_big_int) q),
             r')
      else ((add
              (mul ((fun p -> Big_int_Z.shift_left_big_int p 1)
                Big_int_Z.unit_big_int) q)
              Big_int_Z.unit_big_int),
             (sub r' b)))
      (fun _ ->
      if leb ((fun p -> Big_int_Z.shift_left_big_int p 1)
           Big_int_Z.unit_big_int) b
      then (Big_int_Z.zero_big_int, Big_int_Z.unit_big_int)
      else (Big_int_Z.unit_big_int, Big_int_Z.zero_big_int))
      a

  (** val div_eucl :
      Big_int_Z.big_int -> Big_int_Z.big_int ->
      Big_int_Z.big_int * Big_int_Z.big_int **)

  let div_eucl = Big_int_Z.(fun x y ->
  match sign_big_int y with
  | 0 -> (zero_big_int, x)
  | 1 -> quomod_big_int x y
  | _ -> let (q, r) = quomod_big_int (add_int_big_int (-1) x) y in
          (add_int_big_int (-1) q, add_big_int (add_int_big_int 1 y) r))

  (** val div :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let div = Big_int_Z.(fun x y ->
  match sign_big_int y with
  | 0 -> zero_big_int
  | 1 -> div_big_int x y
  | _ -> add_int_big_int (-1) (div_big_int (add_int_big_int (-1) x) y))

  (** val modulo :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let modulo = Big_int_Z.(fun x y ->
  match sign_big_int y with
  | 0 -> x
  | 1 -> mod_big_int x y
  | _ -> add_big_int y (add_int_big_int 1 (mod_big_int (add_int_big_int (-1) x) y)))

  (** val div2 : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let div2 z0 =
    (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
      (fun _ -> Big_int_Z.zero_big_int)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun _ -> (Pos.div2 p))
        (fun _ -> (Pos.div2 p))
        (fun _ -> Big_int_Z.zero_big_int)
        p)
      (fun p -> Big_int_Z.minus_big_int (Pos.div2_up p))
      z0

  (** val shiftl :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let shiftl = Big_int_Z.(fun x y ->
  let y = int_of_big_int y in
  if y < 0 then shift_right_big_int x (-y)
  else shift_left_big_int x y)

  (** val shiftr :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let shiftr = Big_int_Z.(fun x y ->
  let y = int_of_big_int y in
  if y < 0 then shift_left_big_int x (-y)
  else shift_right_big_int x y)

  (** val coq_lor :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let coq_lor a b =
    (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
      (fun _ -> b)
      (fun a0 ->
      (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
        (fun _ -> a)
        (fun b0 -> (Pos.coq_lor a0 b0))
        (fun b0 -> Big_int_Z.minus_big_int
        (N.succ_pos (N.ldiff (Pos.pred_N b0) a0)))
        b)
      (fun a0 ->
      (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
        (fun _ -> a)
        (fun b0 -> Big_int_Z.minus_big_int
        (N.succ_pos (N.ldiff (Pos.pred_N a0) b0)))
        (fun b0 -> Big_int_Z.minus_big_int
        (N.succ_pos (N.coq_land (Pos.pred_N a0) (Pos.pred_N b0))))
        b)
      a

  (** val coq_land :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let coq_land a b =
    (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
      (fun _ -> Big_int_Z.zero_big_int)
      (fun a0 ->
      (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
        (fun _ -> Big_int_Z.zero_big_int)
        (fun b0 -> of_N (Pos.coq_land a0 b0))
        (fun b0 -> of_N (N.ldiff a0 (Pos.pred_N b0)))
        b)
      (fun a0 ->
      (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
        (fun _ -> Big_int_Z.zero_big_int)
        (fun b0 -> of_N (N.ldiff b0 (Pos.pred_N a0)))
        (fun b0 -> Big_int_Z.minus_big_int
        (N.succ_pos (N.coq_lor (Pos.pred_N a0) (Pos.pred_N b0))))
        b)
      a

  (** val coq_lxor :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let coq_lxor a b =
    (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
      (fun _ -> b)
      (fun a0 ->
      (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
        (fun _ -> a)
        (fun b0 -> of_N (Pos.coq_lxor a0 b0))
        (fun b0 -> Big_int_Z.minus_big_int
        (N.succ_pos (N.coq_lxor a0 (Pos.pred_N b0))))
        b)
      (fun a0 ->
      (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
        (fun _ -> a)
        (fun b0 -> Big_int_Z.minus_big_int
        (N.succ_pos (N.coq_lxor (Pos.pred_N a0) b0)))
        (fun b0 -> of_N (N.coq_lxor (Pos.pred_N a0) (Pos.pred_N b0)))
        b)
      a

  (** val abs : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let abs = Big_int_Z.abs_big_int

  (** val log2 : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let log2 z0 =
    (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
      (fun _ -> Big_int_Z.zero_big_int)
      (fun p0 ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun p -> (Coq_Pos.size p))
        (fun p -> (Coq_Pos.size p))
        (fun _ -> Big_int_Z.zero_big_int)
        p0)
      (fun _ -> Big_int_Z.zero_big_int)
      z0
 end

(** val map : ('a1 -> 'a2) -> 'a1 list -> 'a2 list **)

let rec map f = function
| [] -> []
| a :: l0 -> (f a) :: (map f l0)

(** val seq : int -> int -> int list **)

let rec seq start len =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> [])
    (fun len0 -> start :: (seq (Stdlib.Int.succ start) len0))
    len

(** val repeat : 'a1 -> int -> 'a1 list **)

let rec repeat x n0 =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> [])
    (fun k -> x :: (repeat x k))
    n0

(** val nth : int -> 'a1 list -> 'a1 -> 'a1 **)

let rec nth n0 l default =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> match l with
              | [] -> default
              | x :: _ -> x)
    (fun m -> match l with
              | [] -> default
              | _ :: l' -> nth m l' default)
    n0

(** val nth_error : 'a1 list -> int -> 'a1 option **)

let rec nth_error l n0 =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> match l with
              | [] -> None
              | x :: _ -> Some x)
    (fun n1 -> match l with
               | [] -> None
               | _ :: l' -> nth_error l' n1)
    n0

(** val remove : ('a1 -> 'a1 -> bool) -> 'a1 -> 'a1 list -> 'a1 list **)

let rec remove eq_dec x = function
| [] -> []
| y :: tl ->
  if eq_dec x y then remove eq_dec x tl else y :: (remove eq_dec x tl)

(** val concat : 'a1 list list -> 'a1 list **)

let rec concat = function
| [] -> []
| x :: l0 -> app x (concat l0)

(** val flat_map : ('a1 -> 'a2 list) -> 'a1 list -> 'a2 list **)

let rec flat_map f = function
| [] -> []
| x :: l0 -> app (f x) (flat_map f l0)

(** val fold_left : ('a1 -> 'a2 -> 'a1) -> 'a2 list -> 'a1 -> 'a1 **)

let rec fold_left f l a0 =
  match l with
  | [] -> a0
  | b :: l0 -> fold_left f l0 (f a0 b)

(** val existsb : ('a1 -> bool) -> 'a1 list -> bool **)

let rec existsb f = function
| [] -> false
| a :: l0 -> (||) (f a) (existsb f l0)

(** val forallb : ('a1 -> bool) -> 'a1 list -> bool **)

let rec forallb f = function
| [] -> true
| a :: l0 -> (&&) (f a) (forallb f l0)

(** val filter : ('a1 -> bool) -> 'a1 list -> 'a1 list **)

let rec filter f = function
| [] -> []
| x :: l0 -> if f x then x :: (filter f l0) else filter f l0

type ty =
| TInt
| TBool
| TNone
| TStr
| TClass of int
| TOptional of int
| TList of ty

type exc =
| BaseException
| Exception
| ArithmeticError
| ZeroDivisionError
| NameError
| UnboundLocalError
| TypeError
| ValueError
| LookupError
| IndexError

(** val exc_beq : exc -> exc -> bool **)

let exc_beq x y =
  match x with
  | BaseException -> (match y with
                      | BaseException -> true
                      | _ -> false)
  | Exception -> (match y with
                  | Exception -> true
                  | _ -> false)
  | ArithmeticError -> (match y with
                        | ArithmeticError -> true
                        | _ -> false)
  | ZeroDivisionError -> (match y with
                          | ZeroDivisionError -> true
                          | _ -> false)
  | NameError -> (match y with
                  | NameError -> true
                  | _ -> false)
  | UnboundLocalError -> (match y with
                          | UnboundLocalError -> true
                          | _ -> false)
  | TypeError -> (match y with
                  | TypeError -> true
                  | _ -> false)
  | ValueError -> (match y with
                   | ValueError -> true
                   | _ -> false)
  | LookupError -> (match y with
                    | LookupError -> true
                    | _ -> false)
  | IndexError -> (match y with
                   | IndexError -> true
                   | _ -> false)

(** val exc_mro : exc -> exc list **)

let exc_mro = function
| BaseException -> BaseException :: []
| Exception -> Exception :: (BaseException :: [])
| ZeroDivisionError ->
  ZeroDivisionError :: (ArithmeticError :: (Exception :: (BaseException :: [])))
| UnboundLocalError ->
  UnboundLocalError :: (NameError :: (Exception :: (BaseException :: [])))
| IndexError ->
  IndexError :: (LookupError :: (Exception :: (BaseException :: [])))
| x0 -> x0 :: (Exception :: (BaseException :: []))

type callee =
| Func of int
| Ctor of int * int

type binop =
| Add
| Sub
| Mult
| FloorDiv
| Mod
| Pow
| LShift
| RShift
| BitAnd
| BitOr
| BitXor

type cmpop =
| Eq0
| NotEq
| Lt0
| LtE
| Gt0
| GtE

type expr =
| Int of Big_int_Z.big_int
| Bool of bool
| None_
| Local of int
| Arith of binop * expr * expr
| Neg of expr
| Not of expr
| Compare of cmpop * expr * expr
| And of expr * expr
| Or of expr * expr
| IfExp of expr * expr * expr
| Call of callee * expr list
| Field of expr * int * int
| IsNone of expr * bool
| NotNone of expr
| Str of int list
| Concat of expr * expr
| StrCompare of cmpop * expr * expr
| Len of expr
| Format of expr list
| ListLit of ty * expr list
| Index of expr * expr
| Append of expr * expr
| Global of int

type stmt =
| Assign of int * expr
| SetField of expr * int * int * expr
| ExprStmt of expr
| If of expr * stmt list * stmt list
| While of expr * stmt list
| ForRange of int * expr * expr * Big_int_Z.big_int * stmt list
| SetIndex of expr * expr * expr
| ListLoop of int * int * int * stmt list
| SetGlobal of int * expr
| Print of expr list
| Return of expr option
| Raise of exc
| Try of stmt list * (exc list * stmt list) list * stmt list * stmt list
| Break
| Continue
| Pass

type func = { fparams : ty list; fextra : ty list; fret : ty;
              fbody : stmt list }

(** val flocals : func -> ty list **)

let flocals f =
  app f.fparams f.fextra

type cls = ty list
  (* singleton inductive, whose constructor was Build_cls *)

type program = { classes : cls list; funcs : func list }

type value =
| VInt of Big_int_Z.big_int
| VBool of bool
| VNone
| VStr of int list
| VRef of int

type store = int -> value option

(** val empty_store : store **)

let empty_store _ =
  None

(** val update : store -> int -> value -> store **)

let update st x v y =
  if (=) y x then Some v else st y

type otag =
| OClass of int
| OList of ty

type obj = otag * value list

type heap = { objs : obj list; out : value list list; sites : int option list;
              gs : store }

(** val empty_heap : heap **)

let empty_heap =
  { objs = []; out = []; sites = []; gs = empty_store }

(** val alloc : heap -> obj -> int option -> heap **)

let alloc h o s =
  { objs = (app h.objs (o :: [])); out = h.out; sites =
    (app h.sites (s :: [])); gs = h.gs }

(** val emit : heap -> value list -> heap **)

let emit h vs =
  { objs = h.objs; out = (vs :: h.out); sites = h.sites; gs = h.gs }

(** val set_global : heap -> int -> value -> heap **)

let set_global h g v =
  { objs = h.objs; out = h.out; sites = h.sites; gs = (update h.gs g v) }

type 'a outcome =
| Ok of 'a
| Exn of exc * heap
| Timeout
| Stuck

(** val set_nth : 'a1 list -> int -> 'a1 -> 'a1 list **)

let rec set_nth l i a =
  match l with
  | [] -> []
  | x :: l' ->
    ((fun fO fS n -> if n=0 then fO () else fS (n-1))
       (fun _ -> a :: l')
       (fun i' -> x :: (set_nth l' i' a))
       i)

type result =
| RNormal of store * heap
| RBreak of store * heap
| RContinue of store * heap
| RReturn of value * store * heap
| RRaise of exc * store * heap

(** val res_state : result -> store * heap **)

let res_state = function
| RNormal (st, h) -> (st, h)
| RBreak (st, h) -> (st, h)
| RContinue (st, h) -> (st, h)
| RReturn (_, st, h) -> (st, h)
| RRaise (_, st, h) -> (st, h)

(** val with_state : result -> store -> heap -> result **)

let with_state r st h =
  match r with
  | RNormal (_, _) -> RNormal (st, h)
  | RBreak (_, _) -> RBreak (st, h)
  | RContinue (_, _) -> RContinue (st, h)
  | RReturn (v, _, _) -> RReturn (v, st, h)
  | RRaise (x, _, _) -> RRaise (x, st, h)

(** val handles : exc list -> exc -> bool **)

let handles cs x =
  existsb (fun c -> existsb (exc_beq c) (exc_mro x)) cs

(** val find_handler :
    exc -> (exc list * stmt list) list -> stmt list option **)

let rec find_handler x = function
| [] -> None
| p :: hs' ->
  let (cs, b) = p in if handles cs x then Some b else find_handler x hs'

(** val bind : 'a1 outcome -> ('a1 -> 'a2 outcome) -> 'a2 outcome **)

let bind o k =
  match o with
  | Ok a -> k a
  | Exn (x, h) -> Exn (x, h)
  | Timeout -> Timeout
  | Stuck -> Stuck

(** val bind_s :
    store -> 'a1 outcome -> ('a1 -> result outcome) -> result outcome **)

let bind_s st o k =
  match o with
  | Ok a -> k a
  | Exn (x, h) -> Ok (RRaise (x, st, h))
  | Timeout -> Timeout
  | Stuck -> Stuck

(** val eval_arith :
    heap -> binop -> Big_int_Z.big_int -> Big_int_Z.big_int -> value outcome **)

let eval_arith h op a b =
  match op with
  | Add -> Ok (VInt (Z.add a b))
  | Sub -> Ok (VInt (Z.sub a b))
  | Mult -> Ok (VInt (Z.mul a b))
  | FloorDiv ->
    if Z.eqb b Big_int_Z.zero_big_int
    then Exn (ZeroDivisionError, h)
    else Ok (VInt (Z.div a b))
  | Mod ->
    if Z.eqb b Big_int_Z.zero_big_int
    then Exn (ZeroDivisionError, h)
    else Ok (VInt (Z.modulo a b))
  | Pow ->
    if Z.ltb b Big_int_Z.zero_big_int
    then if Z.eqb a Big_int_Z.zero_big_int
         then Exn (ZeroDivisionError, h)
         else Exn (ValueError, h)
    else Ok (VInt (Z.pow a b))
  | LShift ->
    if Z.ltb b Big_int_Z.zero_big_int
    then Exn (ValueError, h)
    else Ok (VInt (Z.shiftl a b))
  | RShift ->
    if Z.ltb b Big_int_Z.zero_big_int
    then Exn (ValueError, h)
    else Ok (VInt (Z.shiftr a b))
  | BitAnd -> Ok (VInt (Z.coq_land a b))
  | BitOr -> Ok (VInt (Z.coq_lor a b))
  | BitXor -> Ok (VInt (Z.coq_lxor a b))

(** val eval_compare :
    cmpop -> Big_int_Z.big_int -> Big_int_Z.big_int -> bool **)

let eval_compare op a b =
  match op with
  | Eq0 -> Z.eqb a b
  | NotEq -> negb (Z.eqb a b)
  | Lt0 -> Z.ltb a b
  | LtE -> Z.leb a b
  | Gt0 -> Z.ltb b a
  | GtE -> Z.leb b a

(** val dec_digits : int -> Big_int_Z.big_int -> int list -> int list **)

let rec dec_digits fuel n0 acc =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> acc)
    (fun f ->
    let d =
      add (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        0))))))))))))))))))))))))))))))))))))))))))))))))
        (Z.to_nat
          (Z.modulo n0 ((fun p -> Big_int_Z.shift_left_big_int p 1)
            ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
            ((fun p -> Big_int_Z.shift_left_big_int p 1)
            Big_int_Z.unit_big_int)))))
    in
    if Z.eqb
         (Z.div n0 ((fun p -> Big_int_Z.shift_left_big_int p 1)
           ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
           ((fun p -> Big_int_Z.shift_left_big_int p 1)
           Big_int_Z.unit_big_int))))
         Big_int_Z.zero_big_int
    then d :: acc
    else dec_digits f
           (Z.div n0 ((fun p -> Big_int_Z.shift_left_big_int p 1)
             ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
             ((fun p -> Big_int_Z.shift_left_big_int p 1)
             Big_int_Z.unit_big_int))))
           (d :: acc))
    fuel

(** val show_int : Big_int_Z.big_int -> int list **)

let show_int n0 =
  let ds =
    dec_digits (Stdlib.Int.succ (Z.to_nat (Z.log2 (Z.abs n0)))) (Z.abs n0) []
  in
  if Z.ltb n0 Big_int_Z.zero_big_int
  then (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ 0))))))))))))))))))))))))))))))))))))))))))))) :: ds
  else ds

(** val text : value -> int list option **)

let text = function
| VInt n0 -> Some (show_int n0)
| VBool b ->
  if b
  then Some ((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ
         0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ
         0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: []))))
  else Some ((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ
         0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: [])))))
| VNone ->
  Some ((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ
    0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ
    0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: []))))
| VStr s -> Some s
| VRef _ -> None

(** val texts : value list -> int list list option **)

let rec texts = function
| [] -> Some []
| v :: vs' ->
  (match text v with
   | Some s -> (match texts vs' with
                | Some ss -> Some (s :: ss)
                | None -> None)
   | None -> None)

(** val str_eqb : int list -> int list -> bool **)

let rec str_eqb a b =
  match a with
  | [] -> (match b with
           | [] -> true
           | _ :: _ -> false)
  | x :: a' ->
    (match b with
     | [] -> false
     | y :: b' -> (&&) ((=) x y) (str_eqb a' b'))

(** val str_ltb : int list -> int list -> bool **)

let rec str_ltb a b =
  match a with
  | [] -> (match b with
           | [] -> false
           | _ :: _ -> true)
  | x :: a' ->
    (match b with
     | [] -> false
     | y :: b' ->
       if Nat.ltb x y
       then true
       else if Nat.ltb y x then false else str_ltb a' b')

(** val eval_str_compare : cmpop -> int list -> int list -> bool **)

let eval_str_compare op a b =
  match op with
  | Eq0 -> str_eqb a b
  | NotEq -> negb (str_eqb a b)
  | Lt0 -> str_ltb a b
  | LtE -> negb (str_ltb b a)
  | Gt0 -> str_ltb b a
  | GtE -> negb (str_ltb a b)

(** val bind_args : int -> value list -> store -> store **)

let rec bind_args i vs st =
  match vs with
  | [] -> st
  | v :: vs' -> bind_args (Stdlib.Int.succ i) vs' (update st i v)

(** val read_field : heap -> value -> int -> value outcome **)

let read_field h o i =
  match o with
  | VRef l ->
    (match nth_error h.objs l with
     | Some o0 ->
       let (_, vs) = o0 in
       (match nth_error vs i with
        | Some v -> Ok v
        | None -> Stuck)
     | None -> Stuck)
  | _ -> Stuck

(** val write_field : heap -> value -> int -> value -> heap outcome **)

let write_field h o i v =
  match o with
  | VRef l ->
    (match nth_error h.objs l with
     | Some o0 ->
       let (c, vs) = o0 in
       if Nat.ltb i (length vs)
       then Ok { objs = (set_nth h.objs l (c, (set_nth vs i v))); out = h.out;
              sites = h.sites; gs = h.gs }
       else Stuck
     | None -> Stuck)
  | _ -> Stuck

(** val norm_index : Big_int_Z.big_int -> int -> int option **)

let norm_index n0 len =
  let i =
    if Z.ltb n0 Big_int_Z.zero_big_int then Z.add n0 (Z.of_nat len) else n0
  in
  if (&&) (Z.leb Big_int_Z.zero_big_int i) (Z.ltb i (Z.of_nat len))
  then Some (Z.to_nat i)
  else None

(** val list_get : heap -> value -> Big_int_Z.big_int -> value outcome **)

let list_get h o n0 =
  match o with
  | VRef l ->
    (match nth_error h.objs l with
     | Some o0 ->
       let (o1, vs) = o0 in
       (match o1 with
        | OClass _ -> Stuck
        | OList _ ->
          (match norm_index n0 (length vs) with
           | Some i ->
             (match nth_error vs i with
              | Some v -> Ok v
              | None -> Stuck)
           | None -> Exn (IndexError, h)))
     | None -> Stuck)
  | _ -> Stuck

(** val list_set :
    heap -> value -> Big_int_Z.big_int -> value -> heap outcome **)

let list_set h o n0 v =
  match o with
  | VRef l ->
    (match nth_error h.objs l with
     | Some o0 ->
       let (o1, vs) = o0 in
       (match o1 with
        | OClass _ -> Stuck
        | OList t ->
          (match norm_index n0 (length vs) with
           | Some i ->
             Ok { objs = (set_nth h.objs l ((OList t), (set_nth vs i v)));
               out = h.out; sites = h.sites; gs = h.gs }
           | None -> Exn (IndexError, h)))
     | None -> Stuck)
  | _ -> Stuck

(** val list_append : heap -> value -> value -> heap outcome **)

let list_append h o v =
  match o with
  | VRef l ->
    (match nth_error h.objs l with
     | Some o0 ->
       let (o1, vs) = o0 in
       (match o1 with
        | OClass _ -> Stuck
        | OList t ->
          Ok { objs = (set_nth h.objs l ((OList t), (app vs (v :: []))));
            out = h.out; sites = h.sites; gs = h.gs })
     | None -> Stuck)
  | _ -> Stuck

(** val len_of : heap -> value -> Big_int_Z.big_int outcome **)

let len_of h = function
| VStr x -> Ok (Z.of_nat (length x))
| VRef l ->
  (match nth_error h.objs l with
   | Some o ->
     let (o0, vs) = o in
     (match o0 with
      | OClass _ -> Stuck
      | OList _ -> Ok (Z.of_nat (length vs)))
   | None -> Stuck)
| _ -> Stuck

(** val list_next : heap -> value -> Big_int_Z.big_int -> value option **)

let list_next h o n0 =
  match o with
  | VRef l ->
    (match nth_error h.objs l with
     | Some o0 ->
       let (o1, vs) = o0 in
       (match o1 with
        | OClass _ -> None
        | OList _ ->
          if Z.leb Big_int_Z.zero_big_int n0
          then nth_error vs (Z.to_nat n0)
          else None)
     | None -> None)
  | _ -> None

(** val call :
    program -> int -> int -> value list -> heap -> (value * heap) outcome **)

let call p =
  let rec eval_expr fuel st h e =
    (fun fO fS n -> if n=0 then fO () else fS (n-1))
      (fun _ -> Timeout)
      (fun fuel' ->
      match e with
      | Int n0 -> Ok ((VInt n0), h)
      | Bool b -> Ok ((VBool b), h)
      | None_ -> Ok (VNone, h)
      | Local x ->
        (match st x with
         | Some v -> Ok (v, h)
         | None -> Exn (UnboundLocalError, h))
      | Arith (op, a, b) ->
        bind (eval_expr fuel' st h a) (fun pat ->
          let (va, h1) = pat in
          bind (eval_expr fuel' st h1 b) (fun pat0 ->
            let (vb, h2) = pat0 in
            (match va with
             | VInt na ->
               (match vb with
                | VInt nb ->
                  bind (eval_arith h2 op na nb) (fun v -> Ok (v, h2))
                | _ -> Stuck)
             | _ -> Stuck)))
      | Neg a ->
        bind (eval_expr fuel' st h a) (fun pat ->
          let (va, h1) = pat in
          (match va with
           | VInt n0 -> Ok ((VInt (Z.opp n0)), h1)
           | _ -> Stuck))
      | Not a ->
        bind (eval_expr fuel' st h a) (fun pat ->
          let (va, h1) = pat in
          (match va with
           | VBool b -> Ok ((VBool (negb b)), h1)
           | _ -> Stuck))
      | Compare (op, a, b) ->
        bind (eval_expr fuel' st h a) (fun pat ->
          let (va, h1) = pat in
          bind (eval_expr fuel' st h1 b) (fun pat0 ->
            let (vb, h2) = pat0 in
            (match va with
             | VInt na ->
               (match vb with
                | VInt nb -> Ok ((VBool (eval_compare op na nb)), h2)
                | _ -> Stuck)
             | _ -> Stuck)))
      | And (a, b) ->
        bind (eval_expr fuel' st h a) (fun pat ->
          let (va, h1) = pat in
          (match va with
           | VBool b0 ->
             if b0 then eval_expr fuel' st h1 b else Ok ((VBool false), h1)
           | _ -> Stuck))
      | Or (a, b) ->
        bind (eval_expr fuel' st h a) (fun pat ->
          let (va, h1) = pat in
          (match va with
           | VBool b0 ->
             if b0 then Ok ((VBool true), h1) else eval_expr fuel' st h1 b
           | _ -> Stuck))
      | IfExp (c, a, b) ->
        bind (eval_expr fuel' st h c) (fun pat ->
          let (vc, h1) = pat in
          (match vc with
           | VBool b0 ->
             if b0 then eval_expr fuel' st h1 a else eval_expr fuel' st h1 b
           | _ -> Stuck))
      | Call (f0, args) ->
        (match f0 with
         | Func f ->
           bind (eval_args fuel' st h args) (fun pat ->
             let (vs, h1) = pat in call0 fuel' f vs h1)
         | Ctor (c, s) ->
           bind (eval_args fuel' st h args) (fun pat ->
             let (vs, h1) = pat in
             (match nth_error p.classes c with
              | Some k ->
                if (=) (length vs) (length k)
                then Ok ((VRef (length h1.objs)),
                       (alloc h1 ((OClass c), vs) (Some s)))
                else Stuck
              | None -> Stuck)))
      | Field (o, _, i) ->
        bind (eval_expr fuel' st h o) (fun pat ->
          let (vo, h1) = pat in
          bind (read_field h1 vo i) (fun v -> Ok (v, h1)))
      | IsNone (a, is_) ->
        bind (eval_expr fuel' st h a) (fun pat ->
          let (va, h1) = pat in
          (match va with
           | VNone -> Ok ((VBool is_), h1)
           | VRef _ -> Ok ((VBool (negb is_)), h1)
           | _ -> Stuck))
      | NotNone a ->
        bind (eval_expr fuel' st h a) (fun pat ->
          let (va, h1) = pat in
          (match va with
           | VNone -> Exn (TypeError, h1)
           | VRef _ -> Ok (va, h1)
           | _ -> Stuck))
      | Str s -> Ok ((VStr s), h)
      | Concat (a, b) ->
        bind (eval_expr fuel' st h a) (fun pat ->
          let (va, h1) = pat in
          bind (eval_expr fuel' st h1 b) (fun pat0 ->
            let (vb, h2) = pat0 in
            (match va with
             | VStr x ->
               (match vb with
                | VStr y -> Ok ((VStr (app x y)), h2)
                | _ -> Stuck)
             | _ -> Stuck)))
      | StrCompare (op, a, b) ->
        bind (eval_expr fuel' st h a) (fun pat ->
          let (va, h1) = pat in
          bind (eval_expr fuel' st h1 b) (fun pat0 ->
            let (vb, h2) = pat0 in
            (match va with
             | VStr x ->
               (match vb with
                | VStr y -> Ok ((VBool (eval_str_compare op x y)), h2)
                | _ -> Stuck)
             | _ -> Stuck)))
      | Len a ->
        bind (eval_expr fuel' st h a) (fun pat ->
          let (va, h1) = pat in
          bind (len_of h1 va) (fun n0 -> Ok ((VInt n0), h1)))
      | Format parts ->
        bind (eval_args fuel' st h parts) (fun pat ->
          let (vs, h1) = pat in
          (match texts vs with
           | Some ss -> Ok ((VStr (concat ss)), h1)
           | None -> Stuck))
      | ListLit (t, es) ->
        bind (eval_args fuel' st h es) (fun pat ->
          let (vs, h1) = pat in
          Ok ((VRef (length h1.objs)), (alloc h1 ((OList t), vs) None)))
      | Index (a, b) ->
        bind (eval_expr fuel' st h a) (fun pat ->
          let (va, h1) = pat in
          bind (eval_expr fuel' st h1 b) (fun pat0 ->
            let (vb, h2) = pat0 in
            (match vb with
             | VInt n0 -> bind (list_get h2 va n0) (fun v -> Ok (v, h2))
             | _ -> Stuck)))
      | Append (a, b) ->
        bind (eval_expr fuel' st h a) (fun pat ->
          let (va, h1) = pat in
          bind (eval_expr fuel' st h1 b) (fun pat0 ->
            let (vb, h2) = pat0 in
            bind (list_append h2 va vb) (fun h3 -> Ok (VNone, h3))))
      | Global g ->
        (match h.gs g with
         | Some v -> Ok (v, h)
         | None -> Exn (NameError, h)))
      fuel
  and eval_args fuel st h es =
    (fun fO fS n -> if n=0 then fO () else fS (n-1))
      (fun _ -> Timeout)
      (fun fuel' ->
      match es with
      | [] -> Ok ([], h)
      | e :: es' ->
        bind (eval_expr fuel' st h e) (fun pat ->
          let (v, h1) = pat in
          bind (eval_args fuel' st h1 es') (fun pat0 ->
            let (vs, h2) = pat0 in Ok ((v :: vs), h2))))
      fuel
  and exec_stmt fuel st h s =
    (fun fO fS n -> if n=0 then fO () else fS (n-1))
      (fun _ -> Timeout)
      (fun fuel' ->
      match s with
      | Assign (x, e) ->
        bind_s st (eval_expr fuel' st h e) (fun pat ->
          let (v, h1) = pat in Ok (RNormal ((update st x v), h1)))
      | SetField (o, _, i, e) ->
        bind_s st (eval_expr fuel' st h o) (fun pat ->
          let (vo, h1) = pat in
          bind_s st (eval_expr fuel' st h1 e) (fun pat0 ->
            let (v, h2) = pat0 in
            bind (write_field h2 vo i v) (fun h3 -> Ok (RNormal (st, h3)))))
      | ExprStmt e ->
        bind_s st (eval_expr fuel' st h e) (fun pat ->
          let (_, h1) = pat in Ok (RNormal (st, h1)))
      | If (c, s1, s2) ->
        bind_s st (eval_expr fuel' st h c) (fun pat ->
          let (vc, h1) = pat in
          (match vc with
           | VBool b ->
             if b
             then exec_stmts fuel' st h1 s1
             else exec_stmts fuel' st h1 s2
           | _ -> Stuck))
      | While (c, body) ->
        bind_s st (eval_expr fuel' st h c) (fun pat ->
          let (vc, h1) = pat in
          (match vc with
           | VBool b ->
             if b
             then bind (exec_stmts fuel' st h1 body) (fun r ->
                    match r with
                    | RNormal (st', h') ->
                      exec_stmt fuel' st' h' (While (c, body))
                    | RBreak (st', h') -> Ok (RNormal (st', h'))
                    | RContinue (st', h') ->
                      exec_stmt fuel' st' h' (While (c, body))
                    | x -> Ok x)
             else Ok (RNormal (st, h1))
           | _ -> Stuck))
      | ForRange (x, a, b, step, body) ->
        bind_s st (eval_expr fuel' st h a) (fun pat ->
          let (va, h1) = pat in
          bind_s st (eval_expr fuel' st h1 b) (fun pat0 ->
            let (vb, h2) = pat0 in
            (match va with
             | VInt i ->
               (match vb with
                | VInt j ->
                  if Z.eqb step Big_int_Z.zero_big_int
                  then Ok (RRaise (ValueError, st, h2))
                  else if if Z.ltb Big_int_Z.zero_big_int step
                          then Z.ltb i j
                          else Z.ltb j i
                       then bind
                              (exec_stmts fuel' (update st x (VInt i)) h2
                                body)
                              (fun r ->
                              match r with
                              | RNormal (st', h') ->
                                exec_stmt fuel' st' h' (ForRange (x, (Int
                                  (Z.add i step)), (Int j), step, body))
                              | RBreak (st', h') -> Ok (RNormal (st', h'))
                              | RContinue (st', h') ->
                                exec_stmt fuel' st' h' (ForRange (x, (Int
                                  (Z.add i step)), (Int j), step, body))
                              | x0 -> Ok x0)
                       else Ok (RNormal (st, h2))
                | _ -> Stuck)
             | _ -> Stuck)))
      | SetIndex (a, b, e) ->
        bind_s st (eval_expr fuel' st h e) (fun pat ->
          let (v, h1) = pat in
          bind_s st (eval_expr fuel' st h1 a) (fun pat0 ->
            let (va, h2) = pat0 in
            bind_s st (eval_expr fuel' st h2 b) (fun pat1 ->
              let (vb, h3) = pat1 in
              (match vb with
               | VInt n0 ->
                 bind_s st (list_set h3 va n0 v) (fun h4 -> Ok (RNormal (st,
                   h4)))
               | _ -> Stuck))))
      | ListLoop (x, tmp, k, body) ->
        (match st tmp with
         | Some vl ->
           (match st k with
            | Some v ->
              (match v with
               | VInt n0 ->
                 (match list_next h vl n0 with
                  | Some v0 ->
                    bind
                      (exec_stmts fuel'
                        (update
                          (update st k (VInt
                            (Z.add n0 Big_int_Z.unit_big_int)))
                          x v0)
                        h body)
                      (fun r ->
                      match r with
                      | RNormal (st', h') ->
                        exec_stmt fuel' st' h' (ListLoop (x, tmp, k, body))
                      | RBreak (st', h') -> Ok (RNormal (st', h'))
                      | RContinue (st', h') ->
                        exec_stmt fuel' st' h' (ListLoop (x, tmp, k, body))
                      | x0 -> Ok x0)
                  | None -> Ok (RNormal (st, h)))
               | _ -> Stuck)
            | None -> Ok (RRaise (UnboundLocalError, st, h)))
         | None -> Ok (RRaise (UnboundLocalError, st, h)))
      | SetGlobal (g, e) ->
        bind_s st (eval_expr fuel' st h e) (fun pat ->
          let (v, h1) = pat in Ok (RNormal (st, (set_global h1 g v))))
      | Print args ->
        bind_s st (eval_args fuel' st h args) (fun pat ->
          let (vs, h1) = pat in Ok (RNormal (st, (emit h1 vs))))
      | Return e0 ->
        (match e0 with
         | Some e ->
           bind_s st (eval_expr fuel' st h e) (fun pat ->
             let (v, h1) = pat in Ok (RReturn (v, st, h1)))
         | None -> Ok (RReturn (VNone, st, h)))
      | Raise x -> Ok (RRaise (x, st, h))
      | Try (body, hs, orelse, fin) ->
        bind
          (bind (exec_stmts fuel' st h body) (fun r0 ->
            match r0 with
            | RNormal (st1, h1) -> exec_stmts fuel' st1 h1 orelse
            | RRaise (x, st1, h1) ->
              (match find_handler x hs with
               | Some hb -> exec_stmts fuel' st1 h1 hb
               | None -> Ok r0)
            | _ -> Ok r0))
          (fun r ->
          let (st1, h1) = res_state r in
          bind (exec_stmts fuel' st1 h1 fin) (fun rf ->
            match rf with
            | RNormal (st2, h2) -> Ok (with_state r st2 h2)
            | _ -> Ok rf))
      | Break -> Ok (RBreak (st, h))
      | Continue -> Ok (RContinue (st, h))
      | Pass -> Ok (RNormal (st, h)))
      fuel
  and exec_stmts fuel st h ss =
    (fun fO fS n -> if n=0 then fO () else fS (n-1))
      (fun _ -> Timeout)
      (fun fuel' ->
      match ss with
      | [] -> Ok (RNormal (st, h))
      | s :: ss' ->
        bind (exec_stmt fuel' st h s) (fun r ->
          match r with
          | RNormal (st', h') -> exec_stmts fuel' st' h' ss'
          | _ -> Ok r))
      fuel
  and call0 fuel f vs h =
    (fun fO fS n -> if n=0 then fO () else fS (n-1))
      (fun _ -> Timeout)
      (fun fuel' ->
      match nth_error p.funcs f with
      | Some fn ->
        if (=) (length vs) (length fn.fparams)
        then bind (exec_stmts fuel' (bind_args 0 vs empty_store) h fn.fbody)
               (fun r ->
               match r with
               | RNormal (_, h') -> Ok (VNone, h')
               | RReturn (v, _, h') -> Ok (v, h')
               | RRaise (x, _, h') -> Exn (x, h')
               | _ -> Stuck)
        else Stuck
      | None -> Stuck)
      fuel
  in call0

type sig0 = ty list * ty

(** val fsig : func -> sig0 **)

let fsig f =
  (f.fparams, f.fret)

(** val sigs : program -> sig0 list **)

let sigs p =
  map fsig p.funcs

(** val field_ty : cls list -> int -> int -> ty option **)

let field_ty cl c i =
  match nth_error cl c with
  | Some k -> nth_error k i
  | None -> None

(** val narrow : bool -> expr -> int list **)

let rec narrow b = function
| Not a -> narrow (negb b) a
| And (a, c) -> if b then app (narrow true a) (narrow true c) else []
| Or (a, c) -> if b then [] else app (narrow false a) (narrow false c)
| IsNone (a, is_) ->
  (match a with
   | Local x -> if eqb b is_ then [] else x :: []
   | _ -> [])
| _ -> []

(** val is_class : ty -> bool **)

let is_class = function
| TClass _ -> true
| _ -> false

(** val assign_narrow : int -> ty -> int list -> int list **)

let assign_narrow x t n0 =
  app (if is_class t then x :: [] else []) (remove (=) x n0)

type loop_ctx = (int list * int list) option

(** val ty_eqb : ty -> ty -> bool **)

let rec ty_eqb a b =
  match a with
  | TInt -> (match b with
             | TInt -> true
             | _ -> false)
  | TBool -> (match b with
              | TBool -> true
              | _ -> false)
  | TNone -> (match b with
              | TNone -> true
              | _ -> false)
  | TStr -> (match b with
             | TStr -> true
             | _ -> false)
  | TClass c -> (match b with
                 | TClass d -> (=) c d
                 | _ -> false)
  | TOptional c -> (match b with
                    | TOptional d -> (=) c d
                    | _ -> false)
  | TList a' -> (match b with
                 | TList b' -> ty_eqb a' b'
                 | _ -> false)

(** val subb : ty -> ty -> bool **)

let subb t t' =
  (||) (ty_eqb t t')
    (match t with
     | TNone -> (match t' with
                 | TOptional _ -> true
                 | _ -> false)
     | TClass c -> (match t' with
                    | TOptional d -> (=) c d
                    | _ -> false)
     | _ -> false)

(** val join : ty -> ty -> ty option **)

let join a b =
  if subb a b
  then Some b
  else if subb b a
       then Some a
       else (match a with
             | TNone ->
               (match b with
                | TClass c -> Some (TOptional c)
                | _ -> None)
             | TClass c ->
               (match b with
                | TNone -> Some (TOptional c)
                | _ -> None)
             | _ -> None)

(** val mem : int -> int list -> bool **)

let mem x l =
  existsb ((=) x) l

(** val incl_b : int list -> int list -> bool **)

let incl_b a b =
  forallb (fun x -> mem x b) a

(** val inter : int list -> int list -> int list **)

let inter a b =
  filter (fun x -> mem x b) a

(** val assigned_stmt : stmt -> int list **)

let rec assigned_stmt s =
  let go =
    let rec go = function
    | [] -> []
    | x :: l' -> app (assigned_stmt x) (go l')
    in go
  in
  (match s with
   | Assign (x, _) -> x :: []
   | If (_, s1, s2) -> app (go s1) (go s2)
   | While (_, body) -> go body
   | ForRange (x, _, _, _, body) -> x :: (go body)
   | ListLoop (x, _, k, body) -> x :: (k :: (go body))
   | Try (body, hs, orelse, fin) ->
     app (go body)
       (app (concat (map (fun hd -> go (snd hd)) hs))
         (app (go orelse) (go fin)))
   | _ -> [])

(** val assigned : stmt list -> int list **)

let rec assigned = function
| [] -> []
| x :: l' -> app (assigned_stmt x) (assigned l')

(** val loop_inv : int list -> stmt list -> int list **)

let loop_inv n0 body =
  filter (fun x -> negb (mem x (assigned body))) n0

(** val range_inv : int list -> int -> stmt list -> int list **)

let range_inv n0 x body =
  filter (fun y -> negb ((=) y x)) (loop_inv n0 body)

(** val list_inv : int list -> int -> int -> stmt list -> int list **)

let list_inv n0 x k body =
  range_inv (range_inv n0 x body) k body

(** val printable_b : ty -> bool **)

let printable_b = function
| TClass _ -> false
| TOptional _ -> false
| TList _ -> false
| _ -> true

(** val check_expr :
    cls list -> sig0 list -> ty list -> int list -> expr -> ty option **)

let rec check_expr cl sg locals n0 e =
  let args_ok =
    let rec args_ok es ts =
      match es with
      | [] -> (match ts with
               | [] -> true
               | _ :: _ -> false)
      | e' :: es' ->
        (match ts with
         | [] -> false
         | t :: ts' ->
           (match check_expr cl sg locals n0 e' with
            | Some t' -> (&&) (subb t' t) (args_ok es' ts')
            | None -> false))
    in args_ok
  in
  let parts_ok =
    let rec parts_ok = function
    | [] -> true
    | e' :: es' ->
      (match check_expr cl sg locals n0 e' with
       | Some t' -> (&&) (printable_b t') (parts_ok es')
       | None -> false)
    in parts_ok
  in
  (match e with
   | Int _ -> Some TInt
   | Bool _ -> Some TBool
   | None_ -> Some TNone
   | Local x ->
     (match nth_error locals x with
      | Some t0 ->
        (match t0 with
         | TOptional c ->
           if mem x n0 then Some (TClass c) else Some (TOptional c)
         | x0 -> Some x0)
      | None -> None)
   | Arith (_, a, b) ->
     (match check_expr cl sg locals n0 a with
      | Some t ->
        (match t with
         | TInt ->
           (match check_expr cl sg locals n0 b with
            | Some t0 -> (match t0 with
                          | TInt -> Some TInt
                          | _ -> None)
            | None -> None)
         | _ -> None)
      | None -> None)
   | Neg a ->
     (match check_expr cl sg locals n0 a with
      | Some t -> (match t with
                   | TInt -> Some TInt
                   | _ -> None)
      | None -> None)
   | Not a ->
     (match check_expr cl sg locals n0 a with
      | Some t -> (match t with
                   | TBool -> Some TBool
                   | _ -> None)
      | None -> None)
   | Compare (_, a, b) ->
     (match check_expr cl sg locals n0 a with
      | Some t ->
        (match t with
         | TInt ->
           (match check_expr cl sg locals n0 b with
            | Some t0 -> (match t0 with
                          | TInt -> Some TBool
                          | _ -> None)
            | None -> None)
         | _ -> None)
      | None -> None)
   | And (a, b) ->
     (match check_expr cl sg locals n0 a with
      | Some t ->
        (match t with
         | TBool ->
           (match check_expr cl sg locals (app (narrow true a) n0) b with
            | Some t0 -> (match t0 with
                          | TBool -> Some TBool
                          | _ -> None)
            | None -> None)
         | _ -> None)
      | None -> None)
   | Or (a, b) ->
     (match check_expr cl sg locals n0 a with
      | Some t ->
        (match t with
         | TBool ->
           (match check_expr cl sg locals (app (narrow false a) n0) b with
            | Some t0 -> (match t0 with
                          | TBool -> Some TBool
                          | _ -> None)
            | None -> None)
         | _ -> None)
      | None -> None)
   | IfExp (c, a, b) ->
     (match check_expr cl sg locals n0 c with
      | Some t ->
        (match t with
         | TBool ->
           (match check_expr cl sg locals (app (narrow true c) n0) a with
            | Some ta ->
              (match check_expr cl sg locals (app (narrow false c) n0) b with
               | Some tb -> join ta tb
               | None -> None)
            | None -> None)
         | _ -> None)
      | None -> None)
   | Call (f0, args) ->
     (match f0 with
      | Func f ->
        (match nth_error sg f with
         | Some s ->
           let (ps, r) = s in if args_ok args ps then Some r else None
         | None -> None)
      | Ctor (c, _) ->
        (match nth_error cl c with
         | Some k -> if args_ok args k then Some (TClass c) else None
         | None -> None))
   | Field (o, c, i) ->
     (match check_expr cl sg locals n0 o with
      | Some t ->
        (match t with
         | TClass d -> if (=) d c then field_ty cl c i else None
         | _ -> None)
      | None -> None)
   | IsNone (a, _) ->
     (match check_expr cl sg locals n0 a with
      | Some t ->
        (match t with
         | TNone -> Some TBool
         | TClass _ -> Some TBool
         | TOptional _ -> Some TBool
         | _ -> None)
      | None -> None)
   | NotNone a ->
     (match check_expr cl sg locals n0 a with
      | Some t ->
        (match t with
         | TClass c -> Some (TClass c)
         | TOptional c -> Some (TClass c)
         | _ -> None)
      | None -> None)
   | Str _ -> Some TStr
   | Concat (a, b) ->
     (match check_expr cl sg locals n0 a with
      | Some t ->
        (match t with
         | TStr ->
           (match check_expr cl sg locals n0 b with
            | Some t0 -> (match t0 with
                          | TStr -> Some TStr
                          | _ -> None)
            | None -> None)
         | _ -> None)
      | None -> None)
   | StrCompare (_, a, b) ->
     (match check_expr cl sg locals n0 a with
      | Some t ->
        (match t with
         | TStr ->
           (match check_expr cl sg locals n0 b with
            | Some t0 -> (match t0 with
                          | TStr -> Some TBool
                          | _ -> None)
            | None -> None)
         | _ -> None)
      | None -> None)
   | Len a ->
     (match check_expr cl sg locals n0 a with
      | Some t ->
        (match t with
         | TStr -> Some TInt
         | TList _ -> Some TInt
         | _ -> None)
      | None -> None)
   | Format parts -> if parts_ok parts then Some TStr else None
   | ListLit (t, es) ->
     if args_ok es (repeat t (length es)) then Some (TList t) else None
   | Index (a, b) ->
     (match check_expr cl sg locals n0 a with
      | Some t0 ->
        (match t0 with
         | TList t ->
           (match check_expr cl sg locals n0 b with
            | Some t1 -> (match t1 with
                          | TInt -> Some t
                          | _ -> None)
            | None -> None)
         | _ -> None)
      | None -> None)
   | Append (a, b) ->
     (match check_expr cl sg locals n0 a with
      | Some t0 ->
        (match t0 with
         | TList t ->
           (match check_expr cl sg locals n0 b with
            | Some t' -> if subb t' t then Some TNone else None
            | None -> None)
         | _ -> None)
      | None -> None)
   | Global _ -> None)

(** val check_against :
    cls list -> sig0 list -> ty list -> int list -> expr -> ty -> bool **)

let check_against cl sg locals n0 e t =
  match check_expr cl sg locals n0 e with
  | Some t' -> subb t' t
  | None -> false

(** val check_class :
    cls list -> sig0 list -> ty list -> int list -> expr -> int -> bool **)

let check_class cl sg locals n0 e c =
  match check_expr cl sg locals n0 e with
  | Some t -> (match t with
               | TClass d -> (=) d c
               | _ -> false)
  | None -> false

(** val join_narrow : int list -> bool -> int list -> bool -> int list **)

let join_narrow n1 a1 n2 a2 =
  if a1 then n2 else if a2 then n1 else inter n1 n2

(** val join_all : (int list * bool) list -> int list **)

let join_all rs0 =
  match filter (fun r -> negb (snd r)) rs0 with
  | [] -> []
  | p :: rest ->
    let (n1, _) = p in fold_left (fun acc r -> inter acc (fst r)) rest n1

(** val fin_loop_ok :
    loop_ctx -> (int list * bool) option -> (int list * bool) option -> bool **)

let fin_loop_ok lp rb rc =
  match lp with
  | Some p ->
    let (lc, lb) = p in
    (match rb with
     | Some p0 ->
       let (nfb, afb) = p0 in
       (match rc with
        | Some p1 ->
          let (nfc, afc) = p1 in
          (&&) ((||) afb (incl_b lb nfb)) ((||) afc (incl_b lc nfc))
        | None -> false)
     | None -> false)
  | None -> true

(** val loop_lb : loop_ctx -> int list **)

let loop_lb = function
| Some p -> let (_, lb) = p in lb
| None -> []

(** val loop_lc : loop_ctx -> int list **)

let loop_lc = function
| Some p -> let (lc, _) = p in lc
| None -> []

(** val handlers_ok : int list -> (int list * bool) list -> bool **)

let handlers_ok nj rs0 =
  forallb (fun r -> (||) (snd r) (incl_b nj (fst r))) rs0

(** val print_ok :
    cls list -> sig0 list -> ty list -> int list -> expr list -> bool **)

let print_ok cl sg locals n0 args =
  forallb (fun a ->
    match check_expr cl sg locals n0 a with
    | Some t -> printable_b t
    | None -> false) args

(** val check_stmt :
    cls list -> sig0 list -> ty list -> ty -> loop_ctx -> int list -> stmt ->
    (int list * bool) option **)

let rec check_stmt cl sg locals ret lp n0 s =
  let go =
    let rec go lp0 n1 = function
    | [] -> Some (n1, false)
    | x :: l' ->
      (match check_stmt cl sg locals ret lp0 n1 x with
       | Some p ->
         let (n2, a1) = p in
         (match go lp0 n2 l' with
          | Some p0 -> let (n3, a2) = p0 in Some (n3, ((||) a1 a2))
          | None -> None)
       | None -> None)
    in go
  in
  let goh =
    let rec goh lp0 = function
    | [] -> Some []
    | p :: l' ->
      let (_, b) = p in
      (match go lp0 [] b with
       | Some r ->
         (match goh lp0 l' with
          | Some rs0 -> Some (r :: rs0)
          | None -> None)
       | None -> None)
    in goh
  in
  (match s with
   | Assign (x, e) ->
     (match nth_error locals x with
      | Some tx ->
        (match check_expr cl sg locals n0 e with
         | Some t ->
           if subb t tx then Some ((assign_narrow x t n0), false) else None
         | None -> None)
      | None -> None)
   | SetField (o, c, i, e) ->
     (match field_ty cl c i with
      | Some t ->
        if (&&) (check_class cl sg locals n0 o c)
             (check_against cl sg locals n0 e t)
        then Some (n0, false)
        else None
      | None -> None)
   | ExprStmt e ->
     (match check_expr cl sg locals n0 e with
      | Some _ -> Some (n0, false)
      | None -> None)
   | If (c, s1, s2) ->
     if check_against cl sg locals n0 c TBool
     then (match go lp (app (narrow true c) n0) s1 with
           | Some p ->
             let (n1, a1) = p in
             (match go lp (app (narrow false c) n0) s2 with
              | Some p0 ->
                let (n2, a2) = p0 in
                Some ((join_narrow n1 a1 n2 a2), ((&&) a1 a2))
              | None -> None)
           | None -> None)
     else None
   | While (c, body) ->
     let inv = loop_inv n0 body in
     if check_against cl sg locals inv c TBool
     then (match go (Some (inv, inv)) (app (narrow true c) inv) body with
           | Some p ->
             let (nb, ab) = p in
             if (||) ab (incl_b inv nb) then Some (inv, false) else None
           | None -> None)
     else None
   | ForRange (x, a, b, _, body) ->
     let inv = range_inv n0 x body in
     (match nth_error locals x with
      | Some t ->
        (match t with
         | TInt ->
           if (&&) (check_against cl sg locals n0 a TInt)
                (check_against cl sg locals n0 b TInt)
           then (match go (Some (inv, inv)) inv body with
                 | Some p ->
                   let (nb, ab) = p in
                   if (||) ab (incl_b inv nb) then Some (inv, false) else None
                 | None -> None)
           else None
         | _ -> None)
      | None -> None)
   | SetIndex (a, b, e) ->
     (match check_expr cl sg locals n0 a with
      | Some t0 ->
        (match t0 with
         | TList t ->
           if (&&) (check_against cl sg locals n0 b TInt)
                (check_against cl sg locals n0 e t)
           then Some (n0, false)
           else None
         | _ -> None)
      | None -> None)
   | ListLoop (x, tmp, k, body) ->
     let inv = list_inv n0 x k body in
     (match nth_error locals tmp with
      | Some t0 ->
        (match t0 with
         | TList t ->
           (match nth_error locals k with
            | Some t1 ->
              (match t1 with
               | TInt ->
                 (match nth_error locals x with
                  | Some tx ->
                    if ty_eqb tx t
                    then (match go (Some (inv, inv)) inv body with
                          | Some p ->
                            let (nb, ab) = p in
                            if (||) ab (incl_b inv nb)
                            then Some (inv, false)
                            else None
                          | None -> None)
                    else None
                  | None -> None)
               | _ -> None)
            | None -> None)
         | _ -> None)
      | None -> None)
   | SetGlobal (_, _) -> None
   | Print args ->
     if print_ok cl sg locals n0 args then Some (n0, false) else None
   | Return e0 ->
     (match e0 with
      | Some e ->
        if check_against cl sg locals n0 e ret then Some (n0, true) else None
      | None -> if subb TNone ret then Some (n0, true) else None)
   | Raise _ -> Some (n0, true)
   | Try (body, hs, orelse, fin) ->
     (match go lp n0 body with
      | Some p ->
        let (nb, ab) = p in
        (match goh lp hs with
         | Some rs0 ->
           (match go lp nb orelse with
            | Some p0 ->
              let (no, ao) = p0 in
              let nj = join_all ((no, ao) :: rs0) in
              if (&&) ((||) ao (incl_b nj no)) (handlers_ok nj rs0)
              then (match go lp nj fin with
                    | Some p1 ->
                      let (nf, af) = p1 in
                      (match go lp [] fin with
                       | Some _ ->
                         if fin_loop_ok lp (go lp (loop_lb lp) fin)
                              (go lp (loop_lc lp) fin)
                         then Some (nf,
                                ((||) af
                                  ((&&) ((||) ab ao) (forallb snd rs0))))
                         else None
                       | None -> None)
                    | None -> None)
              else None
            | None -> None)
         | None -> None)
      | None -> None)
   | Break ->
     (match lp with
      | Some p ->
        let (_, lb) = p in if incl_b lb n0 then Some (n0, true) else None
      | None -> None)
   | Continue ->
     (match lp with
      | Some p ->
        let (lc, _) = p in if incl_b lc n0 then Some (n0, true) else None
      | None -> None)
   | Pass -> Some (n0, false))

(** val check_stmts :
    cls list -> sig0 list -> ty list -> ty -> loop_ctx -> int list -> stmt
    list -> (int list * bool) option **)

let rec check_stmts cl sg locals ret lp n0 = function
| [] -> Some (n0, false)
| x :: l' ->
  (match check_stmt cl sg locals ret lp n0 x with
   | Some p ->
     let (n1, a1) = p in
     (match check_stmts cl sg locals ret lp n1 l' with
      | Some p0 -> let (n2, a2) = p0 in Some (n2, ((||) a1 a2))
      | None -> None)
   | None -> None)

(** val check_func : cls list -> sig0 list -> func -> bool **)

let check_func cl sg f =
  match check_stmts cl sg (flocals f) f.fret None [] f.fbody with
  | Some p -> let (_, a) = p in (||) a (subb TNone f.fret)
  | None -> false

(** val check_program : program -> bool **)

let check_program p =
  forallb (check_func p.classes (sigs p)) p.funcs

(** val claims : exc list list -> int -> exc list **)

let claims t f =
  match nth_error t f with
  | Some cs -> cs
  | None -> []

(** val nonzero : expr -> bool **)

let rec nonzero = function
| Int n0 -> negb (Z.eqb n0 Big_int_Z.zero_big_int)
| Neg a -> nonzero a
| _ -> false

(** val nonneg : expr -> bool **)

let nonneg = function
| Int n0 -> Z.leb Big_int_Z.zero_big_int n0
| _ -> false

(** val div_raises : binop -> expr -> exc list **)

let div_raises op b =
  match op with
  | FloorDiv -> if nonzero b then [] else ZeroDivisionError :: []
  | Mod -> if nonzero b then [] else ZeroDivisionError :: []
  | Pow -> if nonneg b then [] else ZeroDivisionError :: (ValueError :: [])
  | LShift -> if nonneg b then [] else ValueError :: []
  | RShift -> if nonneg b then [] else ValueError :: []
  | _ -> []

(** val er : exc list list -> int list -> expr -> exc list **)

let rec er t a = function
| Local x -> if mem x a then [] else UnboundLocalError :: []
| Arith (op, a0, b) -> app (er t a a0) (app (er t a b) (div_raises op b))
| Neg a0 -> er t a a0
| Not a0 -> er t a a0
| Compare (_, a0, b) -> app (er t a a0) (er t a b)
| And (a0, b) -> app (er t a a0) (er t a b)
| Or (a0, b) -> app (er t a a0) (er t a b)
| IfExp (c, a0, b) -> app (er t a c) (app (er t a a0) (er t a b))
| Call (f0, args) ->
  (match f0 with
   | Func f -> app (flat_map (er t a) args) (claims t f)
   | Ctor (_, _) -> flat_map (er t a) args)
| Field (o, _, _) -> er t a o
| IsNone (a0, _) -> er t a a0
| NotNone a0 -> app (er t a a0) (TypeError :: [])
| Concat (a0, b) -> app (er t a a0) (er t a b)
| StrCompare (_, a0, b) -> app (er t a a0) (er t a b)
| Len a0 -> er t a a0
| Format parts -> flat_map (er t a) parts
| ListLit (_, es) -> flat_map (er t a) es
| Index (a0, b) -> app (er t a a0) (app (er t a b) (IndexError :: []))
| Append (a0, b) -> app (er t a a0) (er t a b)
| Global _ -> NameError :: []
| _ -> []

(** val loop_locals : int list -> int -> int -> exc list **)

let loop_locals a tmp k =
  if (&&) (mem tmp a) (mem k a) then [] else UnboundLocalError :: []

(** val join0 : int list option -> int list option -> int list option **)

let join0 a b =
  match a with
  | Some a0 -> (match b with
                | Some b0 -> Some (inter a0 b0)
                | None -> a)
  | None -> b

(** val handled : (exc list * stmt list) list -> exc -> bool **)

let handled hs c =
  existsb (fun hd -> handles (fst hd) c) hs

(** val rs :
    exc list list -> int list -> stmt -> int list option * exc list **)

let rec rs t a s =
  let go =
    let rec go a0 = function
    | [] -> ((Some a0), [])
    | x :: l' ->
      let (o, r) = rs t a0 x in
      (match o with
       | Some a' -> let (o', r') = go a' l' in (o', (app r r'))
       | None -> (None, r))
    in go
  in
  let goh =
    let rec goh a0 = function
    | [] -> (None, [])
    | p0 :: hs' ->
      let (_, b) = p0 in
      let (o, r) = go a0 b in
      let (o', r') = goh a0 hs' in ((join0 o o'), (app r r'))
    in goh
  in
  (match s with
   | Assign (x, e) -> ((Some (x :: a)), (er t a e))
   | SetField (o, _, _, e) -> ((Some a), (app (er t a o) (er t a e)))
   | ExprStmt e -> ((Some a), (er t a e))
   | If (c, s1, s2) ->
     let (o1, r1) = go a s1 in
     let (o2, r2) = go a s2 in ((join0 o1 o2), (app (er t a c) (app r1 r2)))
   | While (c, body) -> ((Some a), (app (er t a c) (snd (go a body))))
   | ForRange (x, a0, b, step, body) ->
     ((Some a),
       (app (er t a a0)
         (app (er t a b)
           (app
             (if Z.eqb step Big_int_Z.zero_big_int
              then ValueError :: []
              else [])
             (snd (go (x :: a) body))))))
   | SetIndex (a0, b, e) ->
     ((Some a),
       (app (er t a e) (app (er t a a0) (app (er t a b) (IndexError :: [])))))
   | ListLoop (x, tmp, k, body) ->
     ((Some a), (app (loop_locals a tmp k) (snd (go (x :: (k :: a)) body))))
   | SetGlobal (_, e) -> ((Some a), (er t a e))
   | Print args -> ((Some a), (flat_map (er t a) args))
   | Return e0 ->
     (match e0 with
      | Some e -> (None, (er t a e))
      | None -> (None, []))
   | Raise x -> (None, (x :: []))
   | Try (body, hs, orelse, fin) ->
     let (ob, rb) = go a body in
     let (oh, rh) = goh a hs in
     let (oo, ro) = match ob with
                    | Some ab -> go ab orelse
                    | None -> (None, [])
     in
     let rf = snd (go a fin) in
     let o = match join0 oo oh with
             | Some an -> fst (go an fin)
             | None -> None
     in
     (o,
     (app (filter (fun c -> negb (handled hs c)) rb) (app rh (app ro rf))))
   | Pass -> ((Some a), [])
   | _ -> (None, []))

(** val rss :
    exc list list -> int list -> stmt list -> int list option * exc list **)

let rec rss t a = function
| [] -> ((Some a), [])
| x :: l' ->
  let (o, r) = rs t a x in
  (match o with
   | Some a' -> let (o', r') = rss t a' l' in (o', (app r r'))
   | None -> (None, r))

(** val func_raises_ok : exc list list -> int -> func -> bool **)

let func_raises_ok t f fn =
  forallb (handles (claims t f))
    (snd (rss t (seq 0 (length fn.fparams)) fn.fbody))

(** val borrowed : bool list list -> int -> int -> bool **)

let borrowed b f i =
  match nth_error b f with
  | Some bs -> nth i bs false
  | None -> false

(** val sens : int list -> int list -> expr -> bool **)

let rec sens fS k = function
| Local x -> mem x k
| And (_, b) -> sens fS k b
| Or (_, b) -> sens fS k b
| IfExp (_, a, b) -> (||) (sens fS k a) (sens fS k b)
| Call (f, _) -> (match f with
                  | Func _ -> false
                  | Ctor (_, s) -> mem s fS)
| NotNone a -> sens fS k a
| _ -> false

(** val pass_ok :
    int list -> bool list list -> int list -> int -> int -> expr list -> bool **)

let rec pass_ok fS b k f i = function
| [] -> true
| a :: args' ->
  (&&) ((||) (negb (sens fS k a)) (borrowed b f i))
    (pass_ok fS b k f (Stdlib.Int.succ i) args')

(** val eok : int list -> bool list list -> int list -> expr -> bool **)

let rec eok fS b k = function
| Arith (_, a, b0) -> (&&) (eok fS b k a) (eok fS b k b0)
| Neg a -> eok fS b k a
| Not a -> eok fS b k a
| Compare (_, a, b0) -> (&&) (eok fS b k a) (eok fS b k b0)
| And (a, b0) -> (&&) (eok fS b k a) (eok fS b k b0)
| Or (a, b0) -> (&&) (eok fS b k a) (eok fS b k b0)
| IfExp (c, a, b0) ->
  (&&) ((&&) (eok fS b k c) (eok fS b k a)) (eok fS b k b0)
| Call (f0, args) ->
  (match f0 with
   | Func f -> (&&) (pass_ok fS b k f 0 args) (forallb (eok fS b k) args)
   | Ctor (_, _) ->
     (&&) (forallb (fun a -> negb (sens fS k a)) args)
       (forallb (eok fS b k) args))
| Field (a, _, _) -> eok fS b k a
| IsNone (a, _) -> eok fS b k a
| NotNone a -> eok fS b k a
| Concat (a, b0) -> (&&) (eok fS b k a) (eok fS b k b0)
| StrCompare (_, a, b0) -> (&&) (eok fS b k a) (eok fS b k b0)
| Len a -> eok fS b k a
| Format parts -> forallb (eok fS b k) parts
| ListLit (_, es) ->
  (&&) (forallb (fun a -> negb (sens fS k a)) es) (forallb (eok fS b k) es)
| Index (a, b0) -> (&&) (eok fS b k a) (eok fS b k b0)
| Append (a, b0) ->
  (&&) ((&&) (eok fS b k a) (eok fS b k b0)) (negb (sens fS k b0))
| Global _ -> false
| _ -> true

(** val sok : int list -> bool list list -> int list -> stmt -> bool **)

let rec sok fS b k = function
| Assign (x, e) -> (&&) (eok fS b k e) ((||) (negb (sens fS k e)) (mem x k))
| SetField (o, _, _, e) ->
  (&&) ((&&) (eok fS b k o) (eok fS b k e)) (negb (sens fS k e))
| ExprStmt e -> eok fS b k e
| If (c, s1, s2) ->
  (&&) ((&&) (eok fS b k c) (forallb (sok fS b k) s1))
    (forallb (sok fS b k) s2)
| While (c, body) -> (&&) (eok fS b k c) (forallb (sok fS b k) body)
| ForRange (_, a, b0, _, body) ->
  (&&) ((&&) (eok fS b k a) (eok fS b k b0)) (forallb (sok fS b k) body)
| SetIndex (a, b0, e) ->
  (&&) ((&&) ((&&) (eok fS b k e) (eok fS b k a)) (eok fS b k b0))
    (negb (sens fS k e))
| ListLoop (_, _, _, body) -> forallb (sok fS b k) body
| SetGlobal (_, _) -> false
| Print args -> forallb (eok fS b k) args
| Return e0 ->
  (match e0 with
   | Some e -> (&&) (eok fS b k e) (negb (sens fS k e))
   | None -> true)
| Try (body, hs, orelse, fin) ->
  (&&)
    ((&&)
      ((&&) (forallb (sok fS b k) body)
        (forallb (fun hd -> forallb (sok fS b k) (snd hd)) hs))
      (forallb (sok fS b k) orelse))
    (forallb (sok fS b k) fin)
| _ -> true

(** val assigns : stmt -> (int * expr) list **)

let rec assigns = function
| Assign (x, e) -> (x, e) :: []
| If (_, s1, s2) -> app (flat_map assigns s1) (flat_map assigns s2)
| While (_, body) -> flat_map assigns body
| ForRange (_, _, _, _, body) -> flat_map assigns body
| ListLoop (_, _, _, body) -> flat_map assigns body
| Try (body, hs, orelse, fin) ->
  app (flat_map assigns body)
    (app (flat_map (fun hd -> flat_map assigns (snd hd)) hs)
      (app (flat_map assigns orelse) (flat_map assigns fin)))
| _ -> []

(** val close :
    int list -> int -> (int * expr) list -> int list -> int list **)

let rec close fS n0 asg k =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> k)
    (fun n' ->
    close fS n' asg
      (app k
        (map fst
          (filter (fun xe ->
            (&&) (sens fS k (snd xe)) (negb (mem (fst xe) k))) asg))))
    n0

(** val kept : int list -> bool list list -> int -> func -> int list **)

let kept fS b f fn =
  let asg = flat_map assigns fn.fbody in
  close fS (Stdlib.Int.succ (length asg)) asg
    (filter (borrowed b f) (seq 0 (length fn.fparams)))

(** val func_esc_ok : int list -> bool list list -> int -> func -> bool **)

let func_esc_ok fS b f fn =
  let k = kept fS b f fn in
  (&&)
    (forallb (fun i -> (||) (negb (borrowed b f i)) (mem i k))
      (seq 0 (length fn.fparams)))
    (forallb (sok fS b k) fn.fbody)
