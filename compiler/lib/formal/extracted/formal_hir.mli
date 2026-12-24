(* SPDX-License-Identifier: MIT *)
(* Generated from the proofs of formal/ by `python tests/formal_proofs_test.py --update`: do not edit. *)

type __ = Obj.t

val xorb : bool -> bool -> bool

val negb : bool -> bool

val option_map : ('a1 -> 'a2) -> 'a1 option -> 'a2 option

val fst : ('a1 * 'a2) -> 'a1

val snd : ('a1 * 'a2) -> 'a2

val length : 'a1 list -> int

val app : 'a1 list -> 'a1 list -> 'a1 list

type comparison =
| Eq
| Lt
| Gt

val compOpp : comparison -> comparison

val id : __ -> __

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

val add : int -> int -> int

val mul : int -> int -> int

val sub : int -> int -> int

val tail_add : int -> int -> int

val tail_addmul : int -> int -> int -> int

val tail_mul : int -> int -> int

val of_uint_acc : uint -> int -> int

val of_uint : uint -> int

val of_hex_uint_acc : uint0 -> int -> int

val of_hex_uint : uint0 -> int

val of_num_uint : uint1 -> int

val eqb : bool -> bool -> bool

module Nat :
 sig
  val pred : int -> int

  val sub : int -> int -> int

  val compare : int -> int -> comparison

  val max : int -> int -> int

  val min : int -> int -> int

  val odd : int -> bool

  val divmod : int -> int -> int -> int -> int * int

  val div : int -> int -> int

  val modulo : int -> int -> int

  val iter : int -> ('a1 -> 'a1) -> 'a1 -> 'a1

  val div2 : int -> int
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

  val add : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val add_carry : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val mul : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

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

module Coq_N :
 sig
  val add : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val mul : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val to_nat : Big_int_Z.big_int -> int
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

  val max : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val min : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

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

  val even : Big_int_Z.big_int -> bool

  val div2 : Big_int_Z.big_int -> Big_int_Z.big_int

  val shiftl : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val shiftr : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val coq_lor : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val coq_land : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val coq_lxor : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

  val succ : Big_int_Z.big_int -> Big_int_Z.big_int

  val pred : Big_int_Z.big_int -> Big_int_Z.big_int

  val sgn : Big_int_Z.big_int -> Big_int_Z.big_int

  val abs : Big_int_Z.big_int -> Big_int_Z.big_int

  val odd : Big_int_Z.big_int -> bool

  val log2 : Big_int_Z.big_int -> Big_int_Z.big_int

  val lnot : Big_int_Z.big_int -> Big_int_Z.big_int
 end

val map : ('a1 -> 'a2) -> 'a1 list -> 'a2 list

val seq : int -> int -> int list

val repeat : 'a1 -> int -> 'a1 list

val nth : int -> 'a1 list -> 'a1 -> 'a1

val firstn : int -> 'a1 list -> 'a1 list

val skipn : int -> 'a1 list -> 'a1 list

val hd : 'a1 -> 'a1 list -> 'a1

val tl : 'a1 list -> 'a1 list

val nth_error : 'a1 list -> int -> 'a1 option

val rev : 'a1 list -> 'a1 list

val rev_append : 'a1 list -> 'a1 list -> 'a1 list

val concat : 'a1 list list -> 'a1 list

val flat_map : ('a1 -> 'a2 list) -> 'a1 list -> 'a2 list

