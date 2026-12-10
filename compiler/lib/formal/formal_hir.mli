
val negb : bool -> bool

val fst : ('a1 * 'a2) -> 'a1

val snd : ('a1 * 'a2) -> 'a2

val length : 'a1 list -> int

val app : 'a1 list -> 'a1 list -> 'a1 list

type comparison =
| Eq
| Lt
| Gt

val add : int -> int -> int

val eqb : bool -> bool -> bool

module Nat :
 sig
  val ltb : int -> int -> bool
 end

module Pos :
 sig
  val succ : Big_int_Z.big_int -> Big_int_Z.big_int

  val add : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val add_carry : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val pred_double : Big_int_Z.big_int -> Big_int_Z.big_int

  val pred_N : Big_int_Z.big_int -> Big_int_Z.big_int

  val mul : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val iter : ('a1 -> 'a1) -> 'a1 -> Big_int_Z.big_int -> 'a1

  val div2 : Big_int_Z.big_int -> Big_int_Z.big_int

  val div2_up : Big_int_Z.big_int -> Big_int_Z.big_int

  val compare_cont :
    comparison -> Big_int_Z.big_int -> Big_int_Z.big_int -> comparison

  val compare : Big_int_Z.big_int -> Big_int_Z.big_int -> comparison

  val eqb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool

  val coq_Nsucc_double : Big_int_Z.big_int -> Big_int_Z.big_int

  val coq_Ndouble : Big_int_Z.big_int -> Big_int_Z.big_int

  val coq_lor : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val coq_land : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val ldiff : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val coq_lxor : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val iter_op : ('a1 -> 'a1 -> 'a1) -> Big_int_Z.big_int -> 'a1 -> 'a1

  val to_nat : Big_int_Z.big_int -> int

  val of_succ_nat : int -> Big_int_Z.big_int
 end

module Coq_Pos :
 sig
  val succ : Big_int_Z.big_int -> Big_int_Z.big_int

  val size : Big_int_Z.big_int -> Big_int_Z.big_int
 end

module N :
 sig
  val succ_pos : Big_int_Z.big_int -> Big_int_Z.big_int

  val coq_lor : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val coq_land : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val ldiff : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val coq_lxor : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int
 end

module Z :
 sig
  val double : Big_int_Z.big_int -> Big_int_Z.big_int

  val succ_double : Big_int_Z.big_int -> Big_int_Z.big_int

  val pred_double : Big_int_Z.big_int -> Big_int_Z.big_int

  val pos_sub : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val add : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val opp : Big_int_Z.big_int -> Big_int_Z.big_int

  val sub : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val mul : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val pow_pos : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val pow : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val compare : Big_int_Z.big_int -> Big_int_Z.big_int -> comparison

  val leb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool

  val ltb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool

  val eqb : Big_int_Z.big_int -> Big_int_Z.big_int -> bool

  val to_nat : Big_int_Z.big_int -> int

  val of_nat : int -> Big_int_Z.big_int

  val of_N : Big_int_Z.big_int -> Big_int_Z.big_int

  val pos_div_eucl :
    Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int * Big_int_Z.big_int

  val div_eucl :
    Big_int_Z.big_int -> Big_int_Z.big_int ->
    Big_int_Z.big_int * Big_int_Z.big_int

  val div : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val modulo : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val div2 : Big_int_Z.big_int -> Big_int_Z.big_int

  val shiftl : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val shiftr : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val coq_lor : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val coq_land : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val coq_lxor : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val abs : Big_int_Z.big_int -> Big_int_Z.big_int

  val log2 : Big_int_Z.big_int -> Big_int_Z.big_int
 end

val map : ('a1 -> 'a2) -> 'a1 list -> 'a2 list

val seq : int -> int -> int list

val repeat : 'a1 -> int -> 'a1 list

val nth : int -> 'a1 list -> 'a1 -> 'a1

val nth_error : 'a1 list -> int -> 'a1 option

val remove : ('a1 -> 'a1 -> bool) -> 'a1 -> 'a1 list -> 'a1 list

val concat : 'a1 list list -> 'a1 list

val flat_map : ('a1 -> 'a2 list) -> 'a1 list -> 'a2 list

val fold_left : ('a1 -> 'a2 -> 'a1) -> 'a2 list -> 'a1 -> 'a1

val existsb : ('a1 -> bool) -> 'a1 list -> bool

val forallb : ('a1 -> bool) -> 'a1 list -> bool

val filter : ('a1 -> bool) -> 'a1 list -> 'a1 list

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

val exc_beq : exc -> exc -> bool

val exc_mro : exc -> exc list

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

val flocals : func -> ty list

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

val empty_store : store

val update : store -> int -> value -> store

type otag =
| OClass of int
| OList of ty

type obj = otag * value list

type heap = { objs : obj list; out : value list list; sites : int option list;
              gs : store }

val empty_heap : heap

val alloc : heap -> obj -> int option -> heap

val emit : heap -> value list -> heap

val set_global : heap -> int -> value -> heap

type 'a outcome =
| Ok of 'a
| Exn of exc * heap
| Timeout
| Stuck

val set_nth : 'a1 list -> int -> 'a1 -> 'a1 list

type result =
| RNormal of store * heap
| RBreak of store * heap
| RContinue of store * heap
| RReturn of value * store * heap
| RRaise of exc * store * heap

val res_state : result -> store * heap

val with_state : result -> store -> heap -> result

val handles : exc list -> exc -> bool

val find_handler : exc -> (exc list * stmt list) list -> stmt list option

val bind : 'a1 outcome -> ('a1 -> 'a2 outcome) -> 'a2 outcome

val bind_s : store -> 'a1 outcome -> ('a1 -> result outcome) -> result outcome

val eval_arith :
  heap -> binop -> Big_int_Z.big_int -> Big_int_Z.big_int -> value outcome

val eval_compare : cmpop -> Big_int_Z.big_int -> Big_int_Z.big_int -> bool

val dec_digits : int -> Big_int_Z.big_int -> int list -> int list

val show_int : Big_int_Z.big_int -> int list

val text : value -> int list option

val texts : value list -> int list list option

val str_eqb : int list -> int list -> bool

val str_ltb : int list -> int list -> bool

val eval_str_compare : cmpop -> int list -> int list -> bool

val bind_args : int -> value list -> store -> store

val read_field : heap -> value -> int -> value outcome

val write_field : heap -> value -> int -> value -> heap outcome

val norm_index : Big_int_Z.big_int -> int -> int option

val list_get : heap -> value -> Big_int_Z.big_int -> value outcome

val list_set : heap -> value -> Big_int_Z.big_int -> value -> heap outcome

val list_append : heap -> value -> value -> heap outcome

val len_of : heap -> value -> Big_int_Z.big_int outcome

val list_next : heap -> value -> Big_int_Z.big_int -> value option

val call :
  program -> int -> int -> value list -> heap -> (value * heap) outcome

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

val range_inv : int list -> int -> stmt list -> int list

val list_inv : int list -> int -> int -> stmt list -> int list

val printable_b : ty -> bool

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

val print_ok :
  cls list -> sig0 list -> ty list -> int list -> expr list -> bool

val check_stmt :
  cls list -> sig0 list -> ty list -> ty -> loop_ctx -> int list -> stmt ->
  (int list * bool) option

val check_stmts :
  cls list -> sig0 list -> ty list -> ty -> loop_ctx -> int list -> stmt list
  -> (int list * bool) option

val check_func : cls list -> sig0 list -> func -> bool

val check_program : program -> bool

val claims : exc list list -> int -> exc list

val nonzero : expr -> bool

val nonneg : expr -> bool

val div_raises : binop -> expr -> exc list

val er : exc list list -> int list -> expr -> exc list

val loop_locals : int list -> int -> int -> exc list

val join0 : int list option -> int list option -> int list option

val handled : (exc list * stmt list) list -> exc -> bool

val rs : exc list list -> int list -> stmt -> int list option * exc list

val rss : exc list list -> int list -> stmt list -> int list option * exc list

val func_raises_ok : exc list list -> int -> func -> bool

val borrowed : bool list list -> int -> int -> bool

val sens : int list -> int list -> expr -> bool

val pass_ok :
  int list -> bool list list -> int list -> int -> int -> expr list -> bool

val eok : int list -> bool list list -> int list -> expr -> bool

val sok : int list -> bool list list -> int list -> stmt -> bool

val assigns : stmt -> (int * expr) list

val close : int list -> int -> (int * expr) list -> int list -> int list

val kept : int list -> bool list list -> int -> func -> int list

val func_esc_ok : int list -> bool list list -> int -> func -> bool
