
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

(** val app : 'a1 list -> 'a1 list -> 'a1 list **)

let rec app l m =
  match l with
  | [] -> m
  | a :: l1 -> a :: (app l1 m)

(** val eqb : bool -> bool -> bool **)

let eqb b1 b2 =
  if b1 then b2 else if b2 then false else true

module Nat =
 struct
 end

(** val map : ('a1 -> 'a2) -> 'a1 list -> 'a2 list **)

let rec map f = function
| [] -> []
| a :: l0 -> (f a) :: (map f l0)

(** val nth_error : 'a1 list -> int -> 'a1 option **)

let rec nth_error l n =
  (fun fO fS n -> if n=0 then fO () else fS (n-1))
    (fun _ -> match l with
              | [] -> None
              | x :: _ -> Some x)
    (fun n0 -> match l with
               | [] -> None
               | _ :: l' -> nth_error l' n0)
    n

(** val remove : ('a1 -> 'a1 -> bool) -> 'a1 -> 'a1 list -> 'a1 list **)

let rec remove eq_dec x = function
| [] -> []
| y :: tl ->
  if eq_dec x y then remove eq_dec x tl else y :: (remove eq_dec x tl)

(** val concat : 'a1 list list -> 'a1 list **)

let rec concat = function
| [] -> []
| x :: l0 -> app x (concat l0)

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
| TClass of int
| TOptional of int

type exc =
| BaseException
| Exception
| ArithmeticError
| ZeroDivisionError
| NameError
| UnboundLocalError
| TypeError
| ValueError

type callee =
| Func of int
| Ctor of int

type binop =
| Add
| Sub
| Mult
| FloorDiv
| Mod

type cmpop =
| Eq
| NotEq
| Lt
| LtE
| Gt
| GtE

type expr =
| Int of int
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

type stmt =
| Assign of int * expr
| SetField of expr * int * int * expr
| ExprStmt of expr
| If of expr * stmt list * stmt list
| While of expr * stmt list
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

let assign_narrow x t n =
  app (if is_class t then x :: [] else []) (remove (=) x n)

type loop_ctx = (int list * int list) option

(** val ty_eqb : ty -> ty -> bool **)

let ty_eqb a b =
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
  | TClass c -> (match b with
                 | TClass d -> (=) c d
                 | _ -> false)
  | TOptional c -> (match b with
                    | TOptional d -> (=) c d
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

let loop_inv n body =
  filter (fun x -> negb (mem x (assigned body))) n

(** val check_expr :
    cls list -> sig0 list -> ty list -> int list -> expr -> ty option **)

let rec check_expr cl sg locals n e =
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
           (match check_expr cl sg locals n e' with
            | Some t' -> (&&) (subb t' t) (args_ok es' ts')
            | None -> false))
    in args_ok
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
           if mem x n then Some (TClass c) else Some (TOptional c)
         | x0 -> Some x0)
      | None -> None)
   | Arith (_, a, b) ->
     (match check_expr cl sg locals n a with
      | Some t ->
        (match t with
         | TInt ->
           (match check_expr cl sg locals n b with
            | Some t0 -> (match t0 with
                          | TInt -> Some TInt
                          | _ -> None)
            | None -> None)
         | _ -> None)
      | None -> None)
   | Neg a ->
     (match check_expr cl sg locals n a with
      | Some t -> (match t with
                   | TInt -> Some TInt
                   | _ -> None)
      | None -> None)
   | Not a ->
     (match check_expr cl sg locals n a with
      | Some t -> (match t with
                   | TBool -> Some TBool
                   | _ -> None)
      | None -> None)
   | Compare (_, a, b) ->
     (match check_expr cl sg locals n a with
      | Some t ->
        (match t with
         | TInt ->
           (match check_expr cl sg locals n b with
            | Some t0 -> (match t0 with
                          | TInt -> Some TBool
                          | _ -> None)
            | None -> None)
         | _ -> None)
      | None -> None)
   | And (a, b) ->
     (match check_expr cl sg locals n a with
      | Some t ->
        (match t with
         | TBool ->
           (match check_expr cl sg locals (app (narrow true a) n) b with
            | Some t0 -> (match t0 with
                          | TBool -> Some TBool
                          | _ -> None)
            | None -> None)
         | _ -> None)
      | None -> None)
   | Or (a, b) ->
     (match check_expr cl sg locals n a with
      | Some t ->
        (match t with
         | TBool ->
           (match check_expr cl sg locals (app (narrow false a) n) b with
            | Some t0 -> (match t0 with
                          | TBool -> Some TBool
                          | _ -> None)
            | None -> None)
         | _ -> None)
      | None -> None)
   | IfExp (c, a, b) ->
     (match check_expr cl sg locals n c with
      | Some t ->
        (match t with
         | TBool ->
           (match check_expr cl sg locals (app (narrow true c) n) a with
            | Some ta ->
              (match check_expr cl sg locals (app (narrow false c) n) b with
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
      | Ctor c ->
        (match nth_error cl c with
         | Some k -> if args_ok args k then Some (TClass c) else None
         | None -> None))
   | Field (o, c, i) ->
     (match check_expr cl sg locals n o with
      | Some t ->
        (match t with
         | TClass d -> if (=) d c then field_ty cl c i else None
         | _ -> None)
      | None -> None)
   | IsNone (a, _) ->
     (match check_expr cl sg locals n a with
      | Some t -> (match t with
                   | TInt -> None
                   | TBool -> None
                   | _ -> Some TBool)
      | None -> None)
   | NotNone a ->
     (match check_expr cl sg locals n a with
      | Some t ->
        (match t with
         | TClass c -> Some (TClass c)
         | TOptional c -> Some (TClass c)
         | _ -> None)
      | None -> None))

(** val check_against :
    cls list -> sig0 list -> ty list -> int list -> expr -> ty -> bool **)

let check_against cl sg locals n e t =
  match check_expr cl sg locals n e with
  | Some t' -> subb t' t
  | None -> false

(** val check_class :
    cls list -> sig0 list -> ty list -> int list -> expr -> int -> bool **)

let check_class cl sg locals n e c =
  match check_expr cl sg locals n e with
  | Some t -> (match t with
               | TClass d -> (=) d c
               | _ -> false)
  | None -> false

(** val join_narrow : int list -> bool -> int list -> bool -> int list **)

let join_narrow n1 a1 n2 a2 =
  if a1 then n2 else if a2 then n1 else inter n1 n2

(** val join_all : (int list * bool) list -> int list **)

let join_all rs =
  match filter (fun r -> negb (snd r)) rs with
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

let handlers_ok nj rs =
  forallb (fun r -> (||) (snd r) (incl_b nj (fst r))) rs

(** val check_stmt :
    cls list -> sig0 list -> ty list -> ty -> loop_ctx -> int list -> stmt ->
    (int list * bool) option **)

let rec check_stmt cl sg locals ret lp n s =
  let go =
    let rec go lp0 n0 = function
    | [] -> Some (n0, false)
    | x :: l' ->
      (match check_stmt cl sg locals ret lp0 n0 x with
       | Some p ->
         let (n1, a1) = p in
         (match go lp0 n1 l' with
          | Some p0 -> let (n2, a2) = p0 in Some (n2, ((||) a1 a2))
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
          | Some rs -> Some (r :: rs)
          | None -> None)
       | None -> None)
    in goh
  in
  (match s with
   | Assign (x, e) ->
     (match nth_error locals x with
      | Some tx ->
        (match check_expr cl sg locals n e with
         | Some t ->
           if subb t tx then Some ((assign_narrow x t n), false) else None
         | None -> None)
      | None -> None)
   | SetField (o, c, i, e) ->
     (match field_ty cl c i with
      | Some t ->
        if (&&) (check_class cl sg locals n o c)
             (check_against cl sg locals n e t)
        then Some (n, false)
        else None
      | None -> None)
   | ExprStmt e ->
     (match check_expr cl sg locals n e with
      | Some _ -> Some (n, false)
      | None -> None)
   | If (c, s1, s2) ->
     if check_against cl sg locals n c TBool
     then (match go lp (app (narrow true c) n) s1 with
           | Some p ->
             let (n1, a1) = p in
             (match go lp (app (narrow false c) n) s2 with
              | Some p0 ->
                let (n2, a2) = p0 in
                Some ((join_narrow n1 a1 n2 a2), ((&&) a1 a2))
              | None -> None)
           | None -> None)
     else None
   | While (c, body) ->
     let inv = loop_inv n body in
     if check_against cl sg locals inv c TBool
     then (match go (Some (inv, inv)) (app (narrow true c) inv) body with
           | Some p ->
             let (nb, ab) = p in
             if (||) ab (incl_b inv nb) then Some (inv, false) else None
           | None -> None)
     else None
   | Return e0 ->
     (match e0 with
      | Some e ->
        if check_against cl sg locals n e ret then Some (n, true) else None
      | None -> if subb TNone ret then Some (n, true) else None)
   | Raise _ -> Some (n, true)
   | Try (body, hs, orelse, fin) ->
     (match go lp n body with
      | Some p ->
        let (nb, ab) = p in
        (match goh lp hs with
         | Some rs ->
           (match go lp nb orelse with
            | Some p0 ->
              let (no, ao) = p0 in
              let nj = join_all ((no, ao) :: rs) in
              if (&&) ((||) ao (incl_b nj no)) (handlers_ok nj rs)
              then (match go lp nj fin with
                    | Some p1 ->
                      let (nf, af) = p1 in
                      (match go lp [] fin with
                       | Some _ ->
                         if fin_loop_ok lp (go lp (loop_lb lp) fin)
                              (go lp (loop_lc lp) fin)
                         then Some (nf,
                                ((||) af ((&&) ((||) ab ao) (forallb snd rs))))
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
        let (_, lb) = p in if incl_b lb n then Some (n, true) else None
      | None -> None)
   | Continue ->
     (match lp with
      | Some p ->
        let (lc, _) = p in if incl_b lc n then Some (n, true) else None
      | None -> None)
   | Pass -> Some (n, false))

(** val check_stmts :
    cls list -> sig0 list -> ty list -> ty -> loop_ctx -> int list -> stmt
    list -> (int list * bool) option **)

let rec check_stmts cl sg locals ret lp n = function
| [] -> Some (n, false)
| x :: l' ->
  (match check_stmt cl sg locals ret lp n x with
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