val fold_left : ('a1 -> 'a2 -> 'a1) -> 'a2 list -> 'a1 -> 'a1

val fold_right : ('a2 -> 'a1 -> 'a1) -> 'a1 -> 'a2 list -> 'a1

val existsb : ('a1 -> bool) -> 'a1 list -> bool

val forallb : ('a1 -> bool) -> 'a1 list -> bool

val filter : ('a1 -> bool) -> 'a1 list -> 'a1 list

val find : ('a1 -> bool) -> 'a1 list -> 'a1 option

val combine : 'a1 list -> 'a2 list -> ('a1 * 'a2) list

val set_nth : 'a1 list -> int -> 'a1 -> 'a1 list

module Trie :
 sig
  type 'a t =
  | Leaf
  | Node of 'a t * 'a option * 'a t

  val empty : 'a1 t

  val find : int -> 'a1 t -> 'a1 option

  val add_f : int -> int -> 'a1 -> 'a1 t -> 'a1 t

  val add : int -> 'a1 -> 'a1 t -> 'a1 t
 end

val key : int -> int

type 'a vec = { vlen : int; vmap : 'a Trie.t }

val vget : 'a1 vec -> int -> 'a1 option

val vempty : 'a1 vec

val vpush : 'a1 vec -> 'a1 -> 'a1 vec

val vset_in : 'a1 vec -> int -> 'a1 -> 'a1 vec

val vpop : 'a1 vec -> 'a1 vec

val vset : 'a1 vec -> int -> 'a1 -> 'a1 vec

val take_acc : 'a1 Trie.t -> int -> 'a1 list -> 'a1 list

val vlist : 'a1 vec -> 'a1 list

val vec_of_list : 'a1 list -> 'a1 vec

type float = Stdlib.Float.t

val abs0 : float -> float

val opp0 : float -> float

val eqb0 : float -> float -> bool

val ltb0 : float -> float -> bool

val leb0 : float -> float -> bool

val mul0 : float -> float -> float

val add0 : float -> float -> float

val sub0 : float -> float -> float

val div0 : float -> float -> float

val infinity : float

type ty =
| TInt
| TBool
| TNone
| TStr
| TFloat
| TClass of int
| TOptional of int
| TList of ty
| TTuple of ty list
| TUnion of ty list
| TAny
| TDict of ty * ty
| TParam of int

type exc =
| XB of int
| XUser of int
| XObj of int list * exc * int
| XMsg of exc * int list
| XClass of int list * exc

val builtin_bases : int list list

val nats_beq : int list -> int list -> bool

val exc_beq : exc -> exc -> bool

val builtin_mro : int -> exc list

val user_mro : int list -> exc -> exc list -> exc list

val exc_mro : exc -> exc list

type callee =
| Func of int
| Ctor of int * int
| Virt of (int * int) list * ty

val vlookup : (int * int) list -> int -> int option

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
| PDictMeta
| PDictEntry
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
| PFatal
| PIsInst of int list
| PIsExc of exc list
| PTypeIs of int
| PSetArgs
| PFloatOp of int
| PHash
| PId
| PFormat
| PBytes
| PBytesOf
| PByteArrayOf
| PCodec of int

type kind =
| VKInt
| VKBool
| VKNone
| VKStr
| VKFloat
| VKTuple
| VKRef
| VKOther

val kind_eqb : kind -> kind -> bool

type xop =
| XFloat of float
| XTuple
| XTupleGet of int
| XIsKind of kind
| XAnyGet of kind
| XDictNew of ty * ty
| XDictGet
| XDictSet
| XDictHas
| XDictLen
| XDictKeys
| XPrim of prim
| XInvoke of int
| XCurExc
| XFn of int
| XCallV
| XShow of bool
| XRaise
| XExc of exc
| XOpaque of ty * ty list * exc list * bool list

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

val flocals : func -> ty list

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
                 fmt_str : (int list -> int list -> int list option);
                 codec : (int -> int list list -> int * int list);
                 float_err : (int -> float list -> int * int list);
                 fmt_check : (int list -> int -> int * int list) }

type cmeta = { m_name : int list; m_fields : int list list; m_data : 
               bool; m_eq : bool; m_tuple : bool; m_mro : int list;
               m_xbase : exc option; m_vt : (int * int) list }

val m_str : int

val m_repr : int

type program = { classes : cls list; funcs : func list; meta : cmeta list;
                 rt : runtime }

type ascii =
| Ascii of bool * bool * bool * bool * bool * bool * bool * bool

val eqb1 : ascii -> ascii -> bool

val n_of_digits : bool list -> Big_int_Z.big_int

val n_of_ascii : ascii -> Big_int_Z.big_int

val nat_of_ascii : ascii -> int

type string =
| EmptyString
| String of ascii * string

val eqb2 : string -> string -> bool

val append : string -> string -> string

val list_ascii_of_string : string -> ascii list

type value =
| VInt of Big_int_Z.big_int
| VBool of bool
| VNone
| VStr of int list
| VRef of int
| VFloat of float
| VTuple of value list
| VFun of int * value list
| VBytes of int list

type store =
  value Trie.t
  (* singleton inductive, whose constructor was mkstore *)

val sget : store -> int -> value option

val empty_store : store

val update : store -> int -> value -> store

type dmeta = { dents : bool list; dsize : int; dcsize : int; dodd : bool;
               dver : int }

type otag =
| OClass of int
| OList of ty
| ODict of dmeta
| OSet
| OExc of exc
| OBytes
| OMap of ty * ty

type obj = otag * value list

type sobj = otag * value vec

val ovals : sobj -> obj

val osobj : obj -> sobj

type heap = { ostore : sobj vec; out : value list list;
              sites : int option vec; gs : value Trie.t; cur : exc option }

val oget : heap -> int -> obj option

val olen : heap -> int

val oset : heap -> int -> obj -> sobj vec

val empty_heap : heap

val alloc : heap -> obj -> int option -> heap

val emit : heap -> value list -> heap

val set_cur : heap -> exc -> heap

val set_global : heap -> int -> value -> heap

val gget : heap -> int -> value option

type 'a outcome =
| Ok of 'a
| Exn of exc * heap
| Halt of int list * heap
| Timeout
| Stuck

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

val key_eqb : value -> value -> bool

val kkeys : value list -> value list

val kget : value -> value list -> value option

val kput : value -> value -> value list -> value list

val kbuild : value list -> value list -> value list

val list_append : heap -> value -> value -> heap outcome

val len_of : heap -> value -> Big_int_Z.big_int outcome

val list_next : heap -> value -> Big_int_Z.big_int -> value option

val bind0 : 'a1 option -> ('a1 -> 'a2 option) -> 'a2 option

val negb_opt : bool option -> bool option

val hd_opt : 'a1 list -> 'a1 option

val rev_range : 'a1 list -> int -> int -> 'a1 list

val lt_at :
  ('a1 -> 'a1 -> bool option) -> 'a1 list -> int -> int -> bool option

type 'a step =
| Fin of 'a list
| Cont of 'a list * 'a list * int * 'a list * int

val doubling :
  int -> (int -> bool option) -> int -> int -> int -> (int * int) option

val bsearch : int -> (int -> bool option) -> int -> int -> int option

val gallop_left :
  ('a1 -> 'a1 -> bool option) -> int -> 'a1 -> (int -> 'a1 option) -> int ->
  int -> int option

val gallop_right :
  ('a1 -> 'a1 -> bool option) -> int -> 'a1 -> (int -> 'a1 option) -> int ->
  int -> int option

val binarysort_loop :
  ('a1 -> 'a1 -> bool option) -> int -> int -> 'a1 list -> int -> int -> 'a1
  list option

val binarysort :
  ('a1 -> 'a1 -> bool option) -> int -> 'a1 list -> int -> int -> 'a1 list
  option

val ascending :
  ('a1 -> 'a1 -> bool option) -> int -> 'a1 list -> int -> int -> int option

val reverse_last_neq : 'a1 list -> int -> int -> 'a1 list

val descending :
  ('a1 -> 'a1 -> bool option) -> int -> 'a1 list -> int -> int -> int ->
  (('a1 list * int) * int) option

val count_run :
  ('a1 -> 'a1 -> bool option) -> int -> 'a1 list -> int -> (int * 'a1 list)
  option

val lo_succeed : 'a1 list -> 'a1 list -> 'a1 list -> 'a1 list

val lo_copyb : 'a1 list -> 'a1 list -> 'a1 list -> 'a1 list

val lo_one :
  ('a1 -> 'a1 -> bool option) -> int -> int -> 'a1 list -> 'a1 list -> int ->
  'a1 list -> int -> int -> int -> 'a1 step option

val lo_gallop :
  ('a1 -> 'a1 -> bool option) -> int -> int -> int -> 'a1 list -> 'a1 list ->
  int -> 'a1 list -> int -> ('a1 step * int) option

val lo_outer :
  ('a1 -> 'a1 -> bool option) -> int -> int -> int -> 'a1 list -> 'a1 list ->
  int -> 'a1 list -> int -> ('a1 list * int) option

val merge_lo :
  ('a1 -> 'a1 -> bool option) -> int -> int -> 'a1 list -> int -> 'a1 list ->
  int -> ('a1 list * int) option

val hi_succeed : 'a1 list -> 'a1 list -> 'a1 list -> 'a1 list

val hi_copya : 'a1 list -> 'a1 list -> 'a1 list -> 'a1 list

val rget : 'a1 list -> int -> int -> 'a1 option

val hi_one :
  ('a1 -> 'a1 -> bool option) -> int -> int -> 'a1 list -> int -> 'a1 list ->
  int -> 'a1 list -> int -> int -> 'a1 step option

val hi_gallop :
  ('a1 -> 'a1 -> bool option) -> int -> int -> int -> 'a1 list -> int -> 'a1
  list -> int -> 'a1 list -> ('a1 step * int) option

val hi_outer :
  ('a1 -> 'a1 -> bool option) -> int -> int -> int -> 'a1 list -> int -> 'a1
  list -> int -> 'a1 list -> ('a1 list * int) option

