(* The HIR: the checked program. Names are resolved (locals, fields, methods,
   functions, builtins), calls carry their arguments in parameter order with
   defaults filled in, conversions are explicit, and every statement has a
   stable node id that the source map is written from (specification 7.3). *)

type loc = Syntax.Ast.loc

(* -- types ------------------------------------------------------------------------ *)

type ty =
  | TInt
  | TFloat
  | TBool
  | TStr
  | TNone
  | TList of ty
  | TTuple of ty list
  | TClass of cls
  | TOptional of ty  (** T | None, T a reference type *)
  | TIter of ty  (** Iterator[T]: a generator *)
  | TDict of ty * ty  (** dict[K, V]: insertion-ordered *)
  | TSet of ty  (** set[T]: iterated only through sorted() *)
  | TExcType  (** type[BaseException] (only in __exit__) *)
  | TTraceback  (** types.TracebackType (only in __exit__) *)
  | TEnum of enum_  (** a class deriving from enum.Enum: a C++ enum class *)
  | TFixed of fixed  (** a fixed-width storage type (snakehead.i32...): read as an int or a float *)
  | TFunc of ty list * ty  (** Callable[[A, B], R]: a function value, a std::function *)
  | TVar of string  (** a type parameter of a generic function (def f[T]), a template parameter *)
  | TUnion of ty list
      (** a written union, other than `T | None` of an object type (TOptional): its members in
          a canonical order (by name, None last), as the alternatives of a std::variant *)

(* The fixed-width storage types (specification 3.3). u64 is not among them yet: its values
   above 2**63 - 1 do not fit in an int. *)
and fixed = I8 | I16 | I32 | I64 | U8 | U16 | U32 | F32 | F64

(* An Enum: its members in definition order, with their values (all ints or all strs). *)
and enum_ = {
  ename : string;
  eloc : loc;
  members : (string * evalue) list;
  edoc : string option;
  ekind : ekind;
  emod : string;  (** the C++ module defining it *)
  mutable emethods : (string * func) list;  (** its methods: functions taking the member first *)
}

(** Enum; IntEnum and StrEnum, whose members are also ints or strs (their values) *)
and ekind = EPlain | EIntEnum | EStrEnum

and evalue = EInt of int64 | EStr of string

and cls = {
  cname : string;
  cloc : loc;
  cbuiltin : bool;  (** BaseException, Exception *)
  chost : string option;  (** a host class (from a stub): its C++ name *)
  mutable base : cls option;
  mutable dataclass : bool;
  mutable frozen : bool;
  mutable value : bool;  (** a frozen dataclass of value fields: a C++ value struct *)
  mutable fields : field list;
  mutable methods : meth list;
  mutable fields_done : bool;
  mutable decorators : loc list;  (** for the definition comment *)
  mutable doc : string option;
  mutable printed : bool;  (** printed or formatted somewhere: needs repr_() *)
  mutable compared : bool;  (** a dataclass compared with ==: needs eq_() *)
  mutable host_export : bool;
  mutable cmod : string;  (** the C++ module defining it; empty for built-in and host classes *)
}

and field = {
  fname : string;
  fty : ty;
  mutable fdefault : expr option;  (** dataclass default, or a constant initial value *)
  floc : loc;
}

