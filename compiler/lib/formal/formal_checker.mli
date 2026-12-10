
val negb : bool -> bool

val fst : ('a1 * 'a2) -> 'a1

val snd : ('a1 * 'a2) -> 'a2

val app : 'a1 list -> 'a1 list -> 'a1 list

val eqb : bool -> bool -> bool

module Nat :
 sig
 end

val map : ('a1 -> 'a2) -> 'a1 list -> 'a2 list

val nth_error : 'a1 list -> int -> 'a1 option

val remove : ('a1 -> 'a1 -> bool) -> 'a1 -> 'a1 list -> 'a1 list

val concat : 'a1 list list -> 'a1 list

val fold_left : ('a1 -> 'a2 -> 'a1) -> 'a2 list -> 'a1 -> 'a1

val existsb : ('a1 -> bool) -> 'a1 list -> bool

val forallb : ('a1 -> bool) -> 'a1 list -> bool

val filter : ('a1 -> bool) -> 'a1 list -> 'a1 list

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

val flocals : func -> ty list

type cls = ty list
  (* singleton inductive, whose constructor was Build_cls *)

type program = { classes : cls list; funcs : func list }

type sig0 = ty list * ty

val fsig : func -> sig0

val sigs : program -> sig0 list

val field_ty : cls list -> int -> int -> ty option

val narrow : bool -> expr -> int list

val is_class : ty -> bool

val assign_narrow : int -> ty -> int list -> int list

type loop_ctx = (int list * int list) option

val ty_eqb : ty -> ty -> bool

val subb : ty -> ty -> bool

val join : ty -> ty -> ty option

val mem : int -> int list -> bool

val incl_b : int list -> int list -> bool

val inter : int list -> int list -> int list

val assigned_stmt : stmt -> int list

val assigned : stmt list -> int list

val loop_inv : int list -> stmt list -> int list

val check_expr :
  cls list -> sig0 list -> ty list -> int list -> expr -> ty option

val check_against :
  cls list -> sig0 list -> ty list -> int list -> expr -> ty -> bool

val check_class :
  cls list -> sig0 list -> ty list -> int list -> expr -> int -> bool

val join_narrow : int list -> bool -> int list -> bool -> int list

val join_all : (int list * bool) list -> int list

val fin_loop_ok :
  loop_ctx -> (int list * bool) option -> (int list * bool) option -> bool

val loop_lb : loop_ctx -> int list

val loop_lc : loop_ctx -> int list

val handlers_ok : int list -> (int list * bool) list -> bool

val check_stmt :
  cls list -> sig0 list -> ty list -> ty -> loop_ctx -> int list -> stmt ->
  (int list * bool) option

val check_stmts :
  cls list -> sig0 list -> ty list -> ty -> loop_ctx -> int list -> stmt list
  -> (int list * bool) option

val check_func : cls list -> sig0 list -> func -> bool

val check_program : program -> bool
