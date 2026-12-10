
type __ = Obj.t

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

(** val id : __ -> __ **)

let id x =
  x

type uint =
| Nil
| D0 of uint
| D1 of uint
| D2 of uint
| D3 of uint
| D4 of uint
| D5 of uint
| D6 of uint
| D7 of uint
| D8 of uint
| D9 of uint

type uint0 =
| Nil0
| D10 of uint0
| D11 of uint0
| D12 of uint0
| D13 of uint0
| D14 of uint0
| D15 of uint0
| D16 of uint0
| D17 of uint0
| D18 of uint0
| D19 of uint0
| Da of uint0
| Db of uint0
| Dc of uint0
| Dd of uint0
| De of uint0
| Df of uint0

type uint1 =
| UIntDecimal of uint
| UIntHexadecimal of uint0

module Coq__1 = struct
 (** val add : int -> int -> int **)

 let rec add = (+)
end
include Coq__1

(** val sub : int -> int -> int **)

let rec sub = fun n m -> Stdlib.max 0 (n-m)

(** val tail_add : int -> int -> int **)

let rec tail_add n0 m =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> m)
    (fun n1 -> tail_add n1 (Stdlib.Int.succ m))
    n0

(** val tail_addmul : int -> int -> int -> int **)

let rec tail_addmul r n0 m =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> r)
    (fun n1 -> tail_addmul (tail_add m r) n1 m)
    n0

(** val tail_mul : int -> int -> int **)

let tail_mul n0 m =
  tail_addmul 0 n0 m

(** val of_uint_acc : uint -> int -> int **)

let rec of_uint_acc d acc =
  match d with
  | Nil -> acc
  | D0 d0 ->
    of_uint_acc d0
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))) acc)
  | D1 d0 ->
    of_uint_acc d0 (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))) acc))
  | D2 d0 ->
    of_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))) acc)))
  | D3 d0 ->
    of_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))) acc))))
  | D4 d0 ->
    of_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))) acc)))))
  | D5 d0 ->
    of_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))) acc))))))
  | D6 d0 ->
    of_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))) acc)))))))
  | D7 d0 ->
    of_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))) acc))))))))
  | D8 d0 ->
    of_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))) acc)))))))))
  | D9 d0 ->
    of_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))) acc))))))))))

(** val of_uint : uint -> int **)

let of_uint d =
  of_uint_acc d 0

(** val of_hex_uint_acc : uint0 -> int -> int **)

let rec of_hex_uint_acc d acc =
  match d with
  | Nil0 -> acc
  | D10 d0 ->
    of_hex_uint_acc d0
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc)
  | D11 d0 ->
    of_hex_uint_acc d0 (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc))
  | D12 d0 ->
    of_hex_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc)))
  | D13 d0 ->
    of_hex_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc))))
  | D14 d0 ->
    of_hex_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc)))))
  | D15 d0 ->
    of_hex_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc))))))
  | D16 d0 ->
    of_hex_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc)))))))
  | D17 d0 ->
    of_hex_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc))))))))
  | D18 d0 ->
    of_hex_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc)))))))))
  | D19 d0 ->
    of_hex_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc))))))))))
  | Da d0 ->
    of_hex_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc)))))))))))
  | Db d0 ->
    of_hex_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc))))))))))))
  | Dc d0 ->
    of_hex_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc)))))))))))))
  | Dd d0 ->
    of_hex_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc))))))))))))))
  | De d0 ->
    of_hex_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc)))))))))))))))
  | Df d0 ->
    of_hex_uint_acc d0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (tail_mul (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0)))))))))))))))) acc))))))))))))))))

(** val of_hex_uint : uint0 -> int **)

let of_hex_uint d =
  of_hex_uint_acc d 0

(** val of_num_uint : uint1 -> int **)

let of_num_uint = function
| UIntDecimal d0 -> of_uint d0
| UIntHexadecimal d0 -> of_hex_uint d0

(** val eqb : bool -> bool -> bool **)

let eqb b1 b2 =
  if b1 then b2 else if b2 then false else true

module Nat =
 struct
  (** val ltb : int -> int -> bool **)

  let ltb n0 m =
    (<=) (Stdlib.Int.succ n0) m

  (** val max : int -> int -> int **)

  let rec max n0 m =
    (fun fO fS n -> if n=0 then fO () else fS (n-1))
      (fun _ -> m)
      (fun n' ->
      (fun fO fS n -> if n=0 then fO () else fS (n-1))
        (fun _ -> n0)
        (fun m' -> Stdlib.Int.succ (max n' m'))
        m)
      n0

  (** val min : int -> int -> int **)

  let rec min n0 m =
    (fun fO fS n -> if n=0 then fO () else fS (n-1))
      (fun _ -> 0)
      (fun n' ->
      (fun fO fS n -> if n=0 then fO () else fS (n-1))
        (fun _ -> 0)
        (fun m' -> Stdlib.Int.succ (min n' m'))
        m)
      n0

  (** val even : int -> bool **)

  let rec even n0 =
    (fun fO fS n -> if n=0 then fO () else fS (n-1))
      (fun _ -> true)
      (fun n1 ->
      (fun fO fS n -> if n=0 then fO () else fS (n-1))
        (fun _ -> false)
        (fun n' -> even n')
        n1)
      n0

  (** val odd : int -> bool **)

  let odd n0 =
    negb (even n0)

  (** val divmod : int -> int -> int -> int -> int * int **)

  let rec divmod x y q u =
    (fun fO fS n -> if n=0 then fO () else fS (n-1))
      (fun _ -> (q, u))
      (fun x' ->
      (fun fO fS n -> if n=0 then fO () else fS (n-1))
        (fun _ -> divmod x' y (Stdlib.Int.succ q) y)
        (fun u' -> divmod x' y q u')
        u)
      x

  (** val div : int -> int -> int **)

  let div x y =
    (fun fO fS n -> if n=0 then fO () else fS (n-1))
      (fun _ -> y)
      (fun y' -> fst (divmod x y' 0 y'))
      y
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

  (** val add :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec add = Big_int_Z.add_big_int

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

  (** val mul :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let rec mul = Big_int_Z.mult_big_int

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

module Coq_N =
 struct
  (** val add :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let add = Big_int_Z.add_big_int

  (** val mul :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let mul = Big_int_Z.mult_big_int

  (** val to_nat : Big_int_Z.big_int -> int **)

  let to_nat a =
    (fun fO fp n -> if Big_int_Z.sign_big_int n <= 0 then fO () else fp n)
      (fun _ -> 0)
      (fun p -> Pos.to_nat p)
      a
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

  (** val max :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let max = Big_int_Z.max_big_int

  (** val min :
      Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int **)

  let min = Big_int_Z.min_big_int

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

  (** val even : Big_int_Z.big_int -> bool **)

  let even z0 =
    (fun fO fp fn z -> let s = Big_int_Z.sign_big_int z in
  if s = 0 then fO () else if s > 0 then fp z
  else fn (Big_int_Z.minus_big_int z))
      (fun _ -> true)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun _ -> false)
        (fun _ -> true)
        (fun _ -> false)
        p)
      (fun p ->
      (fun f2p1 f2p f1 p ->
  if Big_int_Z.le_big_int p Big_int_Z.unit_big_int then f1 () else
  let q = Big_int_Z.shift_right_big_int p 1 in
  if Big_int_Z.eq_big_int (Big_int_Z.and_big_int p Big_int_Z.unit_big_int)
       Big_int_Z.unit_big_int
  then f2p1 q else f2p q)
        (fun _ -> false)
        (fun _ -> true)
        (fun _ -> false)
        p)
      z0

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

  (** val succ : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let succ = Big_int_Z.succ_big_int

  (** val pred : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let pred = Big_int_Z.pred_big_int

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

  (** val lnot : Big_int_Z.big_int -> Big_int_Z.big_int **)

  let lnot a =
    pred (opp a)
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

(** val firstn : int -> 'a1 list -> 'a1 list **)

let rec firstn n0 l =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> [])
    (fun n1 -> match l with
               | [] -> []
               | a :: l0 -> a :: (firstn n1 l0))
    n0

(** val skipn : int -> 'a1 list -> 'a1 list **)

let rec skipn n0 l =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> l)
    (fun n1 -> match l with
               | [] -> []
               | _ :: l0 -> skipn n1 l0)
    n0

(** val tl : 'a1 list -> 'a1 list **)

let tl = function
| [] -> []
| _ :: l' -> l'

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
| y :: tl0 ->
  if eq_dec x y then remove eq_dec x tl0 else y :: (remove eq_dec x tl0)

(** val rev : 'a1 list -> 'a1 list **)

let rec rev = function
| [] -> []
| x :: l' -> app (rev l') (x :: [])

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

(** val fold_right : ('a2 -> 'a1 -> 'a1) -> 'a1 -> 'a2 list -> 'a1 **)

let rec fold_right f a0 = function
| [] -> a0
| b :: l0 -> f b (fold_right f a0 l0)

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

(** val find : ('a1 -> bool) -> 'a1 list -> 'a1 option **)

let rec find f = function
| [] -> None
| x :: tl0 -> if f x then Some x else find f tl0

(** val combine : 'a1 list -> 'a2 list -> ('a1 * 'a2) list **)

let rec combine l l' =
  match l with
  | [] -> []
  | x :: tl0 ->
    (match l' with
     | [] -> []
     | y :: tl' -> (x, y) :: (combine tl0 tl'))

type float = Stdlib.Float.t

(** val abs0 : float -> float **)

let abs0 = Float.abs

(** val opp0 : float -> float **)

let opp0 = ( ~-. )

(** val eqb0 : float -> float -> bool **)

let eqb0 = ( fun (a : float) b -> a = b )

(** val ltb0 : float -> float -> bool **)

let ltb0 = ( fun (a : float) b -> a < b )

(** val leb0 : float -> float -> bool **)

let leb0 = ( fun (a : float) b -> a <= b )

(** val mul0 : float -> float -> float **)

let mul0 = ( *. )

(** val add0 : float -> float -> float **)

let add0 = ( +. )

(** val sub0 : float -> float -> float **)

let sub0 = ( -. )

(** val div0 : float -> float -> float **)

let div0 = ( /. )

type ty =
| TInt
| TBool
| TNone
| TStr
| TClass of int
| TOptional of int
| TList of ty

type exc =
| XB of int
| XUser of int
| XObj of int list * exc * int
| XMsg of exc * int list

(** val builtin_bases : int list list **)

let builtin_bases =
  [] :: ((0 :: []) :: ((0 :: []) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: ((0 :: []) :: ((0 :: []) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))) :: ((Stdlib.Int.succ 0) :: (0 :: []))) :: (((Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ 0)))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))) :: ((Stdlib.Int.succ 0) :: (0 :: []))) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ 0)))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ 0)))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ 0)))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ
    0))))))))))))))))))))))))) :: ((Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: [])))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ
    0))))))))))))))))))))))))) :: ((Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: [])))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ
    0))))))))))))))))))))))))) :: ((Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: [])))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ
    0))))))))))))))))))))))))) :: ((Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: [])))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: [])))) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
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
    0))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: [])))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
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
    0))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: [])))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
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
    0))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: [])))) :: (((Stdlib.Int.succ
    0) :: (0 :: [])) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: (((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
    0) :: (0 :: []))) :: [])))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))

(** val nats_beq : int list -> int list -> bool **)

let rec nats_beq a b =
  match a with
  | [] -> (match b with
           | [] -> true
           | _ :: _ -> false)
  | x :: a' ->
    (match b with
     | [] -> false
     | y :: b' -> (&&) ((=) x y) (nats_beq a' b'))

(** val exc_beq : exc -> exc -> bool **)

let rec exc_beq x y =
  match x with
  | XB a -> (match y with
             | XB b -> (=) a b
             | _ -> false)
  | XUser a -> (match y with
                | XUser b -> (=) a b
                | _ -> false)
  | XObj (ms, b, l) ->
    (match y with
     | XObj (ms', b', l') ->
       (&&) ((&&) (nats_beq ms ms') (exc_beq b b')) ((=) l l')
     | _ -> false)
  | XMsg (b, m) ->
    (match y with
     | XMsg (b', m') -> (&&) (exc_beq b b') (nats_beq m m')
     | _ -> false)

(** val builtin_mro : int -> exc list **)

let builtin_mro n0 =
  match nth_error builtin_bases n0 with
  | Some bs -> (XB n0) :: (map (fun x -> XB x) bs)
  | None -> (XB n0) :: ((XB 0) :: [])

(** val exc_mro : exc -> exc list **)

let rec exc_mro = function
| XB n0 -> builtin_mro n0
| XUser c -> (XUser c) :: ((XB 0) :: [])
| XObj (ms, b, l) ->
  (XObj (ms, b, l)) :: (app (map (fun x0 -> XUser x0) ms) (exc_mro b))
| XMsg (b, m) -> (XMsg (b, m)) :: (exc_mro b)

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

type prim =
| PTuple
| PList
| PDict
| PSet
| PGetItem
| PSetItem
| PDelItem
| PLen
| PContains
| PSlice
| PSetSlice
| PDelSlice
| PBin of binop
| PTrueDiv
| PCmp of cmpop
| PNeg
| PNot
| PTruth
| PInvert
| PIs
| PToFloat
| PIntOf
| PFloatOf
| PChr
| POrd
| PBoolOf
| PHex
| PBin2
| POct
| PListOf
| PTupleOf
| PSetOf
| PSorted
| PSortBy
| PReversed
| PRange
| PEnumerate
| PZip
| PSum
| PMin
| PMax
| PMinBy
| PMaxBy
| PAbs
| PAny
| PAll
| PDivmod
| PRound
| PAppend
| PPop
| PInsert
| PExtend
| PRemove
| PIndexOf
| PCount
| PClear
| PCopy
| PReverse
| PSort
| PKeys
| PValues
| PItems
| PDGet
| PDPop
| PSetDefault
| PUpdate
| PPopItem
| PAdd
| PDiscard
| PSRemove
| PUnion
| PInter
| PDiff
| PSymDiff
| PSubset
| PDisjoint
| PJoin
| PSplit
| PRSplit
| PStrip
| PReplace
| PFind
| PStartsWith
| PEndsWith
| PSplitLines
| PStrOp of int
| PPartition
| PZfill
| PJust of int
| PStrMul
| PExcArgs
| PTypeName
| PIsInst of int list
| PIsExc of exc list
| PTypeIs of int
| PSetArgs
| PFloatOp of int
| PHash
| PId
| PFormat

type xop =
| XFloat of float
| XPrim of prim
| XInvoke of int
| XCurExc
| XFn of int
| XCallV
| XShow of bool
| XRaise
| XExc of exc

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
| X of xop * expr list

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

type runtime = { float_repr : (float -> int list);
                 float_of_z : (Big_int_Z.big_int -> float);
                 float_parse : (int list -> float option);
                 float_trunc : (float -> Big_int_Z.big_int option);
                 float_op : (int -> float list -> float option);
                 str_op : (int -> int list list -> int list option);
                 bname : (int -> int list);
                 fmt_int : (int list -> Big_int_Z.big_int -> int list option);
                 fmt_float : (int list -> float -> int list option);
                 fmt_str : (int list -> int list -> int list option) }

type cmeta = { m_name : int list; m_fields : int list list; m_data : 
               bool; m_mro : int list; m_xbase : exc option;
               m_vt : (int * int) list }

(** val m_str : int **)

let m_str =
  0

(** val m_repr : int **)

let m_repr =
  Stdlib.Int.succ 0

type program = { classes : cls list; funcs : func list; meta : cmeta list;
                 rt : runtime }

type ascii =
| Ascii of bool * bool * bool * bool * bool * bool * bool * bool

(** val n_of_digits : bool list -> Big_int_Z.big_int **)

let rec n_of_digits = function
| [] -> Big_int_Z.zero_big_int
| b :: l' ->
  Coq_N.add (if b then Big_int_Z.unit_big_int else Big_int_Z.zero_big_int)
    (Coq_N.mul ((fun p -> Big_int_Z.shift_left_big_int p 1)
      Big_int_Z.unit_big_int) (n_of_digits l'))

(** val n_of_ascii : ascii -> Big_int_Z.big_int **)

let n_of_ascii = function
| Ascii (a0, a1, a2, a3, a4, a5, a6, a7) ->
  n_of_digits
    (a0 :: (a1 :: (a2 :: (a3 :: (a4 :: (a5 :: (a6 :: (a7 :: []))))))))

(** val nat_of_ascii : ascii -> int **)

let nat_of_ascii a =
  Coq_N.to_nat (n_of_ascii a)

type string =
| EmptyString
| String of ascii * string

(** val append : string -> string -> string **)

let rec append s1 s2 =
  match s1 with
  | EmptyString -> s2
  | String (c, s1') -> String (c, (append s1' s2))

(** val list_ascii_of_string : string -> ascii list **)

let rec list_ascii_of_string = function
| EmptyString -> []
| String (ch, s0) -> ch :: (list_ascii_of_string s0)

type value =
| VInt of Big_int_Z.big_int
| VBool of bool
| VNone
| VStr of int list
| VRef of int
| VFloat of float
| VTuple of value list
| VFun of int * value list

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
| ODict
| OSet
| OExc of exc

type obj = otag * value list

type heap = { objs : obj list; out : value list list; sites : int option list;
              gs : store; cur : exc option }

(** val empty_heap : heap **)

let empty_heap =
  { objs = []; out = []; sites = []; gs = empty_store; cur = None }

(** val alloc : heap -> obj -> int option -> heap **)

let alloc h o s =
  { objs = (app h.objs (o :: [])); out = h.out; sites =
    (app h.sites (s :: [])); gs = h.gs; cur = h.cur }

(** val emit : heap -> value list -> heap **)

let emit h vs =
  { objs = h.objs; out = (vs :: h.out); sites = h.sites; gs = h.gs; cur =
    h.cur }

(** val set_cur : heap -> exc -> heap **)

let set_cur h x =
  { objs = h.objs; out = h.out; sites = h.sites; gs = h.gs; cur = (Some x) }

(** val set_global : heap -> int -> value -> heap **)

let set_global h g v =
  { objs = h.objs; out = h.out; sites = h.sites; gs = (update h.gs g v); cur =
    h.cur }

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
    then Exn ((XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
           (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))), h)
    else Ok (VInt (Z.div a b))
  | Mod ->
    if Z.eqb b Big_int_Z.zero_big_int
    then Exn ((XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
           (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))), h)
    else Ok (VInt (Z.modulo a b))
  | Pow ->
    if Z.ltb b Big_int_Z.zero_big_int
    then if Z.eqb a Big_int_Z.zero_big_int
         then Exn ((XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                0)))))))))), h)
         else Exn ((XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ
                0)))))))))))))))))))))))))))))))))))))))))))))))))), h)
    else Ok (VInt (Z.pow a b))
  | LShift ->
    if Z.ltb b Big_int_Z.zero_big_int
    then Exn ((XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
           0)))))))))))))))))))))))))))))))))))))))))))))))))), h)
    else Ok (VInt (Z.shiftl a b))
  | RShift ->
    if Z.ltb b Big_int_Z.zero_big_int
    then Exn ((XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
           0)))))))))))))))))))))))))))))))))))))))))))))))))), h)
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
| _ -> None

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
              sites = h.sites; gs = h.gs; cur = h.cur }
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
        | OList _ ->
          (match norm_index n0 (length vs) with
           | Some i ->
             (match nth_error vs i with
              | Some v -> Ok v
              | None -> Stuck)
           | None ->
             Exn ((XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))))))))))), h))
        | _ -> Stuck)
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
        | OList t ->
          (match norm_index n0 (length vs) with
           | Some i ->
             Ok { objs = (set_nth h.objs l ((OList t), (set_nth vs i v)));
               out = h.out; sites = h.sites; gs = h.gs; cur = h.cur }
           | None ->
             Exn ((XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))))))))))), h))
        | _ -> Stuck)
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
        | OList t ->
          Ok { objs = (set_nth h.objs l ((OList t), (app vs (v :: []))));
            out = h.out; sites = h.sites; gs = h.gs; cur = h.cur }
        | _ -> Stuck)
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
      | OList _ -> Ok (Z.of_nat (length vs))
      | _ -> Stuck)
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
        | OList _ ->
          if Z.leb Big_int_Z.zero_big_int n0
          then nth_error vs (Z.to_nat n0)
          else None
        | _ -> None)
     | None -> None)
  | _ -> None

(** val msg : string -> int list **)

let msg s =
  map nat_of_ascii (list_ascii_of_string s)

(** val err : exc -> string -> heap -> 'a1 outcome **)

let err b s h =
  Exn ((XMsg (b, (msg s))), h)

(** val errm : exc -> int list -> heap -> 'a1 outcome **)

let errm b m h =
  Exn ((XMsg (b, m)), h)

(** val obj_at : heap -> value -> obj option **)

let obj_at h = function
| VRef l -> nth_error h.objs l
| _ -> None

(** val put : heap -> int -> obj -> heap **)

let put h l o =
  { objs = (set_nth h.objs l o); out = h.out; sites = h.sites; gs = h.gs;
    cur = h.cur }

(** val new_obj : heap -> obj -> value * heap **)

let new_obj h o =
  ((VRef (length h.objs)), (alloc h o None))

(** val newv : heap -> obj -> (value * heap) outcome **)

let newv h o =
  Ok (new_obj h o)

(** val as_int : value -> Big_int_Z.big_int option **)

let as_int = function
| VInt n0 -> Some n0
| VBool b ->
  Some (if b then Big_int_Z.unit_big_int else Big_int_Z.zero_big_int)
| _ -> None

(** val tofl : program -> value -> float option **)

let tofl p v = match v with
| VFloat f -> Some f
| _ ->
  (match as_int v with
   | Some n0 -> Some (p.rt.float_of_z n0)
   | None -> None)

(** val is_float : value -> bool **)

let is_float = function
| VFloat _ -> true
| _ -> false

(** val fzero : float **)

let fzero = 0.0

(** val pairs : value list -> (value * value) list **)

let rec pairs = function
| [] -> []
| k :: l -> (match l with
             | [] -> []
             | v :: r -> (k, v) :: (pairs r))

(** val unpairs : (value * value) list -> value list **)

let rec unpairs = function
| [] -> []
| p :: r -> let (k, v) = p in k :: (v :: (unpairs r))

(** val join_with : int list -> int list list -> int list **)

let rec join_with sep = function
| [] -> []
| s :: r ->
  (match r with
   | [] -> s
   | _ :: _ -> app s (app sep (join_with sep r)))

(** val str_cmp : int list -> int list -> comparison **)

let str_cmp a b =
  if str_eqb a b then Eq else if str_ltb a b then Lt else Gt

(** val meta_of : program -> int -> cmeta option **)

let meta_of p c =
  nth_error p.meta c

(** val is_data : program -> int -> bool **)

let is_data p c =
  match meta_of p c with
  | Some m -> m.m_data
  | None -> false

(** val depth : int **)

let depth =
  Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))

(** val veq : program -> int -> heap -> value -> value -> bool **)

let rec veq p d h a b =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> false)
    (fun d' ->
    let eqs =
      let rec eqs xs ys =
        match xs with
        | [] -> (match ys with
                 | [] -> true
                 | _ :: _ -> false)
        | x :: xs' ->
          (match ys with
           | [] -> false
           | y :: ys' -> (&&) (veq p d' h x y) (eqs xs' ys'))
      in eqs
    in
    (match a with
     | VNone ->
       (match b with
        | VNone -> true
        | _ ->
          (match as_int a with
           | Some x ->
             (match as_int b with
              | Some y -> Z.eqb x y
              | None ->
                (match tofl p a with
                 | Some x0 ->
                   (match tofl p b with
                    | Some y -> eqb0 x0 y
                    | None -> false)
                 | None -> false))
           | None ->
             (match tofl p a with
              | Some x ->
                (match tofl p b with
                 | Some y -> eqb0 x y
                 | None -> false)
              | None -> false)))
     | VStr x ->
       (match b with
        | VStr y -> str_eqb x y
        | _ ->
          (match as_int a with
           | Some x0 ->
             (match as_int b with
              | Some y -> Z.eqb x0 y
              | None ->
                (match tofl p a with
                 | Some x1 ->
                   (match tofl p b with
                    | Some y -> eqb0 x1 y
                    | None -> false)
                 | None -> false))
           | None ->
             (match tofl p a with
              | Some x0 ->
                (match tofl p b with
                 | Some y -> eqb0 x0 y
                 | None -> false)
              | None -> false)))
     | VRef l ->
       (match b with
        | VRef m ->
          (||) ((=) l m)
            (match nth_error h.objs l with
             | Some o ->
               let (o0, xs) = o in
               (match o0 with
                | OClass c ->
                  (match nth_error h.objs m with
                   | Some o1 ->
                     let (o2, ys) = o1 in
                     (match o2 with
                      | OClass c' ->
                        (&&) ((&&) ((=) c c') (is_data p c)) (eqs xs ys)
                      | _ -> false)
                   | None -> false)
                | OList _ ->
                  (match nth_error h.objs m with
                   | Some o1 ->
                     let (o2, ys) = o1 in
                     (match o2 with
                      | OList _ -> eqs xs ys
                      | _ -> false)
                   | None -> false)
                | ODict ->
                  (match nth_error h.objs m with
                   | Some o1 ->
                     let (o2, ys) = o1 in
                     (match o2 with
                      | ODict ->
                        (&&) ((=) (length xs) (length ys))
                          (forallb (fun kv ->
                            existsb (fun kv' ->
                              (&&) (veq p d' h (fst kv) (fst kv'))
                                (veq p d' h (snd kv) (snd kv')))
                              (pairs ys))
                            (pairs xs))
                      | _ -> false)
                   | None -> false)
                | OSet ->
                  (match nth_error h.objs m with
                   | Some o1 ->
                     let (o2, ys) = o1 in
                     (match o2 with
                      | OSet ->
                        (&&) ((=) (length xs) (length ys))
                          (forallb (fun x -> existsb (veq p d' h x) ys) xs)
                      | _ -> false)
                   | None -> false)
                | OExc _ -> false)
             | None -> false)
        | _ ->
          (match as_int a with
           | Some x ->
             (match as_int b with
              | Some y -> Z.eqb x y
              | None ->
                (match tofl p a with
                 | Some x0 ->
                   (match tofl p b with
                    | Some y -> eqb0 x0 y
                    | None -> false)
                 | None -> false))
           | None ->
             (match tofl p a with
              | Some x ->
                (match tofl p b with
                 | Some y -> eqb0 x y
                 | None -> false)
              | None -> false)))
     | VTuple xs ->
       (match b with
        | VTuple ys -> eqs xs ys
        | _ ->
          (match as_int a with
           | Some x ->
             (match as_int b with
              | Some y -> Z.eqb x y
              | None ->
                (match tofl p a with
                 | Some x0 ->
                   (match tofl p b with
                    | Some y -> eqb0 x0 y
                    | None -> false)
                 | None -> false))
           | None ->
             (match tofl p a with
              | Some x ->
                (match tofl p b with
                 | Some y -> eqb0 x y
                 | None -> false)
              | None -> false)))
     | VFun (f, xs) ->
       (match b with
        | VFun (g, ys) -> (&&) ((=) f g) (eqs xs ys)
        | _ ->
          (match as_int a with
           | Some x ->
             (match as_int b with
              | Some y -> Z.eqb x y
              | None ->
                (match tofl p a with
                 | Some x0 ->
                   (match tofl p b with
                    | Some y -> eqb0 x0 y
                    | None -> false)
                 | None -> false))
           | None ->
             (match tofl p a with
              | Some x ->
                (match tofl p b with
                 | Some y -> eqb0 x y
                 | None -> false)
              | None -> false)))
     | _ ->
       (match as_int a with
        | Some x ->
          (match as_int b with
           | Some y -> Z.eqb x y
           | None ->
             (match tofl p a with
              | Some x0 ->
                (match tofl p b with
                 | Some y -> eqb0 x0 y
                 | None -> false)
              | None -> false))
        | None ->
          (match tofl p a with
           | Some x ->
             (match tofl p b with
              | Some y -> eqb0 x y
              | None -> false)
           | None -> false))))
    d

(** val veqd : program -> heap -> value -> value -> bool **)

let veqd p h a b =
  veq p depth h a b

(** val vcmp :
    program -> int -> heap -> value -> value -> comparison option **)

let rec vcmp p d h a b =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> None)
    (fun d' ->
    let cmps =
      let rec cmps xs ys =
        match xs with
        | [] -> (match ys with
                 | [] -> Some Eq
                 | _ :: _ -> Some Lt)
        | x :: xs' ->
          (match ys with
           | [] -> Some Gt
           | y :: ys' ->
             if veq p d' h x y then cmps xs' ys' else vcmp p d' h x y)
      in cmps
    in
    (match a with
     | VStr x ->
       (match b with
        | VStr y -> Some (str_cmp x y)
        | _ ->
          (match as_int a with
           | Some x0 ->
             (match as_int b with
              | Some y -> Some (Z.compare x0 y)
              | None ->
                (match tofl p a with
                 | Some x1 ->
                   (match tofl p b with
                    | Some y ->
                      if ltb0 x1 y
                      then Some Lt
                      else if eqb0 x1 y
                           then Some Eq
                           else if ltb0 y x1 then Some Gt else None
                    | None -> None)
                 | None -> None))
           | None ->
             (match tofl p a with
              | Some x0 ->
                (match tofl p b with
                 | Some y ->
                   if ltb0 x0 y
                   then Some Lt
                   else if eqb0 x0 y
                        then Some Eq
                        else if ltb0 y x0 then Some Gt else None
                 | None -> None)
              | None -> None)))
     | VRef l ->
       (match b with
        | VRef m ->
          (match nth_error h.objs l with
           | Some o ->
             let (o0, xs) = o in
             (match o0 with
              | OList _ ->
                (match nth_error h.objs m with
                 | Some o1 ->
                   let (o2, ys) = o1 in
                   (match o2 with
                    | OList _ -> cmps xs ys
                    | _ -> None)
                 | None -> None)
              | _ -> None)
           | None -> None)
        | _ ->
          (match as_int a with
           | Some x ->
             (match as_int b with
              | Some y -> Some (Z.compare x y)
              | None ->
                (match tofl p a with
                 | Some x0 ->
                   (match tofl p b with
                    | Some y ->
                      if ltb0 x0 y
                      then Some Lt
                      else if eqb0 x0 y
                           then Some Eq
                           else if ltb0 y x0 then Some Gt else None
                    | None -> None)
                 | None -> None))
           | None ->
             (match tofl p a with
              | Some x ->
                (match tofl p b with
                 | Some y ->
                   if ltb0 x y
                   then Some Lt
                   else if eqb0 x y
                        then Some Eq
                        else if ltb0 y x then Some Gt else None
                 | None -> None)
              | None -> None)))
     | VTuple xs ->
       (match b with
        | VTuple ys -> cmps xs ys
        | _ ->
          (match as_int a with
           | Some x ->
             (match as_int b with
              | Some y -> Some (Z.compare x y)
              | None ->
                (match tofl p a with
                 | Some x0 ->
                   (match tofl p b with
                    | Some y ->
                      if ltb0 x0 y
                      then Some Lt
                      else if eqb0 x0 y
                           then Some Eq
                           else if ltb0 y x0 then Some Gt else None
                    | None -> None)
                 | None -> None))
           | None ->
             (match tofl p a with
              | Some x ->
                (match tofl p b with
                 | Some y ->
                   if ltb0 x y
                   then Some Lt
                   else if eqb0 x y
                        then Some Eq
                        else if ltb0 y x then Some Gt else None
                 | None -> None)
              | None -> None)))
     | _ ->
       (match as_int a with
        | Some x ->
          (match as_int b with
           | Some y -> Some (Z.compare x y)
           | None ->
             (match tofl p a with
              | Some x0 ->
                (match tofl p b with
                 | Some y ->
                   if ltb0 x0 y
                   then Some Lt
                   else if eqb0 x0 y
                        then Some Eq
                        else if ltb0 y x0 then Some Gt else None
                 | None -> None)
              | None -> None))
        | None ->
          (match tofl p a with
           | Some x ->
             (match tofl p b with
              | Some y ->
                if ltb0 x y
                then Some Lt
                else if eqb0 x y
                     then Some Eq
                     else if ltb0 y x then Some Gt else None
              | None -> None)
           | None -> None))))
    d

(** val cmp_holds : cmpop -> comparison -> bool **)

let cmp_holds op c =
  match op with
  | Eq0 -> (match c with
            | Eq -> true
            | _ -> false)
  | NotEq -> (match c with
              | Eq -> false
              | _ -> true)
  | Lt0 -> (match c with
            | Lt -> true
            | _ -> false)
  | LtE -> (match c with
            | Gt -> false
            | _ -> true)
  | Gt0 -> (match c with
            | Gt -> true
            | _ -> false)
  | GtE -> (match c with
            | Lt -> false
            | _ -> true)

(** val type_name : program -> heap -> value -> int list **)

let type_name p h = function
| VInt _ ->
  msg (String ((Ascii (true, false, false, true, false, true, true, false)),
    (String ((Ascii (false, true, true, true, false, true, true, false)),
    (String ((Ascii (false, false, true, false, true, true, true, false)),
    EmptyString))))))
| VBool _ ->
  msg (String ((Ascii (false, true, false, false, false, true, true, false)),
    (String ((Ascii (true, true, true, true, false, true, true, false)),
    (String ((Ascii (true, true, true, true, false, true, true, false)),
    (String ((Ascii (false, false, true, true, false, true, true, false)),
    EmptyString))))))))
| VNone ->
  msg (String ((Ascii (false, true, true, true, false, false, true, false)),
    (String ((Ascii (true, true, true, true, false, true, true, false)),
    (String ((Ascii (false, true, true, true, false, true, true, false)),
    (String ((Ascii (true, false, true, false, false, true, true, false)),
    (String ((Ascii (false, false, true, false, true, false, true, false)),
    (String ((Ascii (true, false, false, true, true, true, true, false)),
    (String ((Ascii (false, false, false, false, true, true, true, false)),
    (String ((Ascii (true, false, true, false, false, true, true, false)),
    EmptyString))))))))))))))))
| VStr _ ->
  msg (String ((Ascii (true, true, false, false, true, true, true, false)),
    (String ((Ascii (false, false, true, false, true, true, true, false)),
    (String ((Ascii (false, true, false, false, true, true, true, false)),
    EmptyString))))))
| VRef l ->
  (match nth_error h.objs l with
   | Some o ->
     let (o0, _) = o in
     (match o0 with
      | OClass c ->
        (match meta_of p c with
         | Some m -> m.m_name
         | None ->
           msg (String ((Ascii (true, true, true, true, false, true, true,
             false)), (String ((Ascii (false, true, false, false, false, true,
             true, false)), (String ((Ascii (false, true, false, true, false,
             true, true, false)), (String ((Ascii (true, false, true, false,
             false, true, true, false)), (String ((Ascii (true, true, false,
             false, false, true, true, false)), (String ((Ascii (false, false,
             true, false, true, true, true, false)), EmptyString)))))))))))))
      | OList _ ->
        msg (String ((Ascii (false, false, true, true, false, true, true,
          false)), (String ((Ascii (true, false, false, true, false, true,
          true, false)), (String ((Ascii (true, true, false, false, true,
          true, true, false)), (String ((Ascii (false, false, true, false,
          true, true, true, false)), EmptyString))))))))
      | ODict ->
        msg (String ((Ascii (false, false, true, false, false, true, true,
          false)), (String ((Ascii (true, false, false, true, false, true,
          true, false)), (String ((Ascii (true, true, false, false, false,
          true, true, false)), (String ((Ascii (false, false, true, false,
          true, true, true, false)), EmptyString))))))))
      | OSet ->
        msg (String ((Ascii (true, true, false, false, true, true, true,
          false)), (String ((Ascii (true, false, true, false, false, true,
          true, false)), (String ((Ascii (false, false, true, false, true,
          true, true, false)), EmptyString))))))
      | OExc b0 ->
        (match b0 with
         | XB b -> p.rt.bname b
         | _ ->
           msg (String ((Ascii (true, true, true, true, false, true, true,
             false)), (String ((Ascii (false, true, false, false, false, true,
             true, false)), (String ((Ascii (false, true, false, true, false,
             true, true, false)), (String ((Ascii (true, false, true, false,
             false, true, true, false)), (String ((Ascii (true, true, false,
             false, false, true, true, false)), (String ((Ascii (false, false,
             true, false, true, true, true, false)), EmptyString))))))))))))))
   | None ->
     msg (String ((Ascii (true, true, true, true, false, true, true, false)),
       (String ((Ascii (false, true, false, false, false, true, true, false)),
       (String ((Ascii (false, true, false, true, false, true, true, false)),
       (String ((Ascii (true, false, true, false, false, true, true, false)),
       (String ((Ascii (true, true, false, false, false, true, true, false)),
       (String ((Ascii (false, false, true, false, true, true, true, false)),
       EmptyString)))))))))))))
| VFloat _ ->
  msg (String ((Ascii (false, true, true, false, false, true, true, false)),
    (String ((Ascii (false, false, true, true, false, true, true, false)),
    (String ((Ascii (true, true, true, true, false, true, true, false)),
    (String ((Ascii (true, false, false, false, false, true, true, false)),
    (String ((Ascii (false, false, true, false, true, true, true, false)),
    EmptyString))))))))))
| VTuple _ ->
  msg (String ((Ascii (false, false, true, false, true, true, true, false)),
    (String ((Ascii (true, false, true, false, true, true, true, false)),
    (String ((Ascii (false, false, false, false, true, true, true, false)),
    (String ((Ascii (false, false, true, true, false, true, true, false)),
    (String ((Ascii (true, false, true, false, false, true, true, false)),
    EmptyString))))))))))
| VFun (_, _) ->
  msg (String ((Ascii (false, true, true, false, false, true, true, false)),
    (String ((Ascii (true, false, true, false, true, true, true, false)),
    (String ((Ascii (false, true, true, true, false, true, true, false)),
    (String ((Ascii (true, true, false, false, false, true, true, false)),
    (String ((Ascii (false, false, true, false, true, true, true, false)),
    (String ((Ascii (true, false, false, true, false, true, true, false)),
    (String ((Ascii (true, true, true, true, false, true, true, false)),
    (String ((Ascii (false, true, true, true, false, true, true, false)),
    EmptyString))))))))))))))))

(** val cmpop_text : cmpop -> string **)

let cmpop_text = function
| Eq0 ->
  String ((Ascii (true, false, true, true, true, true, false, false)), (String
    ((Ascii (true, false, true, true, true, true, false, false)),
    EmptyString)))
| NotEq ->
  String ((Ascii (true, false, false, false, false, true, false, false)),
    (String ((Ascii (true, false, true, true, true, true, false, false)),
    EmptyString)))
| Lt0 ->
  String ((Ascii (false, false, true, true, true, true, false, false)),
    EmptyString)
| LtE ->
  String ((Ascii (false, false, true, true, true, true, false, false)),
    (String ((Ascii (true, false, true, true, true, true, false, false)),
    EmptyString)))
| Gt0 ->
  String ((Ascii (false, true, true, true, true, true, false, false)),
    EmptyString)
| GtE ->
  String ((Ascii (false, true, true, true, true, true, false, false)), (String
    ((Ascii (true, false, true, true, true, true, false, false)),
    EmptyString)))

(** val cmp_vals :
    program -> heap -> cmpop -> value -> value -> bool outcome **)

let cmp_vals p h op a b =
  let fail = Exn ((XMsg ((XB (Stdlib.Int.succ (Stdlib.Int.succ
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
    0))))))))))))))))))))))))))))))))))))))))))))))))),
    (app
      (msg
        (append (String ((Ascii (true, true, true, false, false, true, false,
          false)), EmptyString))
          (append (cmpop_text op) (String ((Ascii (true, true, true, false,
            false, true, false, false)), (String ((Ascii (false, false, false,
            false, false, true, false, false)), (String ((Ascii (false, true,
            true, true, false, true, true, false)), (String ((Ascii (true,
            true, true, true, false, true, true, false)), (String ((Ascii
            (false, false, true, false, true, true, true, false)), (String
            ((Ascii (false, false, false, false, false, true, false, false)),
            (String ((Ascii (true, true, false, false, true, true, true,
            false)), (String ((Ascii (true, false, true, false, true, true,
            true, false)), (String ((Ascii (false, false, false, false, true,
            true, true, false)), (String ((Ascii (false, false, false, false,
            true, true, true, false)), (String ((Ascii (true, true, true,
            true, false, true, true, false)), (String ((Ascii (false, true,
            false, false, true, true, true, false)), (String ((Ascii (false,
            false, true, false, true, true, true, false)), (String ((Ascii
            (true, false, true, false, false, true, true, false)), (String
            ((Ascii (false, false, true, false, false, true, true, false)),
            (String ((Ascii (false, false, false, false, false, true, false,
            false)), (String ((Ascii (false, true, false, false, false, true,
            true, false)), (String ((Ascii (true, false, true, false, false,
            true, true, false)), (String ((Ascii (false, false, true, false,
            true, true, true, false)), (String ((Ascii (true, true, true,
            false, true, true, true, false)), (String ((Ascii (true, false,
            true, false, false, true, true, false)), (String ((Ascii (true,
            false, true, false, false, true, true, false)), (String ((Ascii
            (false, true, true, true, false, true, true, false)), (String
            ((Ascii (false, false, false, false, false, true, false, false)),
            (String ((Ascii (true, false, false, true, false, true, true,
            false)), (String ((Ascii (false, true, true, true, false, true,
            true, false)), (String ((Ascii (true, true, false, false, true,
            true, true, false)), (String ((Ascii (false, false, true, false,
            true, true, true, false)), (String ((Ascii (true, false, false,
            false, false, true, true, false)), (String ((Ascii (false, true,
            true, true, false, true, true, false)), (String ((Ascii (true,
            true, false, false, false, true, true, false)), (String ((Ascii
            (true, false, true, false, false, true, true, false)), (String
            ((Ascii (true, true, false, false, true, true, true, false)),
            (String ((Ascii (false, false, false, false, false, true, false,
            false)), (String ((Ascii (true, true, true, true, false, true,
            true, false)), (String ((Ascii (false, true, true, false, false,
            true, true, false)), (String ((Ascii (false, false, false, false,
            false, true, false, false)), (String ((Ascii (true, true, true,
            false, false, true, false, false)),
            EmptyString)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
      (app (type_name p h a)
        (app
          (msg (String ((Ascii (true, true, true, false, false, true, false,
            false)), (String ((Ascii (false, false, false, false, false, true,
            false, false)), (String ((Ascii (true, false, false, false, false,
            true, true, false)), (String ((Ascii (false, true, true, true,
            false, true, true, false)), (String ((Ascii (false, false, true,
            false, false, true, true, false)), (String ((Ascii (false, false,
            false, false, false, true, false, false)), (String ((Ascii (true,
            true, true, false, false, true, false, false)),
            EmptyString)))))))))))))))
          (app (type_name p h b)
            (msg (String ((Ascii (true, true, true, false, false, true, false,
              false)), EmptyString))))))))),
    h)
  in
  (match op with
   | Eq0 -> Ok (veqd p h a b)
   | NotEq -> Ok (negb (veqd p h a b))
   | _ ->
     if (||) (is_float a) (is_float b)
     then (match tofl p a with
           | Some x ->
             (match tofl p b with
              | Some y ->
                Ok
                  (match op with
                   | Lt0 -> ltb0 x y
                   | LtE -> leb0 x y
                   | Gt0 -> ltb0 y x
                   | GtE -> leb0 y x
                   | _ -> false)
              | None ->
                (match vcmp p depth h a b with
                 | Some c -> Ok (cmp_holds op c)
                 | None -> fail))
           | None ->
             (match vcmp p depth h a b with
              | Some c -> Ok (cmp_holds op c)
              | None -> fail))
     else (match vcmp p depth h a b with
           | Some c -> Ok (cmp_holds op c)
           | None -> fail))

(** val str_repr : program -> int list -> int list **)

let str_repr p s =
  match p.rt.str_op 0 (s :: []) with
  | Some r -> r
  | None ->
    app ((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      0))))))))))))))))))))))))))))))))))))))) :: [])
      (app s ((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        0))))))))))))))))))))))))))))))))))))))) :: []))

(** val repr_basic : program -> int -> value -> int list **)

let rec repr_basic p d v =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> [])
    (fun d' ->
    match v with
    | VInt n0 -> show_int n0
    | VBool b ->
      if b
      then msg (String ((Ascii (false, false, true, false, true, false, true,
             false)), (String ((Ascii (false, true, false, false, true, true,
             true, false)), (String ((Ascii (true, false, true, false, true,
             true, true, false)), (String ((Ascii (true, false, true, false,
             false, true, true, false)), EmptyString))))))))
      else msg (String ((Ascii (false, true, true, false, false, false, true,
             false)), (String ((Ascii (true, false, false, false, false, true,
             true, false)), (String ((Ascii (false, false, true, true, false,
             true, true, false)), (String ((Ascii (true, true, false, false,
             true, true, true, false)), (String ((Ascii (true, false, true,
             false, false, true, true, false)), EmptyString))))))))))
    | VNone ->
      msg (String ((Ascii (false, true, true, true, false, false, true,
        false)), (String ((Ascii (true, true, true, true, false, true, true,
        false)), (String ((Ascii (false, true, true, true, false, true, true,
        false)), (String ((Ascii (true, false, true, false, false, true, true,
        false)), EmptyString))))))))
    | VStr s -> str_repr p s
    | VFloat f -> p.rt.float_repr f
    | VTuple xs ->
      (match xs with
       | [] ->
         app
           (msg (String ((Ascii (false, false, false, true, false, true,
             false, false)), EmptyString)))
           (app
             (join_with
               (msg (String ((Ascii (false, false, true, true, false, true,
                 false, false)), (String ((Ascii (false, false, false, false,
                 false, true, false, false)), EmptyString)))))
               (map (repr_basic p d') xs))
             (msg (String ((Ascii (true, false, false, true, false, true,
               false, false)), EmptyString))))
       | x :: l ->
         (match l with
          | [] ->
            app
              (msg (String ((Ascii (false, false, false, true, false, true,
                false, false)), EmptyString)))
              (app (repr_basic p d' x)
                (msg (String ((Ascii (false, false, true, true, false, true,
                  false, false)), (String ((Ascii (true, false, false, true,
                  false, true, false, false)), EmptyString))))))
          | _ :: _ ->
            app
              (msg (String ((Ascii (false, false, false, true, false, true,
                false, false)), EmptyString)))
              (app
                (join_with
                  (msg (String ((Ascii (false, false, true, true, false, true,
                    false, false)), (String ((Ascii (false, false, false,
                    false, false, true, false, false)), EmptyString)))))
                  (map (repr_basic p d') xs))
                (msg (String ((Ascii (true, false, false, true, false, true,
                  false, false)), EmptyString))))))
    | _ ->
      msg (String ((Ascii (false, false, true, true, true, true, false,
        false)), (String ((Ascii (true, true, true, true, false, true, true,
        false)), (String ((Ascii (false, true, false, false, false, true,
        true, false)), (String ((Ascii (false, true, false, true, false, true,
        true, false)), (String ((Ascii (true, false, true, false, false, true,
        true, false)), (String ((Ascii (true, true, false, false, false, true,
        true, false)), (String ((Ascii (false, false, true, false, true, true,
        true, false)), (String ((Ascii (false, true, true, true, true, true,
        false, false)), EmptyString)))))))))))))))))
    d

(** val index_in : Big_int_Z.big_int -> int -> int option **)

let index_in =
  norm_index

(** val slice_positions :
    int -> value -> value -> value -> int list option **)

let slice_positions len a b c =
  let n0 = Z.of_nat len in
  let step = match c with
             | VNone -> Some Big_int_Z.unit_big_int
             | _ -> as_int c
  in
  (match step with
   | Some s ->
     if Z.eqb s Big_int_Z.zero_big_int
     then None
     else let clamp = fun x lo hi ->
            if Z.ltb x lo then lo else if Z.ltb hi x then hi else x
          in
          let pos = fun v dflt lo hi ->
            match v with
            | VNone -> Some dflt
            | _ ->
              (match as_int v with
               | Some x ->
                 Some
                   (clamp
                     (if Z.ltb x Big_int_Z.zero_big_int then Z.add x n0 else x)
                     lo hi)
               | None -> None)
          in
          if Z.ltb Big_int_Z.zero_big_int s
          then (match pos a Big_int_Z.zero_big_int Big_int_Z.zero_big_int n0 with
                | Some lo ->
                  (match pos b n0 Big_int_Z.zero_big_int n0 with
                   | Some hi ->
                     let k =
                       if Z.ltb lo hi
                       then Z.div
                              (Z.sub (Z.add (Z.sub hi lo) s)
                                Big_int_Z.unit_big_int)
                              s
                       else Big_int_Z.zero_big_int
                     in
                     Some
                     (map (fun i ->
                       Z.to_nat (Z.add lo (Z.mul (Z.of_nat i) s)))
                       (seq 0 (Z.to_nat k)))
                   | None -> None)
                | None -> None)
          else (match pos a (Z.sub n0 Big_int_Z.unit_big_int)
                        (Big_int_Z.minus_big_int Big_int_Z.unit_big_int)
                        (Z.sub n0 Big_int_Z.unit_big_int) with
                | Some lo ->
                  (match pos b (Big_int_Z.minus_big_int
                           Big_int_Z.unit_big_int) (Big_int_Z.minus_big_int
                           Big_int_Z.unit_big_int)
                           (Z.sub n0 Big_int_Z.unit_big_int) with
                   | Some hi ->
                     let k =
                       if Z.ltb hi lo
                       then Z.div
                              (Z.sub (Z.sub (Z.sub lo hi) s)
                                Big_int_Z.unit_big_int)
                              (Z.opp s)
                       else Big_int_Z.zero_big_int
                     in
                     Some
                     (map (fun i ->
                       Z.to_nat (Z.add lo (Z.mul (Z.of_nat i) s)))
                       (seq 0 (Z.to_nat k)))
                   | None -> None)
                | None -> None)
   | None -> None)

(** val picks : 'a1 list -> int list -> 'a1 list **)

let picks xs ps =
  flat_map (fun i -> match nth_error xs i with
                     | Some x -> x :: []
                     | None -> [])
    ps

(** val dfind :
    program -> heap -> value -> value list -> int -> int option **)

let rec dfind p h k kvs i =
  match kvs with
  | [] -> None
  | k' :: l ->
    (match l with
     | [] -> None
     | _ :: r ->
       if veqd p h k k'
       then Some i
       else dfind p h k r (Stdlib.Int.succ (Stdlib.Int.succ i)))

(** val remove_at : 'a1 list -> int -> 'a1 list **)

let rec remove_at xs i =
  match xs with
  | [] -> []
  | x :: r ->
    ((fun fO fS n -> if n=0 then fO () else fS (n-1))
       (fun _ -> r)
       (fun i' -> x :: (remove_at r i'))
       i)

(** val insert_at : 'a1 list -> int -> 'a1 -> 'a1 list **)

let rec insert_at xs i a =
  match xs with
  | [] ->
    ((fun fO fS n -> if n=0 then fO () else fS (n-1))
       (fun _ -> a :: xs)
       (fun _ -> a :: [])
       i)
  | x :: r ->
    ((fun fO fS n -> if n=0 then fO () else fS (n-1))
       (fun _ -> a :: xs)
       (fun i' -> x :: (insert_at r i' a))
       i)

(** val key_error : program -> value -> heap -> 'a1 outcome **)

let key_error p k h =
  errm (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))))))))))))
    (repr_basic p depth k) h

(** val items_of : heap -> value -> value list option **)

let items_of h = function
| VStr s -> Some (map (fun c -> VStr (c :: [])) s)
| VRef l ->
  (match nth_error h.objs l with
   | Some o ->
     let (o0, xs) = o in
     (match o0 with
      | OClass _ -> None
      | ODict -> Some (map fst (pairs xs))
      | OExc _ -> None
      | _ -> Some xs)
   | None -> None)
| VTuple xs -> Some xs
| _ -> None

(** val not_iterable : program -> heap -> value -> 'a1 outcome **)

let not_iterable p h v =
  errm (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))
    (app
      (msg (String ((Ascii (true, true, true, false, false, true, false,
        false)), EmptyString)))
      (app (type_name p h v)
        (msg (String ((Ascii (true, true, true, false, false, true, false,
          false)), (String ((Ascii (false, false, false, false, false, true,
          false, false)), (String ((Ascii (true, true, true, true, false,
          true, true, false)), (String ((Ascii (false, true, false, false,
          false, true, true, false)), (String ((Ascii (false, true, false,
          true, false, true, true, false)), (String ((Ascii (true, false,
          true, false, false, true, true, false)), (String ((Ascii (true,
          true, false, false, false, true, true, false)), (String ((Ascii
          (false, false, true, false, true, true, true, false)), (String
          ((Ascii (false, false, false, false, false, true, false, false)),
          (String ((Ascii (true, false, false, true, false, true, true,
          false)), (String ((Ascii (true, true, false, false, true, true,
          true, false)), (String ((Ascii (false, false, false, false, false,
          true, false, false)), (String ((Ascii (false, true, true, true,
          false, true, true, false)), (String ((Ascii (true, true, true, true,
          false, true, true, false)), (String ((Ascii (false, false, true,
          false, true, true, true, false)), (String ((Ascii (false, false,
          false, false, false, true, false, false)), (String ((Ascii (true,
          false, false, true, false, true, true, false)), (String ((Ascii
          (false, false, true, false, true, true, true, false)), (String
          ((Ascii (true, false, true, false, false, true, true, false)),
          (String ((Ascii (false, true, false, false, true, true, true,
          false)), (String ((Ascii (true, false, false, false, false, true,
          true, false)), (String ((Ascii (false, true, false, false, false,
          true, true, false)), (String ((Ascii (false, false, true, true,
          false, true, true, false)), (String ((Ascii (true, false, true,
          false, false, true, true, false)),
          EmptyString)))))))))))))))))))))))))))))))))))))))))))))))))))
    h

(** val dedup : program -> heap -> value list -> value list -> value list **)

let rec dedup p h acc = function
| [] -> rev acc
| x :: r ->
  if existsb (veqd p h x) acc then dedup p h acc r else dedup p h (x :: acc) r

(** val dict_put :
    program -> heap -> value list -> value -> value -> value list **)

let dict_put p h kvs k v =
  match dfind p h k kvs 0 with
  | Some i -> set_nth kvs (Stdlib.Int.succ i) v
  | None -> app kvs (k :: (v :: []))

(** val insert_by :
    ('a1 -> 'a1 -> bool option) -> 'a1 -> 'a1 list -> 'a1 list option **)

let rec insert_by lt x ys = match ys with
| [] -> Some (x :: [])
| y :: r ->
  (match lt x y with
   | Some b ->
     if b
     then Some (x :: ys)
     else (match insert_by lt x r with
           | Some r' -> Some (y :: r')
           | None -> None)
   | None -> None)

(** val sort_into :
    ('a1 -> 'a1 -> bool option) -> 'a1 list -> 'a1 list -> 'a1 list option **)

let rec sort_into lt acc = function
| [] -> Some acc
| x :: r ->
  (match insert_by lt x acc with
   | Some acc' -> sort_into lt acc' r
   | None -> None)

(** val sort_vals :
    program -> heap -> ('a1 -> value) -> bool -> 'a1 list -> 'a1 list option **)

let sort_vals p h key rev_ xs =
  sort_into (fun a b ->
    match vcmp p depth h (key a) (key b) with
    | Some c ->
      Some
        (if rev_
         then (match c with
               | Gt -> true
               | _ -> false)
         else (match c with
               | Lt -> true
               | _ -> false))
    | None -> None) [] xs

(** val z_range :
    Big_int_Z.big_int -> Big_int_Z.big_int -> int -> value list **)

let rec z_range lo step k =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> [])
    (fun k' -> (VInt lo) :: (z_range (Z.add lo step) step k'))
    k

(** val range_vals :
    Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int -> value list
    option **)

let range_vals a b c =
  if Z.eqb c Big_int_Z.zero_big_int
  then None
  else let k =
         if Z.ltb Big_int_Z.zero_big_int c
         then if Z.ltb a b
              then Z.div (Z.sub (Z.add (Z.sub b a) c) Big_int_Z.unit_big_int)
                     c
              else Big_int_Z.zero_big_int
         else if Z.ltb b a
              then Z.div (Z.sub (Z.sub (Z.sub a b) c) Big_int_Z.unit_big_int)
                     (Z.opp c)
              else Big_int_Z.zero_big_int
       in
       Some (z_range a c (Z.to_nat k))

(** val is_space : int -> bool **)

let is_space c =
  (||)
    ((||)
      ((&&)
        ((<=) (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
          (Stdlib.Int.succ (Stdlib.Int.succ 0))))))))) c)
        ((<=) c (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
          (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))))))))
      (existsb ((=) c) ((Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ
        0)))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        0)))))))))))))))))))))))))))) :: ((Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        0))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        0)))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ 0))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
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
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
        0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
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
        0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: (
        (of_num_uint (UIntDecimal (D5 (D7 (D6 (D0 Nil)))))) :: ((of_num_uint
                                                                  (UIntDecimal
                                                                  (D8 (D2 (D3
                                                                  (D2
                                                                  Nil)))))) :: (
        (of_num_uint (UIntDecimal (D8 (D2 (D3 (D3 Nil)))))) :: ((of_num_uint
                                                                  (UIntDecimal
                                                                  (D8 (D2 (D3
                                                                  (D9
                                                                  Nil)))))) :: (
        (of_num_uint (UIntDecimal (D8 (D2 (D8 (D7 Nil)))))) :: ((of_num_uint
                                                                  (UIntDecimal
                                                                  (D1 (D2 (D2
                                                                  (D8 (D8
                                                                  Nil))))))) :: [])))))))))))))))
    ((&&) ((<=) (of_num_uint (UIntDecimal (D8 (D1 (D9 (D2 Nil)))))) c)
      ((<=) c (of_num_uint (UIntDecimal (D8 (D2 (D0 (D2 Nil))))))))

(** val prefix : int list -> int list -> bool **)

let rec prefix a s =
  match a with
  | [] -> true
  | x :: a' ->
    (match s with
     | [] -> false
     | y :: s' -> (&&) ((=) x y) (prefix a' s'))

(** val find_from : int list -> int list -> int -> int option **)

let rec find_from sub1 s i =
  if prefix sub1 s
  then Some i
  else (match s with
        | [] -> None
        | _ :: s' -> find_from sub1 s' (Stdlib.Int.succ i))

(** val find_last :
    int list -> int list -> int -> int option -> int option **)

let rec find_last sub1 s i best =
  let best' = if prefix sub1 s then Some i else best in
  (match s with
   | [] -> best'
   | _ :: s' -> find_last sub1 s' (Stdlib.Int.succ i) best')

(** val count_sub : int -> int list -> int list -> int **)

let rec count_sub fuel sub1 s =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> 0)
    (fun f ->
    match find_from sub1 s 0 with
    | Some i ->
      Stdlib.Int.succ (count_sub f sub1 (skipn (add i (length sub1)) s))
    | None -> 0)
    fuel

(** val split_on :
    int -> int list -> int list -> Big_int_Z.big_int -> int list list **)

let rec split_on fuel sep s maxs =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> s :: [])
    (fun f ->
    if Z.eqb maxs Big_int_Z.zero_big_int
    then s :: []
    else (match find_from sep s 0 with
          | Some i ->
            (firstn i s) :: (split_on f sep (skipn (add i (length sep)) s)
                              (Z.pred maxs))
          | None -> s :: []))
    fuel

(** val replace_all :
    int -> int list -> int list -> int list -> Big_int_Z.big_int -> int list **)

let rec replace_all fuel old new0 s cnt =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> s)
    (fun f ->
    if Z.eqb cnt Big_int_Z.zero_big_int
    then s
    else (match old with
          | [] ->
            app new0
              (match s with
               | [] -> []
               | c :: r -> c :: (replace_all f old new0 r (Z.pred cnt)))
          | _ :: _ ->
            (match find_from old s 0 with
             | Some i ->
               app (firstn i s)
                 (app new0
                   (replace_all f old new0 (skipn (add i (length old)) s)
                     (Z.pred cnt)))
             | None -> s)))
    fuel

(** val drop_while : (int -> bool) -> int list -> int list **)

let rec drop_while f s = match s with
| [] -> []
| c :: r -> if f c then drop_while f r else s

(** val words : int -> int list -> Big_int_Z.big_int -> int list list **)

let rec words fuel s maxs =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> [])
    (fun f ->
    let s0 = drop_while is_space s in
    (match s0 with
     | [] -> []
     | _ :: _ ->
       if Z.eqb maxs Big_int_Z.zero_big_int
       then (rev (drop_while is_space (rev s0))) :: []
       else let rest = drop_while (fun c -> negb (is_space c)) s0 in
            (firstn (sub (length s0) (length rest)) s0) :: (words f rest
                                                             (Z.pred maxs))))
    fuel

(** val lines : int -> int list -> int list -> int list list **)

let rec lines fuel s cur_ =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> [])
    (fun f ->
    match s with
    | [] -> (match cur_ with
             | [] -> []
             | _ :: _ -> (rev cur_) :: [])
    | c :: r ->
      if (&&)
           ((=) c (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ 0))))))))))))))
           (match r with
            | [] -> false
            | d :: _ ->
              (=) d (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ 0)))))))))))
      then (rev cur_) :: (lines f (tl r) [])
      else if existsb ((=) c) ((Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ
                0)))))))))) :: ((Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ
                0))))))))))))) :: ((Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                0))))))))))) :: ((Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ 0)))))))))))) :: ((Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                0)))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ
                0))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ
                0)))))))))))))))))))))))))))))) :: ((Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))) :: (
                (of_num_uint (UIntDecimal (D8 (D2 (D3 (D2 Nil)))))) :: (
                (of_num_uint (UIntDecimal (D8 (D2 (D3 (D3 Nil)))))) :: []))))))))))
           then (rev cur_) :: (lines f r [])
           else lines f r (c :: cur_))
    fuel

(** val strs_of : value list -> int list list option **)

let strs_of vs =
  fold_right (fun v acc ->
    match v with
    | VStr s -> (match acc with
                 | Some r -> Some (s :: r)
                 | None -> None)
    | _ -> None) (Some []) vs

(** val digit_val : int -> int **)

let digit_val c =
  if (&&)
       ((<=) (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
         (Stdlib.Int.succ 0)))))))))))))))))))))))))))))))))))))))))))))))) c)
       ((<=) c (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
         0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
  then sub c (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
         (Stdlib.Int.succ 0))))))))))))))))))))))))))))))))))))))))))))))))
  else if (&&)
            ((<=) (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ
              0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
              c)
            ((<=) c (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ
              0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
       then sub c (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
              0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
       else if (&&)
                 ((<=) (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ
                   0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                   c)
                 ((<=) c (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
            then sub c (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ
                   0)))))))))))))))))))))))))))))))))))))))))))))))))))))))
            else Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))

(** val digits_val :
    Big_int_Z.big_int -> int list -> Big_int_Z.big_int -> bool ->
    Big_int_Z.big_int option **)

let rec digits_val base s acc prev_us =
  match s with
  | [] -> if prev_us then None else Some acc
  | c :: r ->
    if (=) c (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
         0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
    then if prev_us then None else digits_val base r acc true
    else let d = Z.of_nat (digit_val c) in
         if Z.ltb d base
         then digits_val base r (Z.add (Z.mul acc base) d) false
         else None

(** val strip_spaces : int list -> int list **)

let strip_spaces s =
  rev (drop_while is_space (rev (drop_while is_space s)))

(** val parse_int :
    int list -> Big_int_Z.big_int -> Big_int_Z.big_int option **)

let parse_int s base =
  let t = strip_spaces s in
  (match t with
   | [] ->
     let neg = false in
     let pref = fun b t0 ->
       match t0 with
       | [] -> None
       | z0 :: l ->
         (match l with
          | [] -> None
          | x :: r ->
            if negb
                 ((=) z0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   0)))))))))))))))))))))))))))))))))))))))))))))))))
            then None
            else if (&&)
                      (Z.eqb b ((fun p -> Big_int_Z.shift_left_big_int p 1)
                        ((fun p -> Big_int_Z.shift_left_big_int p 1)
                        ((fun p -> Big_int_Z.shift_left_big_int p 1)
                        ((fun p -> Big_int_Z.shift_left_big_int p 1)
                        Big_int_Z.unit_big_int)))))
                      ((||)
                        ((=) x (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ
                          0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                        ((=) x (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ
                          0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                 then Some (((fun p -> Big_int_Z.shift_left_big_int p 1)
                        ((fun p -> Big_int_Z.shift_left_big_int p 1)
                        ((fun p -> Big_int_Z.shift_left_big_int p 1)
                        ((fun p -> Big_int_Z.shift_left_big_int p 1)
                        Big_int_Z.unit_big_int)))), r)
                 else if (&&)
                           (Z.eqb b
                             ((fun p -> Big_int_Z.shift_left_big_int p 1)
                             ((fun p -> Big_int_Z.shift_left_big_int p 1)
                             ((fun p -> Big_int_Z.shift_left_big_int p 1)
                             Big_int_Z.unit_big_int))))
                           ((||)
                             ((=) x (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ
                               0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                             ((=) x (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ
                               0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                      then Some (((fun p -> Big_int_Z.shift_left_big_int p 1)
                             ((fun p -> Big_int_Z.shift_left_big_int p 1)
                             ((fun p -> Big_int_Z.shift_left_big_int p 1)
                             Big_int_Z.unit_big_int))), r)
                      else if (&&)
                                (Z.eqb b
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  Big_int_Z.unit_big_int))
                                ((||)
                                  ((=) x (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                                  ((=) x (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                           then Some
                                  (((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  Big_int_Z.unit_big_int), r)
                           else None)
     in
     let (b, t0) =
       if Z.eqb base Big_int_Z.zero_big_int
       then (match pref ((fun p -> Big_int_Z.shift_left_big_int p 1)
                     ((fun p -> Big_int_Z.shift_left_big_int p 1)
                     ((fun p -> Big_int_Z.shift_left_big_int p 1)
                     ((fun p -> Big_int_Z.shift_left_big_int p 1)
                     Big_int_Z.unit_big_int)))) t with
             | Some r -> r
             | None ->
               (match pref ((fun p -> Big_int_Z.shift_left_big_int p 1)
                        ((fun p -> Big_int_Z.shift_left_big_int p 1)
                        ((fun p -> Big_int_Z.shift_left_big_int p 1)
                        Big_int_Z.unit_big_int))) t with
                | Some r -> r
                | None ->
                  (match pref ((fun p -> Big_int_Z.shift_left_big_int p 1)
                           Big_int_Z.unit_big_int) t with
                   | Some r -> r
                   | None ->
                     (((fun p -> Big_int_Z.shift_left_big_int p 1)
                       ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                       ((fun p -> Big_int_Z.shift_left_big_int p 1)
                       Big_int_Z.unit_big_int))), t))))
       else (match pref base t with
             | Some r -> r
             | None -> (base, t))
     in
     let t1 =
       match t0 with
       | [] -> t0
       | c :: r ->
         if (&&)
              ((=) c (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ
                0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
              (negb
                (Z.eqb b ((fun p -> Big_int_Z.shift_left_big_int p 1)
                  ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                  Big_int_Z.unit_big_int)))))
         then r
         else t0
     in
     (match t1 with
      | [] -> None
      | _ :: _ ->
        (match digits_val b t1 Big_int_Z.zero_big_int false with
         | Some n0 -> Some (if neg then Z.opp n0 else n0)
         | None -> None))
   | c :: r ->
     if (=) c (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
          0)))))))))))))))))))))))))))))))))))))))))))))
     then let neg = true in
          let pref = fun b t0 ->
            match t0 with
            | [] -> None
            | z0 :: l ->
              (match l with
               | [] -> None
               | x :: r0 ->
                 if negb
                      ((=) z0 (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ
                        0)))))))))))))))))))))))))))))))))))))))))))))))))
                 then None
                 else if (&&)
                           (Z.eqb b
                             ((fun p -> Big_int_Z.shift_left_big_int p 1)
                             ((fun p -> Big_int_Z.shift_left_big_int p 1)
                             ((fun p -> Big_int_Z.shift_left_big_int p 1)
                             ((fun p -> Big_int_Z.shift_left_big_int p 1)
                             Big_int_Z.unit_big_int)))))
                           ((||)
                             ((=) x (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                             ((=) x (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               (Stdlib.Int.succ (Stdlib.Int.succ
                               0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                      then Some (((fun p -> Big_int_Z.shift_left_big_int p 1)
                             ((fun p -> Big_int_Z.shift_left_big_int p 1)
                             ((fun p -> Big_int_Z.shift_left_big_int p 1)
                             ((fun p -> Big_int_Z.shift_left_big_int p 1)
                             Big_int_Z.unit_big_int)))), r0)
                      else if (&&)
                                (Z.eqb b
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  Big_int_Z.unit_big_int))))
                                ((||)
                                  ((=) x (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ
                                    0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                                  ((=) x (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ
                                    0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                           then Some
                                  (((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  Big_int_Z.unit_big_int))), r0)
                           else if (&&)
                                     (Z.eqb b
                                       ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                       Big_int_Z.unit_big_int))
                                     ((||)
                                       ((=) x (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ
                                         0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                                       ((=) x (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ
                                         0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                                then Some
                                       (((fun p -> Big_int_Z.shift_left_big_int p 1)
                                       Big_int_Z.unit_big_int), r0)
                                else None)
          in
          let (b, t0) =
            if Z.eqb base Big_int_Z.zero_big_int
            then (match pref ((fun p -> Big_int_Z.shift_left_big_int p 1)
                          ((fun p -> Big_int_Z.shift_left_big_int p 1)
                          ((fun p -> Big_int_Z.shift_left_big_int p 1)
                          ((fun p -> Big_int_Z.shift_left_big_int p 1)
                          Big_int_Z.unit_big_int)))) r with
                  | Some r0 -> r0
                  | None ->
                    (match pref ((fun p -> Big_int_Z.shift_left_big_int p 1)
                             ((fun p -> Big_int_Z.shift_left_big_int p 1)
                             ((fun p -> Big_int_Z.shift_left_big_int p 1)
                             Big_int_Z.unit_big_int))) r with
                     | Some r0 -> r0
                     | None ->
                       (match pref
                                ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                Big_int_Z.unit_big_int) r with
                        | Some r0 -> r0
                        | None ->
                          (((fun p -> Big_int_Z.shift_left_big_int p 1)
                            ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                            ((fun p -> Big_int_Z.shift_left_big_int p 1)
                            Big_int_Z.unit_big_int))), r))))
            else (match pref base r with
                  | Some r0 -> r0
                  | None -> (base, r))
          in
          let t1 =
            match t0 with
            | [] -> t0
            | c0 :: r0 ->
              if (&&)
                   ((=) c0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ
                     0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                   (negb
                     (Z.eqb b ((fun p -> Big_int_Z.shift_left_big_int p 1)
                       ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                       ((fun p -> Big_int_Z.shift_left_big_int p 1)
                       Big_int_Z.unit_big_int)))))
              then r0
              else t0
          in
          (match t1 with
           | [] -> None
           | _ :: _ ->
             (match digits_val b t1 Big_int_Z.zero_big_int false with
              | Some n0 -> Some (if neg then Z.opp n0 else n0)
              | None -> None))
     else if (=) c (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ 0)))))))))))))))))))))))))))))))))))))))))))
          then let neg = false in
               let pref = fun b t0 ->
                 match t0 with
                 | [] -> None
                 | z0 :: l ->
                   (match l with
                    | [] -> None
                    | x :: r0 ->
                      if negb
                           ((=) z0 (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             0)))))))))))))))))))))))))))))))))))))))))))))))))
                      then None
                      else if (&&)
                                (Z.eqb b
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  Big_int_Z.unit_big_int)))))
                                ((||)
                                  ((=) x (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                                  ((=) x (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                           then Some
                                  (((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  Big_int_Z.unit_big_int)))), r0)
                           else if (&&)
                                     (Z.eqb b
                                       ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                       ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                       ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                       Big_int_Z.unit_big_int))))
                                     ((||)
                                       ((=) x (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                                       ((=) x (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                                then Some
                                       (((fun p -> Big_int_Z.shift_left_big_int p 1)
                                       ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                       ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                       Big_int_Z.unit_big_int))), r0)
                                else if (&&)
                                          (Z.eqb b
                                            ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                            Big_int_Z.unit_big_int))
                                          ((||)
                                            ((=) x (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                                            ((=) x (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                                     then Some
                                            (((fun p -> Big_int_Z.shift_left_big_int p 1)
                                            Big_int_Z.unit_big_int), r0)
                                     else None)
               in
               let (b, t0) =
                 if Z.eqb base Big_int_Z.zero_big_int
                 then (match pref ((fun p -> Big_int_Z.shift_left_big_int p 1)
                               ((fun p -> Big_int_Z.shift_left_big_int p 1)
                               ((fun p -> Big_int_Z.shift_left_big_int p 1)
                               ((fun p -> Big_int_Z.shift_left_big_int p 1)
                               Big_int_Z.unit_big_int)))) r with
                       | Some r0 -> r0
                       | None ->
                         (match pref
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  Big_int_Z.unit_big_int))) r with
                          | Some r0 -> r0
                          | None ->
                            (match pref
                                     ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                     Big_int_Z.unit_big_int) r with
                             | Some r0 -> r0
                             | None ->
                               (((fun p -> Big_int_Z.shift_left_big_int p 1)
                                 ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                                 ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                 Big_int_Z.unit_big_int))), r))))
                 else (match pref base r with
                       | Some r0 -> r0
                       | None -> (base, r))
               in
               let t1 =
                 match t0 with
                 | [] -> t0
                 | c0 :: r0 ->
                   if (&&)
                        ((=) c0 (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                        (negb
                          (Z.eqb b
                            ((fun p -> Big_int_Z.shift_left_big_int p 1)
                            ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                            ((fun p -> Big_int_Z.shift_left_big_int p 1)
                            Big_int_Z.unit_big_int)))))
                   then r0
                   else t0
               in
               (match t1 with
                | [] -> None
                | _ :: _ ->
                  (match digits_val b t1 Big_int_Z.zero_big_int false with
                   | Some n0 -> Some (if neg then Z.opp n0 else n0)
                   | None -> None))
          else let neg = false in
               let pref = fun b t0 ->
                 match t0 with
                 | [] -> None
                 | z0 :: l ->
                   (match l with
                    | [] -> None
                    | x :: r0 ->
                      if negb
                           ((=) z0 (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             0)))))))))))))))))))))))))))))))))))))))))))))))))
                      then None
                      else if (&&)
                                (Z.eqb b
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  Big_int_Z.unit_big_int)))))
                                ((||)
                                  ((=) x (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                                  ((=) x (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    (Stdlib.Int.succ (Stdlib.Int.succ
                                    0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                           then Some
                                  (((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  Big_int_Z.unit_big_int)))), r0)
                           else if (&&)
                                     (Z.eqb b
                                       ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                       ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                       ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                       Big_int_Z.unit_big_int))))
                                     ((||)
                                       ((=) x (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                                       ((=) x (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         (Stdlib.Int.succ (Stdlib.Int.succ
                                         0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                                then Some
                                       (((fun p -> Big_int_Z.shift_left_big_int p 1)
                                       ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                       ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                       Big_int_Z.unit_big_int))), r0)
                                else if (&&)
                                          (Z.eqb b
                                            ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                            Big_int_Z.unit_big_int))
                                          ((||)
                                            ((=) x (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                                            ((=) x (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              (Stdlib.Int.succ
                                              0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                                     then Some
                                            (((fun p -> Big_int_Z.shift_left_big_int p 1)
                                            Big_int_Z.unit_big_int), r0)
                                     else None)
               in
               let (b, t0) =
                 if Z.eqb base Big_int_Z.zero_big_int
                 then (match pref ((fun p -> Big_int_Z.shift_left_big_int p 1)
                               ((fun p -> Big_int_Z.shift_left_big_int p 1)
                               ((fun p -> Big_int_Z.shift_left_big_int p 1)
                               ((fun p -> Big_int_Z.shift_left_big_int p 1)
                               Big_int_Z.unit_big_int)))) t with
                       | Some r0 -> r0
                       | None ->
                         (match pref
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                  Big_int_Z.unit_big_int))) t with
                          | Some r0 -> r0
                          | None ->
                            (match pref
                                     ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                     Big_int_Z.unit_big_int) t with
                             | Some r0 -> r0
                             | None ->
                               (((fun p -> Big_int_Z.shift_left_big_int p 1)
                                 ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                                 ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                 Big_int_Z.unit_big_int))), t))))
                 else (match pref base t with
                       | Some r0 -> r0
                       | None -> (base, t))
               in
               let t1 =
                 match t0 with
                 | [] -> t0
                 | c0 :: r0 ->
                   if (&&)
                        ((=) c0 (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          0))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                        (negb
                          (Z.eqb b
                            ((fun p -> Big_int_Z.shift_left_big_int p 1)
                            ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                            ((fun p -> Big_int_Z.shift_left_big_int p 1)
                            Big_int_Z.unit_big_int)))))
                   then r0
                   else t0
               in
               (match t1 with
                | [] -> None
                | _ :: _ ->
                  (match digits_val b t1 Big_int_Z.zero_big_int false with
                   | Some n0 -> Some (if neg then Z.opp n0 else n0)
                   | None -> None)))

(** val to_base :
    int -> Big_int_Z.big_int -> Big_int_Z.big_int -> int list -> int list **)

let rec to_base fuel b n0 acc =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> acc)
    (fun f ->
    let d = Z.to_nat (Z.modulo n0 b) in
    let c =
      if Nat.ltb d (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0))))))))))
      then add (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             0)))))))))))))))))))))))))))))))))))))))))))))))) d
      else add (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             0)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
             d
    in
    if Z.eqb (Z.div n0 b) Big_int_Z.zero_big_int
    then c :: acc
    else to_base f b (Z.div n0 b) (c :: acc))
    fuel

(** val show_base :
    string -> Big_int_Z.big_int -> Big_int_Z.big_int -> int list **)

let show_base pfx b n0 =
  let ds =
    to_base (Stdlib.Int.succ (Z.to_nat (Z.log2 (Z.abs n0)))) b (Z.abs n0) []
  in
  app
    (if Z.ltb n0 Big_int_Z.zero_big_int
     then (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ
            0))))))))))))))))))))))))))))))))))))))))))))) :: []
     else [])
    (app (msg pfx) ds)

(** val unsupported : program -> heap -> value -> value -> 'a1 outcome **)

let unsupported p h a b =
  errm (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))
    (app
      (msg (String ((Ascii (true, false, true, false, true, true, true,
        false)), (String ((Ascii (false, true, true, true, false, true, true,
        false)), (String ((Ascii (true, true, false, false, true, true, true,
        false)), (String ((Ascii (true, false, true, false, true, true, true,
        false)), (String ((Ascii (false, false, false, false, true, true,
        true, false)), (String ((Ascii (false, false, false, false, true,
        true, true, false)), (String ((Ascii (true, true, true, true, false,
        true, true, false)), (String ((Ascii (false, true, false, false, true,
        true, true, false)), (String ((Ascii (false, false, true, false, true,
        true, true, false)), (String ((Ascii (true, false, true, false, false,
        true, true, false)), (String ((Ascii (false, false, true, false,
        false, true, true, false)), (String ((Ascii (false, false, false,
        false, false, true, false, false)), (String ((Ascii (true, true, true,
        true, false, true, true, false)), (String ((Ascii (false, false,
        false, false, true, true, true, false)), (String ((Ascii (true, false,
        true, false, false, true, true, false)), (String ((Ascii (false, true,
        false, false, true, true, true, false)), (String ((Ascii (true, false,
        false, false, false, true, true, false)), (String ((Ascii (false,
        true, true, true, false, true, true, false)), (String ((Ascii (false,
        false, true, false, false, true, true, false)), (String ((Ascii
        (false, false, false, false, false, true, false, false)), (String
        ((Ascii (false, false, true, false, true, true, true, false)), (String
        ((Ascii (true, false, false, true, true, true, true, false)), (String
        ((Ascii (false, false, false, false, true, true, true, false)),
        (String ((Ascii (true, false, true, false, false, true, true, false)),
        (String ((Ascii (false, false, false, true, false, true, false,
        false)), (String ((Ascii (true, true, false, false, true, true, true,
        false)), (String ((Ascii (true, false, false, true, false, true,
        false, false)), (String ((Ascii (false, true, false, true, true, true,
        false, false)), (String ((Ascii (false, false, false, false, false,
        true, false, false)), (String ((Ascii (true, true, true, false, false,
        true, false, false)),
        EmptyString)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
      (app (type_name p h a)
        (app
          (msg (String ((Ascii (true, true, true, false, false, true, false,
            false)), (String ((Ascii (false, false, false, false, false, true,
            false, false)), (String ((Ascii (true, false, false, false, false,
            true, true, false)), (String ((Ascii (false, true, true, true,
            false, true, true, false)), (String ((Ascii (false, false, true,
            false, false, true, true, false)), (String ((Ascii (false, false,
            false, false, false, true, false, false)), (String ((Ascii (true,
            true, true, false, false, true, false, false)),
            EmptyString)))))))))))))))
          (app (type_name p h b)
            (msg (String ((Ascii (true, true, true, false, false, true, false,
              false)), EmptyString)))))))
    h

(** val num_arith :
    program -> heap -> binop -> value -> value -> (value * heap) outcome **)

let num_arith p h op a b =
  match as_int a with
  | Some x ->
    (match as_int b with
     | Some y ->
       if (||) (is_float a) (is_float b)
       then (match tofl p a with
             | Some x0 ->
               (match tofl p b with
                | Some y0 ->
                  let f = fun n0 ->
                    match p.rt.float_op n0 (x0 :: (y0 :: [])) with
                    | Some r -> Ok ((VFloat r), h)
                    | None ->
                      err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        0))))))))) (String ((Ascii (true, false, true, true,
                        false, true, true, false)), (String ((Ascii (true,
                        false, false, false, false, true, true, false)),
                        (String ((Ascii (false, false, true, false, true,
                        true, true, false)), (String ((Ascii (false, false,
                        false, true, false, true, true, false)), (String
                        ((Ascii (false, false, false, false, false, true,
                        false, false)), (String ((Ascii (false, true, false,
                        false, true, true, true, false)), (String ((Ascii
                        (true, false, false, false, false, true, true,
                        false)), (String ((Ascii (false, true, true, true,
                        false, true, true, false)), (String ((Ascii (true,
                        true, true, false, false, true, true, false)), (String
                        ((Ascii (true, false, true, false, false, true, true,
                        false)), (String ((Ascii (false, false, false, false,
                        false, true, false, false)), (String ((Ascii (true,
                        false, true, false, false, true, true, false)),
                        (String ((Ascii (false, true, false, false, true,
                        true, true, false)), (String ((Ascii (false, true,
                        false, false, true, true, true, false)), (String
                        ((Ascii (true, true, true, true, false, true, true,
                        false)), (String ((Ascii (false, true, false, false,
                        true, true, true, false)),
                        EmptyString)))))))))))))))))))))))))))))))) h
                  in
                  (match op with
                   | Add -> Ok ((VFloat (add0 x0 y0)), h)
                   | Sub -> Ok ((VFloat (sub0 x0 y0)), h)
                   | Mult -> Ok ((VFloat (mul0 x0 y0)), h)
                   | FloorDiv ->
                     if eqb0 y0 fzero
                     then err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                            (Stdlib.Int.succ 0)))))))))) (String ((Ascii
                            (false, false, true, false, false, true, true,
                            false)), (String ((Ascii (true, false, false,
                            true, false, true, true, false)), (String ((Ascii
                            (false, true, true, false, true, true, true,
                            false)), (String ((Ascii (true, false, false,
                            true, false, true, true, false)), (String ((Ascii
                            (true, true, false, false, true, true, true,
                            false)), (String ((Ascii (true, false, false,
                            true, false, true, true, false)), (String ((Ascii
                            (true, true, true, true, false, true, true,
                            false)), (String ((Ascii (false, true, true, true,
                            false, true, true, false)), (String ((Ascii
                            (false, false, false, false, false, true, false,
                            false)), (String ((Ascii (false, true, false,
                            false, false, true, true, false)), (String ((Ascii
                            (true, false, false, true, true, true, true,
                            false)), (String ((Ascii (false, false, false,
                            false, false, true, false, false)), (String
                            ((Ascii (false, true, false, true, true, true,
                            true, false)), (String ((Ascii (true, false, true,
                            false, false, true, true, false)), (String ((Ascii
                            (false, true, false, false, true, true, true,
                            false)), (String ((Ascii (true, true, true, true,
                            false, true, true, false)),
                            EmptyString)))))))))))))))))))))))))))))))) h
                     else f 0
                   | Mod ->
                     if eqb0 y0 fzero
                     then err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                            (Stdlib.Int.succ 0)))))))))) (String ((Ascii
                            (false, false, true, false, false, true, true,
                            false)), (String ((Ascii (true, false, false,
                            true, false, true, true, false)), (String ((Ascii
                            (false, true, true, false, true, true, true,
                            false)), (String ((Ascii (true, false, false,
                            true, false, true, true, false)), (String ((Ascii
                            (true, true, false, false, true, true, true,
                            false)), (String ((Ascii (true, false, false,
                            true, false, true, true, false)), (String ((Ascii
                            (true, true, true, true, false, true, true,
                            false)), (String ((Ascii (false, true, true, true,
                            false, true, true, false)), (String ((Ascii
                            (false, false, false, false, false, true, false,
                            false)), (String ((Ascii (false, true, false,
                            false, false, true, true, false)), (String ((Ascii
                            (true, false, false, true, true, true, true,
                            false)), (String ((Ascii (false, false, false,
                            false, false, true, false, false)), (String
                            ((Ascii (false, true, false, true, true, true,
                            true, false)), (String ((Ascii (true, false, true,
                            false, false, true, true, false)), (String ((Ascii
                            (false, true, false, false, true, true, true,
                            false)), (String ((Ascii (true, true, true, true,
                            false, true, true, false)),
                            EmptyString)))))))))))))))))))))))))))))))) h
                     else f (Stdlib.Int.succ 0)
                   | Pow ->
                     if (&&) (eqb0 x0 fzero) (ltb0 y0 fzero)
                     then err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                            (Stdlib.Int.succ 0)))))))))) (String ((Ascii
                            (false, true, false, true, true, true, true,
                            false)), (String ((Ascii (true, false, true,
                            false, false, true, true, false)), (String ((Ascii
                            (false, true, false, false, true, true, true,
                            false)), (String ((Ascii (true, true, true, true,
                            false, true, true, false)), (String ((Ascii
                            (false, false, false, false, false, true, false,
                            false)), (String ((Ascii (false, false, true,
                            false, true, true, true, false)), (String ((Ascii
                            (true, true, true, true, false, true, true,
                            false)), (String ((Ascii (false, false, false,
                            false, false, true, false, false)), (String
                            ((Ascii (true, false, false, false, false, true,
                            true, false)), (String ((Ascii (false, false,
                            false, false, false, true, false, false)), (String
                            ((Ascii (false, true, true, true, false, true,
                            true, false)), (String ((Ascii (true, false, true,
                            false, false, true, true, false)), (String ((Ascii
                            (true, true, true, false, false, true, true,
                            false)), (String ((Ascii (true, false, false,
                            false, false, true, true, false)), (String ((Ascii
                            (false, false, true, false, true, true, true,
                            false)), (String ((Ascii (true, false, false,
                            true, false, true, true, false)), (String ((Ascii
                            (false, true, true, false, true, true, true,
                            false)), (String ((Ascii (true, false, true,
                            false, false, true, true, false)), (String ((Ascii
                            (false, false, false, false, false, true, false,
                            false)), (String ((Ascii (false, false, false,
                            false, true, true, true, false)), (String ((Ascii
                            (true, true, true, true, false, true, true,
                            false)), (String ((Ascii (true, true, true, false,
                            true, true, true, false)), (String ((Ascii (true,
                            false, true, false, false, true, true, false)),
                            (String ((Ascii (false, true, false, false, true,
                            true, true, false)),
                            EmptyString))))))))))))))))))))))))))))))))))))))))))))))))
                            h
                     else f (Stdlib.Int.succ (Stdlib.Int.succ 0))
                   | _ -> unsupported p h a b)
                | None -> unsupported p h a b)
             | None -> unsupported p h a b)
       else (match eval_arith h op x y with
             | Ok v -> Ok (v, h)
             | Exn (x0, h') ->
               (match x0 with
                | XB n0 ->
                  if (=) n0 (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       0)))
                  then err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ 0)))))))))) (String ((Ascii (false,
                         false, true, false, false, true, true, false)),
                         (String ((Ascii (true, false, false, true, false,
                         true, true, false)), (String ((Ascii (false, true,
                         true, false, true, true, true, false)), (String
                         ((Ascii (true, false, false, true, false, true, true,
                         false)), (String ((Ascii (true, true, false, false,
                         true, true, true, false)), (String ((Ascii (true,
                         false, false, true, false, true, true, false)),
                         (String ((Ascii (true, true, true, true, false, true,
                         true, false)), (String ((Ascii (false, true, true,
                         true, false, true, true, false)), (String ((Ascii
                         (false, false, false, false, false, true, false,
                         false)), (String ((Ascii (false, true, false, false,
                         false, true, true, false)), (String ((Ascii (true,
                         false, false, true, true, true, true, false)),
                         (String ((Ascii (false, false, false, false, false,
                         true, false, false)), (String ((Ascii (false, true,
                         false, true, true, true, true, false)), (String
                         ((Ascii (true, false, true, false, false, true, true,
                         false)), (String ((Ascii (false, true, false, false,
                         true, true, true, false)), (String ((Ascii (true,
                         true, true, true, false, true, true, false)),
                         EmptyString)))))))))))))))))))))))))))))))) h'
                  else Exn (x0, h')
                | _ -> Exn (x0, h'))
             | Timeout -> Timeout
             | Stuck -> Stuck)
     | None ->
       (match tofl p a with
        | Some x0 ->
          (match tofl p b with
           | Some y ->
             let f = fun n0 ->
               match p.rt.float_op n0 (x0 :: (y :: [])) with
               | Some r -> Ok ((VFloat r), h)
               | None ->
                 err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                   (Stdlib.Int.succ (Stdlib.Int.succ 0))))))))) (String
                   ((Ascii (true, false, true, true, false, true, true,
                   false)), (String ((Ascii (true, false, false, false, false,
                   true, true, false)), (String ((Ascii (false, false, true,
                   false, true, true, true, false)), (String ((Ascii (false,
                   false, false, true, false, true, true, false)), (String
                   ((Ascii (false, false, false, false, false, true, false,
                   false)), (String ((Ascii (false, true, false, false, true,
                   true, true, false)), (String ((Ascii (true, false, false,
                   false, false, true, true, false)), (String ((Ascii (false,
                   true, true, true, false, true, true, false)), (String
                   ((Ascii (true, true, true, false, false, true, true,
                   false)), (String ((Ascii (true, false, true, false, false,
                   true, true, false)), (String ((Ascii (false, false, false,
                   false, false, true, false, false)), (String ((Ascii (true,
                   false, true, false, false, true, true, false)), (String
                   ((Ascii (false, true, false, false, true, true, true,
                   false)), (String ((Ascii (false, true, false, false, true,
                   true, true, false)), (String ((Ascii (true, true, true,
                   true, false, true, true, false)), (String ((Ascii (false,
                   true, false, false, true, true, true, false)),
                   EmptyString)))))))))))))))))))))))))))))))) h
             in
             (match op with
              | Add -> Ok ((VFloat (add0 x0 y)), h)
              | Sub -> Ok ((VFloat (sub0 x0 y)), h)
              | Mult -> Ok ((VFloat (mul0 x0 y)), h)
              | FloorDiv ->
                if eqb0 y fzero
                then err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ 0)))))))))) (String ((Ascii (false,
                       false, true, false, false, true, true, false)), (String
                       ((Ascii (true, false, false, true, false, true, true,
                       false)), (String ((Ascii (false, true, true, false,
                       true, true, true, false)), (String ((Ascii (true,
                       false, false, true, false, true, true, false)), (String
                       ((Ascii (true, true, false, false, true, true, true,
                       false)), (String ((Ascii (true, false, false, true,
                       false, true, true, false)), (String ((Ascii (true,
                       true, true, true, false, true, true, false)), (String
                       ((Ascii (false, true, true, true, false, true, true,
                       false)), (String ((Ascii (false, false, false, false,
                       false, true, false, false)), (String ((Ascii (false,
                       true, false, false, false, true, true, false)), (String
                       ((Ascii (true, false, false, true, true, true, true,
                       false)), (String ((Ascii (false, false, false, false,
                       false, true, false, false)), (String ((Ascii (false,
                       true, false, true, true, true, true, false)), (String
                       ((Ascii (true, false, true, false, false, true, true,
                       false)), (String ((Ascii (false, true, false, false,
                       true, true, true, false)), (String ((Ascii (true, true,
                       true, true, false, true, true, false)),
                       EmptyString)))))))))))))))))))))))))))))))) h
                else f 0
              | Mod ->
                if eqb0 y fzero
                then err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ 0)))))))))) (String ((Ascii (false,
                       false, true, false, false, true, true, false)), (String
                       ((Ascii (true, false, false, true, false, true, true,
                       false)), (String ((Ascii (false, true, true, false,
                       true, true, true, false)), (String ((Ascii (true,
                       false, false, true, false, true, true, false)), (String
                       ((Ascii (true, true, false, false, true, true, true,
                       false)), (String ((Ascii (true, false, false, true,
                       false, true, true, false)), (String ((Ascii (true,
                       true, true, true, false, true, true, false)), (String
                       ((Ascii (false, true, true, true, false, true, true,
                       false)), (String ((Ascii (false, false, false, false,
                       false, true, false, false)), (String ((Ascii (false,
                       true, false, false, false, true, true, false)), (String
                       ((Ascii (true, false, false, true, true, true, true,
                       false)), (String ((Ascii (false, false, false, false,
                       false, true, false, false)), (String ((Ascii (false,
                       true, false, true, true, true, true, false)), (String
                       ((Ascii (true, false, true, false, false, true, true,
                       false)), (String ((Ascii (false, true, false, false,
                       true, true, true, false)), (String ((Ascii (true, true,
                       true, true, false, true, true, false)),
                       EmptyString)))))))))))))))))))))))))))))))) h
                else f (Stdlib.Int.succ 0)
              | Pow ->
                if (&&) (eqb0 x0 fzero) (ltb0 y fzero)
                then err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ 0)))))))))) (String ((Ascii (false,
                       true, false, true, true, true, true, false)), (String
                       ((Ascii (true, false, true, false, false, true, true,
                       false)), (String ((Ascii (false, true, false, false,
                       true, true, true, false)), (String ((Ascii (true, true,
                       true, true, false, true, true, false)), (String ((Ascii
                       (false, false, false, false, false, true, false,
                       false)), (String ((Ascii (false, false, true, false,
                       true, true, true, false)), (String ((Ascii (true, true,
                       true, true, false, true, true, false)), (String ((Ascii
                       (false, false, false, false, false, true, false,
                       false)), (String ((Ascii (true, false, false, false,
                       false, true, true, false)), (String ((Ascii (false,
                       false, false, false, false, true, false, false)),
                       (String ((Ascii (false, true, true, true, false, true,
                       true, false)), (String ((Ascii (true, false, true,
                       false, false, true, true, false)), (String ((Ascii
                       (true, true, true, false, false, true, true, false)),
                       (String ((Ascii (true, false, false, false, false,
                       true, true, false)), (String ((Ascii (false, false,
                       true, false, true, true, true, false)), (String ((Ascii
                       (true, false, false, true, false, true, true, false)),
                       (String ((Ascii (false, true, true, false, true, true,
                       true, false)), (String ((Ascii (true, false, true,
                       false, false, true, true, false)), (String ((Ascii
                       (false, false, false, false, false, true, false,
                       false)), (String ((Ascii (false, false, false, false,
                       true, true, true, false)), (String ((Ascii (true, true,
                       true, true, false, true, true, false)), (String ((Ascii
                       (true, true, true, false, true, true, true, false)),
                       (String ((Ascii (true, false, true, false, false, true,
                       true, false)), (String ((Ascii (false, true, false,
                       false, true, true, true, false)),
                       EmptyString))))))))))))))))))))))))))))))))))))))))))))))))
                       h
                else f (Stdlib.Int.succ (Stdlib.Int.succ 0))
              | _ -> unsupported p h a b)
           | None -> unsupported p h a b)
        | None -> unsupported p h a b))
  | None ->
    (match tofl p a with
     | Some x ->
       (match tofl p b with
        | Some y ->
          let f = fun n0 ->
            match p.rt.float_op n0 (x :: (y :: [])) with
            | Some r -> Ok ((VFloat r), h)
            | None ->
              err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ 0))))))))) (String ((Ascii
                (true, false, true, true, false, true, true, false)), (String
                ((Ascii (true, false, false, false, false, true, true,
                false)), (String ((Ascii (false, false, true, false, true,
                true, true, false)), (String ((Ascii (false, false, false,
                true, false, true, true, false)), (String ((Ascii (false,
                false, false, false, false, true, false, false)), (String
                ((Ascii (false, true, false, false, true, true, true, false)),
                (String ((Ascii (true, false, false, false, false, true, true,
                false)), (String ((Ascii (false, true, true, true, false,
                true, true, false)), (String ((Ascii (true, true, true, false,
                false, true, true, false)), (String ((Ascii (true, false,
                true, false, false, true, true, false)), (String ((Ascii
                (false, false, false, false, false, true, false, false)),
                (String ((Ascii (true, false, true, false, false, true, true,
                false)), (String ((Ascii (false, true, false, false, true,
                true, true, false)), (String ((Ascii (false, true, false,
                false, true, true, true, false)), (String ((Ascii (true, true,
                true, true, false, true, true, false)), (String ((Ascii
                (false, true, false, false, true, true, true, false)),
                EmptyString)))))))))))))))))))))))))))))))) h
          in
          (match op with
           | Add -> Ok ((VFloat (add0 x y)), h)
           | Sub -> Ok ((VFloat (sub0 x y)), h)
           | Mult -> Ok ((VFloat (mul0 x y)), h)
           | FloorDiv ->
             if eqb0 y fzero
             then err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    0)))))))))) (String ((Ascii (false, false, true, false,
                    false, true, true, false)), (String ((Ascii (true, false,
                    false, true, false, true, true, false)), (String ((Ascii
                    (false, true, true, false, true, true, true, false)),
                    (String ((Ascii (true, false, false, true, false, true,
                    true, false)), (String ((Ascii (true, true, false, false,
                    true, true, true, false)), (String ((Ascii (true, false,
                    false, true, false, true, true, false)), (String ((Ascii
                    (true, true, true, true, false, true, true, false)),
                    (String ((Ascii (false, true, true, true, false, true,
                    true, false)), (String ((Ascii (false, false, false,
                    false, false, true, false, false)), (String ((Ascii
                    (false, true, false, false, false, true, true, false)),
                    (String ((Ascii (true, false, false, true, true, true,
                    true, false)), (String ((Ascii (false, false, false,
                    false, false, true, false, false)), (String ((Ascii
                    (false, true, false, true, true, true, true, false)),
                    (String ((Ascii (true, false, true, false, false, true,
                    true, false)), (String ((Ascii (false, true, false, false,
                    true, true, true, false)), (String ((Ascii (true, true,
                    true, true, false, true, true, false)),
                    EmptyString)))))))))))))))))))))))))))))))) h
             else f 0
           | Mod ->
             if eqb0 y fzero
             then err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    0)))))))))) (String ((Ascii (false, false, true, false,
                    false, true, true, false)), (String ((Ascii (true, false,
                    false, true, false, true, true, false)), (String ((Ascii
                    (false, true, true, false, true, true, true, false)),
                    (String ((Ascii (true, false, false, true, false, true,
                    true, false)), (String ((Ascii (true, true, false, false,
                    true, true, true, false)), (String ((Ascii (true, false,
                    false, true, false, true, true, false)), (String ((Ascii
                    (true, true, true, true, false, true, true, false)),
                    (String ((Ascii (false, true, true, true, false, true,
                    true, false)), (String ((Ascii (false, false, false,
                    false, false, true, false, false)), (String ((Ascii
                    (false, true, false, false, false, true, true, false)),
                    (String ((Ascii (true, false, false, true, true, true,
                    true, false)), (String ((Ascii (false, false, false,
                    false, false, true, false, false)), (String ((Ascii
                    (false, true, false, true, true, true, true, false)),
                    (String ((Ascii (true, false, true, false, false, true,
                    true, false)), (String ((Ascii (false, true, false, false,
                    true, true, true, false)), (String ((Ascii (true, true,
                    true, true, false, true, true, false)),
                    EmptyString)))))))))))))))))))))))))))))))) h
             else f (Stdlib.Int.succ 0)
           | Pow ->
             if (&&) (eqb0 x fzero) (ltb0 y fzero)
             then err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    0)))))))))) (String ((Ascii (false, true, false, true,
                    true, true, true, false)), (String ((Ascii (true, false,
                    true, false, false, true, true, false)), (String ((Ascii
                    (false, true, false, false, true, true, true, false)),
                    (String ((Ascii (true, true, true, true, false, true,
                    true, false)), (String ((Ascii (false, false, false,
                    false, false, true, false, false)), (String ((Ascii
                    (false, false, true, false, true, true, true, false)),
                    (String ((Ascii (true, true, true, true, false, true,
                    true, false)), (String ((Ascii (false, false, false,
                    false, false, true, false, false)), (String ((Ascii (true,
                    false, false, false, false, true, true, false)), (String
                    ((Ascii (false, false, false, false, false, true, false,
                    false)), (String ((Ascii (false, true, true, true, false,
                    true, true, false)), (String ((Ascii (true, false, true,
                    false, false, true, true, false)), (String ((Ascii (true,
                    true, true, false, false, true, true, false)), (String
                    ((Ascii (true, false, false, false, false, true, true,
                    false)), (String ((Ascii (false, false, true, false, true,
                    true, true, false)), (String ((Ascii (true, false, false,
                    true, false, true, true, false)), (String ((Ascii (false,
                    true, true, false, true, true, true, false)), (String
                    ((Ascii (true, false, true, false, false, true, true,
                    false)), (String ((Ascii (false, false, false, false,
                    false, true, false, false)), (String ((Ascii (false,
                    false, false, false, true, true, true, false)), (String
                    ((Ascii (true, true, true, true, false, true, true,
                    false)), (String ((Ascii (true, true, true, false, true,
                    true, true, false)), (String ((Ascii (true, false, true,
                    false, false, true, true, false)), (String ((Ascii (false,
                    true, false, false, true, true, true, false)),
                    EmptyString))))))))))))))))))))))))))))))))))))))))))))))))
                    h
             else f (Stdlib.Int.succ (Stdlib.Int.succ 0))
           | _ -> unsupported p h a b)
        | None -> unsupported p h a b)
     | None -> unsupported p h a b)

(** val repeat_list : 'a1 list -> int -> 'a1 list **)

let rec repeat_list xs n0 =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> [])
    (fun n' -> app xs (repeat_list xs n'))
    n0

(** val times : Big_int_Z.big_int -> int **)

let times n0 =
  if Z.ltb n0 Big_int_Z.zero_big_int then 0 else Z.to_nat n0

(** val bin_op :
    program -> heap -> binop -> value -> value -> (value * heap) outcome **)

let bin_op p h op a b =
  match op with
  | Add ->
    (match a with
     | VStr x ->
       (match b with
        | VStr y -> Ok ((VStr (app x y)), h)
        | _ -> num_arith p h op a b)
     | VRef l ->
       (match b with
        | VRef m ->
          (match nth_error h.objs l with
           | Some o ->
             let (o0, xs) = o in
             (match o0 with
              | OList t ->
                (match nth_error h.objs m with
                 | Some o1 ->
                   let (o2, ys) = o1 in
                   (match o2 with
                    | OList _ -> newv h ((OList t), (app xs ys))
                    | _ -> unsupported p h a b)
                 | None -> unsupported p h a b)
              | _ -> unsupported p h a b)
           | None -> unsupported p h a b)
        | _ -> num_arith p h op a b)
     | VTuple x ->
       (match b with
        | VTuple y -> Ok ((VTuple (app x y)), h)
        | _ -> num_arith p h op a b)
     | _ -> num_arith p h op a b)
  | Mult ->
    (match a with
     | VInt n0 ->
       (match b with
        | VStr x -> Ok ((VStr (repeat_list x (times n0))), h)
        | VRef l ->
          (match nth_error h.objs l with
           | Some o ->
             let (o0, xs) = o in
             (match o0 with
              | OList t -> newv h ((OList t), (repeat_list xs (times n0)))
              | _ -> unsupported p h a b)
           | None -> unsupported p h a b)
        | VTuple x -> Ok ((VTuple (repeat_list x (times n0))), h)
        | _ -> num_arith p h op a b)
     | VStr x ->
       (match b with
        | VInt n0 -> Ok ((VStr (repeat_list x (times n0))), h)
        | _ -> num_arith p h op a b)
     | VRef l ->
       (match b with
        | VInt n0 ->
          (match nth_error h.objs l with
           | Some o ->
             let (o0, xs) = o in
             (match o0 with
              | OList t -> newv h ((OList t), (repeat_list xs (times n0)))
              | _ -> unsupported p h a b)
           | None -> unsupported p h a b)
        | VRef m ->
          (match nth_error h.objs l with
           | Some o ->
             let (o0, xs) = o in
             (match o0 with
              | ODict ->
                (match nth_error h.objs m with
                 | Some o1 ->
                   let (o2, ys) = o1 in
                   (match o2 with
                    | ODict ->
                      (match op with
                       | BitOr ->
                         newv h (ODict,
                           (fold_left (fun acc kv ->
                             dict_put p h acc (fst kv) (snd kv)) (pairs ys)
                             xs))
                       | _ -> unsupported p h a b)
                    | _ -> unsupported p h a b)
                 | None -> unsupported p h a b)
              | OSet ->
                (match nth_error h.objs m with
                 | Some o1 ->
                   let (o2, ys) = o1 in
                   (match o2 with
                    | OSet ->
                      let inn = fun x zs -> existsb (veqd p h x) zs in
                      (match op with
                       | Sub ->
                         newv h (OSet, (filter (fun x -> negb (inn x ys)) xs))
                       | BitAnd ->
                         newv h (OSet, (filter (fun x -> inn x ys) xs))
                       | BitOr -> newv h (OSet, (dedup p h [] (app xs ys)))
                       | BitXor ->
                         newv h (OSet,
                           (app (filter (fun x -> negb (inn x ys)) xs)
                             (filter (fun y -> negb (inn y xs)) ys)))
                       | _ -> unsupported p h a b)
                    | _ -> unsupported p h a b)
                 | None -> unsupported p h a b)
              | _ -> unsupported p h a b)
           | None -> unsupported p h a b)
        | _ -> num_arith p h op a b)
     | VTuple x ->
       (match b with
        | VInt n0 -> Ok ((VTuple (repeat_list x (times n0))), h)
        | _ -> num_arith p h op a b)
     | _ -> num_arith p h op a b)
  | _ ->
    (match a with
     | VRef l ->
       (match b with
        | VRef m ->
          (match nth_error h.objs l with
           | Some o ->
             let (o0, xs) = o in
             (match o0 with
              | ODict ->
                (match nth_error h.objs m with
                 | Some o1 ->
                   let (o2, ys) = o1 in
                   (match o2 with
                    | ODict ->
                      (match op with
                       | BitOr ->
                         newv h (ODict,
                           (fold_left (fun acc kv ->
                             dict_put p h acc (fst kv) (snd kv)) (pairs ys)
                             xs))
                       | _ -> unsupported p h a b)
                    | _ -> unsupported p h a b)
                 | None -> unsupported p h a b)
              | OSet ->
                (match nth_error h.objs m with
                 | Some o1 ->
                   let (o2, ys) = o1 in
                   (match o2 with
                    | OSet ->
                      let inn = fun x zs -> existsb (veqd p h x) zs in
                      (match op with
                       | Sub ->
                         newv h (OSet, (filter (fun x -> negb (inn x ys)) xs))
                       | BitAnd ->
                         newv h (OSet, (filter (fun x -> inn x ys) xs))
                       | BitOr -> newv h (OSet, (dedup p h [] (app xs ys)))
                       | BitXor ->
                         newv h (OSet,
                           (app (filter (fun x -> negb (inn x ys)) xs)
                             (filter (fun y -> negb (inn y xs)) ys)))
                       | _ -> unsupported p h a b)
                    | _ -> unsupported p h a b)
                 | None -> unsupported p h a b)
              | _ -> unsupported p h a b)
           | None -> unsupported p h a b)
        | _ -> num_arith p h op a b)
     | _ -> num_arith p h op a b)

(** val truth : heap -> value -> bool **)

let truth h = function
| VInt n0 -> negb (Z.eqb n0 Big_int_Z.zero_big_int)
| VBool b -> b
| VNone -> false
| VStr s -> (match s with
             | [] -> false
             | _ :: _ -> true)
| VRef l ->
  (match nth_error h.objs l with
   | Some o ->
     let (o0, xs) = o in
     (match o0 with
      | OClass _ -> true
      | OExc _ -> true
      | _ -> (match xs with
              | [] -> false
              | _ :: _ -> true))
   | None -> true)
| VFloat f -> negb (eqb0 f fzero)
| VTuple xs -> (match xs with
                | [] -> false
                | _ :: _ -> true)
| VFun (_, _) -> true

(** val len_val : heap -> value -> int option **)

let len_val h = function
| VStr s -> Some (length s)
| VRef l ->
  (match nth_error h.objs l with
   | Some o ->
     let (o0, xs) = o in
     (match o0 with
      | OClass _ -> None
      | ODict -> Some (length (pairs xs))
      | OExc _ -> None
      | _ -> Some (length xs))
   | None -> None)
| VTuple xs -> Some (length xs)
| _ -> None

(** val not_subscriptable : program -> heap -> value -> 'a1 outcome **)

let not_subscriptable p h c =
  errm (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))
    (app
      (msg (String ((Ascii (true, true, true, false, false, true, false,
        false)), EmptyString)))
      (app (type_name p h c)
        (msg (String ((Ascii (true, true, true, false, false, true, false,
          false)), (String ((Ascii (false, false, false, false, false, true,
          false, false)), (String ((Ascii (true, true, true, true, false,
          true, true, false)), (String ((Ascii (false, true, false, false,
          false, true, true, false)), (String ((Ascii (false, true, false,
          true, false, true, true, false)), (String ((Ascii (true, false,
          true, false, false, true, true, false)), (String ((Ascii (true,
          true, false, false, false, true, true, false)), (String ((Ascii
          (false, false, true, false, true, true, true, false)), (String
          ((Ascii (false, false, false, false, false, true, false, false)),
          (String ((Ascii (true, false, false, true, false, true, true,
          false)), (String ((Ascii (true, true, false, false, true, true,
          true, false)), (String ((Ascii (false, false, false, false, false,
          true, false, false)), (String ((Ascii (false, true, true, true,
          false, true, true, false)), (String ((Ascii (true, true, true, true,
          false, true, true, false)), (String ((Ascii (false, false, true,
          false, true, true, true, false)), (String ((Ascii (false, false,
          false, false, false, true, false, false)), (String ((Ascii (true,
          true, false, false, true, true, true, false)), (String ((Ascii
          (true, false, true, false, true, true, true, false)), (String
          ((Ascii (false, true, false, false, false, true, true, false)),
          (String ((Ascii (true, true, false, false, true, true, true,
          false)), (String ((Ascii (true, true, false, false, false, true,
          true, false)), (String ((Ascii (false, true, false, false, true,
          true, true, false)), (String ((Ascii (true, false, false, true,
          false, true, true, false)), (String ((Ascii (false, false, false,
          false, true, true, true, false)), (String ((Ascii (false, false,
          true, false, true, true, true, false)), (String ((Ascii (true,
          false, false, false, false, true, true, false)), (String ((Ascii
          (false, true, false, false, false, true, true, false)), (String
          ((Ascii (false, false, true, true, false, true, true, false)),
          (String ((Ascii (true, false, true, false, false, true, true,
          false)),
          EmptyString)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
    h

(** val get_item :
    program -> heap -> value -> value -> (value * heap) outcome **)

let get_item p h c k =
  match c with
  | VStr s ->
    (match as_int k with
     | Some n0 ->
       (match index_in n0 (length s) with
        | Some i -> Ok ((VStr (firstn (Stdlib.Int.succ 0) (skipn i s))), h)
        | None ->
          err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))))))))))) (String
            ((Ascii (true, true, false, false, true, true, true, false)),
            (String ((Ascii (false, false, true, false, true, true, true,
            false)), (String ((Ascii (false, true, false, false, true, true,
            true, false)), (String ((Ascii (true, false, false, true, false,
            true, true, false)), (String ((Ascii (false, true, true, true,
            false, true, true, false)), (String ((Ascii (true, true, true,
            false, false, true, true, false)), (String ((Ascii (false, false,
            false, false, false, true, false, false)), (String ((Ascii (true,
            false, false, true, false, true, true, false)), (String ((Ascii
            (false, true, true, true, false, true, true, false)), (String
            ((Ascii (false, false, true, false, false, true, true, false)),
            (String ((Ascii (true, false, true, false, false, true, true,
            false)), (String ((Ascii (false, false, false, true, true, true,
            true, false)), (String ((Ascii (false, false, false, false, false,
            true, false, false)), (String ((Ascii (true, true, true, true,
            false, true, true, false)), (String ((Ascii (true, false, true,
            false, true, true, true, false)), (String ((Ascii (false, false,
            true, false, true, true, true, false)), (String ((Ascii (false,
            false, false, false, false, true, false, false)), (String ((Ascii
            (true, true, true, true, false, true, true, false)), (String
            ((Ascii (false, true, true, false, false, true, true, false)),
            (String ((Ascii (false, false, false, false, false, true, false,
            false)), (String ((Ascii (false, true, false, false, true, true,
            true, false)), (String ((Ascii (true, false, false, false, false,
            true, true, false)), (String ((Ascii (false, true, true, true,
            false, true, true, false)), (String ((Ascii (true, true, true,
            false, false, true, true, false)), (String ((Ascii (true, false,
            true, false, false, true, true, false)),
            EmptyString)))))))))))))))))))))))))))))))))))))))))))))))))) h)
     | None ->
       err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
         (Stdlib.Int.succ 0)))))))))))))))))))))))))))))))))))))))))))))))))
         (String ((Ascii (true, true, false, false, true, true, true, false)),
         (String ((Ascii (false, false, true, false, true, true, true,
         false)), (String ((Ascii (false, true, false, false, true, true,
         true, false)), (String ((Ascii (true, false, false, true, false,
         true, true, false)), (String ((Ascii (false, true, true, true, false,
         true, true, false)), (String ((Ascii (true, true, true, false, false,
         true, true, false)), (String ((Ascii (false, false, false, false,
         false, true, false, false)), (String ((Ascii (true, false, false,
         true, false, true, true, false)), (String ((Ascii (false, true, true,
         true, false, true, true, false)), (String ((Ascii (false, false,
         true, false, false, true, true, false)), (String ((Ascii (true,
         false, false, true, false, true, true, false)), (String ((Ascii
         (true, true, false, false, false, true, true, false)), (String
         ((Ascii (true, false, true, false, false, true, true, false)),
         (String ((Ascii (true, true, false, false, true, true, true, false)),
         (String ((Ascii (false, false, false, false, false, true, false,
         false)), (String ((Ascii (true, false, true, true, false, true, true,
         false)), (String ((Ascii (true, false, true, false, true, true, true,
         false)), (String ((Ascii (true, true, false, false, true, true, true,
         false)), (String ((Ascii (false, false, true, false, true, true,
         true, false)), (String ((Ascii (false, false, false, false, false,
         true, false, false)), (String ((Ascii (false, true, false, false,
         false, true, true, false)), (String ((Ascii (true, false, true,
         false, false, true, true, false)), (String ((Ascii (false, false,
         false, false, false, true, false, false)), (String ((Ascii (true,
         false, false, true, false, true, true, false)), (String ((Ascii
         (false, true, true, true, false, true, true, false)), (String ((Ascii
         (false, false, true, false, true, true, true, false)), (String
         ((Ascii (true, false, true, false, false, true, true, false)),
         (String ((Ascii (true, true, true, false, false, true, true, false)),
         (String ((Ascii (true, false, true, false, false, true, true,
         false)), (String ((Ascii (false, true, false, false, true, true,
         true, false)), (String ((Ascii (true, true, false, false, true, true,
         true, false)), (String ((Ascii (false, false, true, true, false,
         true, false, false)), (String ((Ascii (false, false, false, false,
         false, true, false, false)), (String ((Ascii (false, true, true,
         true, false, true, true, false)), (String ((Ascii (true, true, true,
         true, false, true, true, false)), (String ((Ascii (false, false,
         true, false, true, true, true, false)), (String ((Ascii (false,
         false, false, false, false, true, false, false)), (String ((Ascii
         (true, true, true, false, false, true, false, false)), (String
         ((Ascii (true, true, false, false, true, true, true, false)), (String
         ((Ascii (false, false, true, false, true, true, true, false)),
         (String ((Ascii (false, true, false, false, true, true, true,
         false)), (String ((Ascii (true, true, true, false, false, true,
         false, false)),
         EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
         h)
  | VRef l ->
    (match nth_error h.objs l with
     | Some o ->
       let (o0, kvs) = o in
       (match o0 with
        | OList _ ->
          (match as_int k with
           | Some n0 ->
             (match index_in n0 (length kvs) with
              | Some i ->
                (match nth_error kvs i with
                 | Some v -> Ok (v, h)
                 | None -> Stuck)
              | None ->
                err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ 0))))))))))))))))))
                  (String ((Ascii (false, false, true, true, false, true,
                  true, false)), (String ((Ascii (true, false, false, true,
                  false, true, true, false)), (String ((Ascii (true, true,
                  false, false, true, true, true, false)), (String ((Ascii
                  (false, false, true, false, true, true, true, false)),
                  (String ((Ascii (false, false, false, false, false, true,
                  false, false)), (String ((Ascii (true, false, false, true,
                  false, true, true, false)), (String ((Ascii (false, true,
                  true, true, false, true, true, false)), (String ((Ascii
                  (false, false, true, false, false, true, true, false)),
                  (String ((Ascii (true, false, true, false, false, true,
                  true, false)), (String ((Ascii (false, false, false, true,
                  true, true, true, false)), (String ((Ascii (false, false,
                  false, false, false, true, false, false)), (String ((Ascii
                  (true, true, true, true, false, true, true, false)), (String
                  ((Ascii (true, false, true, false, true, true, true,
                  false)), (String ((Ascii (false, false, true, false, true,
                  true, true, false)), (String ((Ascii (false, false, false,
                  false, false, true, false, false)), (String ((Ascii (true,
                  true, true, true, false, true, true, false)), (String
                  ((Ascii (false, true, true, false, false, true, true,
                  false)), (String ((Ascii (false, false, false, false, false,
                  true, false, false)), (String ((Ascii (false, true, false,
                  false, true, true, true, false)), (String ((Ascii (true,
                  false, false, false, false, true, true, false)), (String
                  ((Ascii (false, true, true, true, false, true, true,
                  false)), (String ((Ascii (true, true, true, false, false,
                  true, true, false)), (String ((Ascii (true, false, true,
                  false, false, true, true, false)),
                  EmptyString)))))))))))))))))))))))))))))))))))))))))))))) h)
           | None ->
             err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               0))))))))))))))))))))))))))))))))))))))))))))))))) (String
               ((Ascii (false, false, true, true, false, true, true, false)),
               (String ((Ascii (true, false, false, true, false, true, true,
               false)), (String ((Ascii (true, true, false, false, true, true,
               true, false)), (String ((Ascii (false, false, true, false,
               true, true, true, false)), (String ((Ascii (false, false,
               false, false, false, true, false, false)), (String ((Ascii
               (true, false, false, true, false, true, true, false)), (String
               ((Ascii (false, true, true, true, false, true, true, false)),
               (String ((Ascii (false, false, true, false, false, true, true,
               false)), (String ((Ascii (true, false, false, true, false,
               true, true, false)), (String ((Ascii (true, true, false, false,
               false, true, true, false)), (String ((Ascii (true, false, true,
               false, false, true, true, false)), (String ((Ascii (true, true,
               false, false, true, true, true, false)), (String ((Ascii
               (false, false, false, false, false, true, false, false)),
               (String ((Ascii (true, false, true, true, false, true, true,
               false)), (String ((Ascii (true, false, true, false, true, true,
               true, false)), (String ((Ascii (true, true, false, false, true,
               true, true, false)), (String ((Ascii (false, false, true,
               false, true, true, true, false)), (String ((Ascii (false,
               false, false, false, false, true, false, false)), (String
               ((Ascii (false, true, false, false, false, true, true, false)),
               (String ((Ascii (true, false, true, false, false, true, true,
               false)), (String ((Ascii (false, false, false, false, false,
               true, false, false)), (String ((Ascii (true, false, false,
               true, false, true, true, false)), (String ((Ascii (false, true,
               true, true, false, true, true, false)), (String ((Ascii (false,
               false, true, false, true, true, true, false)), (String ((Ascii
               (true, false, true, false, false, true, true, false)), (String
               ((Ascii (true, true, true, false, false, true, true, false)),
               (String ((Ascii (true, false, true, false, false, true, true,
               false)), (String ((Ascii (false, true, false, false, true,
               true, true, false)), (String ((Ascii (true, true, false, false,
               true, true, true, false)), (String ((Ascii (false, false,
               false, false, false, true, false, false)), (String ((Ascii
               (true, true, true, true, false, true, true, false)), (String
               ((Ascii (false, true, false, false, true, true, true, false)),
               (String ((Ascii (false, false, false, false, false, true,
               false, false)), (String ((Ascii (true, true, false, false,
               true, true, true, false)), (String ((Ascii (false, false, true,
               true, false, true, true, false)), (String ((Ascii (true, false,
               false, true, false, true, true, false)), (String ((Ascii (true,
               true, false, false, false, true, true, false)), (String ((Ascii
               (true, false, true, false, false, true, true, false)), (String
               ((Ascii (true, true, false, false, true, true, true, false)),
               EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
               h)
        | ODict ->
          (match dfind p h k kvs 0 with
           | Some i ->
             (match nth_error kvs (Stdlib.Int.succ i) with
              | Some v -> Ok (v, h)
              | None -> Stuck)
           | None -> key_error p k h)
        | _ -> not_subscriptable p h c)
     | None -> not_subscriptable p h c)
  | VTuple xs ->
    (match as_int k with
     | Some n0 ->
       (match index_in n0 (length xs) with
        | Some i ->
          (match nth_error xs i with
           | Some v -> Ok (v, h)
           | None -> Stuck)
        | None ->
          err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
            (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))))))))))) (String
            ((Ascii (false, false, true, false, true, true, true, false)),
            (String ((Ascii (true, false, true, false, true, true, true,
            false)), (String ((Ascii (false, false, false, false, true, true,
            true, false)), (String ((Ascii (false, false, true, true, false,
            true, true, false)), (String ((Ascii (true, false, true, false,
            false, true, true, false)), (String ((Ascii (false, false, false,
            false, false, true, false, false)), (String ((Ascii (true, false,
            false, true, false, true, true, false)), (String ((Ascii (false,
            true, true, true, false, true, true, false)), (String ((Ascii
            (false, false, true, false, false, true, true, false)), (String
            ((Ascii (true, false, true, false, false, true, true, false)),
            (String ((Ascii (false, false, false, true, true, true, true,
            false)), (String ((Ascii (false, false, false, false, false, true,
            false, false)), (String ((Ascii (true, true, true, true, false,
            true, true, false)), (String ((Ascii (true, false, true, false,
            true, true, true, false)), (String ((Ascii (false, false, true,
            false, true, true, true, false)), (String ((Ascii (false, false,
            false, false, false, true, false, false)), (String ((Ascii (true,
            true, true, true, false, true, true, false)), (String ((Ascii
            (false, true, true, false, false, true, true, false)), (String
            ((Ascii (false, false, false, false, false, true, false, false)),
            (String ((Ascii (false, true, false, false, true, true, true,
            false)), (String ((Ascii (true, false, false, false, false, true,
            true, false)), (String ((Ascii (false, true, true, true, false,
            true, true, false)), (String ((Ascii (true, true, true, false,
            false, true, true, false)), (String ((Ascii (true, false, true,
            false, false, true, true, false)),
            EmptyString)))))))))))))))))))))))))))))))))))))))))))))))) h)
     | None ->
       err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
         (Stdlib.Int.succ 0)))))))))))))))))))))))))))))))))))))))))))))))))
         (String ((Ascii (false, false, true, false, true, true, true,
         false)), (String ((Ascii (true, false, true, false, true, true, true,
         false)), (String ((Ascii (false, false, false, false, true, true,
         true, false)), (String ((Ascii (false, false, true, true, false,
         true, true, false)), (String ((Ascii (true, false, true, false,
         false, true, true, false)), (String ((Ascii (false, false, false,
         false, false, true, false, false)), (String ((Ascii (true, false,
         false, true, false, true, true, false)), (String ((Ascii (false,
         true, true, true, false, true, true, false)), (String ((Ascii (false,
         false, true, false, false, true, true, false)), (String ((Ascii
         (true, false, false, true, false, true, true, false)), (String
         ((Ascii (true, true, false, false, false, true, true, false)),
         (String ((Ascii (true, false, true, false, false, true, true,
         false)), (String ((Ascii (true, true, false, false, true, true, true,
         false)), (String ((Ascii (false, false, false, false, false, true,
         false, false)), (String ((Ascii (true, false, true, true, false,
         true, true, false)), (String ((Ascii (true, false, true, false, true,
         true, true, false)), (String ((Ascii (true, true, false, false, true,
         true, true, false)), (String ((Ascii (false, false, true, false,
         true, true, true, false)), (String ((Ascii (false, false, false,
         false, false, true, false, false)), (String ((Ascii (false, true,
         false, false, false, true, true, false)), (String ((Ascii (true,
         false, true, false, false, true, true, false)), (String ((Ascii
         (false, false, false, false, false, true, false, false)), (String
         ((Ascii (true, false, false, true, false, true, true, false)),
         (String ((Ascii (false, true, true, true, false, true, true, false)),
         (String ((Ascii (false, false, true, false, true, true, true,
         false)), (String ((Ascii (true, false, true, false, false, true,
         true, false)), (String ((Ascii (true, true, true, false, false, true,
         true, false)), (String ((Ascii (true, false, true, false, false,
         true, true, false)), (String ((Ascii (false, true, false, false,
         true, true, true, false)), (String ((Ascii (true, true, false, false,
         true, true, true, false)), (String ((Ascii (false, false, false,
         false, false, true, false, false)), (String ((Ascii (true, true,
         true, true, false, true, true, false)), (String ((Ascii (false, true,
         false, false, true, true, true, false)), (String ((Ascii (false,
         false, false, false, false, true, false, false)), (String ((Ascii
         (true, true, false, false, true, true, true, false)), (String ((Ascii
         (false, false, true, true, false, true, true, false)), (String
         ((Ascii (true, false, false, true, false, true, true, false)),
         (String ((Ascii (true, true, false, false, false, true, true,
         false)), (String ((Ascii (true, false, true, false, false, true,
         true, false)), (String ((Ascii (true, true, false, false, true, true,
         true, false)),
         EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
         h)
  | _ -> not_subscriptable p h c

(** val no_assign : program -> heap -> value -> 'a1 outcome **)

let no_assign p h c =
  errm (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    0)))))))))))))))))))))))))))))))))))))))))))))))))
    (app
      (msg (String ((Ascii (true, true, true, false, false, true, false,
        false)), EmptyString)))
      (app (type_name p h c)
        (msg (String ((Ascii (true, true, true, false, false, true, false,
          false)), (String ((Ascii (false, false, false, false, false, true,
          false, false)), (String ((Ascii (true, true, true, true, false,
          true, true, false)), (String ((Ascii (false, true, false, false,
          false, true, true, false)), (String ((Ascii (false, true, false,
          true, false, true, true, false)), (String ((Ascii (true, false,
          true, false, false, true, true, false)), (String ((Ascii (true,
          true, false, false, false, true, true, false)), (String ((Ascii
          (false, false, true, false, true, true, true, false)), (String
          ((Ascii (false, false, false, false, false, true, false, false)),
          (String ((Ascii (false, false, true, false, false, true, true,
          false)), (String ((Ascii (true, true, true, true, false, true, true,
          false)), (String ((Ascii (true, false, true, false, false, true,
          true, false)), (String ((Ascii (true, true, false, false, true,
          true, true, false)), (String ((Ascii (false, false, false, false,
          false, true, false, false)), (String ((Ascii (false, true, true,
          true, false, true, true, false)), (String ((Ascii (true, true, true,
          true, false, true, true, false)), (String ((Ascii (false, false,
          true, false, true, true, true, false)), (String ((Ascii (false,
          false, false, false, false, true, false, false)), (String ((Ascii
          (true, true, false, false, true, true, true, false)), (String
          ((Ascii (true, false, true, false, true, true, true, false)),
          (String ((Ascii (false, false, false, false, true, true, true,
          false)), (String ((Ascii (false, false, false, false, true, true,
          true, false)), (String ((Ascii (true, true, true, true, false, true,
          true, false)), (String ((Ascii (false, true, false, false, true,
          true, true, false)), (String ((Ascii (false, false, true, false,
          true, true, true, false)), (String ((Ascii (false, false, false,
          false, false, true, false, false)), (String ((Ascii (true, false,
          false, true, false, true, true, false)), (String ((Ascii (false,
          false, true, false, true, true, true, false)), (String ((Ascii
          (true, false, true, false, false, true, true, false)), (String
          ((Ascii (true, false, true, true, false, true, true, false)),
          (String ((Ascii (false, false, false, false, false, true, false,
          false)), (String ((Ascii (true, false, false, false, false, true,
          true, false)), (String ((Ascii (true, true, false, false, true,
          true, true, false)), (String ((Ascii (true, true, false, false,
          true, true, true, false)), (String ((Ascii (true, false, false,
          true, false, true, true, false)), (String ((Ascii (true, true, true,
          false, false, true, true, false)), (String ((Ascii (false, true,
          true, true, false, true, true, false)), (String ((Ascii (true,
          false, true, true, false, true, true, false)), (String ((Ascii
          (true, false, true, false, false, true, true, false)), (String
          ((Ascii (false, true, true, true, false, true, true, false)),
          (String ((Ascii (false, false, true, false, true, true, true,
          false)),
          EmptyString)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
    h

(** val set_item :
    program -> heap -> value -> value -> value -> (value * heap) outcome **)

let set_item p h c k v =
  match c with
  | VRef l ->
    (match nth_error h.objs l with
     | Some o ->
       let (o0, kvs) = o in
       (match o0 with
        | OList t ->
          (match as_int k with
           | Some n0 ->
             (match index_in n0 (length kvs) with
              | Some i -> Ok (VNone, (put h l ((OList t), (set_nth kvs i v))))
              | None ->
                err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ 0))))))))))))))))))
                  (String ((Ascii (false, false, true, true, false, true,
                  true, false)), (String ((Ascii (true, false, false, true,
                  false, true, true, false)), (String ((Ascii (true, true,
                  false, false, true, true, true, false)), (String ((Ascii
                  (false, false, true, false, true, true, true, false)),
                  (String ((Ascii (false, false, false, false, false, true,
                  false, false)), (String ((Ascii (true, false, false, false,
                  false, true, true, false)), (String ((Ascii (true, true,
                  false, false, true, true, true, false)), (String ((Ascii
                  (true, true, false, false, true, true, true, false)),
                  (String ((Ascii (true, false, false, true, false, true,
                  true, false)), (String ((Ascii (true, true, true, false,
                  false, true, true, false)), (String ((Ascii (false, true,
                  true, true, false, true, true, false)), (String ((Ascii
                  (true, false, true, true, false, true, true, false)),
                  (String ((Ascii (true, false, true, false, false, true,
                  true, false)), (String ((Ascii (false, true, true, true,
                  false, true, true, false)), (String ((Ascii (false, false,
                  true, false, true, true, true, false)), (String ((Ascii
                  (false, false, false, false, false, true, false, false)),
                  (String ((Ascii (true, false, false, true, false, true,
                  true, false)), (String ((Ascii (false, true, true, true,
                  false, true, true, false)), (String ((Ascii (false, false,
                  true, false, false, true, true, false)), (String ((Ascii
                  (true, false, true, false, false, true, true, false)),
                  (String ((Ascii (false, false, false, true, true, true,
                  true, false)), (String ((Ascii (false, false, false, false,
                  false, true, false, false)), (String ((Ascii (true, true,
                  true, true, false, true, true, false)), (String ((Ascii
                  (true, false, true, false, true, true, true, false)),
                  (String ((Ascii (false, false, true, false, true, true,
                  true, false)), (String ((Ascii (false, false, false, false,
                  false, true, false, false)), (String ((Ascii (true, true,
                  true, true, false, true, true, false)), (String ((Ascii
                  (false, true, true, false, false, true, true, false)),
                  (String ((Ascii (false, false, false, false, false, true,
                  false, false)), (String ((Ascii (false, true, false, false,
                  true, true, true, false)), (String ((Ascii (true, false,
                  false, false, false, true, true, false)), (String ((Ascii
                  (false, true, true, true, false, true, true, false)),
                  (String ((Ascii (true, true, true, false, false, true, true,
                  false)), (String ((Ascii (true, false, true, false, false,
                  true, true, false)),
                  EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                  h)
           | None ->
             err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               0))))))))))))))))))))))))))))))))))))))))))))))))) (String
               ((Ascii (false, false, true, true, false, true, true, false)),
               (String ((Ascii (true, false, false, true, false, true, true,
               false)), (String ((Ascii (true, true, false, false, true, true,
               true, false)), (String ((Ascii (false, false, true, false,
               true, true, true, false)), (String ((Ascii (false, false,
               false, false, false, true, false, false)), (String ((Ascii
               (true, false, false, true, false, true, true, false)), (String
               ((Ascii (false, true, true, true, false, true, true, false)),
               (String ((Ascii (false, false, true, false, false, true, true,
               false)), (String ((Ascii (true, false, false, true, false,
               true, true, false)), (String ((Ascii (true, true, false, false,
               false, true, true, false)), (String ((Ascii (true, false, true,
               false, false, true, true, false)), (String ((Ascii (true, true,
               false, false, true, true, true, false)), (String ((Ascii
               (false, false, false, false, false, true, false, false)),
               (String ((Ascii (true, false, true, true, false, true, true,
               false)), (String ((Ascii (true, false, true, false, true, true,
               true, false)), (String ((Ascii (true, true, false, false, true,
               true, true, false)), (String ((Ascii (false, false, true,
               false, true, true, true, false)), (String ((Ascii (false,
               false, false, false, false, true, false, false)), (String
               ((Ascii (false, true, false, false, false, true, true, false)),
               (String ((Ascii (true, false, true, false, false, true, true,
               false)), (String ((Ascii (false, false, false, false, false,
               true, false, false)), (String ((Ascii (true, false, false,
               true, false, true, true, false)), (String ((Ascii (false, true,
               true, true, false, true, true, false)), (String ((Ascii (false,
               false, true, false, true, true, true, false)), (String ((Ascii
               (true, false, true, false, false, true, true, false)), (String
               ((Ascii (true, true, true, false, false, true, true, false)),
               (String ((Ascii (true, false, true, false, false, true, true,
               false)), (String ((Ascii (false, true, false, false, true,
               true, true, false)), (String ((Ascii (true, true, false, false,
               true, true, true, false)), (String ((Ascii (false, false,
               false, false, false, true, false, false)), (String ((Ascii
               (true, true, true, true, false, true, true, false)), (String
               ((Ascii (false, true, false, false, true, true, true, false)),
               (String ((Ascii (false, false, false, false, false, true,
               false, false)), (String ((Ascii (true, true, false, false,
               true, true, true, false)), (String ((Ascii (false, false, true,
               true, false, true, true, false)), (String ((Ascii (true, false,
               false, true, false, true, true, false)), (String ((Ascii (true,
               true, false, false, false, true, true, false)), (String ((Ascii
               (true, false, true, false, false, true, true, false)), (String
               ((Ascii (true, true, false, false, true, true, true, false)),
               EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
               h)
        | ODict -> Ok (VNone, (put h l (ODict, (dict_put p h kvs k v))))
        | _ -> no_assign p h c)
     | None -> no_assign p h c)
  | _ -> no_assign p h c

(** val del_item :
    program -> heap -> value -> value -> (value * heap) outcome **)

let del_item p h c k =
  match c with
  | VRef l ->
    (match nth_error h.objs l with
     | Some o ->
       let (o0, kvs) = o in
       (match o0 with
        | OList t ->
          (match as_int k with
           | Some n0 ->
             (match index_in n0 (length kvs) with
              | Some i -> Ok (VNone, (put h l ((OList t), (remove_at kvs i))))
              | None ->
                err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ 0))))))))))))))))))
                  (String ((Ascii (false, false, true, true, false, true,
                  true, false)), (String ((Ascii (true, false, false, true,
                  false, true, true, false)), (String ((Ascii (true, true,
                  false, false, true, true, true, false)), (String ((Ascii
                  (false, false, true, false, true, true, true, false)),
                  (String ((Ascii (false, false, false, false, false, true,
                  false, false)), (String ((Ascii (true, false, false, false,
                  false, true, true, false)), (String ((Ascii (true, true,
                  false, false, true, true, true, false)), (String ((Ascii
                  (true, true, false, false, true, true, true, false)),
                  (String ((Ascii (true, false, false, true, false, true,
                  true, false)), (String ((Ascii (true, true, true, false,
                  false, true, true, false)), (String ((Ascii (false, true,
                  true, true, false, true, true, false)), (String ((Ascii
                  (true, false, true, true, false, true, true, false)),
                  (String ((Ascii (true, false, true, false, false, true,
                  true, false)), (String ((Ascii (false, true, true, true,
                  false, true, true, false)), (String ((Ascii (false, false,
                  true, false, true, true, true, false)), (String ((Ascii
                  (false, false, false, false, false, true, false, false)),
                  (String ((Ascii (true, false, false, true, false, true,
                  true, false)), (String ((Ascii (false, true, true, true,
                  false, true, true, false)), (String ((Ascii (false, false,
                  true, false, false, true, true, false)), (String ((Ascii
                  (true, false, true, false, false, true, true, false)),
                  (String ((Ascii (false, false, false, true, true, true,
                  true, false)), (String ((Ascii (false, false, false, false,
                  false, true, false, false)), (String ((Ascii (true, true,
                  true, true, false, true, true, false)), (String ((Ascii
                  (true, false, true, false, true, true, true, false)),
                  (String ((Ascii (false, false, true, false, true, true,
                  true, false)), (String ((Ascii (false, false, false, false,
                  false, true, false, false)), (String ((Ascii (true, true,
                  true, true, false, true, true, false)), (String ((Ascii
                  (false, true, true, false, false, true, true, false)),
                  (String ((Ascii (false, false, false, false, false, true,
                  false, false)), (String ((Ascii (false, true, false, false,
                  true, true, true, false)), (String ((Ascii (true, false,
                  false, false, false, true, true, false)), (String ((Ascii
                  (false, true, true, true, false, true, true, false)),
                  (String ((Ascii (true, true, true, false, false, true, true,
                  false)), (String ((Ascii (true, false, true, false, false,
                  true, true, false)),
                  EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                  h)
           | None ->
             err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               0))))))))))))))))))))))))))))))))))))))))))))))))) (String
               ((Ascii (false, false, true, true, false, true, true, false)),
               (String ((Ascii (true, false, false, true, false, true, true,
               false)), (String ((Ascii (true, true, false, false, true, true,
               true, false)), (String ((Ascii (false, false, true, false,
               true, true, true, false)), (String ((Ascii (false, false,
               false, false, false, true, false, false)), (String ((Ascii
               (true, false, false, true, false, true, true, false)), (String
               ((Ascii (false, true, true, true, false, true, true, false)),
               (String ((Ascii (false, false, true, false, false, true, true,
               false)), (String ((Ascii (true, false, false, true, false,
               true, true, false)), (String ((Ascii (true, true, false, false,
               false, true, true, false)), (String ((Ascii (true, false, true,
               false, false, true, true, false)), (String ((Ascii (true, true,
               false, false, true, true, true, false)), (String ((Ascii
               (false, false, false, false, false, true, false, false)),
               (String ((Ascii (true, false, true, true, false, true, true,
               false)), (String ((Ascii (true, false, true, false, true, true,
               true, false)), (String ((Ascii (true, true, false, false, true,
               true, true, false)), (String ((Ascii (false, false, true,
               false, true, true, true, false)), (String ((Ascii (false,
               false, false, false, false, true, false, false)), (String
               ((Ascii (false, true, false, false, false, true, true, false)),
               (String ((Ascii (true, false, true, false, false, true, true,
               false)), (String ((Ascii (false, false, false, false, false,
               true, false, false)), (String ((Ascii (true, false, false,
               true, false, true, true, false)), (String ((Ascii (false, true,
               true, true, false, true, true, false)), (String ((Ascii (false,
               false, true, false, true, true, true, false)), (String ((Ascii
               (true, false, true, false, false, true, true, false)), (String
               ((Ascii (true, true, true, false, false, true, true, false)),
               (String ((Ascii (true, false, true, false, false, true, true,
               false)), (String ((Ascii (false, true, false, false, true,
               true, true, false)), (String ((Ascii (true, true, false, false,
               true, true, true, false)), (String ((Ascii (false, false,
               false, false, false, true, false, false)), (String ((Ascii
               (true, true, true, true, false, true, true, false)), (String
               ((Ascii (false, true, false, false, true, true, true, false)),
               (String ((Ascii (false, false, false, false, false, true,
               false, false)), (String ((Ascii (true, true, false, false,
               true, true, true, false)), (String ((Ascii (false, false, true,
               true, false, true, true, false)), (String ((Ascii (true, false,
               false, true, false, true, true, false)), (String ((Ascii (true,
               true, false, false, false, true, true, false)), (String ((Ascii
               (true, false, true, false, false, true, true, false)), (String
               ((Ascii (true, true, false, false, true, true, true, false)),
               EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
               h)
        | ODict ->
          (match dfind p h k kvs 0 with
           | Some i ->
             Ok (VNone, (put h l (ODict, (remove_at (remove_at kvs i) i))))
           | None -> key_error p k h)
        | _ -> no_assign p h c)
     | None -> no_assign p h c)
  | _ -> no_assign p h c

(** val contains : program -> heap -> value -> value -> bool outcome **)

let contains p h x c =
  let generic =
    match items_of h c with
    | Some xs -> Ok (existsb (veqd p h x) xs)
    | None ->
      errm (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
        (Stdlib.Int.succ 0)))))))))))))))))))))))))))))))))))))))))))))))))
        (app
          (msg (String ((Ascii (true, false, false, false, false, true, true,
            false)), (String ((Ascii (false, true, false, false, true, true,
            true, false)), (String ((Ascii (true, true, true, false, false,
            true, true, false)), (String ((Ascii (true, false, true, false,
            true, true, true, false)), (String ((Ascii (true, false, true,
            true, false, true, true, false)), (String ((Ascii (true, false,
            true, false, false, true, true, false)), (String ((Ascii (false,
            true, true, true, false, true, true, false)), (String ((Ascii
            (false, false, true, false, true, true, true, false)), (String
            ((Ascii (false, false, false, false, false, true, false, false)),
            (String ((Ascii (true, true, true, true, false, true, true,
            false)), (String ((Ascii (false, true, true, false, false, true,
            true, false)), (String ((Ascii (false, false, false, false, false,
            true, false, false)), (String ((Ascii (false, false, true, false,
            true, true, true, false)), (String ((Ascii (true, false, false,
            true, true, true, true, false)), (String ((Ascii (false, false,
            false, false, true, true, true, false)), (String ((Ascii (true,
            false, true, false, false, true, true, false)), (String ((Ascii
            (false, false, false, false, false, true, false, false)), (String
            ((Ascii (true, true, true, false, false, true, false, false)),
            EmptyString)))))))))))))))))))))))))))))))))))))
          (app (type_name p h c)
            (msg (String ((Ascii (true, true, true, false, false, true, false,
              false)), (String ((Ascii (false, false, false, false, false,
              true, false, false)), (String ((Ascii (true, false, false, true,
              false, true, true, false)), (String ((Ascii (true, true, false,
              false, true, true, true, false)), (String ((Ascii (false, false,
              false, false, false, true, false, false)), (String ((Ascii
              (false, true, true, true, false, true, true, false)), (String
              ((Ascii (true, true, true, true, false, true, true, false)),
              (String ((Ascii (false, false, true, false, true, true, true,
              false)), (String ((Ascii (false, false, false, false, false,
              true, false, false)), (String ((Ascii (true, false, false, true,
              false, true, true, false)), (String ((Ascii (false, false, true,
              false, true, true, true, false)), (String ((Ascii (true, false,
              true, false, false, true, true, false)), (String ((Ascii (false,
              true, false, false, true, true, true, false)), (String ((Ascii
              (true, false, false, false, false, true, true, false)), (String
              ((Ascii (false, true, false, false, false, true, true, false)),
              (String ((Ascii (false, false, true, true, false, true, true,
              false)), (String ((Ascii (true, false, true, false, false, true,
              true, false)), EmptyString)))))))))))))))))))))))))))))))))))))
        h
  in
  (match c with
   | VStr s ->
     (match x with
      | VStr t ->
        Ok (match find_from t s 0 with
            | Some _ -> true
            | None -> false)
      | _ ->
        err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
          (Stdlib.Int.succ 0)))))))))))))))))))))))))))))))))))))))))))))))))
          (String ((Ascii (true, true, true, false, false, true, false,
          false)), (String ((Ascii (true, false, false, true, false, true,
          true, false)), (String ((Ascii (false, true, true, true, false,
          true, true, false)), (String ((Ascii (false, false, false, false,
          false, true, false, false)), (String ((Ascii (false, false, true,
          true, true, true, false, false)), (String ((Ascii (true, true,
          false, false, true, true, true, false)), (String ((Ascii (false,
          false, true, false, true, true, true, false)), (String ((Ascii
          (false, true, false, false, true, true, true, false)), (String
          ((Ascii (true, false, false, true, false, true, true, false)),
          (String ((Ascii (false, true, true, true, false, true, true,
          false)), (String ((Ascii (true, true, true, false, false, true,
          true, false)), (String ((Ascii (false, true, true, true, true, true,
          false, false)), (String ((Ascii (true, true, true, false, false,
          true, false, false)), (String ((Ascii (false, false, false, false,
          false, true, false, false)), (String ((Ascii (false, true, false,
          false, true, true, true, false)), (String ((Ascii (true, false,
          true, false, false, true, true, false)), (String ((Ascii (true,
          false, false, false, true, true, true, false)), (String ((Ascii
          (true, false, true, false, true, true, true, false)), (String
          ((Ascii (true, false, false, true, false, true, true, false)),
          (String ((Ascii (false, true, false, false, true, true, true,
          false)), (String ((Ascii (true, false, true, false, false, true,
          true, false)), (String ((Ascii (true, true, false, false, true,
          true, true, false)), (String ((Ascii (false, false, false, false,
          false, true, false, false)), (String ((Ascii (true, true, false,
          false, true, true, true, false)), (String ((Ascii (false, false,
          true, false, true, true, true, false)), (String ((Ascii (false,
          true, false, false, true, true, true, false)), (String ((Ascii
          (true, false, false, true, false, true, true, false)), (String
          ((Ascii (false, true, true, true, false, true, true, false)),
          (String ((Ascii (true, true, true, false, false, true, true,
          false)), (String ((Ascii (false, false, false, false, false, true,
          false, false)), (String ((Ascii (true, false, false, false, false,
          true, true, false)), (String ((Ascii (true, true, false, false,
          true, true, true, false)), (String ((Ascii (false, false, false,
          false, false, true, false, false)), (String ((Ascii (false, false,
          true, true, false, true, true, false)), (String ((Ascii (true,
          false, true, false, false, true, true, false)), (String ((Ascii
          (false, true, true, false, false, true, true, false)), (String
          ((Ascii (false, false, true, false, true, true, true, false)),
          (String ((Ascii (false, false, false, false, false, true, false,
          false)), (String ((Ascii (true, true, true, true, false, true, true,
          false)), (String ((Ascii (false, false, false, false, true, true,
          true, false)), (String ((Ascii (true, false, true, false, false,
          true, true, false)), (String ((Ascii (false, true, false, false,
          true, true, true, false)), (String ((Ascii (true, false, false,
          false, false, true, true, false)), (String ((Ascii (false, true,
          true, true, false, true, true, false)), (String ((Ascii (false,
          false, true, false, false, true, true, false)),
          EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
          h)
   | VRef l ->
     (match nth_error h.objs l with
      | Some o ->
        let (o0, kvs) = o in
        (match o0 with
         | ODict ->
           Ok (match dfind p h x kvs 0 with
               | Some _ -> true
               | None -> false)
         | _ -> generic)
      | None -> generic)
   | _ -> generic)

(** val int_error :
    program -> int list -> Big_int_Z.big_int -> heap -> 'a1 outcome **)

let int_error p s base h =
  errm (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    (Stdlib.Int.succ 0))))))))))))))))))))))))))))))))))))))))))))))))))
    (app
      (msg (String ((Ascii (true, false, false, true, false, true, true,
        false)), (String ((Ascii (false, true, true, true, false, true, true,
        false)), (String ((Ascii (false, true, true, false, true, true, true,
        false)), (String ((Ascii (true, false, false, false, false, true,
        true, false)), (String ((Ascii (false, false, true, true, false, true,
        true, false)), (String ((Ascii (true, false, false, true, false, true,
        true, false)), (String ((Ascii (false, false, true, false, false,
        true, true, false)), (String ((Ascii (false, false, false, false,
        false, true, false, false)), (String ((Ascii (false, false, true,
        true, false, true, true, false)), (String ((Ascii (true, false, false,
        true, false, true, true, false)), (String ((Ascii (false, false, true,
        false, true, true, true, false)), (String ((Ascii (true, false, true,
        false, false, true, true, false)), (String ((Ascii (false, true,
        false, false, true, true, true, false)), (String ((Ascii (true, false,
        false, false, false, true, true, false)), (String ((Ascii (false,
        false, true, true, false, true, true, false)), (String ((Ascii (false,
        false, false, false, false, true, false, false)), (String ((Ascii
        (false, true, true, false, false, true, true, false)), (String ((Ascii
        (true, true, true, true, false, true, true, false)), (String ((Ascii
        (false, true, false, false, true, true, true, false)), (String ((Ascii
        (false, false, false, false, false, true, false, false)), (String
        ((Ascii (true, false, false, true, false, true, true, false)), (String
        ((Ascii (false, true, true, true, false, true, true, false)), (String
        ((Ascii (false, false, true, false, true, true, true, false)), (String
        ((Ascii (false, false, false, true, false, true, false, false)),
        (String ((Ascii (true, false, false, true, false, true, false,
        false)), (String ((Ascii (false, false, false, false, false, true,
        false, false)), (String ((Ascii (true, true, true, false, true, true,
        true, false)), (String ((Ascii (true, false, false, true, false, true,
        true, false)), (String ((Ascii (false, false, true, false, true, true,
        true, false)), (String ((Ascii (false, false, false, true, false,
        true, true, false)), (String ((Ascii (false, false, false, false,
        false, true, false, false)), (String ((Ascii (false, true, false,
        false, false, true, true, false)), (String ((Ascii (true, false,
        false, false, false, true, true, false)), (String ((Ascii (true, true,
        false, false, true, true, true, false)), (String ((Ascii (true, false,
        true, false, false, true, true, false)), (String ((Ascii (false,
        false, false, false, false, true, false, false)),
        EmptyString)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
      (app (show_int base)
        (app
          (msg (String ((Ascii (false, true, false, true, true, true, false,
            false)), (String ((Ascii (false, false, false, false, false, true,
            false, false)), EmptyString)))))
          (str_repr p s))))
    h

(** val list_obj : heap -> value -> ((int * ty) * value list) option **)

let list_obj h = function
| VRef l ->
  (match nth_error h.objs l with
   | Some o ->
     let (o0, xs) = o in
     (match o0 with
      | OList t -> Some ((l, t), xs)
      | _ -> None)
   | None -> None)
| _ -> None

(** val dict_obj : heap -> value -> (int * value list) option **)

let dict_obj h = function
| VRef l ->
  (match nth_error h.objs l with
   | Some o ->
     let (o0, xs) = o in (match o0 with
                          | ODict -> Some (l, xs)
                          | _ -> None)
   | None -> None)
| _ -> None

(** val set_obj : heap -> value -> (int * value list) option **)

let set_obj h = function
| VRef l ->
  (match nth_error h.objs l with
   | Some o ->
     let (o0, xs) = o in (match o0 with
                          | OSet -> Some (l, xs)
                          | _ -> None)
   | None -> None)
| _ -> None

(** val class_ids : program -> heap -> value -> int list **)

let class_ids p h v =
  match obj_at h v with
  | Some o ->
    let (o0, _) = o in
    (match o0 with
     | OClass c ->
       (match meta_of p c with
        | Some m -> m.m_mro
        | None -> c :: [])
     | _ -> [])
  | None -> []

(** val exc_mro_of : program -> heap -> value -> exc list **)

let exc_mro_of p h v =
  match obj_at h v with
  | Some o ->
    let (o0, _) = o in
    (match o0 with
     | OClass c ->
       (match meta_of p c with
        | Some m ->
          (match m.m_xbase with
           | Some b -> app (map (fun x -> XUser x) m.m_mro) (exc_mro b)
           | None -> [])
        | None -> [])
     | OExc b -> exc_mro b
     | _ -> [])
  | None -> []

(** val kind_of : heap -> value -> int **)

let kind_of h = function
| VInt _ -> 0
| VBool _ -> Stdlib.Int.succ 0
| VNone ->
  Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0)))
| VStr _ -> Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0))
| VRef l ->
  (match nth_error h.objs l with
   | Some o ->
     let (o0, _) = o in
     (match o0 with
      | OList _ ->
        Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
          (Stdlib.Int.succ 0))))
      | ODict ->
        Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
          (Stdlib.Int.succ (Stdlib.Int.succ 0)))))
      | OSet ->
        Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ 0))))))
      | _ ->
        Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
          (Stdlib.Int.succ (Stdlib.Int.succ 0))))))))))
   | None ->
     Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
       (Stdlib.Int.succ (Stdlib.Int.succ 0))))))))))
| VFloat _ -> Stdlib.Int.succ (Stdlib.Int.succ 0)
| VTuple _ ->
  Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0)))))))
| VFun (_, _) ->
  Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ 0))))))))

(** val exc_args : heap -> value -> value list option **)

let exc_args h v =
  match obj_at h v with
  | Some o ->
    let (o0, l) = o in
    (match o0 with
     | OClass _ ->
       (match l with
        | [] -> None
        | v0 :: _ -> (match v0 with
                      | VTuple a -> Some a
                      | _ -> None))
     | OExc _ ->
       (match l with
        | [] -> None
        | v0 :: _ -> (match v0 with
                      | VTuple a -> Some a
                      | _ -> None))
     | _ -> None)
  | None -> None

(** val sum_vals :
    program -> heap -> value -> value list -> (value * heap) outcome **)

let sum_vals p h start xs =
  fold_left (fun acc x ->
    match acc with
    | Ok a0 -> let (a, h1) = a0 in bin_op p h1 Add a x
    | _ -> acc) xs (Ok (start, h))

(** val better : comparison -> comparison -> bool **)

let better want = function
| Eq -> false
| Lt -> (match want with
         | Lt -> true
         | _ -> false)
| Gt -> (match want with
         | Gt -> true
         | _ -> false)

(** val extreme :
    program -> heap -> comparison -> ('a1 -> value) -> 'a1 list -> string ->
    'a1 outcome **)

let extreme p h want key xs name =
  match xs with
  | [] ->
    err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
      0))))))))))))))))))))))))))))))))))))))))))))))))))
      (append name (String ((Ascii (false, false, false, true, false, true,
        false, false)), (String ((Ascii (true, false, false, true, false,
        true, false, false)), (String ((Ascii (false, false, false, false,
        false, true, false, false)), (String ((Ascii (true, false, false,
        true, false, true, true, false)), (String ((Ascii (false, false, true,
        false, true, true, true, false)), (String ((Ascii (true, false, true,
        false, false, true, true, false)), (String ((Ascii (false, true,
        false, false, true, true, true, false)), (String ((Ascii (true, false,
        false, false, false, true, true, false)), (String ((Ascii (false,
        true, false, false, false, true, true, false)), (String ((Ascii
        (false, false, true, true, false, true, true, false)), (String ((Ascii
        (true, false, true, false, false, true, true, false)), (String ((Ascii
        (false, false, false, false, false, true, false, false)), (String
        ((Ascii (true, false, false, false, false, true, true, false)),
        (String ((Ascii (false, true, false, false, true, true, true, false)),
        (String ((Ascii (true, true, true, false, false, true, true, false)),
        (String ((Ascii (true, false, true, false, true, true, true, false)),
        (String ((Ascii (true, false, true, true, false, true, true, false)),
        (String ((Ascii (true, false, true, false, false, true, true, false)),
        (String ((Ascii (false, true, true, true, false, true, true, false)),
        (String ((Ascii (false, false, true, false, true, true, true, false)),
        (String ((Ascii (false, false, false, false, false, true, false,
        false)), (String ((Ascii (true, false, false, true, false, true, true,
        false)), (String ((Ascii (true, true, false, false, true, true, true,
        false)), (String ((Ascii (false, false, false, false, false, true,
        false, false)), (String ((Ascii (true, false, true, false, false,
        true, true, false)), (String ((Ascii (true, false, true, true, false,
        true, true, false)), (String ((Ascii (false, false, false, false,
        true, true, true, false)), (String ((Ascii (false, false, true, false,
        true, true, true, false)), (String ((Ascii (true, false, false, true,
        true, true, true, false)),
        EmptyString)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
      h
  | x :: r ->
    let pick =
      fold_left (fun acc y ->
        match acc with
        | Some best ->
          (match vcmp p depth h (key y) (key best) with
           | Some c -> Some (if better want c then y else best)
           | None -> None)
        | None -> None) r (Some x)
    in
    (match pick with
     | Some v -> Ok v
     | None ->
       err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
         (Stdlib.Int.succ 0)))))))))))))))))))))))))))))))))))))))))))))))))
         (String ((Ascii (true, true, true, false, false, true, false,
         false)), (String ((Ascii (false, false, true, true, true, true,
         false, false)), (String ((Ascii (true, true, true, false, false,
         true, false, false)), (String ((Ascii (false, false, false, false,
         false, true, false, false)), (String ((Ascii (false, true, true,
         true, false, true, true, false)), (String ((Ascii (true, true, true,
         true, false, true, true, false)), (String ((Ascii (false, false,
         true, false, true, true, true, false)), (String ((Ascii (false,
         false, false, false, false, true, false, false)), (String ((Ascii
         (true, true, false, false, true, true, true, false)), (String ((Ascii
         (true, false, true, false, true, true, true, false)), (String ((Ascii
         (false, false, false, false, true, true, true, false)), (String
         ((Ascii (false, false, false, false, true, true, true, false)),
         (String ((Ascii (true, true, true, true, false, true, true, false)),
         (String ((Ascii (false, true, false, false, true, true, true,
         false)), (String ((Ascii (false, false, true, false, true, true,
         true, false)), (String ((Ascii (true, false, true, false, false,
         true, true, false)), (String ((Ascii (false, false, true, false,
         false, true, true, false)), (String ((Ascii (false, false, false,
         false, false, true, false, false)), (String ((Ascii (false, true,
         false, false, false, true, true, false)), (String ((Ascii (true,
         false, true, false, false, true, true, false)), (String ((Ascii
         (false, false, true, false, true, true, true, false)), (String
         ((Ascii (true, true, true, false, true, true, true, false)), (String
         ((Ascii (true, false, true, false, false, true, true, false)),
         (String ((Ascii (true, false, true, false, false, true, true,
         false)), (String ((Ascii (false, true, true, true, false, true, true,
         false)), (String ((Ascii (false, false, false, false, false, true,
         false, false)), (String ((Ascii (true, false, false, true, false,
         true, true, false)), (String ((Ascii (false, true, true, true, false,
         true, true, false)), (String ((Ascii (true, true, false, false, true,
         true, true, false)), (String ((Ascii (false, false, true, false,
         true, true, true, false)), (String ((Ascii (true, false, false,
         false, false, true, true, false)), (String ((Ascii (false, true,
         true, true, false, true, true, false)), (String ((Ascii (true, true,
         false, false, false, true, true, false)), (String ((Ascii (true,
         false, true, false, false, true, true, false)), (String ((Ascii
         (true, true, false, false, true, true, true, false)),
         EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
         h)

(** val fl :
    program -> int -> float list -> heap -> (value * heap) outcome **)

let fl p n0 xs h =
  match p.rt.float_op n0 xs with
  | Some r -> Ok ((VFloat r), h)
  | None ->
    err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
      0)))))))))))))))))))))))))))))))))))))))))))))))))) (String ((Ascii
      (true, false, true, true, false, true, true, false)), (String ((Ascii
      (true, false, false, false, false, true, true, false)), (String ((Ascii
      (false, false, true, false, true, true, true, false)), (String ((Ascii
      (false, false, false, true, false, true, true, false)), (String ((Ascii
      (false, false, false, false, false, true, false, false)), (String
      ((Ascii (false, false, true, false, false, true, true, false)), (String
      ((Ascii (true, true, true, true, false, true, true, false)), (String
      ((Ascii (true, false, true, true, false, true, true, false)), (String
      ((Ascii (true, false, false, false, false, true, true, false)), (String
      ((Ascii (true, false, false, true, false, true, true, false)), (String
      ((Ascii (false, true, true, true, false, true, true, false)), (String
      ((Ascii (false, false, false, false, false, true, false, false)),
      (String ((Ascii (true, false, true, false, false, true, true, false)),
      (String ((Ascii (false, true, false, false, true, true, true, false)),
      (String ((Ascii (false, true, false, false, true, true, true, false)),
      (String ((Ascii (true, true, true, true, false, true, true, false)),
      (String ((Ascii (false, true, false, false, true, true, true, false)),
      EmptyString)))))))))))))))))))))))))))))))))) h

(** val with_h :
    'a1 outcome -> heap -> ('a1 -> value) -> (value * heap) outcome **)

let with_h o h k =
  match o with
  | Ok a -> Ok ((k a), h)
  | Exn (x, h') -> Exn (x, h')
  | Timeout -> Timeout
  | Stuck -> Stuck

(** val floats_of : program -> value list -> float list option **)

let floats_of p vs =
  fold_right (fun v acc ->
    match tofl p v with
    | Some f -> (match acc with
                 | Some r -> Some (f :: r)
                 | None -> None)
    | None -> None) (Some []) vs

(** val opt_int : value -> Big_int_Z.big_int -> Big_int_Z.big_int **)

let opt_int v dflt =
  match as_int v with
  | Some n0 -> n0
  | None -> dflt

(** val eval_prim :
    program -> prim -> value list -> heap -> (value * heap) outcome **)

let eval_prim p op vs h =
  match op with
  | PTuple -> Ok ((VTuple vs), h)
  | PList -> newv h ((OList TNone), vs)
  | PDict ->
    newv h (ODict,
      (fold_left (fun acc kv -> dict_put p h acc (fst kv) (snd kv)) (pairs vs)
        []))
  | PSet -> newv h (OSet, (dedup p h [] vs))
  | PGetItem ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] -> Stuck
        | k :: l0 -> (match l0 with
                      | [] -> get_item p h c k
                      | _ :: _ -> Stuck)))
  | PSetItem ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] -> Stuck
        | k :: l0 ->
          (match l0 with
           | [] -> Stuck
           | v :: l1 ->
             (match l1 with
              | [] -> set_item p h c k v
              | _ :: _ -> Stuck))))
  | PDelItem ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] -> Stuck
        | k :: l0 -> (match l0 with
                      | [] -> del_item p h c k
                      | _ :: _ -> Stuck)))
  | PLen ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match l with
        | [] ->
          (match len_val h v with
           | Some n0 -> Ok ((VInt (Z.of_nat n0)), h)
           | None ->
             errm (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               0)))))))))))))))))))))))))))))))))))))))))))))))))
               (app
                 (msg (String ((Ascii (true, true, true, true, false, true,
                   true, false)), (String ((Ascii (false, true, false, false,
                   false, true, true, false)), (String ((Ascii (false, true,
                   false, true, false, true, true, false)), (String ((Ascii
                   (true, false, true, false, false, true, true, false)),
                   (String ((Ascii (true, true, false, false, false, true,
                   true, false)), (String ((Ascii (false, false, true, false,
                   true, true, true, false)), (String ((Ascii (false, false,
                   false, false, false, true, false, false)), (String ((Ascii
                   (true, true, true, true, false, true, true, false)),
                   (String ((Ascii (false, true, true, false, false, true,
                   true, false)), (String ((Ascii (false, false, false, false,
                   false, true, false, false)), (String ((Ascii (false, false,
                   true, false, true, true, true, false)), (String ((Ascii
                   (true, false, false, true, true, true, true, false)),
                   (String ((Ascii (false, false, false, false, true, true,
                   true, false)), (String ((Ascii (true, false, true, false,
                   false, true, true, false)), (String ((Ascii (false, false,
                   false, false, false, true, false, false)), (String ((Ascii
                   (true, true, true, false, false, true, false, false)),
                   EmptyString)))))))))))))))))))))))))))))))))
                 (app (type_name p h v)
                   (msg (String ((Ascii (true, true, true, false, false, true,
                     false, false)), (String ((Ascii (false, false, false,
                     false, false, true, false, false)), (String ((Ascii
                     (false, false, false, true, false, true, true, false)),
                     (String ((Ascii (true, false, false, false, false, true,
                     true, false)), (String ((Ascii (true, true, false, false,
                     true, true, true, false)), (String ((Ascii (false, false,
                     false, false, false, true, false, false)), (String
                     ((Ascii (false, true, true, true, false, true, true,
                     false)), (String ((Ascii (true, true, true, true, false,
                     true, true, false)), (String ((Ascii (false, false,
                     false, false, false, true, false, false)), (String
                     ((Ascii (false, false, true, true, false, true, true,
                     false)), (String ((Ascii (true, false, true, false,
                     false, true, true, false)), (String ((Ascii (false, true,
                     true, true, false, true, true, false)), (String ((Ascii
                     (false, false, false, true, false, true, false, false)),
                     (String ((Ascii (true, false, false, true, false, true,
                     false, false)), EmptyString)))))))))))))))))))))))))))))))
               h)
        | _ :: _ -> Stuck))
  | PContains ->
    (match vs with
     | [] -> Stuck
     | x :: l ->
       (match l with
        | [] -> Stuck
        | c :: l0 ->
          (match l0 with
           | [] -> with_h (contains p h x c) h (fun x0 -> VBool x0)
           | _ :: _ -> Stuck)))
  | PSlice ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] -> Stuck
        | a :: l0 ->
          (match l0 with
           | [] -> Stuck
           | b :: l1 ->
             (match l1 with
              | [] -> Stuck
              | s :: l2 ->
                (match l2 with
                 | [] ->
                   (match c with
                    | VStr x ->
                      (match slice_positions (length x) a b s with
                       | Some ps -> Ok ((VStr (picks x ps)), h)
                       | None ->
                         err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ
                           0))))))))))))))))))))))))))))))))))))))))))))))))))
                           (String ((Ascii (true, true, false, false, true,
                           true, true, false)), (String ((Ascii (false, false,
                           true, true, false, true, true, false)), (String
                           ((Ascii (true, false, false, true, false, true,
                           true, false)), (String ((Ascii (true, true, false,
                           false, false, true, true, false)), (String ((Ascii
                           (true, false, true, false, false, true, true,
                           false)), (String ((Ascii (false, false, false,
                           false, false, true, false, false)), (String ((Ascii
                           (true, true, false, false, true, true, true,
                           false)), (String ((Ascii (false, false, true,
                           false, true, true, true, false)), (String ((Ascii
                           (true, false, true, false, false, true, true,
                           false)), (String ((Ascii (false, false, false,
                           false, true, true, true, false)), (String ((Ascii
                           (false, false, false, false, false, true, false,
                           false)), (String ((Ascii (true, true, false, false,
                           false, true, true, false)), (String ((Ascii (true,
                           false, false, false, false, true, true, false)),
                           (String ((Ascii (false, true, true, true, false,
                           true, true, false)), (String ((Ascii (false, true,
                           true, true, false, true, true, false)), (String
                           ((Ascii (true, true, true, true, false, true, true,
                           false)), (String ((Ascii (false, false, true,
                           false, true, true, true, false)), (String ((Ascii
                           (false, false, false, false, false, true, false,
                           false)), (String ((Ascii (false, true, false,
                           false, false, true, true, false)), (String ((Ascii
                           (true, false, true, false, false, true, true,
                           false)), (String ((Ascii (false, false, false,
                           false, false, true, false, false)), (String ((Ascii
                           (false, true, false, true, true, true, true,
                           false)), (String ((Ascii (true, false, true, false,
                           false, true, true, false)), (String ((Ascii (false,
                           true, false, false, true, true, true, false)),
                           (String ((Ascii (true, true, true, true, false,
                           true, true, false)),
                           EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))
                           h)
                    | VTuple x ->
                      (match slice_positions (length x) a b s with
                       | Some ps -> Ok ((VTuple (picks x ps)), h)
                       | None ->
                         err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ
                           0))))))))))))))))))))))))))))))))))))))))))))))))))
                           (String ((Ascii (true, true, false, false, true,
                           true, true, false)), (String ((Ascii (false, false,
                           true, true, false, true, true, false)), (String
                           ((Ascii (true, false, false, true, false, true,
                           true, false)), (String ((Ascii (true, true, false,
                           false, false, true, true, false)), (String ((Ascii
                           (true, false, true, false, false, true, true,
                           false)), (String ((Ascii (false, false, false,
                           false, false, true, false, false)), (String ((Ascii
                           (true, true, false, false, true, true, true,
                           false)), (String ((Ascii (false, false, true,
                           false, true, true, true, false)), (String ((Ascii
                           (true, false, true, false, false, true, true,
                           false)), (String ((Ascii (false, false, false,
                           false, true, true, true, false)), (String ((Ascii
                           (false, false, false, false, false, true, false,
                           false)), (String ((Ascii (true, true, false, false,
                           false, true, true, false)), (String ((Ascii (true,
                           false, false, false, false, true, true, false)),
                           (String ((Ascii (false, true, true, true, false,
                           true, true, false)), (String ((Ascii (false, true,
                           true, true, false, true, true, false)), (String
                           ((Ascii (true, true, true, true, false, true, true,
                           false)), (String ((Ascii (false, false, true,
                           false, true, true, true, false)), (String ((Ascii
                           (false, false, false, false, false, true, false,
                           false)), (String ((Ascii (false, true, false,
                           false, false, true, true, false)), (String ((Ascii
                           (true, false, true, false, false, true, true,
                           false)), (String ((Ascii (false, false, false,
                           false, false, true, false, false)), (String ((Ascii
                           (false, true, false, true, true, true, true,
                           false)), (String ((Ascii (true, false, true, false,
                           false, true, true, false)), (String ((Ascii (false,
                           true, false, false, true, true, true, false)),
                           (String ((Ascii (true, true, true, true, false,
                           true, true, false)),
                           EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))
                           h)
                    | _ ->
                      (match list_obj h c with
                       | Some p0 ->
                         let (p1, xs) = p0 in
                         let (_, t) = p1 in
                         (match slice_positions (length xs) a b s with
                          | Some ps -> newv h ((OList t), (picks xs ps))
                          | None ->
                            err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ
                              0))))))))))))))))))))))))))))))))))))))))))))))))))
                              (String ((Ascii (true, true, false, false, true,
                              true, true, false)), (String ((Ascii (false,
                              false, true, true, false, true, true, false)),
                              (String ((Ascii (true, false, false, true,
                              false, true, true, false)), (String ((Ascii
                              (true, true, false, false, false, true, true,
                              false)), (String ((Ascii (true, false, true,
                              false, false, true, true, false)), (String
                              ((Ascii (false, false, false, false, false,
                              true, false, false)), (String ((Ascii (true,
                              true, false, false, true, true, true, false)),
                              (String ((Ascii (false, false, true, false,
                              true, true, true, false)), (String ((Ascii
                              (true, false, true, false, false, true, true,
                              false)), (String ((Ascii (false, false, false,
                              false, true, true, true, false)), (String
                              ((Ascii (false, false, false, false, false,
                              true, false, false)), (String ((Ascii (true,
                              true, false, false, false, true, true, false)),
                              (String ((Ascii (true, false, false, false,
                              false, true, true, false)), (String ((Ascii
                              (false, true, true, true, false, true, true,
                              false)), (String ((Ascii (false, true, true,
                              true, false, true, true, false)), (String
                              ((Ascii (true, true, true, true, false, true,
                              true, false)), (String ((Ascii (false, false,
                              true, false, true, true, true, false)), (String
                              ((Ascii (false, false, false, false, false,
                              true, false, false)), (String ((Ascii (false,
                              true, false, false, false, true, true, false)),
                              (String ((Ascii (true, false, true, false,
                              false, true, true, false)), (String ((Ascii
                              (false, false, false, false, false, true, false,
                              false)), (String ((Ascii (false, true, false,
                              true, true, true, true, false)), (String ((Ascii
                              (true, false, true, false, false, true, true,
                              false)), (String ((Ascii (false, true, false,
                              false, true, true, true, false)), (String
                              ((Ascii (true, true, true, true, false, true,
                              true, false)),
                              EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))
                              h)
                       | None -> not_subscriptable p h c))
                 | _ :: _ -> Stuck)))))
  | PSetSlice ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] -> Stuck
        | a :: l0 ->
          (match l0 with
           | [] -> Stuck
           | b :: l1 ->
             (match l1 with
              | [] -> Stuck
              | v :: l2 ->
                (match l2 with
                 | [] ->
                   (match list_obj h c with
                    | Some p0 ->
                      let (p1, xs) = p0 in
                      let (l3, t) = p1 in
                      (match items_of h v with
                       | Some ys ->
                         let n0 = Z.of_nat (length xs) in
                         let pos = fun v0 dflt ->
                           match as_int v0 with
                           | Some x ->
                             Z.to_nat
                               (Z.max Big_int_Z.zero_big_int
                                 (Z.min n0
                                   (if Z.ltb x Big_int_Z.zero_big_int
                                    then Z.add x n0
                                    else x)))
                           | None -> Z.to_nat dflt
                         in
                         let lo = pos a Big_int_Z.zero_big_int in
                         let hi = Nat.max lo (pos b n0) in
                         Ok (VNone,
                         (put h l3 ((OList t),
                           (app (firstn lo xs) (app ys (skipn hi xs))))))
                       | None ->
                         err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ
                           0)))))))))))))))))))))))))))))))))))))))))))))))))
                           (String ((Ascii (true, true, false, false, false,
                           true, true, false)), (String ((Ascii (true, false,
                           false, false, false, true, true, false)), (String
                           ((Ascii (false, true, true, true, false, true,
                           true, false)), (String ((Ascii (false, false,
                           false, false, false, true, false, false)), (String
                           ((Ascii (true, true, true, true, false, true, true,
                           false)), (String ((Ascii (false, true, true, true,
                           false, true, true, false)), (String ((Ascii (false,
                           false, true, true, false, true, true, false)),
                           (String ((Ascii (true, false, false, true, true,
                           true, true, false)), (String ((Ascii (false, false,
                           false, false, false, true, false, false)), (String
                           ((Ascii (true, false, false, false, false, true,
                           true, false)), (String ((Ascii (true, true, false,
                           false, true, true, true, false)), (String ((Ascii
                           (true, true, false, false, true, true, true,
                           false)), (String ((Ascii (true, false, false, true,
                           false, true, true, false)), (String ((Ascii (true,
                           true, true, false, false, true, true, false)),
                           (String ((Ascii (false, true, true, true, false,
                           true, true, false)), (String ((Ascii (false, false,
                           false, false, false, true, false, false)), (String
                           ((Ascii (true, false, false, false, false, true,
                           true, false)), (String ((Ascii (false, true, true,
                           true, false, true, true, false)), (String ((Ascii
                           (false, false, false, false, false, true, false,
                           false)), (String ((Ascii (true, false, false, true,
                           false, true, true, false)), (String ((Ascii (false,
                           false, true, false, true, true, true, false)),
                           (String ((Ascii (true, false, true, false, false,
                           true, true, false)), (String ((Ascii (false, true,
                           false, false, true, true, true, false)), (String
                           ((Ascii (true, false, false, false, false, true,
                           true, false)), (String ((Ascii (false, true, false,
                           false, false, true, true, false)), (String ((Ascii
                           (false, false, true, true, false, true, true,
                           false)), (String ((Ascii (true, false, true, false,
                           false, true, true, false)),
                           EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))
                           h)
                    | None ->
                      err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ
                        0)))))))))))))))))))))))))))))))))))))))))))))))))
                        (String ((Ascii (true, true, false, false, false,
                        true, true, false)), (String ((Ascii (true, false,
                        false, false, false, true, true, false)), (String
                        ((Ascii (false, true, true, true, false, true, true,
                        false)), (String ((Ascii (false, false, false, false,
                        false, true, false, false)), (String ((Ascii (true,
                        true, true, true, false, true, true, false)), (String
                        ((Ascii (false, true, true, true, false, true, true,
                        false)), (String ((Ascii (false, false, true, true,
                        false, true, true, false)), (String ((Ascii (true,
                        false, false, true, true, true, true, false)), (String
                        ((Ascii (false, false, false, false, false, true,
                        false, false)), (String ((Ascii (true, false, false,
                        false, false, true, true, false)), (String ((Ascii
                        (true, true, false, false, true, true, true, false)),
                        (String ((Ascii (true, true, false, false, true, true,
                        true, false)), (String ((Ascii (true, false, false,
                        true, false, true, true, false)), (String ((Ascii
                        (true, true, true, false, false, true, true, false)),
                        (String ((Ascii (false, true, true, true, false, true,
                        true, false)), (String ((Ascii (false, false, false,
                        false, false, true, false, false)), (String ((Ascii
                        (true, false, false, false, false, true, true,
                        false)), (String ((Ascii (false, true, true, true,
                        false, true, true, false)), (String ((Ascii (false,
                        false, false, false, false, true, false, false)),
                        (String ((Ascii (true, false, false, true, false,
                        true, true, false)), (String ((Ascii (false, false,
                        true, false, true, true, true, false)), (String
                        ((Ascii (true, false, true, false, false, true, true,
                        false)), (String ((Ascii (false, true, false, false,
                        true, true, true, false)), (String ((Ascii (true,
                        false, false, false, false, true, true, false)),
                        (String ((Ascii (false, true, false, false, false,
                        true, true, false)), (String ((Ascii (false, false,
                        true, true, false, true, true, false)), (String
                        ((Ascii (true, false, true, false, false, true, true,
                        false)),
                        EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))
                        h)
                 | _ :: _ -> Stuck)))))
  | PDelSlice ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] -> Stuck
        | a :: l0 ->
          (match l0 with
           | [] -> Stuck
           | b :: l1 ->
             (match l1 with
              | [] -> Stuck
              | s :: l2 ->
                (match l2 with
                 | [] ->
                   (match list_obj h c with
                    | Some p0 ->
                      let (p1, xs) = p0 in
                      let (l3, t) = p1 in
                      (match slice_positions (length xs) a b s with
                       | Some ps ->
                         Ok (VNone,
                           (put h l3 ((OList t),
                             (flat_map (fun ix ->
                               if existsb ((=) (fst ix)) ps
                               then []
                               else (snd ix) :: [])
                               (combine (seq 0 (length xs)) xs)))))
                       | None ->
                         err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ
                           0))))))))))))))))))))))))))))))))))))))))))))))))))
                           (String ((Ascii (true, true, false, false, true,
                           true, true, false)), (String ((Ascii (false, false,
                           true, true, false, true, true, false)), (String
                           ((Ascii (true, false, false, true, false, true,
                           true, false)), (String ((Ascii (true, true, false,
                           false, false, true, true, false)), (String ((Ascii
                           (true, false, true, false, false, true, true,
                           false)), (String ((Ascii (false, false, false,
                           false, false, true, false, false)), (String ((Ascii
                           (true, true, false, false, true, true, true,
                           false)), (String ((Ascii (false, false, true,
                           false, true, true, true, false)), (String ((Ascii
                           (true, false, true, false, false, true, true,
                           false)), (String ((Ascii (false, false, false,
                           false, true, true, true, false)), (String ((Ascii
                           (false, false, false, false, false, true, false,
                           false)), (String ((Ascii (true, true, false, false,
                           false, true, true, false)), (String ((Ascii (true,
                           false, false, false, false, true, true, false)),
                           (String ((Ascii (false, true, true, true, false,
                           true, true, false)), (String ((Ascii (false, true,
                           true, true, false, true, true, false)), (String
                           ((Ascii (true, true, true, true, false, true, true,
                           false)), (String ((Ascii (false, false, true,
                           false, true, true, true, false)), (String ((Ascii
                           (false, false, false, false, false, true, false,
                           false)), (String ((Ascii (false, true, false,
                           false, false, true, true, false)), (String ((Ascii
                           (true, false, true, false, false, true, true,
                           false)), (String ((Ascii (false, false, false,
                           false, false, true, false, false)), (String ((Ascii
                           (false, true, false, true, true, true, true,
                           false)), (String ((Ascii (true, false, true, false,
                           false, true, true, false)), (String ((Ascii (false,
                           true, false, false, true, true, true, false)),
                           (String ((Ascii (true, true, true, true, false,
                           true, true, false)),
                           EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))
                           h)
                    | None -> no_assign p h c)
                 | _ :: _ -> Stuck)))))
  | PBin op0 ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | b :: l0 ->
          (match l0 with
           | [] -> bin_op p h op0 a b
           | _ :: _ -> Stuck)))
  | PTrueDiv ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | b :: l0 ->
          (match l0 with
           | [] ->
             (match tofl p a with
              | Some x ->
                (match tofl p b with
                 | Some y ->
                   if eqb0 y fzero
                   then err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ 0)))))))))) (String ((Ascii (false,
                          false, true, false, false, true, true, false)),
                          (String ((Ascii (true, false, false, true, false,
                          true, true, false)), (String ((Ascii (false, true,
                          true, false, true, true, true, false)), (String
                          ((Ascii (true, false, false, true, false, true,
                          true, false)), (String ((Ascii (true, true, false,
                          false, true, true, true, false)), (String ((Ascii
                          (true, false, false, true, false, true, true,
                          false)), (String ((Ascii (true, true, true, true,
                          false, true, true, false)), (String ((Ascii (false,
                          true, true, true, false, true, true, false)),
                          (String ((Ascii (false, false, false, false, false,
                          true, false, false)), (String ((Ascii (false, true,
                          false, false, false, true, true, false)), (String
                          ((Ascii (true, false, false, true, true, true, true,
                          false)), (String ((Ascii (false, false, false,
                          false, false, true, false, false)), (String ((Ascii
                          (false, true, false, true, true, true, true,
                          false)), (String ((Ascii (true, false, true, false,
                          false, true, true, false)), (String ((Ascii (false,
                          true, false, false, true, true, true, false)),
                          (String ((Ascii (true, true, true, true, false,
                          true, true, false)),
                          EmptyString)))))))))))))))))))))))))))))))) h
                   else Ok ((VFloat (div0 x y)), h)
                 | None -> unsupported p h a b)
              | None -> unsupported p h a b)
           | _ :: _ -> Stuck)))
  | PCmp op0 ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | b :: l0 ->
          (match l0 with
           | [] -> with_h (cmp_vals p h op0 a b) h (fun x -> VBool x)
           | _ :: _ -> Stuck)))
  | PNeg ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match a with
           | VFloat f -> Ok ((VFloat (opp0 f)), h)
           | _ ->
             (match as_int a with
              | Some n0 -> Ok ((VInt (Z.opp n0)), h)
              | None ->
                errm (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  0)))))))))))))))))))))))))))))))))))))))))))))))))
                  (app
                    (msg (String ((Ascii (false, true, false, false, false,
                      true, true, false)), (String ((Ascii (true, false,
                      false, false, false, true, true, false)), (String
                      ((Ascii (false, false, true, false, false, true, true,
                      false)), (String ((Ascii (false, false, false, false,
                      false, true, false, false)), (String ((Ascii (true,
                      true, true, true, false, true, true, false)), (String
                      ((Ascii (false, false, false, false, true, true, true,
                      false)), (String ((Ascii (true, false, true, false,
                      false, true, true, false)), (String ((Ascii (false,
                      true, false, false, true, true, true, false)), (String
                      ((Ascii (true, false, false, false, false, true, true,
                      false)), (String ((Ascii (false, true, true, true,
                      false, true, true, false)), (String ((Ascii (false,
                      false, true, false, false, true, true, false)), (String
                      ((Ascii (false, false, false, false, false, true, false,
                      false)), (String ((Ascii (false, false, true, false,
                      true, true, true, false)), (String ((Ascii (true, false,
                      false, true, true, true, true, false)), (String ((Ascii
                      (false, false, false, false, true, true, true, false)),
                      (String ((Ascii (true, false, true, false, false, true,
                      true, false)), (String ((Ascii (false, false, false,
                      false, false, true, false, false)), (String ((Ascii
                      (false, true, true, false, false, true, true, false)),
                      (String ((Ascii (true, true, true, true, false, true,
                      true, false)), (String ((Ascii (false, true, false,
                      false, true, true, true, false)), (String ((Ascii
                      (false, false, false, false, false, true, false,
                      false)), (String ((Ascii (true, false, true, false,
                      true, true, true, false)), (String ((Ascii (false, true,
                      true, true, false, true, true, false)), (String ((Ascii
                      (true, false, false, false, false, true, true, false)),
                      (String ((Ascii (false, true, false, false, true, true,
                      true, false)), (String ((Ascii (true, false, false,
                      true, true, true, true, false)), (String ((Ascii (false,
                      false, false, false, false, true, false, false)),
                      (String ((Ascii (true, false, true, true, false, true,
                      false, false)), (String ((Ascii (false, true, false,
                      true, true, true, false, false)), (String ((Ascii
                      (false, false, false, false, false, true, false,
                      false)), (String ((Ascii (true, true, true, false,
                      false, true, false, false)),
                      EmptyString)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                    (app (type_name p h a)
                      (msg (String ((Ascii (true, true, true, false, false,
                        true, false, false)), EmptyString)))))
                  h))
        | _ :: _ -> Stuck))
  | PNot ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Ok ((VBool (negb (truth h a))), h)
        | _ :: _ -> Stuck))
  | PInvert ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match as_int a with
           | Some n0 -> Ok ((VInt (Z.lnot n0)), h)
           | None ->
             errm (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               0)))))))))))))))))))))))))))))))))))))))))))))))))
               (app
                 (msg (String ((Ascii (false, true, false, false, false, true,
                   true, false)), (String ((Ascii (true, false, false, false,
                   false, true, true, false)), (String ((Ascii (false, false,
                   true, false, false, true, true, false)), (String ((Ascii
                   (false, false, false, false, false, true, false, false)),
                   (String ((Ascii (true, true, true, true, false, true, true,
                   false)), (String ((Ascii (false, false, false, false, true,
                   true, true, false)), (String ((Ascii (true, false, true,
                   false, false, true, true, false)), (String ((Ascii (false,
                   true, false, false, true, true, true, false)), (String
                   ((Ascii (true, false, false, false, false, true, true,
                   false)), (String ((Ascii (false, true, true, true, false,
                   true, true, false)), (String ((Ascii (false, false, true,
                   false, false, true, true, false)), (String ((Ascii (false,
                   false, false, false, false, true, false, false)), (String
                   ((Ascii (false, false, true, false, true, true, true,
                   false)), (String ((Ascii (true, false, false, true, true,
                   true, true, false)), (String ((Ascii (false, false, false,
                   false, true, true, true, false)), (String ((Ascii (true,
                   false, true, false, false, true, true, false)), (String
                   ((Ascii (false, false, false, false, false, true, false,
                   false)), (String ((Ascii (false, true, true, false, false,
                   true, true, false)), (String ((Ascii (true, true, true,
                   true, false, true, true, false)), (String ((Ascii (false,
                   true, false, false, true, true, true, false)), (String
                   ((Ascii (false, false, false, false, false, true, false,
                   false)), (String ((Ascii (true, false, true, false, true,
                   true, true, false)), (String ((Ascii (false, true, true,
                   true, false, true, true, false)), (String ((Ascii (true,
                   false, false, false, false, true, true, false)), (String
                   ((Ascii (false, true, false, false, true, true, true,
                   false)), (String ((Ascii (true, false, false, true, true,
                   true, true, false)), (String ((Ascii (false, false, false,
                   false, false, true, false, false)), (String ((Ascii (false,
                   true, true, true, true, true, true, false)), (String
                   ((Ascii (false, true, false, true, true, true, false,
                   false)), (String ((Ascii (false, false, false, false,
                   false, true, false, false)), (String ((Ascii (true, true,
                   true, false, false, true, false, false)),
                   EmptyString)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                 (app (type_name p h a)
                   (msg (String ((Ascii (true, true, true, false, false, true,
                     false, false)), EmptyString)))))
               h)
        | _ :: _ -> Stuck))
  | PIs ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | b :: l0 ->
          (match l0 with
           | [] ->
             Ok ((VBool
               (match a with
                | VInt x -> (match b with
                             | VInt y -> Z.eqb x y
                             | _ -> false)
                | VBool x -> (match b with
                              | VBool y -> eqb x y
                              | _ -> false)
                | VNone -> (match b with
                            | VNone -> true
                            | _ -> false)
                | VStr x -> (match b with
                             | VStr y -> str_eqb x y
                             | _ -> false)
                | VRef l1 -> (match b with
                              | VRef m -> (=) l1 m
                              | _ -> false)
                | VFun (f, _) ->
                  (match b with
                   | VFun (g, _) -> (=) f g
                   | _ -> false)
                | _ -> false)),
               h)
           | _ :: _ -> Stuck)))
  | PToFloat ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match tofl p a with
           | Some f -> Ok ((VFloat f), h)
           | None -> Stuck)
        | _ :: _ -> Stuck))
  | PIntOf ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match a with
        | VStr s ->
          (match l with
           | [] ->
             (match a with
              | VStr s0 ->
                (match parse_int s0
                         ((fun p -> Big_int_Z.shift_left_big_int p 1)
                         ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                         ((fun p -> Big_int_Z.shift_left_big_int p 1)
                         Big_int_Z.unit_big_int))) with
                 | Some n0 -> Ok ((VInt n0), h)
                 | None ->
                   int_error p s0 ((fun p -> Big_int_Z.shift_left_big_int p 1)
                     ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                     ((fun p -> Big_int_Z.shift_left_big_int p 1)
                     Big_int_Z.unit_big_int))) h)
              | VFloat f ->
                (match p.rt.float_trunc f with
                 | Some n0 -> Ok ((VInt n0), h)
                 | None ->
                   if eqb0 f f
                   then err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          0))))))))) (String ((Ascii (true, true, false,
                          false, false, true, true, false)), (String ((Ascii
                          (true, false, false, false, false, true, true,
                          false)), (String ((Ascii (false, true, true, true,
                          false, true, true, false)), (String ((Ascii (false,
                          true, true, true, false, true, true, false)),
                          (String ((Ascii (true, true, true, true, false,
                          true, true, false)), (String ((Ascii (false, false,
                          true, false, true, true, true, false)), (String
                          ((Ascii (false, false, false, false, false, true,
                          false, false)), (String ((Ascii (true, true, false,
                          false, false, true, true, false)), (String ((Ascii
                          (true, true, true, true, false, true, true, false)),
                          (String ((Ascii (false, true, true, true, false,
                          true, true, false)), (String ((Ascii (false, true,
                          true, false, true, true, true, false)), (String
                          ((Ascii (true, false, true, false, false, true,
                          true, false)), (String ((Ascii (false, true, false,
                          false, true, true, true, false)), (String ((Ascii
                          (false, false, true, false, true, true, true,
                          false)), (String ((Ascii (false, false, false,
                          false, false, true, false, false)), (String ((Ascii
                          (false, true, true, false, false, true, true,
                          false)), (String ((Ascii (false, false, true, true,
                          false, true, true, false)), (String ((Ascii (true,
                          true, true, true, false, true, true, false)),
                          (String ((Ascii (true, false, false, false, false,
                          true, true, false)), (String ((Ascii (false, false,
                          true, false, true, true, true, false)), (String
                          ((Ascii (false, false, false, false, false, true,
                          false, false)), (String ((Ascii (true, false, false,
                          true, false, true, true, false)), (String ((Ascii
                          (false, true, true, true, false, true, true,
                          false)), (String ((Ascii (false, true, true, false,
                          false, true, true, false)), (String ((Ascii (true,
                          false, false, true, false, true, true, false)),
                          (String ((Ascii (false, true, true, true, false,
                          true, true, false)), (String ((Ascii (true, false,
                          false, true, false, true, true, false)), (String
                          ((Ascii (false, false, true, false, true, true,
                          true, false)), (String ((Ascii (true, false, false,
                          true, true, true, true, false)), (String ((Ascii
                          (false, false, false, false, false, true, false,
                          false)), (String ((Ascii (false, false, true, false,
                          true, true, true, false)), (String ((Ascii (true,
                          true, true, true, false, true, true, false)),
                          (String ((Ascii (false, false, false, false, false,
                          true, false, false)), (String ((Ascii (true, false,
                          false, true, false, true, true, false)), (String
                          ((Ascii (false, true, true, true, false, true, true,
                          false)), (String ((Ascii (false, false, true, false,
                          true, true, true, false)), (String ((Ascii (true,
                          false, true, false, false, true, true, false)),
                          (String ((Ascii (true, true, true, false, false,
                          true, true, false)), (String ((Ascii (true, false,
                          true, false, false, true, true, false)), (String
                          ((Ascii (false, true, false, false, true, true,
                          true, false)),
                          EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                          h
                   else err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ
                          0))))))))))))))))))))))))))))))))))))))))))))))))))
                          (String ((Ascii (true, true, false, false, false,
                          true, true, false)), (String ((Ascii (true, false,
                          false, false, false, true, true, false)), (String
                          ((Ascii (false, true, true, true, false, true, true,
                          false)), (String ((Ascii (false, true, true, true,
                          false, true, true, false)), (String ((Ascii (true,
                          true, true, true, false, true, true, false)),
                          (String ((Ascii (false, false, true, false, true,
                          true, true, false)), (String ((Ascii (false, false,
                          false, false, false, true, false, false)), (String
                          ((Ascii (true, true, false, false, false, true,
                          true, false)), (String ((Ascii (true, true, true,
                          true, false, true, true, false)), (String ((Ascii
                          (false, true, true, true, false, true, true,
                          false)), (String ((Ascii (false, true, true, false,
                          true, true, true, false)), (String ((Ascii (true,
                          false, true, false, false, true, true, false)),
                          (String ((Ascii (false, true, false, false, true,
                          true, true, false)), (String ((Ascii (false, false,
                          true, false, true, true, true, false)), (String
                          ((Ascii (false, false, false, false, false, true,
                          false, false)), (String ((Ascii (false, true, true,
                          false, false, true, true, false)), (String ((Ascii
                          (false, false, true, true, false, true, true,
                          false)), (String ((Ascii (true, true, true, true,
                          false, true, true, false)), (String ((Ascii (true,
                          false, false, false, false, true, true, false)),
                          (String ((Ascii (false, false, true, false, true,
                          true, true, false)), (String ((Ascii (false, false,
                          false, false, false, true, false, false)), (String
                          ((Ascii (false, true, true, true, false, false,
                          true, false)), (String ((Ascii (true, false, false,
                          false, false, true, true, false)), (String ((Ascii
                          (false, true, true, true, false, false, true,
                          false)), (String ((Ascii (false, false, false,
                          false, false, true, false, false)), (String ((Ascii
                          (false, false, true, false, true, true, true,
                          false)), (String ((Ascii (true, true, true, true,
                          false, true, true, false)), (String ((Ascii (false,
                          false, false, false, false, true, false, false)),
                          (String ((Ascii (true, false, false, true, false,
                          true, true, false)), (String ((Ascii (false, true,
                          true, true, false, true, true, false)), (String
                          ((Ascii (false, false, true, false, true, true,
                          true, false)), (String ((Ascii (true, false, true,
                          false, false, true, true, false)), (String ((Ascii
                          (true, true, true, false, false, true, true,
                          false)), (String ((Ascii (true, false, true, false,
                          false, true, true, false)), (String ((Ascii (false,
                          true, false, false, true, true, true, false)),
                          EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                          h)
              | _ ->
                (match as_int a with
                 | Some n0 -> Ok ((VInt n0), h)
                 | None -> Stuck))
           | b :: l0 ->
             (match l0 with
              | [] ->
                (match as_int b with
                 | Some base ->
                   (match parse_int s base with
                    | Some n0 -> Ok ((VInt n0), h)
                    | None -> int_error p s base h)
                 | None -> Stuck)
              | _ :: _ -> Stuck))
        | VRef _ ->
          (match l with
           | [] ->
             (match a with
              | VStr s ->
                (match parse_int s
                         ((fun p -> Big_int_Z.shift_left_big_int p 1)
                         ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                         ((fun p -> Big_int_Z.shift_left_big_int p 1)
                         Big_int_Z.unit_big_int))) with
                 | Some n0 -> Ok ((VInt n0), h)
                 | None ->
                   int_error p s ((fun p -> Big_int_Z.shift_left_big_int p 1)
                     ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                     ((fun p -> Big_int_Z.shift_left_big_int p 1)
                     Big_int_Z.unit_big_int))) h)
              | VFloat f ->
                (match p.rt.float_trunc f with
                 | Some n0 -> Ok ((VInt n0), h)
                 | None ->
                   if eqb0 f f
                   then err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          0))))))))) (String ((Ascii (true, true, false,
                          false, false, true, true, false)), (String ((Ascii
                          (true, false, false, false, false, true, true,
                          false)), (String ((Ascii (false, true, true, true,
                          false, true, true, false)), (String ((Ascii (false,
                          true, true, true, false, true, true, false)),
                          (String ((Ascii (true, true, true, true, false,
                          true, true, false)), (String ((Ascii (false, false,
                          true, false, true, true, true, false)), (String
                          ((Ascii (false, false, false, false, false, true,
                          false, false)), (String ((Ascii (true, true, false,
                          false, false, true, true, false)), (String ((Ascii
                          (true, true, true, true, false, true, true, false)),
                          (String ((Ascii (false, true, true, true, false,
                          true, true, false)), (String ((Ascii (false, true,
                          true, false, true, true, true, false)), (String
                          ((Ascii (true, false, true, false, false, true,
                          true, false)), (String ((Ascii (false, true, false,
                          false, true, true, true, false)), (String ((Ascii
                          (false, false, true, false, true, true, true,
                          false)), (String ((Ascii (false, false, false,
                          false, false, true, false, false)), (String ((Ascii
                          (false, true, true, false, false, true, true,
                          false)), (String ((Ascii (false, false, true, true,
                          false, true, true, false)), (String ((Ascii (true,
                          true, true, true, false, true, true, false)),
                          (String ((Ascii (true, false, false, false, false,
                          true, true, false)), (String ((Ascii (false, false,
                          true, false, true, true, true, false)), (String
                          ((Ascii (false, false, false, false, false, true,
                          false, false)), (String ((Ascii (true, false, false,
                          true, false, true, true, false)), (String ((Ascii
                          (false, true, true, true, false, true, true,
                          false)), (String ((Ascii (false, true, true, false,
                          false, true, true, false)), (String ((Ascii (true,
                          false, false, true, false, true, true, false)),
                          (String ((Ascii (false, true, true, true, false,
                          true, true, false)), (String ((Ascii (true, false,
                          false, true, false, true, true, false)), (String
                          ((Ascii (false, false, true, false, true, true,
                          true, false)), (String ((Ascii (true, false, false,
                          true, true, true, true, false)), (String ((Ascii
                          (false, false, false, false, false, true, false,
                          false)), (String ((Ascii (false, false, true, false,
                          true, true, true, false)), (String ((Ascii (true,
                          true, true, true, false, true, true, false)),
                          (String ((Ascii (false, false, false, false, false,
                          true, false, false)), (String ((Ascii (true, false,
                          false, true, false, true, true, false)), (String
                          ((Ascii (false, true, true, true, false, true, true,
                          false)), (String ((Ascii (false, false, true, false,
                          true, true, true, false)), (String ((Ascii (true,
                          false, true, false, false, true, true, false)),
                          (String ((Ascii (true, true, true, false, false,
                          true, true, false)), (String ((Ascii (true, false,
                          true, false, false, true, true, false)), (String
                          ((Ascii (false, true, false, false, true, true,
                          true, false)),
                          EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                          h
                   else err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ
                          0))))))))))))))))))))))))))))))))))))))))))))))))))
                          (String ((Ascii (true, true, false, false, false,
                          true, true, false)), (String ((Ascii (true, false,
                          false, false, false, true, true, false)), (String
                          ((Ascii (false, true, true, true, false, true, true,
                          false)), (String ((Ascii (false, true, true, true,
                          false, true, true, false)), (String ((Ascii (true,
                          true, true, true, false, true, true, false)),
                          (String ((Ascii (false, false, true, false, true,
                          true, true, false)), (String ((Ascii (false, false,
                          false, false, false, true, false, false)), (String
                          ((Ascii (true, true, false, false, false, true,
                          true, false)), (String ((Ascii (true, true, true,
                          true, false, true, true, false)), (String ((Ascii
                          (false, true, true, true, false, true, true,
                          false)), (String ((Ascii (false, true, true, false,
                          true, true, true, false)), (String ((Ascii (true,
                          false, true, false, false, true, true, false)),
                          (String ((Ascii (false, true, false, false, true,
                          true, true, false)), (String ((Ascii (false, false,
                          true, false, true, true, true, false)), (String
                          ((Ascii (false, false, false, false, false, true,
                          false, false)), (String ((Ascii (false, true, true,
                          false, false, true, true, false)), (String ((Ascii
                          (false, false, true, true, false, true, true,
                          false)), (String ((Ascii (true, true, true, true,
                          false, true, true, false)), (String ((Ascii (true,
                          false, false, false, false, true, true, false)),
                          (String ((Ascii (false, false, true, false, true,
                          true, true, false)), (String ((Ascii (false, false,
                          false, false, false, true, false, false)), (String
                          ((Ascii (false, true, true, true, false, false,
                          true, false)), (String ((Ascii (true, false, false,
                          false, false, true, true, false)), (String ((Ascii
                          (false, true, true, true, false, false, true,
                          false)), (String ((Ascii (false, false, false,
                          false, false, true, false, false)), (String ((Ascii
                          (false, false, true, false, true, true, true,
                          false)), (String ((Ascii (true, true, true, true,
                          false, true, true, false)), (String ((Ascii (false,
                          false, false, false, false, true, false, false)),
                          (String ((Ascii (true, false, false, true, false,
                          true, true, false)), (String ((Ascii (false, true,
                          true, true, false, true, true, false)), (String
                          ((Ascii (false, false, true, false, true, true,
                          true, false)), (String ((Ascii (true, false, true,
                          false, false, true, true, false)), (String ((Ascii
                          (true, true, true, false, false, true, true,
                          false)), (String ((Ascii (true, false, true, false,
                          false, true, true, false)), (String ((Ascii (false,
                          true, false, false, true, true, true, false)),
                          EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                          h)
              | _ ->
                (match as_int a with
                 | Some n0 -> Ok ((VInt n0), h)
                 | None -> Stuck))
           | _ :: _ -> Stuck)
        | _ ->
          (match l with
           | [] ->
             (match a with
              | VStr s ->
                (match parse_int s
                         ((fun p -> Big_int_Z.shift_left_big_int p 1)
                         ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                         ((fun p -> Big_int_Z.shift_left_big_int p 1)
                         Big_int_Z.unit_big_int))) with
                 | Some n0 -> Ok ((VInt n0), h)
                 | None ->
                   int_error p s ((fun p -> Big_int_Z.shift_left_big_int p 1)
                     ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                     ((fun p -> Big_int_Z.shift_left_big_int p 1)
                     Big_int_Z.unit_big_int))) h)
              | VFloat f ->
                (match p.rt.float_trunc f with
                 | Some n0 -> Ok ((VInt n0), h)
                 | None ->
                   if eqb0 f f
                   then err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          0))))))))) (String ((Ascii (true, true, false,
                          false, false, true, true, false)), (String ((Ascii
                          (true, false, false, false, false, true, true,
                          false)), (String ((Ascii (false, true, true, true,
                          false, true, true, false)), (String ((Ascii (false,
                          true, true, true, false, true, true, false)),
                          (String ((Ascii (true, true, true, true, false,
                          true, true, false)), (String ((Ascii (false, false,
                          true, false, true, true, true, false)), (String
                          ((Ascii (false, false, false, false, false, true,
                          false, false)), (String ((Ascii (true, true, false,
                          false, false, true, true, false)), (String ((Ascii
                          (true, true, true, true, false, true, true, false)),
                          (String ((Ascii (false, true, true, true, false,
                          true, true, false)), (String ((Ascii (false, true,
                          true, false, true, true, true, false)), (String
                          ((Ascii (true, false, true, false, false, true,
                          true, false)), (String ((Ascii (false, true, false,
                          false, true, true, true, false)), (String ((Ascii
                          (false, false, true, false, true, true, true,
                          false)), (String ((Ascii (false, false, false,
                          false, false, true, false, false)), (String ((Ascii
                          (false, true, true, false, false, true, true,
                          false)), (String ((Ascii (false, false, true, true,
                          false, true, true, false)), (String ((Ascii (true,
                          true, true, true, false, true, true, false)),
                          (String ((Ascii (true, false, false, false, false,
                          true, true, false)), (String ((Ascii (false, false,
                          true, false, true, true, true, false)), (String
                          ((Ascii (false, false, false, false, false, true,
                          false, false)), (String ((Ascii (true, false, false,
                          true, false, true, true, false)), (String ((Ascii
                          (false, true, true, true, false, true, true,
                          false)), (String ((Ascii (false, true, true, false,
                          false, true, true, false)), (String ((Ascii (true,
                          false, false, true, false, true, true, false)),
                          (String ((Ascii (false, true, true, true, false,
                          true, true, false)), (String ((Ascii (true, false,
                          false, true, false, true, true, false)), (String
                          ((Ascii (false, false, true, false, true, true,
                          true, false)), (String ((Ascii (true, false, false,
                          true, true, true, true, false)), (String ((Ascii
                          (false, false, false, false, false, true, false,
                          false)), (String ((Ascii (false, false, true, false,
                          true, true, true, false)), (String ((Ascii (true,
                          true, true, true, false, true, true, false)),
                          (String ((Ascii (false, false, false, false, false,
                          true, false, false)), (String ((Ascii (true, false,
                          false, true, false, true, true, false)), (String
                          ((Ascii (false, true, true, true, false, true, true,
                          false)), (String ((Ascii (false, false, true, false,
                          true, true, true, false)), (String ((Ascii (true,
                          false, true, false, false, true, true, false)),
                          (String ((Ascii (true, true, true, false, false,
                          true, true, false)), (String ((Ascii (true, false,
                          true, false, false, true, true, false)), (String
                          ((Ascii (false, true, false, false, true, true,
                          true, false)),
                          EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                          h
                   else err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                          (Stdlib.Int.succ (Stdlib.Int.succ
                          0))))))))))))))))))))))))))))))))))))))))))))))))))
                          (String ((Ascii (true, true, false, false, false,
                          true, true, false)), (String ((Ascii (true, false,
                          false, false, false, true, true, false)), (String
                          ((Ascii (false, true, true, true, false, true, true,
                          false)), (String ((Ascii (false, true, true, true,
                          false, true, true, false)), (String ((Ascii (true,
                          true, true, true, false, true, true, false)),
                          (String ((Ascii (false, false, true, false, true,
                          true, true, false)), (String ((Ascii (false, false,
                          false, false, false, true, false, false)), (String
                          ((Ascii (true, true, false, false, false, true,
                          true, false)), (String ((Ascii (true, true, true,
                          true, false, true, true, false)), (String ((Ascii
                          (false, true, true, true, false, true, true,
                          false)), (String ((Ascii (false, true, true, false,
                          true, true, true, false)), (String ((Ascii (true,
                          false, true, false, false, true, true, false)),
                          (String ((Ascii (false, true, false, false, true,
                          true, true, false)), (String ((Ascii (false, false,
                          true, false, true, true, true, false)), (String
                          ((Ascii (false, false, false, false, false, true,
                          false, false)), (String ((Ascii (false, true, true,
                          false, false, true, true, false)), (String ((Ascii
                          (false, false, true, true, false, true, true,
                          false)), (String ((Ascii (true, true, true, true,
                          false, true, true, false)), (String ((Ascii (true,
                          false, false, false, false, true, true, false)),
                          (String ((Ascii (false, false, true, false, true,
                          true, true, false)), (String ((Ascii (false, false,
                          false, false, false, true, false, false)), (String
                          ((Ascii (false, true, true, true, false, false,
                          true, false)), (String ((Ascii (true, false, false,
                          false, false, true, true, false)), (String ((Ascii
                          (false, true, true, true, false, false, true,
                          false)), (String ((Ascii (false, false, false,
                          false, false, true, false, false)), (String ((Ascii
                          (false, false, true, false, true, true, true,
                          false)), (String ((Ascii (true, true, true, true,
                          false, true, true, false)), (String ((Ascii (false,
                          false, false, false, false, true, false, false)),
                          (String ((Ascii (true, false, false, true, false,
                          true, true, false)), (String ((Ascii (false, true,
                          true, true, false, true, true, false)), (String
                          ((Ascii (false, false, true, false, true, true,
                          true, false)), (String ((Ascii (true, false, true,
                          false, false, true, true, false)), (String ((Ascii
                          (true, true, true, false, false, true, true,
                          false)), (String ((Ascii (true, false, true, false,
                          false, true, true, false)), (String ((Ascii (false,
                          true, false, false, true, true, true, false)),
                          EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                          h)
              | _ ->
                (match as_int a with
                 | Some n0 -> Ok ((VInt n0), h)
                 | None -> Stuck))
           | _ :: _ -> Stuck)))
  | PFloatOf ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match a with
           | VStr s ->
             (match p.rt.float_parse s with
              | Some f -> Ok ((VFloat f), h)
              | None ->
                errm (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ
                  0))))))))))))))))))))))))))))))))))))))))))))))))))
                  (app
                    (msg (String ((Ascii (true, true, false, false, false,
                      true, true, false)), (String ((Ascii (true, true, true,
                      true, false, true, true, false)), (String ((Ascii (true,
                      false, true, false, true, true, true, false)), (String
                      ((Ascii (false, false, true, true, false, true, true,
                      false)), (String ((Ascii (false, false, true, false,
                      false, true, true, false)), (String ((Ascii (false,
                      false, false, false, false, true, false, false)),
                      (String ((Ascii (false, true, true, true, false, true,
                      true, false)), (String ((Ascii (true, true, true, true,
                      false, true, true, false)), (String ((Ascii (false,
                      false, true, false, true, true, true, false)), (String
                      ((Ascii (false, false, false, false, false, true, false,
                      false)), (String ((Ascii (true, true, false, false,
                      false, true, true, false)), (String ((Ascii (true, true,
                      true, true, false, true, true, false)), (String ((Ascii
                      (false, true, true, true, false, true, true, false)),
                      (String ((Ascii (false, true, true, false, true, true,
                      true, false)), (String ((Ascii (true, false, true,
                      false, false, true, true, false)), (String ((Ascii
                      (false, true, false, false, true, true, true, false)),
                      (String ((Ascii (false, false, true, false, true, true,
                      true, false)), (String ((Ascii (false, false, false,
                      false, false, true, false, false)), (String ((Ascii
                      (true, true, false, false, true, true, true, false)),
                      (String ((Ascii (false, false, true, false, true, true,
                      true, false)), (String ((Ascii (false, true, false,
                      false, true, true, true, false)), (String ((Ascii (true,
                      false, false, true, false, true, true, false)), (String
                      ((Ascii (false, true, true, true, false, true, true,
                      false)), (String ((Ascii (true, true, true, false,
                      false, true, true, false)), (String ((Ascii (false,
                      false, false, false, false, true, false, false)),
                      (String ((Ascii (false, false, true, false, true, true,
                      true, false)), (String ((Ascii (true, true, true, true,
                      false, true, true, false)), (String ((Ascii (false,
                      false, false, false, false, true, false, false)),
                      (String ((Ascii (false, true, true, false, false, true,
                      true, false)), (String ((Ascii (false, false, true,
                      true, false, true, true, false)), (String ((Ascii (true,
                      true, true, true, false, true, true, false)), (String
                      ((Ascii (true, false, false, false, false, true, true,
                      false)), (String ((Ascii (false, false, true, false,
                      true, true, true, false)), (String ((Ascii (false, true,
                      false, true, true, true, false, false)), (String ((Ascii
                      (false, false, false, false, false, true, false,
                      false)),
                      EmptyString)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                    (str_repr p s))
                  h)
           | _ ->
             (match tofl p a with
              | Some f -> Ok ((VFloat f), h)
              | None -> Stuck))
        | _ :: _ -> Stuck))
  | PChr ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match as_int a with
           | Some n0 ->
             if (&&) (Z.leb Big_int_Z.zero_big_int n0)
                  (Z.ltb n0 ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                    Big_int_Z.unit_big_int)))))))))))))))))))))
             then Ok ((VStr ((Z.to_nat n0) :: [])), h)
             else err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                    (Stdlib.Int.succ
                    0))))))))))))))))))))))))))))))))))))))))))))))))))
                    (String ((Ascii (true, true, false, false, false, true,
                    true, false)), (String ((Ascii (false, false, false, true,
                    false, true, true, false)), (String ((Ascii (false, true,
                    false, false, true, true, true, false)), (String ((Ascii
                    (false, false, false, true, false, true, false, false)),
                    (String ((Ascii (true, false, false, true, false, true,
                    false, false)), (String ((Ascii (false, false, false,
                    false, false, true, false, false)), (String ((Ascii (true,
                    false, false, false, false, true, true, false)), (String
                    ((Ascii (false, true, false, false, true, true, true,
                    false)), (String ((Ascii (true, true, true, false, false,
                    true, true, false)), (String ((Ascii (false, false, false,
                    false, false, true, false, false)), (String ((Ascii
                    (false, true, true, true, false, true, true, false)),
                    (String ((Ascii (true, true, true, true, false, true,
                    true, false)), (String ((Ascii (false, false, true, false,
                    true, true, true, false)), (String ((Ascii (false, false,
                    false, false, false, true, false, false)), (String ((Ascii
                    (true, false, false, true, false, true, true, false)),
                    (String ((Ascii (false, true, true, true, false, true,
                    true, false)), (String ((Ascii (false, false, false,
                    false, false, true, false, false)), (String ((Ascii
                    (false, true, false, false, true, true, true, false)),
                    (String ((Ascii (true, false, false, false, false, true,
                    true, false)), (String ((Ascii (false, true, true, true,
                    false, true, true, false)), (String ((Ascii (true, true,
                    true, false, false, true, true, false)), (String ((Ascii
                    (true, false, true, false, false, true, true, false)),
                    (String ((Ascii (false, false, false, true, false, true,
                    false, false)), (String ((Ascii (false, false, false,
                    false, true, true, false, false)), (String ((Ascii (false,
                    false, false, true, true, true, true, false)), (String
                    ((Ascii (true, false, false, false, true, true, false,
                    false)), (String ((Ascii (true, false, false, false, true,
                    true, false, false)), (String ((Ascii (false, false,
                    false, false, true, true, false, false)), (String ((Ascii
                    (false, false, false, false, true, true, false, false)),
                    (String ((Ascii (false, false, false, false, true, true,
                    false, false)), (String ((Ascii (false, false, false,
                    false, true, true, false, false)), (String ((Ascii (true,
                    false, false, true, false, true, false, false)),
                    EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                    h
           | None -> Stuck)
        | _ :: _ -> Stuck))
  | POrd ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match v with
        | VStr s ->
          (match l with
           | [] ->
             (match s with
              | [] ->
                errm (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  0)))))))))))))))))))))))))))))))))))))))))))))))))
                  (app
                    (msg (String ((Ascii (true, true, true, true, false, true,
                      true, false)), (String ((Ascii (false, true, false,
                      false, true, true, true, false)), (String ((Ascii
                      (false, false, true, false, false, true, true, false)),
                      (String ((Ascii (false, false, false, true, false, true,
                      false, false)), (String ((Ascii (true, false, false,
                      true, false, true, false, false)), (String ((Ascii
                      (false, false, false, false, false, true, false,
                      false)), (String ((Ascii (true, false, true, false,
                      false, true, true, false)), (String ((Ascii (false,
                      false, false, true, true, true, true, false)), (String
                      ((Ascii (false, false, false, false, true, true, true,
                      false)), (String ((Ascii (true, false, true, false,
                      false, true, true, false)), (String ((Ascii (true, true,
                      false, false, false, true, true, false)), (String
                      ((Ascii (false, false, true, false, true, true, true,
                      false)), (String ((Ascii (true, false, true, false,
                      false, true, true, false)), (String ((Ascii (false,
                      false, true, false, false, true, true, false)), (String
                      ((Ascii (false, false, false, false, false, true, false,
                      false)), (String ((Ascii (true, false, false, false,
                      false, true, true, false)), (String ((Ascii (false,
                      false, false, false, false, true, false, false)),
                      (String ((Ascii (true, true, false, false, false, true,
                      true, false)), (String ((Ascii (false, false, false,
                      true, false, true, true, false)), (String ((Ascii (true,
                      false, false, false, false, true, true, false)), (String
                      ((Ascii (false, true, false, false, true, true, true,
                      false)), (String ((Ascii (true, false, false, false,
                      false, true, true, false)), (String ((Ascii (true, true,
                      false, false, false, true, true, false)), (String
                      ((Ascii (false, false, true, false, true, true, true,
                      false)), (String ((Ascii (true, false, true, false,
                      false, true, true, false)), (String ((Ascii (false,
                      true, false, false, true, true, true, false)), (String
                      ((Ascii (false, false, true, true, false, true, false,
                      false)), (String ((Ascii (false, false, false, false,
                      false, true, false, false)), (String ((Ascii (false,
                      true, false, false, false, true, true, false)), (String
                      ((Ascii (true, false, true, false, true, true, true,
                      false)), (String ((Ascii (false, false, true, false,
                      true, true, true, false)), (String ((Ascii (false,
                      false, false, false, false, true, false, false)),
                      (String ((Ascii (true, true, false, false, true, true,
                      true, false)), (String ((Ascii (false, false, true,
                      false, true, true, true, false)), (String ((Ascii
                      (false, true, false, false, true, true, true, false)),
                      (String ((Ascii (true, false, false, true, false, true,
                      true, false)), (String ((Ascii (false, true, true, true,
                      false, true, true, false)), (String ((Ascii (true, true,
                      true, false, false, true, true, false)), (String ((Ascii
                      (false, false, false, false, false, true, false,
                      false)), (String ((Ascii (true, true, true, true, false,
                      true, true, false)), (String ((Ascii (false, true, true,
                      false, false, true, true, false)), (String ((Ascii
                      (false, false, false, false, false, true, false,
                      false)), (String ((Ascii (false, false, true, true,
                      false, true, true, false)), (String ((Ascii (true,
                      false, true, false, false, true, true, false)), (String
                      ((Ascii (false, true, true, true, false, true, true,
                      false)), (String ((Ascii (true, true, true, false,
                      false, true, true, false)), (String ((Ascii (false,
                      false, true, false, true, true, true, false)), (String
                      ((Ascii (false, false, false, true, false, true, true,
                      false)), (String ((Ascii (false, false, false, false,
                      false, true, false, false)),
                      EmptyString)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                    (app (show_int (Z.of_nat (length s)))
                      (msg (String ((Ascii (false, false, false, false, false,
                        true, false, false)), (String ((Ascii (false, true,
                        true, false, false, true, true, false)), (String
                        ((Ascii (true, true, true, true, false, true, true,
                        false)), (String ((Ascii (true, false, true, false,
                        true, true, true, false)), (String ((Ascii (false,
                        true, true, true, false, true, true, false)), (String
                        ((Ascii (false, false, true, false, false, true, true,
                        false)), EmptyString)))))))))))))))
                  h
              | c :: l0 ->
                (match l0 with
                 | [] -> Ok ((VInt (Z.of_nat c)), h)
                 | _ :: _ ->
                   errm (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     0)))))))))))))))))))))))))))))))))))))))))))))))))
                     (app
                       (msg (String ((Ascii (true, true, true, true, false,
                         true, true, false)), (String ((Ascii (false, true,
                         false, false, true, true, true, false)), (String
                         ((Ascii (false, false, true, false, false, true,
                         true, false)), (String ((Ascii (false, false, false,
                         true, false, true, false, false)), (String ((Ascii
                         (true, false, false, true, false, true, false,
                         false)), (String ((Ascii (false, false, false, false,
                         false, true, false, false)), (String ((Ascii (true,
                         false, true, false, false, true, true, false)),
                         (String ((Ascii (false, false, false, true, true,
                         true, true, false)), (String ((Ascii (false, false,
                         false, false, true, true, true, false)), (String
                         ((Ascii (true, false, true, false, false, true, true,
                         false)), (String ((Ascii (true, true, false, false,
                         false, true, true, false)), (String ((Ascii (false,
                         false, true, false, true, true, true, false)),
                         (String ((Ascii (true, false, true, false, false,
                         true, true, false)), (String ((Ascii (false, false,
                         true, false, false, true, true, false)), (String
                         ((Ascii (false, false, false, false, false, true,
                         false, false)), (String ((Ascii (true, false, false,
                         false, false, true, true, false)), (String ((Ascii
                         (false, false, false, false, false, true, false,
                         false)), (String ((Ascii (true, true, false, false,
                         false, true, true, false)), (String ((Ascii (false,
                         false, false, true, false, true, true, false)),
                         (String ((Ascii (true, false, false, false, false,
                         true, true, false)), (String ((Ascii (false, true,
                         false, false, true, true, true, false)), (String
                         ((Ascii (true, false, false, false, false, true,
                         true, false)), (String ((Ascii (true, true, false,
                         false, false, true, true, false)), (String ((Ascii
                         (false, false, true, false, true, true, true,
                         false)), (String ((Ascii (true, false, true, false,
                         false, true, true, false)), (String ((Ascii (false,
                         true, false, false, true, true, true, false)),
                         (String ((Ascii (false, false, true, true, false,
                         true, false, false)), (String ((Ascii (false, false,
                         false, false, false, true, false, false)), (String
                         ((Ascii (false, true, false, false, false, true,
                         true, false)), (String ((Ascii (true, false, true,
                         false, true, true, true, false)), (String ((Ascii
                         (false, false, true, false, true, true, true,
                         false)), (String ((Ascii (false, false, false, false,
                         false, true, false, false)), (String ((Ascii (true,
                         true, false, false, true, true, true, false)),
                         (String ((Ascii (false, false, true, false, true,
                         true, true, false)), (String ((Ascii (false, true,
                         false, false, true, true, true, false)), (String
                         ((Ascii (true, false, false, true, false, true, true,
                         false)), (String ((Ascii (false, true, true, true,
                         false, true, true, false)), (String ((Ascii (true,
                         true, true, false, false, true, true, false)),
                         (String ((Ascii (false, false, false, false, false,
                         true, false, false)), (String ((Ascii (true, true,
                         true, true, false, true, true, false)), (String
                         ((Ascii (false, true, true, false, false, true, true,
                         false)), (String ((Ascii (false, false, false, false,
                         false, true, false, false)), (String ((Ascii (false,
                         false, true, true, false, true, true, false)),
                         (String ((Ascii (true, false, true, false, false,
                         true, true, false)), (String ((Ascii (false, true,
                         true, true, false, true, true, false)), (String
                         ((Ascii (true, true, true, false, false, true, true,
                         false)), (String ((Ascii (false, false, true, false,
                         true, true, true, false)), (String ((Ascii (false,
                         false, false, true, false, true, true, false)),
                         (String ((Ascii (false, false, false, false, false,
                         true, false, false)),
                         EmptyString)))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                       (app (show_int (Z.of_nat (length s)))
                         (msg (String ((Ascii (false, false, false, false,
                           false, true, false, false)), (String ((Ascii
                           (false, true, true, false, false, true, true,
                           false)), (String ((Ascii (true, true, true, true,
                           false, true, true, false)), (String ((Ascii (true,
                           false, true, false, true, true, true, false)),
                           (String ((Ascii (false, true, true, true, false,
                           true, true, false)), (String ((Ascii (false, false,
                           true, false, false, true, true, false)),
                           EmptyString)))))))))))))))
                     h))
           | _ :: _ -> Stuck)
        | _ -> Stuck))
  | PHex ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match as_int a with
           | Some n0 ->
             Ok ((VStr
               (show_base (String ((Ascii (false, false, false, false, true,
                 true, false, false)), (String ((Ascii (false, false, false,
                 true, true, true, true, false)), EmptyString))))
                 ((fun p -> Big_int_Z.shift_left_big_int p 1)
                 ((fun p -> Big_int_Z.shift_left_big_int p 1)
                 ((fun p -> Big_int_Z.shift_left_big_int p 1)
                 ((fun p -> Big_int_Z.shift_left_big_int p 1)
                 Big_int_Z.unit_big_int)))) n0)),
               h)
           | None -> Stuck)
        | _ :: _ -> Stuck))
  | PBin2 ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match as_int a with
           | Some n0 ->
             Ok ((VStr
               (show_base (String ((Ascii (false, false, false, false, true,
                 true, false, false)), (String ((Ascii (false, true, false,
                 false, false, true, true, false)), EmptyString))))
                 ((fun p -> Big_int_Z.shift_left_big_int p 1)
                 Big_int_Z.unit_big_int) n0)),
               h)
           | None -> Stuck)
        | _ :: _ -> Stuck))
  | POct ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match as_int a with
           | Some n0 ->
             Ok ((VStr
               (show_base (String ((Ascii (false, false, false, false, true,
                 true, false, false)), (String ((Ascii (true, true, true,
                 true, false, true, true, false)), EmptyString))))
                 ((fun p -> Big_int_Z.shift_left_big_int p 1)
                 ((fun p -> Big_int_Z.shift_left_big_int p 1)
                 ((fun p -> Big_int_Z.shift_left_big_int p 1)
                 Big_int_Z.unit_big_int))) n0)),
               h)
           | None -> Stuck)
        | _ :: _ -> Stuck))
  | PListOf ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match items_of h a with
           | Some xs -> newv h ((OList TNone), xs)
           | None -> not_iterable p h a)
        | _ :: _ -> Stuck))
  | PTupleOf ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match items_of h a with
           | Some xs -> Ok ((VTuple xs), h)
           | None -> not_iterable p h a)
        | _ :: _ -> Stuck))
  | PSetOf ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match items_of h a with
           | Some xs -> newv h (OSet, (dedup p h [] xs))
           | None -> not_iterable p h a)
        | _ :: _ -> Stuck))
  | PSorted ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | r :: l0 ->
          (match l0 with
           | [] ->
             (match items_of h a with
              | Some xs ->
                (match sort_vals p h (Obj.magic id) (truth h r) xs with
                 | Some ys -> newv h ((OList TNone), ys)
                 | None ->
                   err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     0)))))))))))))))))))))))))))))))))))))))))))))))))
                     (String ((Ascii (true, true, true, false, false, true,
                     false, false)), (String ((Ascii (false, false, true,
                     true, true, true, false, false)), (String ((Ascii (true,
                     true, true, false, false, true, false, false)), (String
                     ((Ascii (false, false, false, false, false, true, false,
                     false)), (String ((Ascii (false, true, true, true, false,
                     true, true, false)), (String ((Ascii (true, true, true,
                     true, false, true, true, false)), (String ((Ascii (false,
                     false, true, false, true, true, true, false)), (String
                     ((Ascii (false, false, false, false, false, true, false,
                     false)), (String ((Ascii (true, true, false, false, true,
                     true, true, false)), (String ((Ascii (true, false, true,
                     false, true, true, true, false)), (String ((Ascii (false,
                     false, false, false, true, true, true, false)), (String
                     ((Ascii (false, false, false, false, true, true, true,
                     false)), (String ((Ascii (true, true, true, true, false,
                     true, true, false)), (String ((Ascii (false, true, false,
                     false, true, true, true, false)), (String ((Ascii (false,
                     false, true, false, true, true, true, false)), (String
                     ((Ascii (true, false, true, false, false, true, true,
                     false)), (String ((Ascii (false, false, true, false,
                     false, true, true, false)), (String ((Ascii (false,
                     false, false, false, false, true, false, false)), (String
                     ((Ascii (false, true, false, false, false, true, true,
                     false)), (String ((Ascii (true, false, true, false,
                     false, true, true, false)), (String ((Ascii (false,
                     false, true, false, true, true, true, false)), (String
                     ((Ascii (true, true, true, false, true, true, true,
                     false)), (String ((Ascii (true, false, true, false,
                     false, true, true, false)), (String ((Ascii (true, false,
                     true, false, false, true, true, false)), (String ((Ascii
                     (false, true, true, true, false, true, true, false)),
                     (String ((Ascii (false, false, false, false, false, true,
                     false, false)), (String ((Ascii (true, false, false,
                     true, false, true, true, false)), (String ((Ascii (false,
                     true, true, true, false, true, true, false)), (String
                     ((Ascii (true, true, false, false, true, true, true,
                     false)), (String ((Ascii (false, false, true, false,
                     true, true, true, false)), (String ((Ascii (true, false,
                     false, false, false, true, true, false)), (String ((Ascii
                     (false, true, true, true, false, true, true, false)),
                     (String ((Ascii (true, true, false, false, false, true,
                     true, false)), (String ((Ascii (true, false, true, false,
                     false, true, true, false)), (String ((Ascii (true, true,
                     false, false, true, true, true, false)),
                     EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                     h)
              | None -> not_iterable p h a)
           | _ :: _ -> Stuck)))
  | PSortBy ->
    (match vs with
     | [] -> Stuck
     | ks :: l ->
       (match l with
        | [] -> Stuck
        | a :: l0 ->
          (match l0 with
           | [] -> Stuck
           | r :: l1 ->
             (match l1 with
              | [] ->
                (match items_of h ks with
                 | Some ks' ->
                   (match items_of h a with
                    | Some xs ->
                      (match sort_vals p h fst (truth h r) (combine ks' xs) with
                       | Some ys -> newv h ((OList TNone), (map snd ys))
                       | None ->
                         err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ
                           0)))))))))))))))))))))))))))))))))))))))))))))))))
                           (String ((Ascii (true, true, true, false, false,
                           true, false, false)), (String ((Ascii (false,
                           false, true, true, true, true, false, false)),
                           (String ((Ascii (true, true, true, false, false,
                           true, false, false)), (String ((Ascii (false,
                           false, false, false, false, true, false, false)),
                           (String ((Ascii (false, true, true, true, false,
                           true, true, false)), (String ((Ascii (true, true,
                           true, true, false, true, true, false)), (String
                           ((Ascii (false, false, true, false, true, true,
                           true, false)), (String ((Ascii (false, false,
                           false, false, false, true, false, false)), (String
                           ((Ascii (true, true, false, false, true, true,
                           true, false)), (String ((Ascii (true, false, true,
                           false, true, true, true, false)), (String ((Ascii
                           (false, false, false, false, true, true, true,
                           false)), (String ((Ascii (false, false, false,
                           false, true, true, true, false)), (String ((Ascii
                           (true, true, true, true, false, true, true,
                           false)), (String ((Ascii (false, true, false,
                           false, true, true, true, false)), (String ((Ascii
                           (false, false, true, false, true, true, true,
                           false)), (String ((Ascii (true, false, true, false,
                           false, true, true, false)), (String ((Ascii (false,
                           false, true, false, false, true, true, false)),
                           (String ((Ascii (false, false, false, false, false,
                           true, false, false)), (String ((Ascii (false, true,
                           false, false, false, true, true, false)), (String
                           ((Ascii (true, false, true, false, false, true,
                           true, false)), (String ((Ascii (false, false, true,
                           false, true, true, true, false)), (String ((Ascii
                           (true, true, true, false, true, true, true,
                           false)), (String ((Ascii (true, false, true, false,
                           false, true, true, false)), (String ((Ascii (true,
                           false, true, false, false, true, true, false)),
                           (String ((Ascii (false, true, true, true, false,
                           true, true, false)), (String ((Ascii (false, false,
                           false, false, false, true, false, false)), (String
                           ((Ascii (true, false, false, true, false, true,
                           true, false)), (String ((Ascii (false, true, true,
                           true, false, true, true, false)), (String ((Ascii
                           (true, true, false, false, true, true, true,
                           false)), (String ((Ascii (false, false, true,
                           false, true, true, true, false)), (String ((Ascii
                           (true, false, false, false, false, true, true,
                           false)), (String ((Ascii (false, true, true, true,
                           false, true, true, false)), (String ((Ascii (true,
                           true, false, false, false, true, true, false)),
                           (String ((Ascii (true, false, true, false, false,
                           true, true, false)), (String ((Ascii (true, true,
                           false, false, true, true, true, false)),
                           EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                           h)
                    | None -> not_iterable p h a)
                 | None -> not_iterable p h a)
              | _ :: _ -> Stuck))))
  | PReversed ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match items_of h a with
           | Some xs -> newv h ((OList TNone), (rev xs))
           | None -> not_iterable p h a)
        | _ :: _ -> Stuck))
  | PRange ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | b :: l0 ->
          (match l0 with
           | [] -> Stuck
           | c :: l1 ->
             (match l1 with
              | [] ->
                (match as_int a with
                 | Some x ->
                   (match as_int b with
                    | Some y ->
                      (match as_int c with
                       | Some z0 ->
                         (match range_vals x y z0 with
                          | Some xs -> newv h ((OList TInt), xs)
                          | None ->
                            err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ
                              0))))))))))))))))))))))))))))))))))))))))))))))))))
                              (String ((Ascii (false, true, false, false,
                              true, true, true, false)), (String ((Ascii
                              (true, false, false, false, false, true, true,
                              false)), (String ((Ascii (false, true, true,
                              true, false, true, true, false)), (String
                              ((Ascii (true, true, true, false, false, true,
                              true, false)), (String ((Ascii (true, false,
                              true, false, false, true, true, false)), (String
                              ((Ascii (false, false, false, true, false, true,
                              false, false)), (String ((Ascii (true, false,
                              false, true, false, true, false, false)),
                              (String ((Ascii (false, false, false, false,
                              false, true, false, false)), (String ((Ascii
                              (true, false, false, false, false, true, true,
                              false)), (String ((Ascii (false, true, false,
                              false, true, true, true, false)), (String
                              ((Ascii (true, true, true, false, false, true,
                              true, false)), (String ((Ascii (false, false,
                              false, false, false, true, false, false)),
                              (String ((Ascii (true, true, false, false, true,
                              true, false, false)), (String ((Ascii (false,
                              false, false, false, false, true, false,
                              false)), (String ((Ascii (true, false, true,
                              true, false, true, true, false)), (String
                              ((Ascii (true, false, true, false, true, true,
                              true, false)), (String ((Ascii (true, true,
                              false, false, true, true, true, false)), (String
                              ((Ascii (false, false, true, false, true, true,
                              true, false)), (String ((Ascii (false, false,
                              false, false, false, true, false, false)),
                              (String ((Ascii (false, true, true, true, false,
                              true, true, false)), (String ((Ascii (true,
                              true, true, true, false, true, true, false)),
                              (String ((Ascii (false, false, true, false,
                              true, true, true, false)), (String ((Ascii
                              (false, false, false, false, false, true, false,
                              false)), (String ((Ascii (false, true, false,
                              false, false, true, true, false)), (String
                              ((Ascii (true, false, true, false, false, true,
                              true, false)), (String ((Ascii (false, false,
                              false, false, false, true, false, false)),
                              (String ((Ascii (false, true, false, true, true,
                              true, true, false)), (String ((Ascii (true,
                              false, true, false, false, true, true, false)),
                              (String ((Ascii (false, true, false, false,
                              true, true, true, false)), (String ((Ascii
                              (true, true, true, true, false, true, true,
                              false)),
                              EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                              h)
                       | None -> Stuck)
                    | None -> Stuck)
                 | None -> Stuck)
              | _ :: _ -> Stuck))))
  | PEnumerate ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | s :: l0 ->
          (match l0 with
           | [] ->
             (match items_of h a with
              | Some xs ->
                (match as_int s with
                 | Some k ->
                   newv h ((OList TNone),
                     (map (fun ix -> VTuple ((VInt
                       (Z.add k (Z.of_nat (fst ix)))) :: ((snd ix) :: [])))
                       (combine (seq 0 (length xs)) xs)))
                 | None -> not_iterable p h a)
              | None -> not_iterable p h a)
           | _ :: _ -> Stuck)))
  | PZip ->
    (match fold_right (fun v acc ->
             match items_of h v with
             | Some xs ->
               (match acc with
                | Some r -> Some (xs :: r)
                | None -> None)
             | None -> None) (Some []) vs with
     | Some l ->
       (match l with
        | [] -> newv h ((OList TNone), [])
        | xs :: rest ->
          let n0 =
            fold_left (fun m ys -> Nat.min m (length ys)) rest (length xs)
          in
          newv h ((OList TNone),
            (map (fun i -> VTuple
              (flat_map (fun ys ->
                match nth_error ys i with
                | Some y -> y :: []
                | None -> []) (xs :: rest)))
              (seq 0 n0))))
     | None ->
       err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
         (Stdlib.Int.succ 0)))))))))))))))))))))))))))))))))))))))))))))))))
         (String ((Ascii (false, true, false, true, true, true, true, false)),
         (String ((Ascii (true, false, false, true, false, true, true,
         false)), (String ((Ascii (false, false, false, false, true, true,
         true, false)), (String ((Ascii (false, false, false, false, false,
         true, false, false)), (String ((Ascii (true, false, false, false,
         false, true, true, false)), (String ((Ascii (false, true, false,
         false, true, true, true, false)), (String ((Ascii (true, true, true,
         false, false, true, true, false)), (String ((Ascii (true, false,
         true, false, true, true, true, false)), (String ((Ascii (true, false,
         true, true, false, true, true, false)), (String ((Ascii (true, false,
         true, false, false, true, true, false)), (String ((Ascii (false,
         true, true, true, false, true, true, false)), (String ((Ascii (false,
         false, true, false, true, true, true, false)), (String ((Ascii
         (false, false, false, false, false, true, false, false)), (String
         ((Ascii (true, false, false, true, false, true, true, false)),
         (String ((Ascii (true, true, false, false, true, true, true, false)),
         (String ((Ascii (false, false, false, false, false, true, false,
         false)), (String ((Ascii (false, true, true, true, false, true, true,
         false)), (String ((Ascii (true, true, true, true, false, true, true,
         false)), (String ((Ascii (false, false, true, false, true, true,
         true, false)), (String ((Ascii (false, false, false, false, false,
         true, false, false)), (String ((Ascii (true, false, false, true,
         false, true, true, false)), (String ((Ascii (false, false, true,
         false, true, true, true, false)), (String ((Ascii (true, false, true,
         false, false, true, true, false)), (String ((Ascii (false, true,
         false, false, true, true, true, false)), (String ((Ascii (true,
         false, false, false, false, true, true, false)), (String ((Ascii
         (false, true, false, false, false, true, true, false)), (String
         ((Ascii (false, false, true, true, false, true, true, false)),
         (String ((Ascii (true, false, true, false, false, true, true,
         false)),
         EmptyString)))))))))))))))))))))))))))))))))))))))))))))))))))))))) h)
  | PSum ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | s :: l0 ->
          (match l0 with
           | [] ->
             (match items_of h a with
              | Some xs -> sum_vals p h s xs
              | None -> not_iterable p h a)
           | _ :: _ -> Stuck)))
  | PMin ->
    (match vs with
     | [] ->
       with_h
         (extreme p h Lt (Obj.magic id) (Obj.magic vs) (String ((Ascii (true,
           false, true, true, false, true, true, false)), (String ((Ascii
           (true, false, false, true, false, true, true, false)), (String
           ((Ascii (false, true, true, true, false, true, true, false)),
           EmptyString)))))))
         h (Obj.magic id)
     | a :: l ->
       (match l with
        | [] ->
          (match items_of h a with
           | Some xs ->
             with_h
               (extreme p h Lt (Obj.magic id) (Obj.magic xs) (String ((Ascii
                 (true, false, true, true, false, true, true, false)), (String
                 ((Ascii (true, false, false, true, false, true, true,
                 false)), (String ((Ascii (false, true, true, true, false,
                 true, true, false)), EmptyString)))))))
               h (Obj.magic id)
           | None -> not_iterable p h a)
        | _ :: _ ->
          with_h
            (extreme p h Lt (Obj.magic id) (Obj.magic vs) (String ((Ascii
              (true, false, true, true, false, true, true, false)), (String
              ((Ascii (true, false, false, true, false, true, true, false)),
              (String ((Ascii (false, true, true, true, false, true, true,
              false)), EmptyString)))))))
            h (Obj.magic id)))
  | PMax ->
    (match vs with
     | [] ->
       with_h
         (extreme p h Gt (Obj.magic id) (Obj.magic vs) (String ((Ascii (true,
           false, true, true, false, true, true, false)), (String ((Ascii
           (true, false, false, false, false, true, true, false)), (String
           ((Ascii (false, false, false, true, true, true, true, false)),
           EmptyString)))))))
         h (Obj.magic id)
     | a :: l ->
       (match l with
        | [] ->
          (match items_of h a with
           | Some xs ->
             with_h
               (extreme p h Gt (Obj.magic id) (Obj.magic xs) (String ((Ascii
                 (true, false, true, true, false, true, true, false)), (String
                 ((Ascii (true, false, false, false, false, true, true,
                 false)), (String ((Ascii (false, false, false, true, true,
                 true, true, false)), EmptyString)))))))
               h (Obj.magic id)
           | None -> not_iterable p h a)
        | _ :: _ ->
          with_h
            (extreme p h Gt (Obj.magic id) (Obj.magic vs) (String ((Ascii
              (true, false, true, true, false, true, true, false)), (String
              ((Ascii (true, false, false, false, false, true, true, false)),
              (String ((Ascii (false, false, false, true, true, true, true,
              false)), EmptyString)))))))
            h (Obj.magic id)))
  | PMinBy ->
    (match vs with
     | [] -> Stuck
     | ks :: l ->
       (match l with
        | [] -> Stuck
        | a :: l0 ->
          (match l0 with
           | [] ->
             (match items_of h ks with
              | Some k ->
                (match items_of h a with
                 | Some xs ->
                   with_h
                     (extreme p h Lt fst (combine k xs) (String ((Ascii (true,
                       false, true, true, false, true, true, false)), (String
                       ((Ascii (true, false, false, true, false, true, true,
                       false)), (String ((Ascii (false, true, true, true,
                       false, true, true, false)), EmptyString)))))))
                     h snd
                 | None -> not_iterable p h a)
              | None -> not_iterable p h a)
           | _ :: _ -> Stuck)))
  | PMaxBy ->
    (match vs with
     | [] -> Stuck
     | ks :: l ->
       (match l with
        | [] -> Stuck
        | a :: l0 ->
          (match l0 with
           | [] ->
             (match items_of h ks with
              | Some k ->
                (match items_of h a with
                 | Some xs ->
                   with_h
                     (extreme p h Gt fst (combine k xs) (String ((Ascii (true,
                       false, true, true, false, true, true, false)), (String
                       ((Ascii (true, false, false, false, false, true, true,
                       false)), (String ((Ascii (false, false, false, true,
                       true, true, true, false)), EmptyString)))))))
                     h snd
                 | None -> not_iterable p h a)
              | None -> not_iterable p h a)
           | _ :: _ -> Stuck)))
  | PAbs ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match a with
           | VFloat f -> Ok ((VFloat (abs0 f)), h)
           | _ ->
             (match as_int a with
              | Some n0 -> Ok ((VInt (Z.abs n0)), h)
              | None -> Stuck))
        | _ :: _ -> Stuck))
  | PAny ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match items_of h a with
           | Some xs -> Ok ((VBool (existsb (truth h) xs)), h)
           | None -> not_iterable p h a)
        | _ :: _ -> Stuck))
  | PAll ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match items_of h a with
           | Some xs -> Ok ((VBool (forallb (truth h) xs)), h)
           | None -> not_iterable p h a)
        | _ :: _ -> Stuck))
  | PDivmod ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | b :: l0 ->
          (match l0 with
           | [] ->
             (match num_arith p h FloorDiv a b with
              | Ok a0 ->
                let (q, h1) = a0 in
                (match num_arith p h1 Mod a b with
                 | Ok a1 ->
                   let (r, h2) = a1 in Ok ((VTuple (q :: (r :: []))), h2)
                 | x -> x)
              | x -> x)
           | _ :: _ -> Stuck)))
  | PRound ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] ->
          (match a with
           | VFloat f ->
             (match p.rt.float_op (Stdlib.Int.succ (Stdlib.Int.succ
                      (Stdlib.Int.succ 0))) (f :: []) with
              | Some r ->
                (match p.rt.float_trunc r with
                 | Some n0 -> Ok ((VInt n0), h)
                 | None ->
                   err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ 0))))))))) (String
                     ((Ascii (true, true, false, false, false, true, true,
                     false)), (String ((Ascii (true, false, false, false,
                     false, true, true, false)), (String ((Ascii (false, true,
                     true, true, false, true, true, false)), (String ((Ascii
                     (false, true, true, true, false, true, true, false)),
                     (String ((Ascii (true, true, true, true, false, true,
                     true, false)), (String ((Ascii (false, false, true,
                     false, true, true, true, false)), (String ((Ascii (false,
                     false, false, false, false, true, false, false)), (String
                     ((Ascii (true, true, false, false, false, true, true,
                     false)), (String ((Ascii (true, true, true, true, false,
                     true, true, false)), (String ((Ascii (false, true, true,
                     true, false, true, true, false)), (String ((Ascii (false,
                     true, true, false, true, true, true, false)), (String
                     ((Ascii (true, false, true, false, false, true, true,
                     false)), (String ((Ascii (false, true, false, false,
                     true, true, true, false)), (String ((Ascii (false, false,
                     true, false, true, true, true, false)), (String ((Ascii
                     (false, false, false, false, false, true, false, false)),
                     (String ((Ascii (false, true, true, false, false, true,
                     true, false)), (String ((Ascii (false, false, true, true,
                     false, true, true, false)), (String ((Ascii (true, true,
                     true, true, false, true, true, false)), (String ((Ascii
                     (true, false, false, false, false, true, true, false)),
                     (String ((Ascii (false, false, true, false, true, true,
                     true, false)), (String ((Ascii (false, false, false,
                     false, false, true, false, false)), (String ((Ascii
                     (true, false, false, true, false, true, true, false)),
                     (String ((Ascii (false, true, true, true, false, true,
                     true, false)), (String ((Ascii (false, true, true, false,
                     false, true, true, false)), (String ((Ascii (true, false,
                     false, true, false, true, true, false)), (String ((Ascii
                     (false, true, true, true, false, true, true, false)),
                     (String ((Ascii (true, false, false, true, false, true,
                     true, false)), (String ((Ascii (false, false, true,
                     false, true, true, true, false)), (String ((Ascii (true,
                     false, false, true, true, true, true, false)), (String
                     ((Ascii (false, false, false, false, false, true, false,
                     false)), (String ((Ascii (false, false, true, false,
                     true, true, true, false)), (String ((Ascii (true, true,
                     true, true, false, true, true, false)), (String ((Ascii
                     (false, false, false, false, false, true, false, false)),
                     (String ((Ascii (true, false, false, true, false, true,
                     true, false)), (String ((Ascii (false, true, true, true,
                     false, true, true, false)), (String ((Ascii (false,
                     false, true, false, true, true, true, false)), (String
                     ((Ascii (true, false, true, false, false, true, true,
                     false)), (String ((Ascii (true, true, true, false, false,
                     true, true, false)), (String ((Ascii (true, false, true,
                     false, false, true, true, false)), (String ((Ascii
                     (false, true, false, false, true, true, true, false)),
                     EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                     h)
              | None -> Stuck)
           | _ ->
             (match as_int a with
              | Some n0 -> Ok ((VInt n0), h)
              | None -> Stuck))
        | nd :: l0 ->
          (match l0 with
           | [] ->
             (match a with
              | VFloat f ->
                (match as_int nd with
                 | Some n0 ->
                   (match p.rt.float_op (Stdlib.Int.succ (Stdlib.Int.succ
                            (Stdlib.Int.succ (Stdlib.Int.succ 0))))
                            (f :: ((p.rt.float_of_z n0) :: [])) with
                    | Some r -> Ok ((VFloat r), h)
                    | None -> Stuck)
                 | None -> Stuck)
              | _ ->
                (match as_int nd with
                 | Some n0 ->
                   (match as_int a with
                    | Some x ->
                      if Z.leb Big_int_Z.zero_big_int n0
                      then Ok ((VInt x), h)
                      else let m =
                             Z.pow
                               ((fun p -> Big_int_Z.shift_left_big_int p 1)
                               ((fun p -> Big_int_Z.succ_big_int (Big_int_Z.shift_left_big_int p 1))
                               ((fun p -> Big_int_Z.shift_left_big_int p 1)
                               Big_int_Z.unit_big_int))) (Z.opp n0)
                           in
                           let q = Z.div x m in
                           let r = Z.sub x (Z.mul q m) in
                           let q' =
                             if Z.ltb
                                  (Z.mul
                                    ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                    Big_int_Z.unit_big_int) r)
                                  m
                             then q
                             else if Z.ltb m
                                       (Z.mul
                                         ((fun p -> Big_int_Z.shift_left_big_int p 1)
                                         Big_int_Z.unit_big_int) r)
                                  then Z.succ q
                                  else if Z.even q then q else Z.succ q
                           in
                           Ok ((VInt (Z.mul q' m)), h)
                    | None -> Stuck)
                 | None -> Stuck))
           | _ :: _ -> Stuck)))
  | PAppend ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] -> Stuck
        | x :: l0 ->
          (match l0 with
           | [] ->
             (match list_obj h c with
              | Some p0 ->
                let (p1, xs) = p0 in
                let (l1, t) = p1 in
                Ok (VNone, (put h l1 ((OList t), (app xs (x :: [])))))
              | None -> Stuck)
           | _ :: _ -> Stuck)))
  | PPop ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] ->
          (match list_obj h c with
           | Some p0 ->
             let (p1, xs) = p0 in
             let (l0, t) = p1 in
             (match rev xs with
              | [] ->
                err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ 0))))))))))))))))))
                  (String ((Ascii (false, false, false, false, true, true,
                  true, false)), (String ((Ascii (true, true, true, true,
                  false, true, true, false)), (String ((Ascii (false, false,
                  false, false, true, true, true, false)), (String ((Ascii
                  (false, false, false, false, false, true, false, false)),
                  (String ((Ascii (false, true, true, false, false, true,
                  true, false)), (String ((Ascii (false, true, false, false,
                  true, true, true, false)), (String ((Ascii (true, true,
                  true, true, false, true, true, false)), (String ((Ascii
                  (true, false, true, true, false, true, true, false)),
                  (String ((Ascii (false, false, false, false, false, true,
                  false, false)), (String ((Ascii (true, false, true, false,
                  false, true, true, false)), (String ((Ascii (true, false,
                  true, true, false, true, true, false)), (String ((Ascii
                  (false, false, false, false, true, true, true, false)),
                  (String ((Ascii (false, false, true, false, true, true,
                  true, false)), (String ((Ascii (true, false, false, true,
                  true, true, true, false)), (String ((Ascii (false, false,
                  false, false, false, true, false, false)), (String ((Ascii
                  (false, false, true, true, false, true, true, false)),
                  (String ((Ascii (true, false, false, true, false, true,
                  true, false)), (String ((Ascii (true, true, false, false,
                  true, true, true, false)), (String ((Ascii (false, false,
                  true, false, true, true, true, false)),
                  EmptyString)))))))))))))))))))))))))))))))))))))) h
              | x :: r -> Ok (x, (put h l0 ((OList t), (rev r)))))
           | None ->
             (match set_obj h c with
              | Some p0 ->
                let (l0, l1) = p0 in
                (match l1 with
                 | [] ->
                   err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     0))))))))))))))))))) (String ((Ascii (true, true, true,
                     false, false, true, false, false)), (String ((Ascii
                     (false, false, false, false, true, true, true, false)),
                     (String ((Ascii (true, true, true, true, false, true,
                     true, false)), (String ((Ascii (false, false, false,
                     false, true, true, true, false)), (String ((Ascii
                     (false, false, false, false, false, true, false,
                     false)), (String ((Ascii (false, true, true, false,
                     false, true, true, false)), (String ((Ascii (false,
                     true, false, false, true, true, true, false)), (String
                     ((Ascii (true, true, true, true, false, true, true,
                     false)), (String ((Ascii (true, false, true, true,
                     false, true, true, false)), (String ((Ascii (false,
                     false, false, false, false, true, false, false)),
                     (String ((Ascii (true, false, false, false, false, true,
                     true, false)), (String ((Ascii (false, true, true, true,
                     false, true, true, false)), (String ((Ascii (false,
                     false, false, false, false, true, false, false)),
                     (String ((Ascii (true, false, true, false, false, true,
                     true, false)), (String ((Ascii (true, false, true, true,
                     false, true, true, false)), (String ((Ascii (false,
                     false, false, false, true, true, true, false)), (String
                     ((Ascii (false, false, true, false, true, true, true,
                     false)), (String ((Ascii (true, false, false, true,
                     true, true, true, false)), (String ((Ascii (false,
                     false, false, false, false, true, false, false)),
                     (String ((Ascii (true, true, false, false, true, true,
                     true, false)), (String ((Ascii (true, false, true,
                     false, false, true, true, false)), (String ((Ascii
                     (false, false, true, false, true, true, true, false)),
                     (String ((Ascii (true, true, true, false, false, true,
                     false, false)),
                     EmptyString))))))))))))))))))))))))))))))))))))))))))))))
                     h
                 | x :: r -> Ok (x, (put h l0 (OSet, r))))
              | None -> Stuck))
        | k :: l0 ->
          (match l0 with
           | [] ->
             (match list_obj h c with
              | Some p0 ->
                let (p1, xs) = p0 in
                let (l1, t) = p1 in
                (match as_int k with
                 | Some n0 ->
                   (match xs with
                    | [] ->
                      err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        0)))))))))))))))))) (String ((Ascii (false, false,
                        false, false, true, true, true, false)), (String
                        ((Ascii (true, true, true, true, false, true, true,
                        false)), (String ((Ascii (false, false, false, false,
                        true, true, true, false)), (String ((Ascii (false,
                        false, false, false, false, true, false, false)),
                        (String ((Ascii (false, true, true, false, false,
                        true, true, false)), (String ((Ascii (false, true,
                        false, false, true, true, true, false)), (String
                        ((Ascii (true, true, true, true, false, true, true,
                        false)), (String ((Ascii (true, false, true, true,
                        false, true, true, false)), (String ((Ascii (false,
                        false, false, false, false, true, false, false)),
                        (String ((Ascii (true, false, true, false, false,
                        true, true, false)), (String ((Ascii (true, false,
                        true, true, false, true, true, false)), (String
                        ((Ascii (false, false, false, false, true, true,
                        true, false)), (String ((Ascii (false, false, true,
                        false, true, true, true, false)), (String ((Ascii
                        (true, false, false, true, true, true, true, false)),
                        (String ((Ascii (false, false, false, false, false,
                        true, false, false)), (String ((Ascii (false, false,
                        true, true, false, true, true, false)), (String
                        ((Ascii (true, false, false, true, false, true, true,
                        false)), (String ((Ascii (true, true, false, false,
                        true, true, true, false)), (String ((Ascii (false,
                        false, true, false, true, true, true, false)),
                        EmptyString)))))))))))))))))))))))))))))))))))))) h
                    | _ :: _ ->
                      (match index_in n0 (length xs) with
                       | Some i ->
                         (match nth_error xs i with
                          | Some x ->
                            Ok (x, (put h l1 ((OList t), (remove_at xs i))))
                          | None -> Stuck)
                       | None ->
                         err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           0)))))))))))))))))) (String ((Ascii (false, false,
                           false, false, true, true, true, false)), (String
                           ((Ascii (true, true, true, true, false, true,
                           true, false)), (String ((Ascii (false, false,
                           false, false, true, true, true, false)), (String
                           ((Ascii (false, false, false, false, false, true,
                           false, false)), (String ((Ascii (true, false,
                           false, true, false, true, true, false)), (String
                           ((Ascii (false, true, true, true, false, true,
                           true, false)), (String ((Ascii (false, false,
                           true, false, false, true, true, false)), (String
                           ((Ascii (true, false, true, false, false, true,
                           true, false)), (String ((Ascii (false, false,
                           false, true, true, true, true, false)), (String
                           ((Ascii (false, false, false, false, false, true,
                           false, false)), (String ((Ascii (true, true, true,
                           true, false, true, true, false)), (String ((Ascii
                           (true, false, true, false, true, true, true,
                           false)), (String ((Ascii (false, false, true,
                           false, true, true, true, false)), (String ((Ascii
                           (false, false, false, false, false, true, false,
                           false)), (String ((Ascii (true, true, true, true,
                           false, true, true, false)), (String ((Ascii
                           (false, true, true, false, false, true, true,
                           false)), (String ((Ascii (false, false, false,
                           false, false, true, false, false)), (String
                           ((Ascii (false, true, false, false, true, true,
                           true, false)), (String ((Ascii (true, false,
                           false, false, false, true, true, false)), (String
                           ((Ascii (false, true, true, true, false, true,
                           true, false)), (String ((Ascii (true, true, true,
                           false, false, true, true, false)), (String ((Ascii
                           (true, false, true, false, false, true, true,
                           false)),
                           EmptyString))))))))))))))))))))))))))))))))))))))))))))
                           h))
                 | None -> Stuck)
              | None -> Stuck)
           | _ :: _ -> Stuck)))
  | PInsert ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] -> Stuck
        | k :: l0 ->
          (match l0 with
           | [] -> Stuck
           | x :: l1 ->
             (match l1 with
              | [] ->
                (match list_obj h c with
                 | Some p0 ->
                   let (p1, xs) = p0 in
                   let (l2, t) = p1 in
                   (match as_int k with
                    | Some n0 ->
                      let len = Z.of_nat (length xs) in
                      let i =
                        if Z.ltb n0 Big_int_Z.zero_big_int
                        then Z.max Big_int_Z.zero_big_int (Z.add n0 len)
                        else Z.min n0 len
                      in
                      Ok (VNone,
                      (put h l2 ((OList t), (insert_at xs (Z.to_nat i) x))))
                    | None -> Stuck)
                 | None -> Stuck)
              | _ :: _ -> Stuck))))
  | PExtend ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] -> Stuck
        | v :: l0 ->
          (match l0 with
           | [] ->
             (match list_obj h c with
              | Some p0 ->
                let (p1, xs) = p0 in
                let (l1, t) = p1 in
                (match items_of h v with
                 | Some ys -> Ok (VNone, (put h l1 ((OList t), (app xs ys))))
                 | None -> not_iterable p h v)
              | None -> Stuck)
           | _ :: _ -> Stuck)))
  | PRemove ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] -> Stuck
        | x :: l0 ->
          (match l0 with
           | [] ->
             (match list_obj h c with
              | Some p0 ->
                let (p1, xs) = p0 in
                let (l1, t) = p1 in
                (match find (fun ix -> veqd p h (snd ix) x)
                         (combine (seq 0 (length xs)) xs) with
                 | Some p2 ->
                   let (i, _) = p2 in
                   Ok (VNone, (put h l1 ((OList t), (remove_at xs i))))
                 | None ->
                   err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ
                     0))))))))))))))))))))))))))))))))))))))))))))))))))
                     (String ((Ascii (false, false, true, true, false, true,
                     true, false)), (String ((Ascii (true, false, false,
                     true, false, true, true, false)), (String ((Ascii (true,
                     true, false, false, true, true, true, false)), (String
                     ((Ascii (false, false, true, false, true, true, true,
                     false)), (String ((Ascii (false, true, true, true,
                     false, true, false, false)), (String ((Ascii (false,
                     true, false, false, true, true, true, false)), (String
                     ((Ascii (true, false, true, false, false, true, true,
                     false)), (String ((Ascii (true, false, true, true,
                     false, true, true, false)), (String ((Ascii (true, true,
                     true, true, false, true, true, false)), (String ((Ascii
                     (false, true, true, false, true, true, true, false)),
                     (String ((Ascii (true, false, true, false, false, true,
                     true, false)), (String ((Ascii (false, false, false,
                     true, false, true, false, false)), (String ((Ascii
                     (false, false, false, true, true, true, true, false)),
                     (String ((Ascii (true, false, false, true, false, true,
                     false, false)), (String ((Ascii (false, true, false,
                     true, true, true, false, false)), (String ((Ascii
                     (false, false, false, false, false, true, false,
                     false)), (String ((Ascii (false, false, false, true,
                     true, true, true, false)), (String ((Ascii (false,
                     false, false, false, false, true, false, false)),
                     (String ((Ascii (false, true, true, true, false, true,
                     true, false)), (String ((Ascii (true, true, true, true,
                     false, true, true, false)), (String ((Ascii (false,
                     false, true, false, true, true, true, false)), (String
                     ((Ascii (false, false, false, false, false, true, false,
                     false)), (String ((Ascii (true, false, false, true,
                     false, true, true, false)), (String ((Ascii (false,
                     true, true, true, false, true, true, false)), (String
                     ((Ascii (false, false, false, false, false, true, false,
                     false)), (String ((Ascii (false, false, true, true,
                     false, true, true, false)), (String ((Ascii (true,
                     false, false, true, false, true, true, false)), (String
                     ((Ascii (true, true, false, false, true, true, true,
                     false)), (String ((Ascii (false, false, true, false,
                     true, true, true, false)),
                     EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                     h)
              | None -> Stuck)
           | _ :: _ -> Stuck)))
  | PIndexOf ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] -> Stuck
        | x :: _ ->
          (match c with
           | VStr s ->
             (match x with
              | VStr t ->
                (match find_from t s 0 with
                 | Some i -> Ok ((VInt (Z.of_nat i)), h)
                 | None ->
                   err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ
                     0))))))))))))))))))))))))))))))))))))))))))))))))))
                     (String ((Ascii (true, true, false, false, true, true,
                     true, false)), (String ((Ascii (true, false, true,
                     false, true, true, true, false)), (String ((Ascii
                     (false, true, false, false, false, true, true, false)),
                     (String ((Ascii (true, true, false, false, true, true,
                     true, false)), (String ((Ascii (false, false, true,
                     false, true, true, true, false)), (String ((Ascii
                     (false, true, false, false, true, true, true, false)),
                     (String ((Ascii (true, false, false, true, false, true,
                     true, false)), (String ((Ascii (false, true, true, true,
                     false, true, true, false)), (String ((Ascii (true, true,
                     true, false, false, true, true, false)), (String ((Ascii
                     (false, false, false, false, false, true, false,
                     false)), (String ((Ascii (false, true, true, true,
                     false, true, true, false)), (String ((Ascii (true, true,
                     true, true, false, true, true, false)), (String ((Ascii
                     (false, false, true, false, true, true, true, false)),
                     (String ((Ascii (false, false, false, false, false,
                     true, false, false)), (String ((Ascii (false, true,
                     true, false, false, true, true, false)), (String ((Ascii
                     (true, true, true, true, false, true, true, false)),
                     (String ((Ascii (true, false, true, false, true, true,
                     true, false)), (String ((Ascii (false, true, true, true,
                     false, true, true, false)), (String ((Ascii (false,
                     false, true, false, false, true, true, false)),
                     EmptyString)))))))))))))))))))))))))))))))))))))) h)
              | _ ->
                (match items_of h c with
                 | Some xs ->
                   (match find (fun ix -> veqd p h (snd ix) x)
                            (combine (seq 0 (length xs)) xs) with
                    | Some p0 ->
                      let (i, _) = p0 in Ok ((VInt (Z.of_nat i)), h)
                    | None ->
                      (match c with
                       | VTuple _ ->
                         err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ
                           0))))))))))))))))))))))))))))))))))))))))))))))))))
                           (String ((Ascii (false, false, true, false, true,
                           true, true, false)), (String ((Ascii (true, false,
                           true, false, true, true, true, false)), (String
                           ((Ascii (false, false, false, false, true, true,
                           true, false)), (String ((Ascii (false, false,
                           true, true, false, true, true, false)), (String
                           ((Ascii (true, false, true, false, false, true,
                           true, false)), (String ((Ascii (false, true, true,
                           true, false, true, false, false)), (String ((Ascii
                           (true, false, false, true, false, true, true,
                           false)), (String ((Ascii (false, true, true, true,
                           false, true, true, false)), (String ((Ascii
                           (false, false, true, false, false, true, true,
                           false)), (String ((Ascii (true, false, true,
                           false, false, true, true, false)), (String ((Ascii
                           (false, false, false, true, true, true, true,
                           false)), (String ((Ascii (false, false, false,
                           true, false, true, false, false)), (String ((Ascii
                           (false, false, false, true, true, true, true,
                           false)), (String ((Ascii (true, false, false,
                           true, false, true, false, false)), (String ((Ascii
                           (false, true, false, true, true, true, false,
                           false)), (String ((Ascii (false, false, false,
                           false, false, true, false, false)), (String
                           ((Ascii (false, false, false, true, true, true,
                           true, false)), (String ((Ascii (false, false,
                           false, false, false, true, false, false)), (String
                           ((Ascii (false, true, true, true, false, true,
                           true, false)), (String ((Ascii (true, true, true,
                           true, false, true, true, false)), (String ((Ascii
                           (false, false, true, false, true, true, true,
                           false)), (String ((Ascii (false, false, false,
                           false, false, true, false, false)), (String
                           ((Ascii (true, false, false, true, false, true,
                           true, false)), (String ((Ascii (false, true, true,
                           true, false, true, true, false)), (String ((Ascii
                           (false, false, false, false, false, true, false,
                           false)), (String ((Ascii (false, false, true,
                           false, true, true, true, false)), (String ((Ascii
                           (true, false, true, false, true, true, true,
                           false)), (String ((Ascii (false, false, false,
                           false, true, true, true, false)), (String ((Ascii
                           (false, false, true, true, false, true, true,
                           false)), (String ((Ascii (true, false, true,
                           false, false, true, true, false)),
                           EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                           h
                       | _ ->
                         err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ
                           0))))))))))))))))))))))))))))))))))))))))))))))))))
                           (String ((Ascii (false, false, true, true, false,
                           true, true, false)), (String ((Ascii (true, false,
                           false, true, false, true, true, false)), (String
                           ((Ascii (true, true, false, false, true, true,
                           true, false)), (String ((Ascii (false, false,
                           true, false, true, true, true, false)), (String
                           ((Ascii (false, true, true, true, false, true,
                           false, false)), (String ((Ascii (true, false,
                           false, true, false, true, true, false)), (String
                           ((Ascii (false, true, true, true, false, true,
                           true, false)), (String ((Ascii (false, false,
                           true, false, false, true, true, false)), (String
                           ((Ascii (true, false, true, false, false, true,
                           true, false)), (String ((Ascii (false, false,
                           false, true, true, true, true, false)), (String
                           ((Ascii (false, false, false, true, false, true,
                           false, false)), (String ((Ascii (false, false,
                           false, true, true, true, true, false)), (String
                           ((Ascii (true, false, false, true, false, true,
                           false, false)), (String ((Ascii (false, true,
                           false, true, true, true, false, false)), (String
                           ((Ascii (false, false, false, false, false, true,
                           false, false)), (String ((Ascii (false, false,
                           false, true, true, true, true, false)), (String
                           ((Ascii (false, false, false, false, false, true,
                           false, false)), (String ((Ascii (false, true,
                           true, true, false, true, true, false)), (String
                           ((Ascii (true, true, true, true, false, true,
                           true, false)), (String ((Ascii (false, false,
                           true, false, true, true, true, false)), (String
                           ((Ascii (false, false, false, false, false, true,
                           false, false)), (String ((Ascii (true, false,
                           false, true, false, true, true, false)), (String
                           ((Ascii (false, true, true, true, false, true,
                           true, false)), (String ((Ascii (false, false,
                           false, false, false, true, false, false)), (String
                           ((Ascii (false, false, true, true, false, true,
                           true, false)), (String ((Ascii (true, false,
                           false, true, false, true, true, false)), (String
                           ((Ascii (true, true, false, false, true, true,
                           true, false)), (String ((Ascii (false, false,
                           true, false, true, true, true, false)),
                           EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                           h))
                 | None -> Stuck))
           | _ ->
             (match items_of h c with
              | Some xs ->
                (match find (fun ix -> veqd p h (snd ix) x)
                         (combine (seq 0 (length xs)) xs) with
                 | Some p0 -> let (i, _) = p0 in Ok ((VInt (Z.of_nat i)), h)
                 | None ->
                   (match c with
                    | VTuple _ ->
                      err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ
                        0))))))))))))))))))))))))))))))))))))))))))))))))))
                        (String ((Ascii (false, false, true, false, true,
                        true, true, false)), (String ((Ascii (true, false,
                        true, false, true, true, true, false)), (String
                        ((Ascii (false, false, false, false, true, true,
                        true, false)), (String ((Ascii (false, false, true,
                        true, false, true, true, false)), (String ((Ascii
                        (true, false, true, false, false, true, true,
                        false)), (String ((Ascii (false, true, true, true,
                        false, true, false, false)), (String ((Ascii (true,
                        false, false, true, false, true, true, false)),
                        (String ((Ascii (false, true, true, true, false,
                        true, true, false)), (String ((Ascii (false, false,
                        true, false, false, true, true, false)), (String
                        ((Ascii (true, false, true, false, false, true, true,
                        false)), (String ((Ascii (false, false, false, true,
                        true, true, true, false)), (String ((Ascii (false,
                        false, false, true, false, true, false, false)),
                        (String ((Ascii (false, false, false, true, true,
                        true, true, false)), (String ((Ascii (true, false,
                        false, true, false, true, false, false)), (String
                        ((Ascii (false, true, false, true, true, true, false,
                        false)), (String ((Ascii (false, false, false, false,
                        false, true, false, false)), (String ((Ascii (false,
                        false, false, true, true, true, true, false)),
                        (String ((Ascii (false, false, false, false, false,
                        true, false, false)), (String ((Ascii (false, true,
                        true, true, false, true, true, false)), (String
                        ((Ascii (true, true, true, true, false, true, true,
                        false)), (String ((Ascii (false, false, true, false,
                        true, true, true, false)), (String ((Ascii (false,
                        false, false, false, false, true, false, false)),
                        (String ((Ascii (true, false, false, true, false,
                        true, true, false)), (String ((Ascii (false, true,
                        true, true, false, true, true, false)), (String
                        ((Ascii (false, false, false, false, false, true,
                        false, false)), (String ((Ascii (false, false, true,
                        false, true, true, true, false)), (String ((Ascii
                        (true, false, true, false, true, true, true, false)),
                        (String ((Ascii (false, false, false, false, true,
                        true, true, false)), (String ((Ascii (false, false,
                        true, true, false, true, true, false)), (String
                        ((Ascii (true, false, true, false, false, true, true,
                        false)),
                        EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                        h
                    | _ ->
                      err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ
                        0))))))))))))))))))))))))))))))))))))))))))))))))))
                        (String ((Ascii (false, false, true, true, false,
                        true, true, false)), (String ((Ascii (true, false,
                        false, true, false, true, true, false)), (String
                        ((Ascii (true, true, false, false, true, true, true,
                        false)), (String ((Ascii (false, false, true, false,
                        true, true, true, false)), (String ((Ascii (false,
                        true, true, true, false, true, false, false)),
                        (String ((Ascii (true, false, false, true, false,
                        true, true, false)), (String ((Ascii (false, true,
                        true, true, false, true, true, false)), (String
                        ((Ascii (false, false, true, false, false, true,
                        true, false)), (String ((Ascii (true, false, true,
                        false, false, true, true, false)), (String ((Ascii
                        (false, false, false, true, true, true, true,
                        false)), (String ((Ascii (false, false, false, true,
                        false, true, false, false)), (String ((Ascii (false,
                        false, false, true, true, true, true, false)),
                        (String ((Ascii (true, false, false, true, false,
                        true, false, false)), (String ((Ascii (false, true,
                        false, true, true, true, false, false)), (String
                        ((Ascii (false, false, false, false, false, true,
                        false, false)), (String ((Ascii (false, false, false,
                        true, true, true, true, false)), (String ((Ascii
                        (false, false, false, false, false, true, false,
                        false)), (String ((Ascii (false, true, true, true,
                        false, true, true, false)), (String ((Ascii (true,
                        true, true, true, false, true, true, false)), (String
                        ((Ascii (false, false, true, false, true, true, true,
                        false)), (String ((Ascii (false, false, false, false,
                        false, true, false, false)), (String ((Ascii (true,
                        false, false, true, false, true, true, false)),
                        (String ((Ascii (false, true, true, true, false,
                        true, true, false)), (String ((Ascii (false, false,
                        false, false, false, true, false, false)), (String
                        ((Ascii (false, false, true, true, false, true, true,
                        false)), (String ((Ascii (true, false, false, true,
                        false, true, true, false)), (String ((Ascii (true,
                        true, false, false, true, true, true, false)),
                        (String ((Ascii (false, false, true, false, true,
                        true, true, false)),
                        EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                        h))
              | None -> Stuck))))
  | PCount ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] -> Stuck
        | x :: l0 ->
          (match l0 with
           | [] ->
             (match c with
              | VStr s ->
                (match x with
                 | VStr t ->
                   Ok ((VInt
                     (Z.of_nat
                       (match t with
                        | [] -> Stdlib.Int.succ (length s)
                        | _ :: _ ->
                          count_sub (Stdlib.Int.succ (length s)) t s))),
                     h)
                 | _ ->
                   (match items_of h c with
                    | Some xs ->
                      Ok ((VInt
                        (Z.of_nat (length (filter (veqd p h x) xs)))), h)
                    | None -> Stuck))
              | _ ->
                (match items_of h c with
                 | Some xs ->
                   Ok ((VInt (Z.of_nat (length (filter (veqd p h x) xs)))),
                     h)
                 | None -> Stuck))
           | _ :: _ -> Stuck)))
  | PClear ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] ->
          (match c with
           | VRef l0 ->
             (match obj_at h (VRef l0) with
              | Some o0 -> let (o, _) = o0 in Ok (VNone, (put h l0 (o, [])))
              | None -> Stuck)
           | _ -> Stuck)
        | _ :: _ -> Stuck))
  | PCopy ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] -> (match obj_at h c with
                 | Some o -> newv h o
                 | None -> Stuck)
        | _ :: _ -> Stuck))
  | PReverse ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] ->
          (match list_obj h c with
           | Some p0 ->
             let (p1, xs) = p0 in
             let (l0, t) = p1 in Ok (VNone, (put h l0 ((OList t), (rev xs))))
           | None -> Stuck)
        | _ :: _ -> Stuck))
  | PSort ->
    (match vs with
     | [] -> Stuck
     | c :: l ->
       (match l with
        | [] -> Stuck
        | ks :: l0 ->
          (match l0 with
           | [] ->
             (match list_obj h c with
              | Some p0 ->
                let (p1, xs) = p0 in
                let (l1, t) = p1 in
                (match sort_vals p h (Obj.magic id) (truth h ks) xs with
                 | Some ys -> Ok (VNone, (put h l1 ((OList t), ys)))
                 | None ->
                   err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     0)))))))))))))))))))))))))))))))))))))))))))))))))
                     (String ((Ascii (true, true, true, false, false, true,
                     false, false)), (String ((Ascii (false, false, true,
                     true, true, true, false, false)), (String ((Ascii (true,
                     true, true, false, false, true, false, false)), (String
                     ((Ascii (false, false, false, false, false, true, false,
                     false)), (String ((Ascii (false, true, true, true,
                     false, true, true, false)), (String ((Ascii (true, true,
                     true, true, false, true, true, false)), (String ((Ascii
                     (false, false, true, false, true, true, true, false)),
                     (String ((Ascii (false, false, false, false, false,
                     true, false, false)), (String ((Ascii (true, true,
                     false, false, true, true, true, false)), (String ((Ascii
                     (true, false, true, false, true, true, true, false)),
                     (String ((Ascii (false, false, false, false, true, true,
                     true, false)), (String ((Ascii (false, false, false,
                     false, true, true, true, false)), (String ((Ascii (true,
                     true, true, true, false, true, true, false)), (String
                     ((Ascii (false, true, false, false, true, true, true,
                     false)), (String ((Ascii (false, false, true, false,
                     true, true, true, false)), (String ((Ascii (true, false,
                     true, false, false, true, true, false)), (String ((Ascii
                     (false, false, true, false, false, true, true, false)),
                     (String ((Ascii (false, false, false, false, false,
                     true, false, false)), (String ((Ascii (false, true,
                     false, false, false, true, true, false)), (String
                     ((Ascii (true, false, true, false, false, true, true,
                     false)), (String ((Ascii (false, false, true, false,
                     true, true, true, false)), (String ((Ascii (true, true,
                     true, false, true, true, true, false)), (String ((Ascii
                     (true, false, true, false, false, true, true, false)),
                     (String ((Ascii (true, false, true, false, false, true,
                     true, false)), (String ((Ascii (false, true, true, true,
                     false, true, true, false)), (String ((Ascii (false,
                     false, false, false, false, true, false, false)),
                     (String ((Ascii (true, false, false, true, false, true,
                     true, false)), (String ((Ascii (false, true, true, true,
                     false, true, true, false)), (String ((Ascii (true, true,
                     false, false, true, true, true, false)), (String ((Ascii
                     (false, false, true, false, true, true, true, false)),
                     (String ((Ascii (true, false, false, false, false, true,
                     true, false)), (String ((Ascii (false, true, true, true,
                     false, true, true, false)), (String ((Ascii (true, true,
                     false, false, false, true, true, false)), (String
                     ((Ascii (true, false, true, false, false, true, true,
                     false)), (String ((Ascii (true, true, false, false,
                     true, true, true, false)),
                     EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                     h)
              | None -> Stuck)
           | r :: l1 ->
             (match l1 with
              | [] ->
                (match list_obj h c with
                 | Some p0 ->
                   let (p1, xs) = p0 in
                   let (l2, t) = p1 in
                   (match items_of h ks with
                    | Some ks' ->
                      (match sort_vals p h fst (truth h r) (combine ks' xs) with
                       | Some ys ->
                         Ok (VNone, (put h l2 ((OList t), (map snd ys))))
                       | None ->
                         err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ
                           0)))))))))))))))))))))))))))))))))))))))))))))))))
                           (String ((Ascii (true, true, true, false, false,
                           true, false, false)), (String ((Ascii (false,
                           false, true, true, true, true, false, false)),
                           (String ((Ascii (true, true, true, false, false,
                           true, false, false)), (String ((Ascii (false,
                           false, false, false, false, true, false, false)),
                           (String ((Ascii (false, true, true, true, false,
                           true, true, false)), (String ((Ascii (true, true,
                           true, true, false, true, true, false)), (String
                           ((Ascii (false, false, true, false, true, true,
                           true, false)), (String ((Ascii (false, false,
                           false, false, false, true, false, false)), (String
                           ((Ascii (true, true, false, false, true, true,
                           true, false)), (String ((Ascii (true, false, true,
                           false, true, true, true, false)), (String ((Ascii
                           (false, false, false, false, true, true, true,
                           false)), (String ((Ascii (false, false, false,
                           false, true, true, true, false)), (String ((Ascii
                           (true, true, true, true, false, true, true,
                           false)), (String ((Ascii (false, true, false,
                           false, true, true, true, false)), (String ((Ascii
                           (false, false, true, false, true, true, true,
                           false)), (String ((Ascii (true, false, true,
                           false, false, true, true, false)), (String ((Ascii
                           (false, false, true, false, false, true, true,
                           false)), (String ((Ascii (false, false, false,
                           false, false, true, false, false)), (String
                           ((Ascii (false, true, false, false, false, true,
                           true, false)), (String ((Ascii (true, false, true,
                           false, false, true, true, false)), (String ((Ascii
                           (false, false, true, false, true, true, true,
                           false)), (String ((Ascii (true, true, true, false,
                           true, true, true, false)), (String ((Ascii (true,
                           false, true, false, false, true, true, false)),
                           (String ((Ascii (true, false, true, false, false,
                           true, true, false)), (String ((Ascii (false, true,
                           true, true, false, true, true, false)), (String
                           ((Ascii (false, false, false, false, false, true,
                           false, false)), (String ((Ascii (true, false,
                           false, true, false, true, true, false)), (String
                           ((Ascii (false, true, true, true, false, true,
                           true, false)), (String ((Ascii (true, true, false,
                           false, true, true, true, false)), (String ((Ascii
                           (false, false, true, false, true, true, true,
                           false)), (String ((Ascii (true, false, false,
                           false, false, true, true, false)), (String ((Ascii
                           (false, true, true, true, false, true, true,
                           false)), (String ((Ascii (true, true, false,
                           false, false, true, true, false)), (String ((Ascii
                           (true, false, true, false, false, true, true,
                           false)), (String ((Ascii (true, true, false,
                           false, true, true, true, false)),
                           EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                           h)
                    | None -> Stuck)
                 | None -> Stuck)
              | _ :: _ -> Stuck))))
  | PKeys ->
    (match vs with
     | [] -> Stuck
     | d :: l ->
       (match l with
        | [] ->
          (match dict_obj h d with
           | Some p0 ->
             let (_, kvs) = p0 in
             newv h ((OList TNone), (map fst (pairs kvs)))
           | None -> Stuck)
        | _ :: _ -> Stuck))
  | PValues ->
    (match vs with
     | [] -> Stuck
     | d :: l ->
       (match l with
        | [] ->
          (match dict_obj h d with
           | Some p0 ->
             let (_, kvs) = p0 in
             newv h ((OList TNone), (map snd (pairs kvs)))
           | None -> Stuck)
        | _ :: _ -> Stuck))
  | PItems ->
    (match vs with
     | [] -> Stuck
     | d :: l ->
       (match l with
        | [] ->
          (match dict_obj h d with
           | Some p0 ->
             let (_, kvs) = p0 in
             newv h ((OList TNone),
               (map (fun kv -> VTuple ((fst kv) :: ((snd kv) :: [])))
                 (pairs kvs)))
           | None -> Stuck)
        | _ :: _ -> Stuck))
  | PDGet ->
    (match vs with
     | [] -> Stuck
     | d :: l ->
       (match l with
        | [] -> Stuck
        | k :: l0 ->
          (match l0 with
           | [] -> Stuck
           | dflt :: l1 ->
             (match l1 with
              | [] ->
                (match dict_obj h d with
                 | Some p0 ->
                   let (_, kvs) = p0 in
                   (match dfind p h k kvs 0 with
                    | Some i ->
                      (match nth_error kvs (Stdlib.Int.succ i) with
                       | Some v -> Ok (v, h)
                       | None -> Stuck)
                    | None -> Ok (dflt, h))
                 | None -> Stuck)
              | _ :: _ -> Stuck))))
  | PDPop ->
    (match vs with
     | [] -> Stuck
     | d :: l ->
       (match l with
        | [] -> Stuck
        | k :: rest ->
          (match dict_obj h d with
           | Some p0 ->
             let (l0, kvs) = p0 in
             (match dfind p h k kvs 0 with
              | Some i ->
                (match nth_error kvs (Stdlib.Int.succ i) with
                 | Some v ->
                   Ok (v,
                     (put h l0 (ODict, (remove_at (remove_at kvs i) i))))
                 | None -> Stuck)
              | None ->
                (match rest with
                 | [] -> key_error p k h
                 | dflt :: l1 ->
                   (match l1 with
                    | [] -> Ok (dflt, h)
                    | _ :: _ -> key_error p k h)))
           | None -> Stuck)))
  | PSetDefault ->
    (match vs with
     | [] -> Stuck
     | d :: l ->
       (match l with
        | [] -> Stuck
        | k :: l0 ->
          (match l0 with
           | [] -> Stuck
           | dflt :: l1 ->
             (match l1 with
              | [] ->
                (match dict_obj h d with
                 | Some p0 ->
                   let (l2, kvs) = p0 in
                   (match dfind p h k kvs 0 with
                    | Some i ->
                      (match nth_error kvs (Stdlib.Int.succ i) with
                       | Some v -> Ok (v, h)
                       | None -> Stuck)
                    | None ->
                      Ok (dflt,
                        (put h l2 (ODict, (app kvs (k :: (dflt :: [])))))))
                 | None -> Stuck)
              | _ :: _ -> Stuck))))
  | PUpdate ->
    (match vs with
     | [] -> Stuck
     | d :: l ->
       (match l with
        | [] -> Stuck
        | e :: l0 ->
          (match l0 with
           | [] ->
             (match dict_obj h d with
              | Some p0 ->
                let (l1, kvs) = p0 in
                (match dict_obj h e with
                 | Some p1 ->
                   let (_, kvs') = p1 in
                   Ok (VNone,
                   (put h l1 (ODict,
                     (fold_left (fun acc kv ->
                       dict_put p h acc (fst kv) (snd kv)) (pairs kvs') kvs))))
                 | None ->
                   (match set_obj h d with
                    | Some p1 ->
                      let (l2, xs) = p1 in
                      (match items_of h e with
                       | Some ys ->
                         Ok (VNone,
                           (put h l2 (OSet, (dedup p h [] (app xs ys)))))
                       | None -> Stuck)
                    | None -> Stuck))
              | None ->
                (match set_obj h d with
                 | Some p0 ->
                   let (l1, xs) = p0 in
                   (match items_of h e with
                    | Some ys ->
                      Ok (VNone,
                        (put h l1 (OSet, (dedup p h [] (app xs ys)))))
                    | None -> Stuck)
                 | None -> Stuck))
           | _ :: _ -> Stuck)))
  | PPopItem ->
    (match vs with
     | [] -> Stuck
     | d :: l ->
       (match l with
        | [] ->
          (match dict_obj h d with
           | Some p0 ->
             let (l0, kvs) = p0 in
             (match rev (pairs kvs) with
              | [] ->
                err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  0))))))))))))))))))) (String ((Ascii (true, true, true,
                  false, false, true, false, false)), (String ((Ascii (false,
                  false, false, false, true, true, true, false)), (String
                  ((Ascii (true, true, true, true, false, true, true,
                  false)), (String ((Ascii (false, false, false, false, true,
                  true, true, false)), (String ((Ascii (true, false, false,
                  true, false, true, true, false)), (String ((Ascii (false,
                  false, true, false, true, true, true, false)), (String
                  ((Ascii (true, false, true, false, false, true, true,
                  false)), (String ((Ascii (true, false, true, true, false,
                  true, true, false)), (String ((Ascii (false, false, false,
                  true, false, true, false, false)), (String ((Ascii (true,
                  false, false, true, false, true, false, false)), (String
                  ((Ascii (false, true, false, true, true, true, false,
                  false)), (String ((Ascii (false, false, false, false,
                  false, true, false, false)), (String ((Ascii (false, false,
                  true, false, false, true, true, false)), (String ((Ascii
                  (true, false, false, true, false, true, true, false)),
                  (String ((Ascii (true, true, false, false, false, true,
                  true, false)), (String ((Ascii (false, false, true, false,
                  true, true, true, false)), (String ((Ascii (true, false,
                  false, true, false, true, true, false)), (String ((Ascii
                  (true, true, true, true, false, true, true, false)),
                  (String ((Ascii (false, true, true, true, false, true,
                  true, false)), (String ((Ascii (true, false, false, false,
                  false, true, true, false)), (String ((Ascii (false, true,
                  false, false, true, true, true, false)), (String ((Ascii
                  (true, false, false, true, true, true, true, false)),
                  (String ((Ascii (false, false, false, false, false, true,
                  false, false)), (String ((Ascii (true, false, false, true,
                  false, true, true, false)), (String ((Ascii (true, true,
                  false, false, true, true, true, false)), (String ((Ascii
                  (false, false, false, false, false, true, false, false)),
                  (String ((Ascii (true, false, true, false, false, true,
                  true, false)), (String ((Ascii (true, false, true, true,
                  false, true, true, false)), (String ((Ascii (false, false,
                  false, false, true, true, true, false)), (String ((Ascii
                  (false, false, true, false, true, true, true, false)),
                  (String ((Ascii (true, false, false, true, true, true,
                  true, false)), (String ((Ascii (true, true, true, false,
                  false, true, false, false)),
                  EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                  h
              | p1 :: r ->
                let (k, v) = p1 in
                Ok ((VTuple (k :: (v :: []))),
                (put h l0 (ODict, (unpairs (rev r))))))
           | None -> Stuck)
        | _ :: _ -> Stuck))
  | PAdd ->
    (match vs with
     | [] -> Stuck
     | s :: l ->
       (match l with
        | [] -> Stuck
        | x :: l0 ->
          (match l0 with
           | [] ->
             (match set_obj h s with
              | Some p0 ->
                let (l1, xs) = p0 in
                Ok (VNone,
                (if existsb (veqd p h x) xs
                 then h
                 else put h l1 (OSet, (app xs (x :: [])))))
              | None -> Stuck)
           | _ :: _ -> Stuck)))
  | PDiscard ->
    (match vs with
     | [] -> Stuck
     | s :: l ->
       (match l with
        | [] -> Stuck
        | x :: l0 ->
          (match l0 with
           | [] ->
             (match set_obj h s with
              | Some p0 ->
                let (l1, xs) = p0 in
                Ok (VNone,
                (put h l1 (OSet, (filter (fun y -> negb (veqd p h x y)) xs))))
              | None -> Stuck)
           | _ :: _ -> Stuck)))
  | PSRemove ->
    (match vs with
     | [] -> Stuck
     | s :: l ->
       (match l with
        | [] -> Stuck
        | x :: l0 ->
          (match l0 with
           | [] ->
             (match set_obj h s with
              | Some p0 ->
                let (l1, xs) = p0 in
                if existsb (veqd p h x) xs
                then Ok (VNone,
                       (put h l1 (OSet,
                         (filter (fun y -> negb (veqd p h x y)) xs))))
                else key_error p x h
              | None -> Stuck)
           | _ :: _ -> Stuck)))
  | PUnion ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | b :: l0 ->
          (match l0 with
           | [] -> bin_op p h BitOr a b
           | _ :: _ -> Stuck)))
  | PInter ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | b :: l0 ->
          (match l0 with
           | [] -> bin_op p h BitAnd a b
           | _ :: _ -> Stuck)))
  | PDiff ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | b :: l0 ->
          (match l0 with
           | [] -> bin_op p h Sub a b
           | _ :: _ -> Stuck)))
  | PSymDiff ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | b :: l0 ->
          (match l0 with
           | [] -> bin_op p h BitXor a b
           | _ :: _ -> Stuck)))
  | PSubset ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | b :: l0 ->
          (match l0 with
           | [] ->
             (match items_of h a with
              | Some xs ->
                (match items_of h b with
                 | Some ys ->
                   Ok ((VBool
                     (forallb (fun x -> existsb (veqd p h x) ys) xs)), h)
                 | None -> Stuck)
              | None -> Stuck)
           | _ :: _ -> Stuck)))
  | PDisjoint ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | b :: l0 ->
          (match l0 with
           | [] ->
             (match items_of h a with
              | Some xs ->
                (match items_of h b with
                 | Some ys ->
                   Ok ((VBool
                     (forallb (fun x -> negb (existsb (veqd p h x) ys)) xs)),
                     h)
                 | None -> Stuck)
              | None -> Stuck)
           | _ :: _ -> Stuck)))
  | PJoin ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match v with
        | VStr sep ->
          (match l with
           | [] -> Stuck
           | a :: l0 ->
             (match l0 with
              | [] ->
                (match items_of h a with
                 | Some xs ->
                   (match strs_of xs with
                    | Some ss -> Ok ((VStr (join_with sep ss)), h)
                    | None ->
                      err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ
                        0)))))))))))))))))))))))))))))))))))))))))))))))))
                        (String ((Ascii (true, true, false, false, true,
                        true, true, false)), (String ((Ascii (true, false,
                        true, false, false, true, true, false)), (String
                        ((Ascii (true, false, false, false, true, true, true,
                        false)), (String ((Ascii (true, false, true, false,
                        true, true, true, false)), (String ((Ascii (true,
                        false, true, false, false, true, true, false)),
                        (String ((Ascii (false, true, true, true, false,
                        true, true, false)), (String ((Ascii (true, true,
                        false, false, false, true, true, false)), (String
                        ((Ascii (true, false, true, false, false, true, true,
                        false)), (String ((Ascii (false, false, false, false,
                        false, true, false, false)), (String ((Ascii (true,
                        false, false, true, false, true, true, false)),
                        (String ((Ascii (false, false, true, false, true,
                        true, true, false)), (String ((Ascii (true, false,
                        true, false, false, true, true, false)), (String
                        ((Ascii (true, false, true, true, false, true, true,
                        false)), (String ((Ascii (false, true, false, true,
                        true, true, false, false)), (String ((Ascii (false,
                        false, false, false, false, true, false, false)),
                        (String ((Ascii (true, false, true, false, false,
                        true, true, false)), (String ((Ascii (false, false,
                        false, true, true, true, true, false)), (String
                        ((Ascii (false, false, false, false, true, true,
                        true, false)), (String ((Ascii (true, false, true,
                        false, false, true, true, false)), (String ((Ascii
                        (true, true, false, false, false, true, true,
                        false)), (String ((Ascii (false, false, true, false,
                        true, true, true, false)), (String ((Ascii (true,
                        false, true, false, false, true, true, false)),
                        (String ((Ascii (false, false, true, false, false,
                        true, true, false)), (String ((Ascii (false, false,
                        false, false, false, true, false, false)), (String
                        ((Ascii (true, true, false, false, true, true, true,
                        false)), (String ((Ascii (false, false, true, false,
                        true, true, true, false)), (String ((Ascii (false,
                        true, false, false, true, true, true, false)),
                        (String ((Ascii (false, false, false, false, false,
                        true, false, false)), (String ((Ascii (true, false,
                        false, true, false, true, true, false)), (String
                        ((Ascii (false, true, true, true, false, true, true,
                        false)), (String ((Ascii (true, true, false, false,
                        true, true, true, false)), (String ((Ascii (false,
                        false, true, false, true, true, true, false)),
                        (String ((Ascii (true, false, false, false, false,
                        true, true, false)), (String ((Ascii (false, true,
                        true, true, false, true, true, false)), (String
                        ((Ascii (true, true, false, false, false, true, true,
                        false)), (String ((Ascii (true, false, true, false,
                        false, true, true, false)),
                        EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                        h)
                 | None -> not_iterable p h a)
              | _ :: _ -> Stuck))
        | _ -> Stuck))
  | PSplit ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match v with
        | VStr s ->
          (match l with
           | [] -> Stuck
           | sep :: l0 ->
             (match l0 with
              | [] -> Stuck
              | m :: l1 ->
                (match l1 with
                 | [] ->
                   (match sep with
                    | VNone ->
                      newv h ((OList TStr),
                        (map (fun x -> VStr x)
                          (words (Stdlib.Int.succ (length s)) s
                            (opt_int m (Big_int_Z.minus_big_int
                              Big_int_Z.unit_big_int)))))
                    | VStr t ->
                      (match t with
                       | [] ->
                         err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ
                           0))))))))))))))))))))))))))))))))))))))))))))))))))
                           (String ((Ascii (true, false, true, false, false,
                           true, true, false)), (String ((Ascii (true, false,
                           true, true, false, true, true, false)), (String
                           ((Ascii (false, false, false, false, true, true,
                           true, false)), (String ((Ascii (false, false,
                           true, false, true, true, true, false)), (String
                           ((Ascii (true, false, false, true, true, true,
                           true, false)), (String ((Ascii (false, false,
                           false, false, false, true, false, false)), (String
                           ((Ascii (true, true, false, false, true, true,
                           true, false)), (String ((Ascii (true, false, true,
                           false, false, true, true, false)), (String ((Ascii
                           (false, false, false, false, true, true, true,
                           false)), (String ((Ascii (true, false, false,
                           false, false, true, true, false)), (String ((Ascii
                           (false, true, false, false, true, true, true,
                           false)), (String ((Ascii (true, false, false,
                           false, false, true, true, false)), (String ((Ascii
                           (false, false, true, false, true, true, true,
                           false)), (String ((Ascii (true, true, true, true,
                           false, true, true, false)), (String ((Ascii
                           (false, true, false, false, true, true, true,
                           false)), EmptyString))))))))))))))))))))))))))))))
                           h
                       | _ :: _ ->
                         newv h ((OList TStr),
                           (map (fun x -> VStr x)
                             (split_on (Stdlib.Int.succ (length s)) t s
                               (opt_int m (Big_int_Z.minus_big_int
                                 Big_int_Z.unit_big_int))))))
                    | _ -> Stuck)
                 | _ :: _ -> Stuck)))
        | _ -> Stuck))
  | PRSplit ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match v with
        | VStr s ->
          (match l with
           | [] -> Stuck
           | sep :: l0 ->
             (match l0 with
              | [] -> Stuck
              | m :: l1 ->
                (match l1 with
                 | [] ->
                   (match sep with
                    | VNone ->
                      newv h ((OList TStr),
                        (rev
                          (map (fun w -> VStr (rev w))
                            (words (Stdlib.Int.succ (length s)) (rev s)
                              (opt_int m (Big_int_Z.minus_big_int
                                Big_int_Z.unit_big_int))))))
                    | VStr t ->
                      (match t with
                       | [] ->
                         err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                           (Stdlib.Int.succ (Stdlib.Int.succ
                           0))))))))))))))))))))))))))))))))))))))))))))))))))
                           (String ((Ascii (true, false, true, false, false,
                           true, true, false)), (String ((Ascii (true, false,
                           true, true, false, true, true, false)), (String
                           ((Ascii (false, false, false, false, true, true,
                           true, false)), (String ((Ascii (false, false,
                           true, false, true, true, true, false)), (String
                           ((Ascii (true, false, false, true, true, true,
                           true, false)), (String ((Ascii (false, false,
                           false, false, false, true, false, false)), (String
                           ((Ascii (true, true, false, false, true, true,
                           true, false)), (String ((Ascii (true, false, true,
                           false, false, true, true, false)), (String ((Ascii
                           (false, false, false, false, true, true, true,
                           false)), (String ((Ascii (true, false, false,
                           false, false, true, true, false)), (String ((Ascii
                           (false, true, false, false, true, true, true,
                           false)), (String ((Ascii (true, false, false,
                           false, false, true, true, false)), (String ((Ascii
                           (false, false, true, false, true, true, true,
                           false)), (String ((Ascii (true, true, true, true,
                           false, true, true, false)), (String ((Ascii
                           (false, true, false, false, true, true, true,
                           false)), EmptyString))))))))))))))))))))))))))))))
                           h
                       | _ :: _ ->
                         newv h ((OList TStr),
                           (rev
                             (map (fun w -> VStr (rev w))
                               (split_on (Stdlib.Int.succ (length s)) 
                                 (rev t) (rev s)
                                 (opt_int m (Big_int_Z.minus_big_int
                                   Big_int_Z.unit_big_int)))))))
                    | _ -> Stuck)
                 | _ :: _ -> Stuck)))
        | _ -> Stuck))
  | PStrip ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match v with
        | VStr s ->
          (match l with
           | [] -> Stuck
           | chars :: l0 ->
             (match l0 with
              | [] -> Stuck
              | side :: l1 ->
                (match l1 with
                 | [] ->
                   let f =
                     match chars with
                     | VStr cs -> (fun c -> existsb ((=) c) cs)
                     | _ -> is_space
                   in
                   let k = opt_int side Big_int_Z.zero_big_int in
                   let s1 =
                     if Z.eqb k ((fun p -> Big_int_Z.shift_left_big_int p 1)
                          Big_int_Z.unit_big_int)
                     then s
                     else drop_while f s
                   in
                   let s2 =
                     if Z.eqb k Big_int_Z.unit_big_int
                     then s1
                     else rev (drop_while f (rev s1))
                   in
                   Ok ((VStr s2), h)
                 | _ :: _ -> Stuck)))
        | _ -> Stuck))
  | PReplace ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match v with
        | VStr s ->
          (match l with
           | [] -> Stuck
           | v0 :: l0 ->
             (match v0 with
              | VStr old ->
                (match l0 with
                 | [] -> Stuck
                 | v1 :: l1 ->
                   (match v1 with
                    | VStr new0 ->
                      (match l1 with
                       | [] -> Stuck
                       | c :: l2 ->
                         (match l2 with
                          | [] ->
                            Ok ((VStr
                              (replace_all (Stdlib.Int.succ (Stdlib.Int.succ
                                (length s))) old new0 s
                                (opt_int c (Big_int_Z.minus_big_int
                                  Big_int_Z.unit_big_int)))),
                              h)
                          | _ :: _ -> Stuck))
                    | _ -> Stuck))
              | _ -> Stuck))
        | _ -> Stuck))
  | PFind ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match v with
        | VStr s ->
          (match l with
           | [] -> Stuck
           | v0 :: l0 ->
             (match v0 with
              | VStr t ->
                (match l0 with
                 | [] -> Stuck
                 | r :: l1 ->
                   (match l1 with
                    | [] ->
                      Ok ((VInt
                        (match if truth h r
                               then find_last t s 0 None
                               else find_from t s 0 with
                         | Some i -> Z.of_nat i
                         | None ->
                           Big_int_Z.minus_big_int Big_int_Z.unit_big_int)),
                        h)
                    | _ :: _ -> Stuck))
              | _ -> Stuck))
        | _ -> Stuck))
  | PStartsWith ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match v with
        | VStr s ->
          (match l with
           | [] -> Stuck
           | t :: l0 ->
             (match l0 with
              | [] ->
                (match t with
                 | VStr x -> Ok ((VBool (prefix x s)), h)
                 | VTuple xs ->
                   (match strs_of xs with
                    | Some ts ->
                      Ok ((VBool (existsb (fun x -> prefix x s) ts)), h)
                    | None -> Stuck)
                 | _ -> Stuck)
              | _ :: _ -> Stuck))
        | _ -> Stuck))
  | PEndsWith ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match v with
        | VStr s ->
          (match l with
           | [] -> Stuck
           | t :: l0 ->
             (match l0 with
              | [] ->
                (match t with
                 | VStr x -> Ok ((VBool (prefix (rev x) (rev s))), h)
                 | VTuple xs ->
                   (match strs_of xs with
                    | Some ts ->
                      Ok ((VBool
                        (existsb (fun x -> prefix (rev x) (rev s)) ts)), h)
                    | None -> Stuck)
                 | _ -> Stuck)
              | _ :: _ -> Stuck))
        | _ -> Stuck))
  | PSplitLines ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match v with
        | VStr s ->
          (match l with
           | [] ->
             newv h ((OList TStr),
               (map (fun x -> VStr x)
                 (lines (Stdlib.Int.succ (length s)) s [])))
           | _ :: _ -> Stuck)
        | _ -> Stuck))
  | PStrOp n0 ->
    (match strs_of vs with
     | Some ss ->
       (match p.rt.str_op n0 ss with
        | Some r -> Ok ((VStr r), h)
        | None -> Stuck)
     | None -> Stuck)
  | PPartition ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match v with
        | VStr s ->
          (match l with
           | [] -> Stuck
           | v0 :: l0 ->
             (match v0 with
              | VStr t ->
                (match l0 with
                 | [] -> Stuck
                 | r :: l1 ->
                   (match l1 with
                    | [] ->
                      (match if truth h r
                             then find_last t s 0 None
                             else find_from t s 0 with
                       | Some i ->
                         Ok ((VTuple ((VStr (firstn i s)) :: ((VStr
                           t) :: ((VStr
                           (skipn (add i (length t)) s)) :: [])))), h)
                       | None ->
                         Ok
                           ((if truth h r
                             then VTuple ((VStr []) :: ((VStr []) :: ((VStr
                                    s) :: [])))
                             else VTuple ((VStr s) :: ((VStr []) :: ((VStr
                                    []) :: [])))),
                           h))
                    | _ :: _ -> Stuck))
              | _ -> Stuck))
        | _ -> Stuck))
  | PZfill ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match v with
        | VStr s ->
          (match l with
           | [] -> Stuck
           | w :: l0 ->
             (match l0 with
              | [] ->
                (match as_int w with
                 | Some n0 ->
                   let pad =
                     repeat (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                       (Stdlib.Int.succ
                       0))))))))))))))))))))))))))))))))))))))))))))))))
                       (sub (Z.to_nat n0) (length s))
                   in
                   Ok ((VStr
                   (match s with
                    | [] -> pad
                    | c :: r ->
                      if (||)
                           ((=) c (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ
                             0))))))))))))))))))))))))))))))))))))))))))))))
                           ((=) c (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ (Stdlib.Int.succ
                             (Stdlib.Int.succ
                             0))))))))))))))))))))))))))))))))))))))))))))
                      then c :: (app pad r)
                      else app pad s)),
                   h)
                 | None -> Stuck)
              | _ :: _ -> Stuck))
        | _ -> Stuck))
  | PJust side ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match v with
        | VStr s ->
          (match l with
           | [] -> Stuck
           | w :: l0 ->
             (match l0 with
              | [] -> Stuck
              | v0 :: l1 ->
                (match v0 with
                 | VStr s0 ->
                   (match s0 with
                    | [] -> Stuck
                    | f :: l2 ->
                      (match l2 with
                       | [] ->
                         (match l1 with
                          | [] ->
                            (match as_int w with
                             | Some n0 ->
                               let k = sub (Z.to_nat n0) (length s) in
                               Ok ((VStr
                               (if (=) side 0
                                then app s (repeat f k)
                                else if (=) side (Stdlib.Int.succ 0)
                                     then app (repeat f k) s
                                     else let left =
                                            add
                                              (Nat.div k (Stdlib.Int.succ
                                                (Stdlib.Int.succ 0)))
                                              (if (&&) (Nat.odd k)
                                                    (Nat.odd (length s))
                                               then Stdlib.Int.succ 0
                                               else 0)
                                          in
                                          app (repeat f left)
                                            (app s (repeat f (sub k left))))),
                               h)
                             | None -> Stuck)
                          | _ :: _ -> Stuck)
                       | _ :: _ -> Stuck))
                 | _ -> Stuck)))
        | _ -> Stuck))
  | PStrMul ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Stuck
        | b :: l0 ->
          (match l0 with
           | [] -> bin_op p h Mult a b
           | _ :: _ -> Stuck)))
  | PExcArgs ->
    (match vs with
     | [] -> Stuck
     | e :: l ->
       (match l with
        | [] ->
          (match exc_args h e with
           | Some a -> Ok ((VTuple a), h)
           | None -> Stuck)
        | _ :: _ -> Stuck))
  | PTypeName ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match l with
        | [] -> Ok ((VStr (type_name p h v)), h)
        | _ :: _ -> Stuck))
  | PIsInst cs ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match l with
        | [] ->
          Ok ((VBool
            (existsb (fun c -> existsb ((=) c) (class_ids p h v)) cs)), h)
        | _ :: _ -> Stuck))
  | PIsExc bs ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match l with
        | [] ->
          Ok ((VBool
            (existsb (fun b -> existsb (exc_beq b) (exc_mro_of p h v)) bs)),
            h)
        | _ :: _ -> Stuck))
  | PTypeIs k ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match l with
        | [] -> Ok ((VBool ((=) (kind_of h v) k)), h)
        | _ :: _ -> Stuck))
  | PSetArgs ->
    (match vs with
     | [] -> Stuck
     | e :: l ->
       (match l with
        | [] -> Stuck
        | a :: l0 ->
          (match l0 with
           | [] ->
             (match e with
              | VRef l1 ->
                (match obj_at h (VRef l1) with
                 | Some o0 ->
                   let (o, l2) = o0 in
                   (match l2 with
                    | [] -> Stuck
                    | _ :: ws ->
                      Ok (VNone,
                        (put h l1 (o, ((VTuple
                          (match a with
                           | VTuple xs -> xs
                           | _ -> a :: [])) :: ws)))))
                 | None -> Stuck)
              | _ -> Stuck)
           | _ :: _ -> Stuck)))
  | PFloatOp n0 ->
    (match floats_of p vs with
     | Some fs -> fl p n0 fs h
     | None -> Stuck)
  | PHash ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match l with
        | [] ->
          (match as_int v with
           | Some n0 -> Ok ((VInt n0), h)
           | None -> Ok ((VInt Big_int_Z.zero_big_int), h))
        | _ :: _ -> Stuck))
  | PId ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match l with
        | [] ->
          (match v with
           | VRef l0 -> Ok ((VInt (Z.of_nat l0)), h)
           | _ -> Ok ((VInt Big_int_Z.zero_big_int), h))
        | _ :: _ -> Stuck))
  | PFormat ->
    (match vs with
     | [] -> Stuck
     | v :: l ->
       (match l with
        | [] -> Stuck
        | v0 :: l0 ->
          (match v0 with
           | VStr spec ->
             (match l0 with
              | [] ->
                let r =
                  match v with
                  | VStr s -> p.rt.fmt_str spec s
                  | VFloat f -> p.rt.fmt_float spec f
                  | _ ->
                    (match as_int v with
                     | Some n0 -> p.rt.fmt_int spec n0
                     | None -> None)
                in
                (match r with
                 | Some s -> Ok ((VStr s), h)
                 | None ->
                   err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ
                     0))))))))))))))))))))))))))))))))))))))))))))))))))
                     (String ((Ascii (true, false, false, true, false, false,
                     true, false)), (String ((Ascii (false, true, true, true,
                     false, true, true, false)), (String ((Ascii (false,
                     true, true, false, true, true, true, false)), (String
                     ((Ascii (true, false, false, false, false, true, true,
                     false)), (String ((Ascii (false, false, true, true,
                     false, true, true, false)), (String ((Ascii (true,
                     false, false, true, false, true, true, false)), (String
                     ((Ascii (false, false, true, false, false, true, true,
                     false)), (String ((Ascii (false, false, false, false,
                     false, true, false, false)), (String ((Ascii (false,
                     true, true, false, false, true, true, false)), (String
                     ((Ascii (true, true, true, true, false, true, true,
                     false)), (String ((Ascii (false, true, false, false,
                     true, true, true, false)), (String ((Ascii (true, false,
                     true, true, false, true, true, false)), (String ((Ascii
                     (true, false, false, false, false, true, true, false)),
                     (String ((Ascii (false, false, true, false, true, true,
                     true, false)), (String ((Ascii (false, false, false,
                     false, false, true, false, false)), (String ((Ascii
                     (true, true, false, false, true, true, true, false)),
                     (String ((Ascii (false, false, false, false, true, true,
                     true, false)), (String ((Ascii (true, false, true,
                     false, false, true, true, false)), (String ((Ascii
                     (true, true, false, false, false, true, true, false)),
                     (String ((Ascii (true, false, false, true, false, true,
                     true, false)), (String ((Ascii (false, true, true,
                     false, false, true, true, false)), (String ((Ascii
                     (true, false, false, true, false, true, true, false)),
                     (String ((Ascii (true, false, true, false, false, true,
                     true, false)), (String ((Ascii (false, true, false,
                     false, true, true, true, false)),
                     EmptyString))))))))))))))))))))))))))))))))))))))))))))))))
                     h)
              | _ :: _ -> Stuck)
           | _ -> Stuck)))
  | _ ->
    (match vs with
     | [] -> Stuck
     | a :: l ->
       (match l with
        | [] -> Ok ((VBool (truth h a)), h)
        | _ :: _ -> Stuck))

(** val method_of : program -> int -> int -> int option **)

let method_of p c m =
  match meta_of p c with
  | Some k ->
    (match find (fun e -> (=) (fst e) m) k.m_vt with
     | Some p0 -> let (_, f) = p0 in Some f
     | None -> None)
  | None -> None

(** val raise_of : program -> heap -> value -> exc option **)

let raise_of p h = function
| VRef l ->
  (match nth_error h.objs l with
   | Some o ->
     let (o0, _) = o in
     (match o0 with
      | OClass c ->
        (match meta_of p c with
         | Some m ->
           (match m.m_xbase with
            | Some b -> Some (XObj (m.m_mro, b, l))
            | None -> None)
         | None -> None)
      | OExc b -> Some (XObj ([], b, l))
      | _ -> None)
   | None -> None)
| _ -> None

(** val exc_value : exc -> heap -> value * heap **)

let exc_value x h =
  match x with
  | XObj (_, _, l) -> ((VRef l), h)
  | XMsg (b, m) ->
    new_obj h ((OExc b), ((VTuple
      (match m with
       | [] -> []
       | _ :: _ -> (VStr m) :: [])) :: []))
  | _ -> new_obj h ((OExc x), ((VTuple []) :: []))

(** val basic_text : program -> bool -> value -> int list **)

let basic_text p r v = match v with
| VStr s -> if r then str_repr p s else s
| _ -> repr_basic p depth v

(** val kv_texts : int list list -> int list list **)

let rec kv_texts = function
| [] -> []
| k :: l ->
  (match l with
   | [] -> []
   | v :: r ->
     (app k
       (app
         (msg (String ((Ascii (false, true, false, true, true, true, false,
           false)), (String ((Ascii (false, false, false, false, false, true,
           false, false)), EmptyString)))))
         v)) :: (kv_texts r))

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
         | None ->
           Exn ((XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             0)))))))))))))))))))))), h))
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
           | VNone ->
             Exn ((XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
               0))))))))))))))))))))))))))))))))))))))))))))))))), h1)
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
         | None ->
           Exn ((XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ 0))))))))))))))))))))), h))
      | X (op, args) ->
        bind (eval_args fuel' st h args) (fun pat ->
          let (vs, h1) = pat in
          (match op with
           | XFloat f -> Ok ((VFloat f), h1)
           | XPrim q -> eval_prim p q vs h1
           | XInvoke m ->
             (match vs with
              | [] -> Stuck
              | v :: _ ->
                (match v with
                 | VRef l ->
                   (match nth_error h1.objs l with
                    | Some o ->
                      let (o0, _) = o in
                      (match o0 with
                       | OClass c ->
                         (match method_of p c m with
                          | Some f -> call0 fuel' f vs h1
                          | None ->
                            err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ (Stdlib.Int.succ
                              (Stdlib.Int.succ 0)))))))))))) (String ((Ascii
                              (true, true, true, true, false, true, true,
                              false)), (String ((Ascii (false, true, false,
                              false, false, true, true, false)), (String
                              ((Ascii (false, true, false, true, false, true,
                              true, false)), (String ((Ascii (true, false,
                              true, false, false, true, true, false)), (String
                              ((Ascii (true, true, false, false, false, true,
                              true, false)), (String ((Ascii (false, false,
                              true, false, true, true, true, false)), (String
                              ((Ascii (false, false, false, false, false,
                              true, false, false)), (String ((Ascii (false,
                              false, false, true, false, true, true, false)),
                              (String ((Ascii (true, false, false, false,
                              false, true, true, false)), (String ((Ascii
                              (true, true, false, false, true, true, true,
                              false)), (String ((Ascii (false, false, false,
                              false, false, true, false, false)), (String
                              ((Ascii (false, true, true, true, false, true,
                              true, false)), (String ((Ascii (true, true,
                              true, true, false, true, true, false)), (String
                              ((Ascii (false, false, false, false, false,
                              true, false, false)), (String ((Ascii (true,
                              true, false, false, true, true, true, false)),
                              (String ((Ascii (true, false, true, false, true,
                              true, true, false)), (String ((Ascii (true,
                              true, false, false, false, true, true, false)),
                              (String ((Ascii (false, false, false, true,
                              false, true, true, false)), (String ((Ascii
                              (false, false, false, false, false, true, false,
                              false)), (String ((Ascii (true, false, false,
                              false, false, true, true, false)), (String
                              ((Ascii (false, false, true, false, true, true,
                              true, false)), (String ((Ascii (false, false,
                              true, false, true, true, true, false)), (String
                              ((Ascii (false, true, false, false, true, true,
                              true, false)), (String ((Ascii (true, false,
                              false, true, false, true, true, false)), (String
                              ((Ascii (false, true, false, false, false, true,
                              true, false)), (String ((Ascii (true, false,
                              true, false, true, true, true, false)), (String
                              ((Ascii (false, false, true, false, true, true,
                              true, false)), (String ((Ascii (true, false,
                              true, false, false, true, true, false)),
                              EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                              h1)
                       | _ -> Stuck)
                    | None -> Stuck)
                 | _ -> Stuck))
           | XCurExc ->
             (match h1.cur with
              | Some x -> Ok (exc_value x h1)
              | None ->
                err (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                  0)))))))))))))))))))))))))))))))))))))))) (String ((Ascii
                  (false, true, true, true, false, false, true, false)),
                  (String ((Ascii (true, true, true, true, false, true, true,
                  false)), (String ((Ascii (false, false, false, false, false,
                  true, false, false)), (String ((Ascii (true, false, false,
                  false, false, true, true, false)), (String ((Ascii (true,
                  true, false, false, false, true, true, false)), (String
                  ((Ascii (false, false, true, false, true, true, true,
                  false)), (String ((Ascii (true, false, false, true, false,
                  true, true, false)), (String ((Ascii (false, true, true,
                  false, true, true, true, false)), (String ((Ascii (true,
                  false, true, false, false, true, true, false)), (String
                  ((Ascii (false, false, false, false, false, true, false,
                  false)), (String ((Ascii (true, false, true, false, false,
                  true, true, false)), (String ((Ascii (false, false, false,
                  true, true, true, true, false)), (String ((Ascii (true,
                  true, false, false, false, true, true, false)), (String
                  ((Ascii (true, false, true, false, false, true, true,
                  false)), (String ((Ascii (false, false, false, false, true,
                  true, true, false)), (String ((Ascii (false, false, true,
                  false, true, true, true, false)), (String ((Ascii (true,
                  false, false, true, false, true, true, false)), (String
                  ((Ascii (true, true, true, true, false, true, true, false)),
                  (String ((Ascii (false, true, true, true, false, true, true,
                  false)), (String ((Ascii (false, false, false, false, false,
                  true, false, false)), (String ((Ascii (false, false, true,
                  false, true, true, true, false)), (String ((Ascii (true,
                  true, true, true, false, true, true, false)), (String
                  ((Ascii (false, false, false, false, false, true, false,
                  false)), (String ((Ascii (false, true, false, false, true,
                  true, true, false)), (String ((Ascii (true, false, true,
                  false, false, true, true, false)), (String ((Ascii (false,
                  true, false, false, true, true, true, false)), (String
                  ((Ascii (true, false, false, false, false, true, true,
                  false)), (String ((Ascii (true, false, false, true, false,
                  true, true, false)), (String ((Ascii (true, true, false,
                  false, true, true, true, false)), (String ((Ascii (true,
                  false, true, false, false, true, true, false)),
                  EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                  h1)
           | XFn f -> Ok ((VFun (f, vs)), h1)
           | XCallV ->
             (match vs with
              | [] -> Stuck
              | v :: rest ->
                (match v with
                 | VFun (f, env) -> call0 fuel' f (app env rest) h1
                 | _ -> Stuck))
           | XShow r ->
             (match vs with
              | [] -> Stuck
              | v :: l ->
                (match l with
                 | [] ->
                   bind (show fuel' r v h1) (fun pat0 ->
                     let (s, h2) = pat0 in Ok ((VStr s), h2))
                 | _ :: _ -> Stuck))
           | XRaise ->
             (match vs with
              | [] -> Stuck
              | v :: l ->
                (match l with
                 | [] ->
                   (match raise_of p h1 v with
                    | Some x -> Exn (x, h1)
                    | None ->
                      err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                        (Stdlib.Int.succ
                        0)))))))))))))))))))))))))))))))))))))))))))))))))
                        (String ((Ascii (true, false, true, false, false,
                        true, true, false)), (String ((Ascii (false, false,
                        false, true, true, true, true, false)), (String
                        ((Ascii (true, true, false, false, false, true, true,
                        false)), (String ((Ascii (true, false, true, false,
                        false, true, true, false)), (String ((Ascii (false,
                        false, false, false, true, true, true, false)),
                        (String ((Ascii (false, false, true, false, true,
                        true, true, false)), (String ((Ascii (true, false,
                        false, true, false, true, true, false)), (String
                        ((Ascii (true, true, true, true, false, true, true,
                        false)), (String ((Ascii (false, true, true, true,
                        false, true, true, false)), (String ((Ascii (true,
                        true, false, false, true, true, true, false)), (String
                        ((Ascii (false, false, false, false, false, true,
                        false, false)), (String ((Ascii (true, false, true,
                        true, false, true, true, false)), (String ((Ascii
                        (true, false, true, false, true, true, true, false)),
                        (String ((Ascii (true, true, false, false, true, true,
                        true, false)), (String ((Ascii (false, false, true,
                        false, true, true, true, false)), (String ((Ascii
                        (false, false, false, false, false, true, false,
                        false)), (String ((Ascii (false, false, true, false,
                        false, true, true, false)), (String ((Ascii (true,
                        false, true, false, false, true, true, false)),
                        (String ((Ascii (false, true, false, false, true,
                        true, true, false)), (String ((Ascii (true, false,
                        false, true, false, true, true, false)), (String
                        ((Ascii (false, true, true, false, true, true, true,
                        false)), (String ((Ascii (true, false, true, false,
                        false, true, true, false)), (String ((Ascii (false,
                        false, false, false, false, true, false, false)),
                        (String ((Ascii (false, true, true, false, false,
                        true, true, false)), (String ((Ascii (false, true,
                        false, false, true, true, true, false)), (String
                        ((Ascii (true, true, true, true, false, true, true,
                        false)), (String ((Ascii (true, false, true, true,
                        false, true, true, false)), (String ((Ascii (false,
                        false, false, false, false, true, false, false)),
                        (String ((Ascii (false, true, false, false, false,
                        false, true, false)), (String ((Ascii (true, false,
                        false, false, false, true, true, false)), (String
                        ((Ascii (true, true, false, false, true, true, true,
                        false)), (String ((Ascii (true, false, true, false,
                        false, true, true, false)), (String ((Ascii (true,
                        false, true, false, false, false, true, false)),
                        (String ((Ascii (false, false, false, true, true,
                        true, true, false)), (String ((Ascii (true, true,
                        false, false, false, true, true, false)), (String
                        ((Ascii (true, false, true, false, false, true, true,
                        false)), (String ((Ascii (false, false, false, false,
                        true, true, true, false)), (String ((Ascii (false,
                        false, true, false, true, true, true, false)), (String
                        ((Ascii (true, false, false, true, false, true, true,
                        false)), (String ((Ascii (true, true, true, true,
                        false, true, true, false)), (String ((Ascii (false,
                        true, true, true, false, true, true, false)),
                        EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))))
                        h1)
                 | _ :: _ -> Stuck))
           | XExc b -> Ok (new_obj h1 ((OExc b), ((VTuple vs) :: []))))))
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
                  then Ok (RRaise ((XB (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ
                         0)))))))))))))))))))))))))))))))))))))))))))))))))),
                         st, h2))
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
            | None ->
              Ok (RRaise ((XB (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                (Stdlib.Int.succ 0)))))))))))))))))))))), st, h)))
         | None ->
           Ok (RRaise ((XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             0)))))))))))))))))))))), st, h)))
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
               | Some hb -> exec_stmts fuel' st1 (set_cur h1 x) hb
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
  and show fuel r v h =
    (fun fO fS n -> if n=0 then fO () else fS (n-1))
      (fun _ -> Timeout)
      (fun fuel' ->
      let shows =
        let rec shows ws h0 =
          match ws with
          | [] -> Ok ([], h0)
          | w :: ws' ->
            bind (show fuel' true w h0) (fun pat ->
              let (s, h1) = pat in
              bind (shows ws' h1) (fun pat0 ->
                let (ss, h2) = pat0 in Ok ((s :: ss), h2)))
        in shows
      in
      let exc_text = fun name args ->
        if r
        then bind (shows args h) (fun pat ->
               let (ss, h1) = pat in
               Ok
               ((app name
                  (app
                    (msg (String ((Ascii (false, false, false, true, false,
                      true, false, false)), EmptyString)))
                    (app
                      (join_with
                        (msg (String ((Ascii (false, false, true, true, false,
                          true, false, false)), (String ((Ascii (false, false,
                          false, false, false, true, false, false)),
                          EmptyString)))))
                        ss)
                      (msg (String ((Ascii (true, false, false, true, false,
                        true, false, false)), EmptyString)))))),
               h1))
        else (match args with
              | [] -> Ok ([], h)
              | a :: l ->
                (match l with
                 | [] -> show fuel' false a h
                 | _ :: _ -> show fuel' true (VTuple args) h))
      in
      (match v with
       | VRef l ->
         (match nth_error h.objs l with
          | Some o ->
            let (o0, ws) = o in
            (match o0 with
             | OClass c ->
               let own = method_of p c (if r then m_repr else m_str) in
               let m =
                 match own with
                 | Some f -> Some f
                 | None -> if r then None else method_of p c m_repr
               in
               (match m with
                | Some f ->
                  bind (call0 fuel' f (v :: []) h) (fun pat ->
                    let (s, h1) = pat in
                    (match s with
                     | VStr t -> Ok (t, h1)
                     | _ ->
                       err (XB (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                         (Stdlib.Int.succ
                         0)))))))))))))))))))))))))))))))))))))))))))))))))
                         (String ((Ascii (true, true, true, true, true, false,
                         true, false)), (String ((Ascii (true, true, true,
                         true, true, false, true, false)), (String ((Ascii
                         (true, true, false, false, true, true, true, false)),
                         (String ((Ascii (false, false, true, false, true,
                         true, true, false)), (String ((Ascii (false, true,
                         false, false, true, true, true, false)), (String
                         ((Ascii (true, true, true, true, true, false, true,
                         false)), (String ((Ascii (true, true, true, true,
                         true, false, true, false)), (String ((Ascii (false,
                         false, false, false, false, true, false, false)),
                         (String ((Ascii (false, true, false, false, true,
                         true, true, false)), (String ((Ascii (true, false,
                         true, false, false, true, true, false)), (String
                         ((Ascii (false, false, true, false, true, true, true,
                         false)), (String ((Ascii (true, false, true, false,
                         true, true, true, false)), (String ((Ascii (false,
                         true, false, false, true, true, true, false)),
                         (String ((Ascii (false, true, true, true, false,
                         true, true, false)), (String ((Ascii (true, false,
                         true, false, false, true, true, false)), (String
                         ((Ascii (false, false, true, false, false, true,
                         true, false)), (String ((Ascii (false, false, false,
                         false, false, true, false, false)), (String ((Ascii
                         (false, true, true, true, false, true, true, false)),
                         (String ((Ascii (true, true, true, true, false, true,
                         true, false)), (String ((Ascii (false, true, true,
                         true, false, true, true, false)), (String ((Ascii
                         (true, false, true, true, false, true, false,
                         false)), (String ((Ascii (true, true, false, false,
                         true, true, true, false)), (String ((Ascii (false,
                         false, true, false, true, true, true, false)),
                         (String ((Ascii (false, true, false, false, true,
                         true, true, false)), (String ((Ascii (true, false,
                         false, true, false, true, true, false)), (String
                         ((Ascii (false, true, true, true, false, true, true,
                         false)), (String ((Ascii (true, true, true, false,
                         false, true, true, false)),
                         EmptyString))))))))))))))))))))))))))))))))))))))))))))))))))))))
                         h1))
                | None ->
                  (match meta_of p c with
                   | Some k ->
                     (match k.m_xbase with
                      | Some _ ->
                        exc_text k.m_name
                          (match ws with
                           | [] -> []
                           | v0 :: _ ->
                             (match v0 with
                              | VInt _ -> []
                              | VBool _ -> []
                              | VNone -> []
                              | VStr _ -> []
                              | VRef _ -> []
                              | VFloat _ -> []
                              | VTuple a -> a
                              | VFun (_, _) -> []))
                      | None ->
                        if k.m_data
                        then bind (shows ws h) (fun pat ->
                               let (ss, h1) = pat in
                               Ok
                               ((app k.m_name
                                  (app
                                    (msg (String ((Ascii (false, false, false,
                                      true, false, true, false, false)),
                                      EmptyString)))
                                    (app
                                      (join_with
                                        (msg (String ((Ascii (false, false,
                                          true, true, false, true, false,
                                          false)), (String ((Ascii (false,
                                          false, false, false, false, true,
                                          false, false)), EmptyString)))))
                                        (map (fun fs ->
                                          app (fst fs)
                                            (app
                                              (msg (String ((Ascii (true,
                                                false, true, true, true, true,
                                                false, false)), EmptyString)))
                                              (snd fs)))
                                          (combine k.m_fields ss)))
                                      (msg (String ((Ascii (true, false,
                                        false, true, false, true, false,
                                        false)), EmptyString)))))),
                               h1))
                        else Ok
                               ((app
                                  (msg (String ((Ascii (false, false, true,
                                    true, true, true, false, false)), (String
                                    ((Ascii (true, true, true, true, true,
                                    false, true, false)), (String ((Ascii
                                    (true, true, true, true, true, false,
                                    true, false)), (String ((Ascii (true,
                                    false, true, true, false, true, true,
                                    false)), (String ((Ascii (true, false,
                                    false, false, false, true, true, false)),
                                    (String ((Ascii (true, false, false, true,
                                    false, true, true, false)), (String
                                    ((Ascii (false, true, true, true, false,
                                    true, true, false)), (String ((Ascii
                                    (true, true, true, true, true, false,
                                    true, false)), (String ((Ascii (true,
                                    true, true, true, true, false, true,
                                    false)), (String ((Ascii (false, true,
                                    true, true, false, true, false, false)),
                                    EmptyString)))))))))))))))))))))
                                  (app k.m_name
                                    (msg (String ((Ascii (false, false, false,
                                      false, false, true, false, false)),
                                      (String ((Ascii (true, true, true, true,
                                      false, true, true, false)), (String
                                      ((Ascii (false, true, false, false,
                                      false, true, true, false)), (String
                                      ((Ascii (false, true, false, true,
                                      false, true, true, false)), (String
                                      ((Ascii (true, false, true, false,
                                      false, true, true, false)), (String
                                      ((Ascii (true, true, false, false,
                                      false, true, true, false)), (String
                                      ((Ascii (false, false, true, false,
                                      true, true, true, false)), (String
                                      ((Ascii (false, true, true, true, true,
                                      true, false, false)),
                                      EmptyString))))))))))))))))))),
                               h))
                   | None -> Stuck))
             | OList _ ->
               bind (shows ws h) (fun pat ->
                 let (ss, h1) = pat in
                 Ok
                 ((app
                    (msg (String ((Ascii (true, true, false, true, true,
                      false, true, false)), EmptyString)))
                    (app
                      (join_with
                        (msg (String ((Ascii (false, false, true, true, false,
                          true, false, false)), (String ((Ascii (false, false,
                          false, false, false, true, false, false)),
                          EmptyString)))))
                        ss)
                      (msg (String ((Ascii (true, false, true, true, true,
                        false, true, false)), EmptyString))))),
                 h1))
             | ODict ->
               bind (shows ws h) (fun pat ->
                 let (ss, h1) = pat in
                 Ok
                 ((app
                    (msg (String ((Ascii (true, true, false, true, true, true,
                      true, false)), EmptyString)))
                    (app
                      (join_with
                        (msg (String ((Ascii (false, false, true, true, false,
                          true, false, false)), (String ((Ascii (false, false,
                          false, false, false, true, false, false)),
                          EmptyString)))))
                        (kv_texts ss))
                      (msg (String ((Ascii (true, false, true, true, true,
                        true, true, false)), EmptyString))))),
                 h1))
             | OSet ->
               (match ws with
                | [] ->
                  Ok
                    ((msg (String ((Ascii (true, true, false, false, true,
                       true, true, false)), (String ((Ascii (true, false,
                       true, false, false, true, true, false)), (String
                       ((Ascii (false, false, true, false, true, true, true,
                       false)), (String ((Ascii (false, false, false, true,
                       false, true, false, false)), (String ((Ascii (true,
                       false, false, true, false, true, false, false)),
                       EmptyString))))))))))),
                    h)
                | _ :: _ ->
                  bind (shows ws h) (fun pat ->
                    let (ss, h1) = pat in
                    Ok
                    ((app
                       (msg (String ((Ascii (true, true, false, true, true,
                         true, true, false)), EmptyString)))
                       (app
                         (join_with
                           (msg (String ((Ascii (false, false, true, true,
                             false, true, false, false)), (String ((Ascii
                             (false, false, false, false, false, true, false,
                             false)), EmptyString)))))
                           ss)
                         (msg (String ((Ascii (true, false, true, true, true,
                           true, true, false)), EmptyString))))),
                    h1)))
             | OExc b ->
               exc_text (match b with
                         | XB n0 -> p.rt.bname n0
                         | _ -> [])
                 (match ws with
                  | [] -> []
                  | v0 :: _ ->
                    (match v0 with
                     | VInt _ -> []
                     | VBool _ -> []
                     | VNone -> []
                     | VStr _ -> []
                     | VRef _ -> []
                     | VFloat _ -> []
                     | VTuple a -> a
                     | VFun (_, _) -> [])))
          | None -> Stuck)
       | VTuple ws ->
         bind (shows ws h) (fun pat ->
           let (ss, h1) = pat in
           Ok
           ((app
              (msg (String ((Ascii (false, false, false, true, false, true,
                false, false)), EmptyString)))
              (app
                (join_with
                  (msg (String ((Ascii (false, false, true, true, false, true,
                    false, false)), (String ((Ascii (false, false, false,
                    false, false, true, false, false)), EmptyString)))))
                  ss)
                (app
                  (match ws with
                   | [] -> []
                   | _ :: l ->
                     (match l with
                      | [] ->
                        msg (String ((Ascii (false, false, true, true, false,
                          true, false, false)), EmptyString))
                      | _ :: _ -> []))
                  (msg (String ((Ascii (true, false, false, true, false, true,
                    false, false)), EmptyString)))))),
           h1))
       | _ -> Ok ((basic_text p r v), h)))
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
   | _ -> None)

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
  | FloorDiv ->
    if nonzero b
    then []
    else (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
           (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))) :: []
  | Mod ->
    if nonzero b
    then []
    else (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
           (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))) :: []
  | Pow ->
    if nonneg b
    then []
    else (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
           (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
           (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))) :: ((XB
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
           0)))))))))))))))))))))))))))))))))))))))))))))))))) :: [])
  | LShift ->
    if nonneg b
    then []
    else (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
           0)))))))))))))))))))))))))))))))))))))))))))))))))) :: []
  | RShift ->
    if nonneg b
    then []
    else (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
           0)))))))))))))))))))))))))))))))))))))))))))))))))) :: []
  | _ -> []

(** val er : exc list list -> int list -> expr -> exc list **)

let rec er t a = function
| Local x ->
  if mem x a
  then []
  else (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ 0)))))))))))))))))))))) :: []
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
| NotNone a0 ->
  app (er t a a0) ((XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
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
    (Stdlib.Int.succ 0))))))))))))))))))))))))))))))))))))))))))))))))) :: [])
| Concat (a0, b) -> app (er t a a0) (er t a b)
| StrCompare (_, a0, b) -> app (er t a a0) (er t a b)
| Len a0 -> er t a a0
| Format parts -> flat_map (er t a) parts
| ListLit (_, es) -> flat_map (er t a) es
| Index (a0, b) ->
  app (er t a a0)
    (app (er t a b) ((XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
      (Stdlib.Int.succ (Stdlib.Int.succ 0)))))))))))))))))) :: []))
| Append (a0, b) -> app (er t a a0) (er t a b)
| Global _ ->
  (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
    0))))))))))))))))))))) :: []
| X (_, _) -> (XB 0) :: []
| _ -> []

(** val loop_locals : int list -> int -> int -> exc list **)

let loop_locals a tmp k =
  if (&&) (mem tmp a) (mem k a)
  then []
  else (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
         (Stdlib.Int.succ 0)))))))))))))))))))))) :: []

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
              then (XB (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
                     (Stdlib.Int.succ
                     0)))))))))))))))))))))))))))))))))))))))))))))))))) :: []
              else [])
             (snd (go (x :: a) body))))))
   | SetIndex (a0, b, e) ->
     ((Some a),
       (app (er t a e)
         (app (er t a a0)
           (app (er t a b) ((XB (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             (Stdlib.Int.succ (Stdlib.Int.succ (Stdlib.Int.succ
             0)))))))))))))))))) :: [])))))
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
| X (_, _) -> false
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