and meth = {
  mname : string;
  mcls : cls;
  msig : signature;
  mutable mbody : stmt list;
  mloc : loc;
  mdoc : string option;
  mast : Syntax.Ast.funcdef;
  mutable mraises : cls list;
  mutable mfaults : bool;
  mutable mvirtual : bool;  (** virtual: a host class's, or overridden by a subclass *)
  mutable moverrides : meth list;  (** the methods of subclasses that override it *)
  mrealtime : loc option;  (** claimed @realtime *)
  mutable munsafe : unsafe option;  (** why it is not realtime *)
}

and signature = { params : param list; ret : ty }

and param = { pname : string; pty : ty; pdefault : expr option; pvar : var }

(* -- variables -------------------------------------------------------------------- *)

and var = {
  vname : string;
  vty : ty;
  vid : int;
  mutable raw : bool;  (** a range()-proven counter: std::int64_t *)
  mutable cname_ : string;  (** its C++ name *)
}

(* -- functions -------------------------------------------------------------------- *)

and func = {
  name : string;
  fsig : signature;
  mutable body : stmt list;
  floc_ : loc;
  fdoc : string option;
  fast : Syntax.Ast.funcdef;
  generator : ty option;  (** the element type of a generator *)
  mutable locals : var list;
  mutable raises : cls list;
  mutable faults : bool;
  extern : extern option;  (** a host function *)
  realtime : loc option;  (** claimed @realtime *)
  mutable unsafe : unsafe option;  (** why it is not realtime *)
  mutable captures : var list;  (** a closure's outer locals, read only *)
  mutable captures_self : cls option;  (** a closure in a method that reads self *)
  fmod : string;  (** the C++ module defining it; empty for host functions *)
}

and extern = { cpp : string; reenters : bool; allocates : bool  (** @allocates: on the script heap *) }

(* Why a function is not realtime: its first site [at] that breaks the rule, the
   functions called from there down to the root site, and what the root does. *)
and unsafe = { at : loc; path : string list; root_at : loc; root : string }

(* -- expressions ------------------------------------------------------------------ *)

and expr = { e : edesc; ty : ty; loc : loc }

and edesc =
  | Int of int64
  | Float of float * string  (** value and the literal as written *)
  | Bool of bool
  | Str of string
  | None_
  | Local of var
  | Const of const
  | Self
  | Field of expr * cls * field
  | Call of callee * expr list * int list
      (** arguments in parameter order; their evaluation order (source order) *)
  | Arith of Syntax.Ast.binop * expr * expr  (** int or float operands, same type *)
  | Neg of expr
  | Not of expr
  | Compare of Syntax.Ast.cmpop * expr * expr
  | Chain of expr list * Syntax.Ast.cmpop list  (** a < b < c *)
  | And of expr list
  | Or of expr list
  | IfExp of expr * expr * expr
  | Index of expr * expr
  | ListLit of expr list
  | TupleLit of expr list
  | Format of fpart list
  | ToFloat of expr  (** an int used as a float *)
  | Widen of expr  (** a fixed-width value read as an int or a float *)
  | ToUnion of int * expr  (** a value as the union's member with this index; -1 (unused) when the value is a union of some of the members *)
  | UnionGet of expr * int  (** a union local narrowed to the member with this index *)
  | IsInstance of expr * int  (** isinstance(x, T): x, a union, holds the member with this index *)
  | Closure of func  (** a nested def or a lambda, with the outer locals it reads (captures) *)
  | FuncRef of func  (** a module function as a value *)
  | CallValue of expr * expr list  (** a call of a function value: the callee first, then the arguments *)
  | Truth of expr  (** a non-bool condition *)
  | IsNone of expr * bool  (** x is None (true) / is not None (false) *)
  | Operator of string * cls * meth * expr * expr  (** a user operator on a value struct *)
  | EnumMember of enum_ * int  (** Color.RED: the enum and the member's position *)
  | Comp of stmt list * var
      (** a comprehension (or any() / all() of a generator expression) where an expression may
          appear: the statements that build the hidden local, then its value *)

and fpart = FLit of string | FValue of expr | FFixed of expr * int

and const = { kname : string; kty : ty; kvalue : expr; kint : int64 option; kmod : string  (** its C++ module; empty for math.pi and sys.argv *) }

and callee =
  | Func of func
  | Generic of func * ty list  (** a generic function, with its type arguments in order *)
  | Method of meth  (** the receiver is the first argument *)
  | Ctor of cls
  | Builtin of builtin

and builtin =
  | Print of bool  (** to stderr *)
  | Len
  | ParseInt
  | FloatToInt
  | Abs
  | MathSqrt
  | MathSin
  | MathCos
  | MathFabs
  | RandomRandom
  | RandomSeed
  | PerfCounter
  | Append  (** list.append: the list is the first argument *)
  | BMethod of string * bool * bool
      (** a method of dict, set, str: name, writes its receiver (the first argument), can fault *)
  | Contains of bool  (** container, x: `x in c`, negated for `not in`; evaluated x first *)
  | DictLit  (** k1, v1, k2, v2, ... *)
  | SetLit
  | DictSet  (** d, k, v: d[k] = v (v evaluated first) *)
  | DelItem  (** d, k: del d[k] *)
  | Sorted  (** sorted(set) *)
  | StrOf  (** str(x) *)
  | ReprOf  (** repr(x), f"{x!r}" *)
  | Ord
  | Chr
  | ParseFloat
  | StrSlice  (** s, start, stop *)
  | EnumName  (** e.name *)
  | EnumValue  (** e.value *)
  | EnumOf of enum_  (** Color(value): a ValueError fault when no member has it *)
  | EnumNamed of enum_  (** Color[name]: a KeyError fault when no member has the name *)
  | EnumAll of enum_  (** the members, only as what `for c in Color` iterates *)
  | RuntimeFn of string * bool * string option
      (** a runtime function or list method ("slice"): its C++ name, whether it can fault, what it allocates *)
  | AssertFail  (** a failed assert: an AssertionError fault, with the message if there is one *)
  | StoreFixed of fixed  (** i32(x): an OverflowError fault when x does not fit; f32 rounds *)
  | WrapFixed of fixed  (** wrap_i32(x): x modulo the width *)

(* -- statements ------------------------------------------------------------------- *)

and stmt = { s : sdesc; id : int; sloc : loc }

and sdesc =
  | Assign of var * expr
  | SetField of expr * cls * field * expr
  | SetIndex of expr * expr * expr
  | AugLocal of var * Syntax.Ast.binop * expr
  | AugField of expr * cls * field * Syntax.Ast.binop * expr
  | AugIndex of expr * expr * Syntax.Ast.binop * expr
  | Unpack of var list * expr
  | ExprStmt of expr
  | If of expr * stmt list * stmt list
  | While of expr * stmt list
  | ForRange of var * expr * expr * int64 * stmt list  (** var, start, stop, step *)
  | ForList of var * expr * stmt list
  | ForIter of var * expr * stmt list  (** over a generator call *)
  | Return of expr option
  | Break
  | Continue
  | Pass
  | Raise of expr option * var option  (** a new exception, or the handler's to re-raise *)
  | Try of stmt list * handler list * stmt list * stmt list
  | With of expr * var option * meth * meth * stmt list  (** manager, as, __enter__, __exit__ *)
  | Yield of expr
  | SuperInit  (** super().__init__() of a built-in base: nothing to do *)
  | BaseInit of meth * expr list * int list
      (** super().__init__(args) of a user base class, first in __init__: the C++ base initialiser *)

and handler = { htype : cls; hvar : var option; hbody : stmt list; hloc : loc }

(* -- the module ------------------------------------------------------------------- *)

type item = IClass of cls | IFunc of func | IConst of const | IEnum of enum_

(* Where a host API's C++ comes from. *)
type host_import = HostHeader of string | HostModule of string

type module_ = {
  mod_name : string;  (** the C++ module's name: the Python module's dotted name, each part an identifier *)
  file : string;  (** the Python file, as tracebacks and the source map name it *)
  source : string;
  doc : string option;
  items : item list;  (** in source order, only what is reachable *)
  main : func option;
  externs : func list;
  host_imports : host_import list;
  private_names : string list;  (** not exported from the C++ module *)
  stmt_locs : (int, loc) Hashtbl.t;  (** node id -> Python location *)
  closures : (func * func) list;  (** each closure and the module function it is in, inner ones first *)
  method_closures : (func * cls) list;  (** closures in methods, with the class *)
  imports : string list;  (** the program's own modules it imports (C++ module names) *)
}

(* -- modules ---------------------------------------------------------------------- *)

(* The module being checked, analysed or lowered (its C++ name): the escape analysis's sites
   are keyed by it and their place, and the lowering qualifies other modules' names. *)
let cur_mod = ref ""

(* Each module's file (for errors) and its names that are not exported from its C++ module. *)
let mod_files : (string, string) Hashtbl.t = Hashtbl.create 8
let mod_private : (string, string list) Hashtbl.t = Hashtbl.create 8

(* Each module's Python name, for its exceptions' type names (CPython prints
   inventory.StockError); not the first module's, which runs as __main__. *)
let mod_pynames : (string, string) Hashtbl.t = Hashtbl.create 8

(* A class's name as CPython prints an uncaught exception of it. *)
let exc_type_name (c : cls) =
  match Hashtbl.find_opt mod_pynames c.cmod with Some p -> p ^ "." ^ c.cname | None -> c.cname

(* Enter a module: errors from here on are reported in its file. *)
let enter_mod m =
  cur_mod := m;
  match Hashtbl.find_opt mod_files m with Some f -> Syntax.Diag.file := f | None -> ()

(* The C++ namespace of a module: its dotted name with :: *)
let namespace_of m = String.concat "::" (String.split_on_char '.' m)

(* -- helpers ---------------------------------------------------------------------- *)

let next_id = ref 0

let fresh_id () =
  incr next_id;
  !next_id

(* Keys of functions and methods in the analyses' tables: closures may share a name, not a
   place; two modules may have a function or class of one name. *)
let func_key (f : func) = Printf.sprintf "f:%s:%s:%d:%d" f.fmod f.name f.floc_.line f.floc_.col
let meth_key (m : meth) = Printf.sprintf "m:%s:%s.%s" m.mcls.cmod m.mcls.cname m.mname

let rec subclass c d = c == d || match c.base with Some b -> subclass b d | None -> false

let rec ty_name = function
  | TInt -> "int"
  | TFloat -> "float"
  | TBool -> "bool"
  | TStr -> "str"
  | TNone -> "None"
  | TList t -> "list[" ^ ty_name t ^ "]"
  | TTuple ts -> "tuple[" ^ String.concat ", " (List.map ty_name ts) ^ "]"
  | TClass c -> c.cname
  | TOptional t -> ty_name t ^ " | None"
  | TIter t -> "Iterator[" ^ ty_name t ^ "]"
  | TDict (k, v) -> "dict[" ^ ty_name k ^ ", " ^ ty_name v ^ "]"
  | TSet t -> "set[" ^ ty_name t ^ "]"
  | TExcType -> "type[BaseException]"
  | TTraceback -> "TracebackType"
  | TEnum e -> e.ename
  | TFixed k -> fixed_name k
  | TUnion ts -> String.concat " | " (List.map ty_name ts)
  | TFunc (ps, r) -> "Callable[[" ^ String.concat ", " (List.map ty_name ps) ^ "], " ^ ty_name r ^ "]"
  | TVar n -> (match String.index_opt n '\'' with Some i -> String.sub n 0 i | None -> n)

and fixed_name = function
  | I8 -> "i8" | I16 -> "i16" | I32 -> "i32" | I64 -> "i64"
  | U8 -> "u8" | U16 -> "u16" | U32 -> "u32" | F32 -> "f32" | F64 -> "f64"

let fixed_of_name = function
  | "i8" -> Some I8 | "i16" -> Some I16 | "i32" -> Some I32 | "i64" -> Some I64
  | "u8" -> Some U8 | "u16" -> Some U16 | "u32" -> Some U32 | "f32" -> Some F32 | "f64" -> Some F64
  | _ -> None

let fixed_is_float = function F32 | F64 -> true | _ -> false

(* The range of a fixed-width integer type. *)
let fixed_range = function
  | I8 -> (-128L, 127L) | I16 -> (-32768L, 32767L) | I32 -> (-2147483648L, 2147483647L)
  | I64 -> (Int64.min_int, Int64.max_int)
  | U8 -> (0L, 255L) | U16 -> (0L, 65535L) | U32 -> (0L, 4294967295L)
  | F32 | F64 -> (0L, 0L)

(* What a fixed-width value reads as. *)
let widened = function F32 | F64 -> TFloat | _ -> TInt

let rec equal_ty a b =
  match (a, b) with
  | TList x, TList y | TOptional x, TOptional y | TIter x, TIter y | TSet x, TSet y -> equal_ty x y
  | TDict (a, b), TDict (c, d) -> equal_ty a c && equal_ty b d
  | TTuple xs, TTuple ys -> List.length xs = List.length ys && List.for_all2 equal_ty xs ys
  | TClass c, TClass d -> c == d
  | TEnum x, TEnum y -> x == y
  | TEnum _, _ | _, TEnum _ -> false
  | TUnion xs, TUnion ys -> List.length xs = List.length ys && List.for_all2 equal_ty xs ys
  | TUnion _, _ | _, TUnion _ -> false
  | TFunc (xs, r), TFunc (ys, s) -> List.length xs = List.length ys && List.for_all2 equal_ty xs ys && equal_ty r s
  | TFunc _, _ | _, TFunc _ -> false
  | _ -> a = b

(* A type with [f] applied to the types directly inside it. *)
let map_ty f = function
  | TList t -> TList (f t)
  | TSet t -> TSet (f t)
  | TOptional t -> TOptional (f t)
  | TIter t -> TIter (f t)
  | TDict (a, b) -> TDict (f a, f b)
  | TTuple ts -> TTuple (List.map f ts)
  | TUnion ts -> TUnion (List.map f ts)
  | TFunc (ps, r) -> TFunc (List.map f ps, f r)
  | t -> t

let rec mentions_var n = function
  | TVar m -> m = n
  | TList t | TSet t | TOptional t | TIter t -> mentions_var n t
  | TDict (a, b) -> mentions_var n a || mentions_var n b
  | TTuple ts | TUnion ts -> List.exists (mentions_var n) ts
  | TFunc (ps, r) -> List.exists (mentions_var n) ps || mentions_var n r
  | _ -> false

let rec has_type_var = function
  | TVar _ -> true
  | TList t | TSet t | TOptional t | TIter t -> has_type_var t
  | TDict (a, b) -> has_type_var a || has_type_var b
  | TTuple ts | TUnion ts -> List.exists has_type_var ts
  | TFunc (ps, r) -> List.exists has_type_var ps || has_type_var r
  | _ -> false

let is_value_ty = function
  | TInt | TFloat | TBool | TEnum _ | TFixed _ -> true
  | TClass c -> c.value
  | _ -> false

let rec find_method c name =
  match List.find_opt (fun m -> m.mname = name) c.methods with
  | Some m -> Some m
  | None -> ( match c.base with Some b -> find_method b name | None -> None)

let rec find_field c name =
  match List.find_opt (fun f -> f.fname = name) c.fields with
  | Some f -> Some f
  | None -> ( match c.base with Some b -> find_field b name | None -> None)

let mk e ty loc = { e; ty; loc }

(* -- walking -------------------------------------------------------------------- *)

(* The expressions a statement holds directly. *)
let exprs_of_stmt (s : stmt) =
  match s.s with
  | Assign (_, x) | AugLocal (_, _, x) | Unpack (_, x) | ExprStmt x | Yield x -> [ x ]
  | SetField (o, _, _, x) | AugField (o, _, _, _, x) -> [ o; x ]
  | SetIndex (l, i, x) | AugIndex (l, i, _, x) -> [ l; i; x ]
  | If (c, _, _) | While (c, _) -> [ c ]
  | ForRange (_, a, b, _, _) -> [ a; b ]
  | ForList (_, x, _) | ForIter (_, x, _) -> [ x ]
  | Return x | Raise (x, _) -> Option.to_list x
  | With (m, _, _, _, _) -> [ m ]
  | BaseInit (_, xs, _) -> xs
  | _ -> []

(* The direct subexpressions of an expression, and the blocks a statement holds. *)
let sub_exprs (x : expr) =
  match x.e with
  | Call (_, xs, _) | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> xs
  | Field (y, _, _) | Neg y | Not y | ToFloat y | Widen y | ToUnion (_, y) | UnionGet (y, _) | IsInstance (y, _) | Truth y | IsNone (y, _) -> [ y ]
  | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) | Operator (_, _, _, a, b) -> [ a; b ]
  | IfExp (a, b, c) -> [ a; b; c ]
  | Format ps -> List.filter_map (function FLit _ -> None | FValue y | FFixed (y, _) -> Some y) ps
  | CallValue (c, xs) -> c :: xs
  | _ -> []

(* The statements of the comprehensions in an expression (not those inside them, which are
   found from their own statements). Statement walkers see them as blocks of the statement
   holding the expression; sub_exprs does not enter a comprehension. *)
let rec comp_blocks (x : expr) =
  match x.e with Comp (b, _) -> [ b ] | _ -> List.concat_map comp_blocks (sub_exprs x)

let sub_blocks (s : stmt) =
  (match s.s with
   | If (_, a, b) -> [ a; b ]
   | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) | With (_, _, _, _, b) -> [ b ]
   | Try (b, hs, o, f) -> (b :: List.map (fun h -> h.hbody) hs) @ [ o; f ]
   | _ -> [])
  @ List.concat_map comp_blocks (exprs_of_stmt s)

(* Every expression a block holds, its nested blocks' included. *)
let rec block_exprs (b : stmt list) =
  List.concat_map (fun (s : stmt) -> exprs_of_stmt s @ List.concat_map block_exprs (sub_blocks s)) b