val merge_hi :
  ('a1 -> 'a1 -> bool option) -> int -> int -> 'a1 list -> int -> 'a1 list ->
  int -> ('a1 list * int) option

type run = (int * int) * int

val merge_at :
  ('a1 -> 'a1 -> bool option) -> int -> 'a1 list -> run list -> int -> int ->
  (('a1 list * run list) * int) option

val powerloop_go : int -> int -> int -> int -> int -> int option

val powerloop : int -> int -> int -> int -> int -> int option

val merge_greater :
  ('a1 -> 'a1 -> bool option) -> int -> int -> 'a1 list -> run list -> int ->
  int -> (('a1 list * run list) * int) option

val set_top_power : run list -> int -> run list

val found_new_run :
  ('a1 -> 'a1 -> bool option) -> int -> 'a1 list -> run list -> int -> int ->
  int -> (('a1 list * run list) * int) option

val merge_force_collapse :
  ('a1 -> 'a1 -> bool option) -> int -> int -> 'a1 list -> run list -> int ->
  'a1 list option

val compute_minrun_go : int -> int -> int -> int option

val run_loop :
  ('a1 -> 'a1 -> bool option) -> int -> int -> 'a1 list -> run list -> int ->
  int -> int -> int -> int -> 'a1 list option

val listsort : ('a1 -> 'a1 -> bool option) -> 'a1 list -> 'a1 list option

val msg : string -> int list

val err_args : exc -> value list -> heap -> 'a1 outcome

val errm : exc -> int list -> heap -> 'a1 outcome

val err : exc -> string -> heap -> 'a1 outcome

val obj_at : heap -> value -> obj option

val put : heap -> int -> obj -> heap

val new_obj : heap -> obj -> value * heap

val newv : heap -> obj -> (value * heap) outcome

val byte_vals : value list -> int list option

val bytes_of : heap -> value -> int list option

val byte_ints : int list -> value list

val hex_digit : int -> int

val bytes_repr : int list -> int list

val as_int : value -> Big_int_Z.big_int option

val tofl : program -> value -> float option

val is_float : value -> bool

val fzero : float

val pairs : value list -> (value * value) list

val unpairs : (value * value) list -> value list

val join_with : int list -> int list list -> int list

val str_cmp : int list -> int list -> comparison

val meta_of : program -> int -> cmeta option

val is_data : program -> int -> bool

val is_eqdata : program -> int -> bool

val depth : int

val cmp_int_float : program -> Big_int_Z.big_int -> float -> comparison option

val cmp_mixed : program -> value -> value -> comparison option option

val veq : program -> int -> heap -> value -> value -> bool

val veqd : program -> heap -> value -> value -> bool

val vcmp : program -> int -> heap -> value -> value -> comparison option

val cmp_holds : cmpop -> comparison -> bool

val type_name : program -> heap -> value -> int list

val cmpop_text : cmpop -> string

val too_deep : program -> int -> heap -> value -> bool

val vord : program -> int -> heap -> cmpop -> value -> value -> bool option

val vlt : program -> int -> heap -> value -> value -> bool option

val cmp_vals : program -> heap -> cmpop -> value -> value -> bool outcome

val str_repr : program -> int list -> int list

val repr_basic : program -> int -> value -> int list

val index_in : Big_int_Z.big_int -> int -> int option

val slice_positions : int -> value -> value -> value -> int list option

val picks : 'a1 list -> int list -> 'a1 list

val dfind : program -> heap -> value -> value list -> int -> int option

val remove_at : 'a1 list -> int -> 'a1 list

val insert_at : 'a1 list -> int -> 'a1 -> 'a1 list

val key_error : program -> value -> heap -> 'a1 outcome

val items_of : heap -> value -> value list option

val not_iterable : program -> heap -> value -> 'a1 outcome

val dedup : program -> heap -> value list -> value list -> value list

val grow_size : int -> int -> int -> int

val dm_empty : dmeta

val dm_used : dmeta -> int

val dm_append : dmeta -> dmeta

val kill_live : bool list -> int -> bool list

val dm_kill : dmeta -> int -> dmeta

val dm_clear : dmeta -> dmeta

val drop_last_live : bool list -> bool list

val dm_popitem : dmeta -> dmeta

val dm_fresh : int -> dmeta

val dm_copy : dmeta -> int -> dmeta

val dict_put_m :
  program -> heap -> dmeta -> value list -> value -> value -> dmeta * value
  list

val dict_puts :
  program -> heap -> dmeta -> value list -> (value * value) list ->
  dmeta * value list

val live_positions : bool list -> int -> int -> (int * int) list

val near_live : bool list -> Big_int_Z.big_int -> bool -> (int * int) option

val m64 : Big_int_Z.big_int

val u64 : Big_int_Z.big_int -> Big_int_Z.big_int

val rotl64 : Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int

val signed64 : Big_int_Z.big_int -> Big_int_Z.big_int

val hash_fix : Big_int_Z.big_int -> Big_int_Z.big_int

val hash_mod : Big_int_Z.big_int

val hash_z : Big_int_Z.big_int -> Big_int_Z.big_int

val float_frac :
  program -> int -> float -> Big_int_Z.big_int ->
  (Big_int_Z.big_int * Big_int_Z.big_int) option

val hash_float : program -> float -> Big_int_Z.big_int option

val sip_round :
  (((Big_int_Z.big_int * Big_int_Z.big_int) * Big_int_Z.big_int) * Big_int_Z.big_int)
  ->
  ((Big_int_Z.big_int * Big_int_Z.big_int) * Big_int_Z.big_int) * Big_int_Z.big_int

val le_word : int list -> Big_int_Z.big_int

val sip_blocks :
  int ->
  (((Big_int_Z.big_int * Big_int_Z.big_int) * Big_int_Z.big_int) * Big_int_Z.big_int)
  -> int list -> Big_int_Z.big_int -> Big_int_Z.big_int

val hash_bytes : int list -> Big_int_Z.big_int

val hash_str : int list -> Big_int_Z.big_int

val hash_tuple : Big_int_Z.big_int list -> Big_int_Z.big_int

val hash_frozenset : Big_int_Z.big_int list -> Big_int_Z.big_int

val hash_val : program -> int -> heap -> value -> Big_int_Z.big_int option

val sort_failed : heap -> ('a1 -> value) -> 'a1 list -> 'a2 outcome

val sort_vals :
  program -> heap -> ('a1 -> value) -> bool -> 'a1 list -> 'a1 list option

val z_range : Big_int_Z.big_int -> Big_int_Z.big_int -> int -> value list

val range_vals :
  Big_int_Z.big_int -> Big_int_Z.big_int -> Big_int_Z.big_int -> value list
  option

val is_space : int -> bool

val prefix : int list -> int list -> bool

val find_from : int list -> int list -> int -> int option

val find_last : int list -> int list -> int -> int option -> int option

val count_sub : int -> int list -> int list -> int

val split_on :
  int -> int list -> int list -> Big_int_Z.big_int -> int list list

val replace_all :
  int -> int list -> int list -> int list -> Big_int_Z.big_int -> int list

val drop_while : (int -> bool) -> int list -> int list

val words : int -> int list -> Big_int_Z.big_int -> int list list

val lines : int -> bool -> int list -> int list -> int list list

val strs_of : value list -> int list list option

val digit_val : int -> int

val digits_val :
  Big_int_Z.big_int -> int list -> Big_int_Z.big_int -> bool ->
  Big_int_Z.big_int option

val strip_spaces : int list -> int list

val parse_int : int list -> Big_int_Z.big_int -> Big_int_Z.big_int option

val to_base :
  int -> Big_int_Z.big_int -> Big_int_Z.big_int -> int list -> int list

val show_base : string -> Big_int_Z.big_int -> Big_int_Z.big_int -> int list

val unsupported_sym :
  program -> heap -> string -> value -> value -> 'a1 outcome

val binop_sym : binop -> string

val seqop_name : heap -> value -> string option

val unsupported : program -> heap -> binop -> value -> value -> 'a1 outcome

val float_error : program -> int -> float list -> heap -> 'a1 outcome

val num_arith :
  program -> heap -> binop -> value -> value -> (value * heap) outcome

val repeat_list : 'a1 list -> int -> 'a1 list

val times : Big_int_Z.big_int -> int

val repeat_seq : 'a1 list -> Big_int_Z.big_int -> 'a1 list

val max_ssize : Big_int_Z.big_int

val mem_cap : Big_int_Z.big_int

val rep_cap : Big_int_Z.big_int

val own_cap : Big_int_Z.big_int

val memory_fatal : int list

val utf8_len : int list -> Big_int_Z.big_int

type seqk =
| KStr of Big_int_Z.big_int * Big_int_Z.big_int
| KBytes
| KByteArray
| KItems

val rep_error : seqk -> int -> Big_int_Z.big_int -> heap -> 'a1 outcome option

val str_width : int list -> Big_int_Z.big_int

val bin_op :
  program -> heap -> binop -> value -> value -> (value * heap) outcome

val truth : heap -> value -> bool

val len_val : heap -> value -> int option

val not_subscriptable : program -> heap -> value -> 'a1 outcome

val get_item : program -> heap -> value -> value -> (value * heap) outcome

val no_assign : program -> heap -> value -> 'a1 outcome

val set_item :
  program -> heap -> value -> value -> value -> (value * heap) outcome

val del_item : program -> heap -> value -> value -> (value * heap) outcome

val contains : program -> heap -> value -> value -> bool outcome

val non_ascii : int list -> bool

val decimal_zeros : Big_int_Z.big_int list

val unicode_spaces : Big_int_Z.big_int list

val ascii_digit : int -> int

val ascii_digits : int list -> int list

val int_error :
  program -> int list -> Big_int_Z.big_int -> heap -> 'a1 outcome

val list_obj : heap -> value -> ((int * ty) * value list) option

val seq_obj : heap -> value -> ((int * otag) * value list) option

val put_seq :
  heap -> int -> otag -> value list -> value -> (value * heap) outcome

val seq_name : otag -> string

val dict_obj : heap -> value -> (int * value list) option

val dict_meta : heap -> value -> dmeta

val set_obj : heap -> value -> (int * value list) option

val class_ids : program -> heap -> value -> int list

val exc_mro_of : program -> heap -> value -> exc list

val kind_of : heap -> value -> int

val exc_args : heap -> value -> value list option

val add_all : program -> heap -> value -> value list -> (value * heap) outcome

val fsum_part : program -> float -> float -> value list -> float * value list

val fsum : program -> heap -> float -> value list -> (value * heap) outcome

val isum :
  program -> heap -> Big_int_Z.big_int -> value list -> (value * heap) outcome

val sum_vals :
  program -> heap -> value -> value list -> (value * heap) outcome

val extreme :
  program -> heap -> comparison -> ('a1 -> value) -> 'a1 list -> string ->
  'a1 outcome

val int_truediv :
  program -> Big_int_Z.big_int -> Big_int_Z.big_int -> float option

val fl : program -> int -> float list -> heap -> (value * heap) outcome

val with_h : 'a1 outcome -> heap -> ('a1 -> value) -> (value * heap) outcome

val floats_of : program -> value list -> float list option

val opt_int : value -> Big_int_Z.big_int -> Big_int_Z.big_int

val eval_prim_raw :
  program -> prim -> value list -> heap -> (value * heap) outcome

val key_nan : int -> value -> bool

val is_keyed : heap -> value -> bool

val dict_keys_of : heap -> value -> value list

val any_key_nan : value list -> bool

val nan_key : heap -> prim -> value list -> bool

val nan_key_error : heap -> 'a1 outcome

val before_nan : value list -> value list

val eval_prim :
  program -> prim -> value list -> heap -> (value * heap) outcome

val method_of : program -> int -> int -> int option

val raise_of : program -> heap -> value -> exc option

val exc_value : exc -> heap -> value * heap

val basic_text : program -> bool -> value -> int list

val kv_texts : int list list -> int list list

val vkind : value -> kind

val call :
  program -> (ty -> exc list -> bool list -> value list -> heap ->
  (value * heap) outcome) -> int -> int -> value list -> heap ->
  (value * heap) outcome

val show :
  program -> (ty -> exc list -> bool list -> value list -> heap ->
  (value * heap) outcome) -> int -> bool -> value -> heap -> (int
  list * heap) outcome

val no_opq :
  ty -> exc list -> bool list -> value list -> heap -> (value * heap) outcome

val classes_of : ty -> int list option

type sig0 = ty list * ty

val fsig : func -> sig0

val sigs : program -> sig0 list

val field_ty : cls list -> int -> int -> ty option

type fact =
| FIs of int * kind
| FIsNot of int * kind

val fact_local : fact -> int

val fact_eqb : fact -> fact -> bool

val forget : int -> fact list -> fact list

val meet : fact list -> fact list -> fact list

val narrow : bool -> expr -> fact list

val alt : ty -> ty -> int -> ty list

val tkinds : ty -> kind list

val kind_ty : kind -> ty option

val kind_ok : fact list -> int -> kind -> bool

val compat : fact list -> int -> ty -> bool

val live_from : kind list -> int -> fact list -> fact list -> fact list

val live : kind list -> int -> fact list -> fact list

val all_kinds : kind list

val dead : fact list -> bool

val holds : fact list -> fact -> bool

val shown : int -> ty -> fact list

val told : int -> ty -> ty -> fact list

val assign_narrow : int -> ty -> ty -> fact list -> fact list

val assigned_stmt : stmt -> int list

val assigned : stmt list -> int list

type loop_ctx = (fact list * fact list) option

val ty_eqb : ty -> ty -> bool

val tdepth : ty -> int

val subn : int -> ty -> ty -> bool

val subb : ty -> ty -> bool

val members : ty -> ty list

val join : ty -> ty -> ty option

val mem : int -> int list -> bool

val inter_nat : int list -> int list -> int list

val fmem : fact -> fact list -> bool

val incl_b : fact list -> fact list -> bool

val inter : fact list -> fact list -> fact list

val loop_inv : fact list -> stmt list -> fact list

val range_inv : fact list -> int -> stmt list -> fact list

val list_inv : fact list -> int -> int -> stmt list -> fact list

val printable_b : ty -> bool

val union_field : cls list -> ty list -> int -> ty option

val virt_entry : sig0 list -> (int * int) list -> ty -> int -> ty list option

val tys_eqb : ty list -> ty list -> bool

val virt_ps :
  sig0 list -> (int * int) list -> ty -> int list -> ty list option

val check_expr :
  cls list -> sig0 list -> ty list -> fact list -> expr -> ty option

val check_against :
  cls list -> sig0 list -> ty list -> fact list -> expr -> ty -> bool

val check_class :
  cls list -> sig0 list -> ty list -> fact list -> expr -> int -> bool

val join_narrow : fact list -> bool -> fact list -> bool -> fact list

val join_all : (fact list * bool) list -> fact list

val fin_loop_ok :
  loop_ctx -> (fact list * bool) option -> (fact list * bool) option -> bool

val loop_lb : loop_ctx -> fact list

val loop_lc : loop_ctx -> fact list

val handlers_ok : fact list -> (fact list * bool) list -> bool

val print_ok :
  cls list -> sig0 list -> ty list -> fact list -> expr list -> bool

val check_stmt :
  cls list -> sig0 list -> ty list -> ty -> loop_ctx -> fact list -> stmt ->
  (fact list * bool) option

val check_stmts :
  cls list -> sig0 list -> ty list -> ty -> loop_ctx -> fact list -> stmt
  list -> (fact list * bool) option

val check_func : cls list -> sig0 list -> func -> bool

val check_program : program -> bool

val claims : exc list list -> int -> exc list

val nonzero : expr -> bool

val nonneg : expr -> bool

val div_raises : binop -> expr -> exc list

val er : exc list list -> int list -> expr -> exc list

val loop_locals : int list -> int -> int -> exc list

val join0 : int list option -> int list option -> int list option

val is_true : expr -> bool

val apart : exc -> exc -> bool

val meets : exc list -> exc list -> bool

val handled : (exc list * stmt list) list -> exc -> bool

val rs : exc list list -> int list -> stmt -> int list option * exc list

val rss : exc list list -> int list -> stmt list -> int list option * exc list

val func_raises_ok : exc list list -> int -> func -> bool

val maker : int list -> int -> bool

val borrowed : bool list list -> int -> int -> bool

val sens : int list -> int list -> int list -> expr -> bool

val pass_ok :
  int list -> bool list list -> int list -> int list -> int -> int -> expr
  list -> bool

val pass_bs :
  int list -> int list -> int list -> bool list -> int -> expr list -> bool

val eok : int list -> bool list list -> int list -> int list -> expr -> bool

val sok :
  int list -> bool list list -> int list -> bool -> int list -> stmt -> bool

val assigns : stmt -> (int * expr) list

val close :
  int list -> int list -> int -> (int * expr) list -> int list -> int list

val kept : int list -> bool list list -> int list -> int -> func -> int list

val func_esc_ok :
  int list -> bool list list -> int list -> int -> func -> bool

val funcs_esc_ok :
  int list -> bool list list -> int list -> int -> func list -> bool

val esc_ok : program -> int list -> bool list list -> int list -> bool

val names : int -> expr -> bool

val makes : int -> int list -> expr -> bool

val reuse_stmt :
  int -> int list -> bool -> int list -> int -> bool -> stmt -> bool

val reuse_ok :
  program -> int -> bool list list -> int list -> bool -> int -> int -> bool

type op =
| OMake of int
| OCollection
| OText
| OWrite
| OFresh
| OPrint
| OCatch
| OOther of exc list * bool list

val claimed : int list option list -> int -> bool

val eff_e : (op -> bool) -> int list option list -> expr -> bool

val makes_new : expr -> bool

val eff_s : (op -> bool) -> int list option list -> int list -> stmt -> bool

val effs_ok :
  (op -> bool) -> int list option list -> int list option list -> func list
  -> bool

val effects_ok : program -> (op -> bool) -> int list option list -> bool

val allow_pure : bool -> op -> bool

val pure_ok : program -> bool -> int list option list -> bool

val allow_ordered : bool -> op -> bool

val ordered_ok : program -> bool -> int list option list -> bool

val allow_noalloc : bool -> int list -> op -> bool

val noalloc_ok : program -> bool -> int list -> int list option list -> bool

type cmd =
| Skip
| Seq of cmd * cmd
| Set_ of int
| Read of int
| See
| Fail
| Throw
| Leave
| Jump
| Choose of cmd * cmd
| Loop of cmd
| Guard of cmd * cmd * cmd * cmd
| Base of cmd

val memb : int -> int list -> bool

val meet0 : int list option -> int list option -> int list option

val add1 : int list option -> int list -> int list option

val enough : int list -> int list -> int list -> bool

val ana :
  int list -> int list -> cmd -> int list -> (int list option * int list
  option) option

val unset_ok : int list -> int list -> cmd -> bool

type iexp =
| Look of int
| Zero
| Far
| Op of iexp * iexp

type ocmd =
| OSkip
| OSeq of ocmd * ocmd
| OFail
| OThrow
| OLeave
| OJump
| OChoose of ocmd * ocmd
| OLoop of ocmd
| OGuard of ocmd * ocmd * ocmd * ocmd
| OEval of iexp
| OLet of int * iexp
| OSwap of int * iexp
| OMove of int * int
| OSend of int
| OKeep of int
| OShare of int
| ORet of int
| OGrow of int * iexp

val has : int list -> int list -> int -> bool

val reads : int list -> int list -> iexp -> bool

val own_value : iexp -> bool

val without : int -> int list -> int list

val inclb : int list -> int list -> bool

val settle :
  (int list -> (int list option * int list option) option) -> int -> int list
  -> (int list option * int list option) option

val rets : ocmd -> bool

val is_skip : ocmd -> bool

val chk :
  int list -> int list -> int list -> ocmd -> int list -> (int list
  option * int list option) option

val owner_ok : int list -> int list -> int list -> ocmd -> bool

type efunc = { eparams : ty list; eextra : ty option list; eret : ty;
               ebody : stmt list }

type pty =
| PAny0
| PInt
| PBool
| PNone
| PStr
| PFloat
| PClass of int
| POpt of int
| PList0 of pty
| PTuple0 of pty list
| PDict0 of pty * pty
| PFixed of ty

val of_ty : ty -> pty

val to_ty : pty -> ty option

val default_ty : pty -> ty

val known_ty : pty -> ty

val pty_eqb : pty -> pty -> bool

val ptys_eqb : pty list -> pty list -> bool

val punify : pty -> pty -> pty option

val scalar_ty : pty -> ty option

val union_has : ty list -> pty -> pty option

val pjoin : pty -> pty -> pty option

val classes_in : pty -> (int list * bool) option

type hierarchy = (int option * int list) list

val nominal : hierarchy -> int -> pty

val pjoin_h : hierarchy -> pty -> pty -> pty option

val set_nth0 : 'a1 list -> int -> 'a1 -> 'a1 list

type step0 =
| SElem
| SVal
| SItem of int

type base =
| BLocal of int
| BField of int * int

val place : expr -> (base * step0 list) option

val refine : step0 list -> pty -> pty -> pty option

val is_free : bool list -> int -> bool

val constrain : bool list -> hierarchy -> pty list -> int -> pty -> pty list

val constrain_at :
  bool list -> pty list -> int -> step0 list -> pty -> pty list

val iexpr :
  cls list -> pty list -> hierarchy -> pty list -> fact list -> expr -> pty
  option

val expect : bool list -> pty list -> expr -> pty -> pty list

val expects : bool list -> pty list -> expr list -> pty list -> pty list

val back :
  cls list -> pty list list -> bool list -> pty list -> expr -> pty list

val stmt_back :
  cls list -> pty list list -> bool list -> pty -> pty list -> stmt -> pty
  list

val passign_narrow : pty list -> int -> pty -> fact list -> fact list

val pelem : pty list -> int -> pty

val istmt :
  cls list -> pty list -> pty list list -> bool list -> bool list ->
  hierarchy -> pty -> pty list -> fact list -> stmt -> pty list * (fact
  list * bool)

val istmts :
  cls list -> pty list -> pty list list -> bool list -> bool list ->
  hierarchy -> pty -> pty list -> fact list -> stmt list -> pty list * (fact
  list * bool)

val iterate :
  cls list -> pty list -> pty list list -> bool list -> bool list ->
  hierarchy -> pty -> int -> stmt list -> pty list -> pty list option

val elabs :
  (ty option -> expr -> expr) -> ty option list -> expr list -> expr list

val elem_of : ty option -> ty option

val items_of0 : ty option -> (ty * ty) option

val dict_default :
  cls list -> hierarchy -> sig0 list -> ty list -> expr list -> ty * ty

val lit_default :
  cls list -> hierarchy -> sig0 list -> ty list -> expr list -> ty

val elab :
  cls list -> hierarchy -> sig0 list -> ty list -> ty option -> expr -> expr

val elab_stmt :
  cls list -> hierarchy -> sig0 list -> ty list -> ty -> stmt -> stmt

val complete : ty option list -> pty list -> ty list option

val infer_func : hierarchy -> cls list -> sig0 list -> efunc -> func option

val infer_check_func :
  hierarchy -> cls list -> sig0 list -> efunc -> func option

type pfunc = { pparams : ty option list; pextra : ty option list;
               pret : ty option; pbody : stmt list }

type event =
| ECall of int * pty option list
| ERet of pty option
| EField of int * int * pty option

val field_store : expr -> pty option -> event list

val ecalls :
  cls list -> pty list -> hierarchy -> pty list -> fact list -> expr -> event
  list

val cstmt :
  cls list -> pty list -> hierarchy -> pty list -> fact list -> stmt -> event
  list * (fact list * bool)

val cstmts :
  cls list -> pty list -> hierarchy -> pty list -> fact list -> stmt list ->
  event list * (fact list * bool)

val is_ret : event -> bool

val cbody :
  cls list -> pty list -> hierarchy -> pty list -> stmt list -> event list

val opt_pty : ty option -> pty

val is_hole : ty option -> bool

val pconstrain : hierarchy -> bool -> pty -> pty option -> pty

val add_args :
  hierarchy -> ty option list -> pty list -> pty option list -> pty list

val map2 : ('a1 -> 'a2 -> 'a3) -> 'a1 list -> 'a2 list -> 'a3 list

type sig_state = (pty list * pty) list

val fn_events :
  hierarchy -> cls list -> sig_state -> pfunc -> pty list -> pty -> event
  list * pty list

val fold_calls :
  hierarchy -> int -> ty option list -> pty list -> event list -> pty list

val fold_rets : hierarchy -> bool -> pty -> event list -> pty

val index_from : int -> 'a1 list -> (int * 'a1) list

val round :
  hierarchy -> cls list -> event list -> pfunc list -> sig_state -> sig_state

val state_eqb : sig_state -> sig_state -> bool

val sig_iterate :
  hierarchy -> cls list -> event list -> pfunc list -> int -> sig_state ->
  sig_state

val fill_params : int -> ty option list -> pty list -> ty list

val fill_ret : ty option -> pty -> ty

val holes_count : pfunc list -> int

val call_sigs : hierarchy -> cls list -> event list -> pfunc list -> sig0 list

val ef_of : pfunc -> sig0 -> efunc

val infer_program :
  hierarchy -> cls list -> event list -> pfunc list -> func option list

type fields_state = pty list list

val owner : int list list -> int -> int -> int

val fold_fields :
  hierarchy -> int list list -> int -> ty option list -> pty list -> event
  list -> pty list

val fill_fields : ty option list -> pty list -> ty list

val cl_of : int list list -> ty option list list -> fields_state -> cls list

val cl_known :
  int list list -> ty option list list -> fields_state -> cls list

val round_cl :
  hierarchy -> int list list -> ty option list list -> event list -> pfunc
  list -> (sig_state * fields_state) -> sig_state * fields_state

val fields_eqb : fields_state -> fields_state -> bool

val cl_iterate :
  hierarchy -> int list list -> ty option list list -> event list -> pfunc
  list -> int -> (sig_state * fields_state) -> sig_state * fields_state

val field_holes : ty option list list -> int

val infer_classes :
  hierarchy -> int list list -> ty option list list -> event list -> pfunc
  list -> cls list

type bound =
| NegInf
| Fin0 of Big_int_Z.big_int
| PosInf

type range = { lo : bound; hi : bound }

val cap_hi : Big_int_Z.big_int

val cap_lo : Big_int_Z.big_int

val outside : Big_int_Z.big_int -> bool

val cut_lo : bound -> bound

val cut_hi : bound -> bound

val make : bound -> bound -> range

val none : range

val point : Big_int_Z.big_int -> range

val bleb : bound -> bound -> bool

val bmin : bound -> bound -> bound

val bmax : bound -> bound -> bound

val bneg : bound -> bound

val bsign : bound -> Big_int_Z.big_int

val inf_of : Big_int_Z.big_int -> bound

val badd : bound -> bound -> bound

val bmul : bound -> bound -> bound

val bfdiv : bound -> bound -> bound

val hull : range -> range -> range

val add2 : range -> range -> range

val sub1 : range -> range -> range

val neg : range -> range

val min4 : bound -> bound -> bound -> bound -> bound

val max4 : bound -> bound -> bound -> bound -> bound

val corners :
  (bound -> bound -> bound) -> bound -> bound -> bound -> bound ->
  bound * bound

val mul1 : range -> range -> range

val nonneg0 : range -> bool

val nonpos : range -> bool

val abs1 : range -> range

val floordiv : range -> range -> range

val blt : bound -> bound -> bool

val modulo_ : range -> range -> range

val modulo0 : range -> range -> range

val full : range -> bool

val pow2_above : range -> range -> bound

val bitand : range -> range -> range

val bitor_xor : bool -> range -> range -> range

val shift_cap : Big_int_Z.big_int

val shl_b : bound -> bound -> bound

val shr_b : bound -> bound -> bound

val shift : bool -> range -> range -> range

val pow_b : bound -> Big_int_Z.big_int -> bound

val power : range -> Big_int_Z.big_int -> range

val min_ : range -> range -> range

val max_ : range -> range -> range

type iop =
| OAdd
| OSub
| OMul
| ODiv
| OMod
| OAnd
| OOr
| OXor
| OShl
| OShr
| OMin
| OMax

type uop =
| UNeg
| UAbs
| UPow of Big_int_Z.big_int

val binop0 : iop -> range -> range -> range

val unop : uop -> range -> range

val inside_of : range -> range -> bool

type intsize =
| AnySize
| Bits of Big_int_Z.big_int

val any_size : intsize -> bool

val half : Big_int_Z.big_int -> Big_int_Z.big_int

val word : intsize -> range

val wraps : iop -> bool

val wrapping : intsize -> range -> range

val op_range : intsize -> iop -> range -> range -> range

val un_range : intsize -> uop -> range -> range

type cmp =
| CLt
| CLe
| CGt
| CGe
| CEq
| CNe

type exp =
| EVal of range
| EVar of int
| EOp of iop * exp * exp
| EUn of uop * exp
| EIf of cnd * exp * exp
| EFrom of cnd * range
| ESay of range * exp
| EMeet of range * exp
and cnd =
| CCmp of cmp * exp * exp
| CAnd of cnd * cnd
| COr of cnd * cnd
| CNot of cnd
| CAny
| CUse of exp
| CThen of cnd * cnd

type exit =
| XBreak
| XContinue
| XRaise0
| XReturn

type stm =
| SSkip
| SAssign of int * exp
| SAug of int * iop * exp * range * range * range
| SAny of int * range
| SUse of cnd
| SSeq of stm * stm
| SIf of cnd * stm * stm
| SWhile of cnd * stm
| SFor of int * exp * exp * Big_int_Z.big_int * stm
| SRange of int * Big_int_Z.big_int * Big_int_Z.big_int * Big_int_Z.big_int
   * stm
| SEach of Big_int_Z.big_int option * stm
| STry of stm * stm * stm * stm
| SExit of exit

type sk =
| KSkip
| KDef of int * range
| KAug of int * iop * range * range
| KSeq of sk * sk
| KAlt of sk * sk
| KLoop of Big_int_Z.big_int option * sk
| KTry of sk * sk * sk * sk

val end_ : bool -> range -> bound

type sum = { gain : Big_int_Z.big_int option;
             base0 : Big_int_Z.big_int option; peak : Big_int_Z.big_int;
             top : Big_int_Z.big_int option }

val omax :
  Big_int_Z.big_int option -> Big_int_Z.big_int option -> Big_int_Z.big_int
  option

val oadd :
  Big_int_Z.big_int option -> Big_int_Z.big_int -> Big_int_Z.big_int option

val zmax : Big_int_Z.big_int -> Big_int_Z.big_int option -> Big_int_Z.big_int

val same : sum

val reset : sum

val loose : sum -> sum

val seq_ : sum -> sum -> sum

val alt0 : sum -> sum -> sum

val loop : Big_int_Z.big_int option -> sum -> sum option

val least : range -> Big_int_Z.big_int -> bool

val step_of :
  bool -> bool -> Big_int_Z.big_int -> iop -> range -> range -> sum option

val sum_of : int -> bool -> bool -> Big_int_Z.big_int -> sk -> sum option

type fact0 = { fv : int; fr : range; fds : int list }

val memb0 : int -> int list -> bool

val drop : int list -> fact0 list -> fact0 list

val locals : exp -> int list

val clocals : cnd -> int list

val local_of : exp -> int option

val cut_of : cmp -> range -> range

val turned : cmp -> cmp

val opposite : cmp -> cmp

val facts_of : cmp -> exp -> exp -> range -> range -> fact0 list

val cut : fact0 list -> int -> range -> range

val confine : range -> range -> range

val rng : intsize -> (int -> range) -> fact0 list -> exp -> range option

val cfacts :
  intsize -> (int -> range) -> fact0 list -> cnd -> (fact0 list * fact0 list)
  option

val defs : stm -> int list

val leaves : stm -> bool

val breaks : stm -> bool

val range_var : range -> range -> Big_int_Z.big_int -> range

val range_steps :
  range -> range -> Big_int_Z.big_int -> Big_int_Z.big_int option

val walk :
  intsize -> (int -> range) -> fact0 list -> stm -> (fact0 list * sk) option

val tops : int -> bool -> sk -> Big_int_Z.big_int option

val kept_in :
  int -> bool -> bool -> Big_int_Z.big_int -> Big_int_Z.big_int -> sk -> bool

val side_ok : (int -> range) -> int -> bool -> sk -> bool

val fitsb : range -> bool

val range_of : range list -> int -> range

val ranges_ok : intsize -> range list -> stm -> bool

type binding = (int * ty) list

val look : binding -> int -> ty

val inst : (int -> ty) -> (int -> int) -> ty -> ty

val inst_sig : (int -> ty) -> (int -> int) -> sig0 -> sig0

val inst_callee :
  (int -> ty) -> (int -> int) -> (int -> int) -> callee -> callee

val inst_op : (int -> ty) -> (int -> int) -> xop -> xop

val inst_expr : (int -> ty) -> (int -> int) -> (int -> int) -> expr -> expr

val inst_stmt : (int -> ty) -> (int -> int) -> (int -> int) -> stmt -> stmt

val inst_func : (int -> ty) -> (int -> int) -> (int -> int) -> func -> func

val virt_c : int -> callee -> bool

val virt_e : int -> expr -> bool

val virt_s : int -> stmt -> bool

val virts : int -> func -> bool

type gen = { gbody : func; gcls : cls list;
             gcalls : (int * (binding * int list)) list }

val closed_in : int -> (int -> bool) -> int -> ty -> bool

val none0 : int -> bool

val bound_in : binding -> int -> bool

val sig_closed : int -> (int -> bool) -> int -> sig0 -> bool

val binds : int -> binding -> bool

val cnum : cls list -> int list -> int -> int

val put0 : cls list -> (binding * int list) -> ty -> ty

val apply_to :
  (int -> ty) -> (int -> int) -> (binding * int list) -> binding * int list

val entry_sig :
  int -> cls list -> gen list -> (int * (binding * int list)) -> sig0 option

val all_some : 'a1 option list -> 'a1 list option

val gen_ok : int -> cls list -> func list -> gen list -> gen -> bool

val tys_eqb0 : ty list -> ty list -> bool

val nats_eqb : int list -> int list -> bool

val binding_eqb : binding -> binding -> bool

val same_inst :
  (int * (binding * int list)) -> (int * (binding * int list)) -> bool

val place0 :
  (int * (binding * int list)) -> (int * (binding * int list)) list -> int

val resolve :
  cls list -> func list -> (int * (binding * int list)) list -> gen ->
  (binding * int list) -> int -> int

val instance :
  cls list -> func list -> gen list -> (int * (binding * int list)) list ->
  (int * (binding * int list)) -> func

val row_ok : cls list -> (binding * int list) -> cls -> int -> bool

val rows_ok : cls list -> (binding * int list) -> cls list -> int list -> bool

val insts_closed :
  int -> cls list -> gen list -> (int * (binding * int list)) list -> bool

val expanded :
  cls list -> func list -> gen list -> (int * (binding * int list)) list ->
  func list

val closed_ok : int -> cls list -> func list -> bool

type lterm = { lconst : Big_int_Z.big_int;
               lparts : (int * Big_int_Z.big_int) list }

val cons_part :
  int -> Big_int_Z.big_int -> (int * Big_int_Z.big_int) list ->
  (int * Big_int_Z.big_int) list

val add_parts :
  (int * Big_int_Z.big_int) list -> (int * Big_int_Z.big_int) list ->
  (int * Big_int_Z.big_int) list

val lnum : Big_int_Z.big_int -> lterm

val ladd : lterm -> lterm -> lterm

val lscale : Big_int_Z.big_int -> lterm -> lterm

val latom : int -> lterm

val lneg : lterm -> lterm

val parts_eqb :
  (int * Big_int_Z.big_int) list -> (int * Big_int_Z.big_int) list -> bool

val lterm_eqb : lterm -> lterm -> bool

val lsubst : (int -> lterm option) -> lterm -> lterm

type step1 = { from : (int * Big_int_Z.big_int) list; by_ : Big_int_Z.big_int }

val sum_lines : lterm list -> (int * Big_int_Z.big_int) list -> lterm option

val divided : Big_int_Z.big_int -> lterm -> lterm option

val derive : lterm list -> step1 list -> lterm option

val refute : lterm list -> step1 list -> bool

type why =
| WFact of int
| WLow of int
| WHigh of int
| WDef of int * int
| WGoal

type proof = { goal : lterm option; starts : why list; steps : step1 list }

type known = { fact1 : (int -> lterm option);
               low : (int -> Big_int_Z.big_int option);
               high : (int -> Big_int_Z.big_int option);
               def : (int -> lterm list) }

val start_line : known -> lterm option -> why -> lterm option

val start_lines : known -> lterm option -> why list -> lterm list option

val proof_ok : known -> proof -> bool

val edge_ok : known -> (int -> lterm option) -> lterm -> proof -> bool

val bits_goals : int -> lterm -> lterm -> lterm list

val bits_fact : int -> lterm -> lterm

val proofs_ok : known -> lterm list -> proof list -> bool

type rexp =
| XConst of Big_int_Z.big_int
| XVar of int
| XLen of int
| XAny of Big_int_Z.big_int option * Big_int_Z.big_int option
| XOp of iop * rexp * rexp
| XUn of uop * rexp
| XFit of Big_int_Z.big_int * Big_int_Z.big_int * rexp

type source =
| FromLocal of int
| FromNew of rexp
| FromAny

type claim =
| ClLe of rexp * rexp
| ClNonzero of rexp

type rstm =
| TSkip
| TInt0 of int * rexp
| TRef of int * source
| TLen of int * rexp * rexp
| THavoc
| TCall of int
| TClaim of int * claim
| TSeq of rstm * rstm
| TIf of rcnd * rstm * rstm
| TLoop of rcnd * rstm
| TTry of rstm * rstm * rstm * rstm
| TExit of exit
and rcnd =
| DCmp of cmp * rexp * rexp
| DAny
| DNot of rcnd
| DAnd of rcnd * rcnd
| DOr of rcnd * rcnd
| DDo of rstm * rcnd

val maxlen : Big_int_Z.big_int

type st = { sints : lterm option list; slens : lterm option list;
            apart0 : (int * int) list; facts : lterm list; next : int }

val got : lterm option list -> int -> lterm option

val put1 : lterm option list -> int -> lterm option -> lterm option list

val old : int -> lterm -> bool

val old_opt : int -> lterm option -> bool

val wf : st -> bool

val are_apart : (int * int) list -> int -> int -> bool

val top0 : st

val with_ints : st -> lterm option list -> st

val with_lens : st -> lterm option list -> st

val learn : st -> lterm list -> st

val fresh : st -> (lterm -> lterm list) -> st * lterm

val lsub : lterm -> lterm -> lterm

val lplus : lterm -> Big_int_Z.big_int -> lterm

type oracle = { ask : (lterm list -> lterm option -> proof option);
                bits_of : (lterm list -> lterm -> lterm -> int);
                meet1 : (st -> st -> st * ((int * lterm) list * (int * lterm)
                        list));
                guess : (st -> rcnd -> rstm -> st * (int * lterm) list);
                back0 : (st -> st -> (int * lterm) list);
                weaken : (int -> st -> st -> st list -> st * (int * lterm)
                         list) }

val from_facts : lterm list -> known

val proves : oracle -> st -> lterm -> bool

val refuted : oracle -> st -> bool

val nonneg1 : oracle -> st -> lterm -> bool

val quotient_facts : lterm -> Big_int_Z.big_int -> lterm -> lterm list

val const_of : lterm -> Big_int_Z.big_int option

type plan =
| PTerm of lterm
| PDiv of Big_int_Z.big_int
| PMod of Big_int_Z.big_int
| PNew of (lterm -> lterm list)

val mask_bits : Big_int_Z.big_int -> Big_int_Z.big_int option

val small_count : Big_int_Z.big_int -> bool

val bits_facts : oracle -> st -> lterm -> lterm -> lterm -> lterm list

val plan_new : oracle -> st -> iop -> lterm -> lterm -> plan

val plan_of : oracle -> st -> iop -> lterm -> lterm -> plan

val carry_out : st -> lterm -> plan -> st * lterm

val un_of : oracle -> st -> uop -> lterm -> st * lterm

val bounded :
  Big_int_Z.big_int option -> Big_int_Z.big_int option -> lterm -> lterm list

val a_length : lterm -> lterm list

val term_of : oracle -> st -> rexp -> st * lterm

val sure : oracle -> st -> claim -> st * bool

val assume : st -> lterm -> st option

val both : st option -> lterm -> st option

val when0 : oracle -> st -> cmp -> lterm -> lterm -> st option

val sub_of : (int * lterm) list -> int -> lterm option

val same_terms :
  (int -> lterm option) -> lterm option list -> lterm option list -> bool

val enter : oracle -> st -> st -> (int * lterm) list -> bool

val join1 : oracle -> st -> st -> st

val joins : oracle -> st list -> st option

val unnamed : int -> (int * int) list -> (int * int) list

val ref_to : oracle -> st -> int -> source -> st

val others :
  oracle -> st -> int -> lterm -> lterm -> int -> lterm option list ->
  st * lterm option list

val resized : oracle -> st -> int -> rexp -> rexp -> st

type changes = { cints : int list; crefs : int list; clens : bool }

val none_ : changes

val and_ : changes -> changes -> changes

val changed : (int -> bool) -> rstm -> changes

val cchanged : (int -> bool) -> rcnd -> changes

val mem0 : int -> int list -> bool

val without0 : int list -> int -> lterm option list -> lterm option list

val forget0 : st -> changes -> st

type after_ = { normal : st option; breaks0 : st list; conts : st list;
                failed : int list }

type tested = { yes : st option; no : st option; cfailed : int list }

val nowhere : after_

val listed : st option -> st list

val is_skip0 : rstm -> bool

val from0 : st option -> (st -> after_ option) -> after_ option

val cfrom : st option -> (st -> tested option) -> tested option

val through : after_ -> after_ -> after_

val walk0 : (int -> bool) -> oracle -> int -> st -> rstm -> after_ option

val unproven : (int -> bool) -> oracle -> int -> rstm -> int list option

(* kept : logical inductive *)
(* with constructors : mkkept *)


val claims0 : rstm -> int list

val cclaims : rcnd -> int list

val keeps_ : bool list -> int -> bool

val numbered : int -> 'a1 list -> (int * 'a1) list

val closed : rstm list -> bool list -> bool

val left_of : bool list -> (int -> oracle) -> int -> (int * rstm) -> int list

val program_unproven :
  rstm list -> bool list -> (int -> oracle) -> int -> int list option
