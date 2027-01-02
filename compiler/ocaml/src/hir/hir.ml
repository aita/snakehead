(* SPDX-License-Identifier: MIT *)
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
  | TBytes  (** bytes: immutable, a snakehead::bytes (a heap object laid out as a str's) *)
  | TByteArray  (** bytearray: a growable buffer of bytes held by reference, a snakehead::bytearray *)
  | TNone
  | TArray of ty
      (** array.array[int] or array.array[float]: elements side by side, of the C type its typecode
          names, held by reference; a snakehead::array<Int> or snakehead::array<double> *)
  | TList of ty
  | TTuple of ty list
  | TTupleOf of ty  (** tuple[T, ...]: a *args parameter's value, of any length; a snakehead::tuple_of *)
  | TClass of cls
  | TOptional of ty  (** T | None, T a reference type *)
  | TIter of ty  (** Iterator[T]: a generator *)
  | TGen of ty * ty * ty  (** Generator[Y, S, R]: a generator yielding Y, sent S, returning R *)
  | TCoro of ty  (** Coroutine[None, None, T]: what calling an async def gives (awaited for a T) *)
  | TJob of ty  (** concurrent.futures.Future[T]: a job's handle (InterpreterPoolExecutor.submit), its result a T; a snakehead::Future<T>* *)
  | TExecutor  (** concurrent.futures.InterpreterPoolExecutor: a pool of workers for jobs; a snakehead::Executor* *)
  | TDict of ty * ty  (** dict[K, V]: insertion-ordered *)
  | TDictView of dview * ty * ty
      (** dict_keys[K, V], dict_values[K, V], dict_items[K, V] (typeshed's names): what d.keys(),
          d.values() and d.items() give outside a for loop, a live view of the dict; a
          snakehead::dict_keys<K, V>... value holding the dict's heap object *)
  | TSet of ty  (** set[T]: iterated only through sorted() *)
  | TFrozenSet of ty  (** frozenset[T]: a set no method changes, hashable *)
  | TExcType  (** type[BaseException] (only in __exit__) *)
  | TTraceback  (** types.TracebackType (only in __exit__) *)
  | TEnum of enum_  (** a class deriving from enum.Enum: a C++ enum class *)
  | TFixed of fixed  (** a fixed-width type (snakehead.i32...): an integer one wraps; read as an int or a float where one is needed *)
  | TFunc of ty list * ty  (** Callable[[A, B], R]: a function value, a snakehead::fn *)
  | TVar of string  (** a type parameter of a generic function (def f[T]), a template parameter *)
  | TUnion of ty list
      (** a written union, other than `T | None` of an object type (TOptional): its members in
          a canonical order (by name, None last), as the alternatives of a std::variant *)
  | TAny
      (** an explicit `Any` (specification 3.2): a snakehead::Any, a box of None, an int, a float, a
          bool or a heap object with its type; used only after isinstance narrows it *)
  | TType of ty
      (** a type object: type(x) of a value of this type, or a class named as a value; a
          snakehead::Descriptor pointer (COMPILER.md, "Runtime type information") *)
  | TLiteral of ty * lit list
      (** Literal[...]: some values of int, str, bool or an Enum (the first type), in a canonical
          order. A storage type, as a fixed-width one is: a value of it reads as the underlying
          type (Widen), and C++ holds it as that type *)
  | TMaybe of ty
      (** `T | Any`, as typeshed types what is a T or None but seldom None (Match.group()): a T or
          None. A storage type, as a Literal is: a value of it is held as a `T | None` and reads
          as one (Widen), and as a T where a T is needed, None there raising what CPython does
          (NotNone) *)

and dview = VKeys | VValues | VItems

(* A value a Literal type names: an int, a str, a bool or an Enum member (its position). *)
and lit = LInt of int64 | LStr of string | LBool of bool | LEnum of int

(* The fixed-width types (specification 3.3). The integers keep their type through arithmetic
   and wrap modulo their width; a u64 holds 0 to 2**64 - 1. Read as an int
   (Widen) where an int is needed, a u64 above 2**63 - 1 does not fit today's 64-bit int: an
   OverflowError there. *)
and fixed = I8 | I16 | I32 | I64 | U8 | U16 | U32 | U64 | F32 | F64

(* An Enum: its members in definition order, with their values (all ints or all strs). *)
and enum_ = {
  ename : string;
  eloc : loc;
  members : (string * evalue) list;
  edoc : string option;
  ekind : ekind;
  emod : string;  (** the C++ module defining it *)
  mutable emethods : (string * func) list;  (** its methods: functions taking the member first *)
  mutable ealiases : (string * int) list;  (** a name with the value of an earlier member: that member *)
  mutable estatics : string list;  (** its static and class methods (functions without the member) *)
  mutable eprops : string list;  (** its properties (methods read as attributes) *)
  mutable estr : func option;  (** its __str__ *)
  mutable erepr : func option;  (** its __repr__ *)
}

(** Enum; IntEnum and StrEnum, whose members are also ints or strs (their values); Flag and
    IntFlag, whose values combine with | & ^ ~ (an IntFlag's are ints too) *)
and ekind = EPlain | EIntEnum | EStrEnum | EFlag | EIntFlag

and evalue = EInt of int64 | EStr of string

and cls = {
  cname : string;
  cloc : loc;
  cbuiltin : bool;  (** BaseException, Exception *)
  mutable chost : string option;  (** a host class (from a stub): its C++ name; or one of the standard library's in the VM's own library (Vmgen.Std_so) *)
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
  mutable two_phase : bool;
      (** made in two phases (specification 4.2): allocated whole, then its __init__ runs as
          the member init_; every class with an __init__ but a value struct (Decl.two_phase_classes) *)
  mutable init_skipped : bool;
      (** a subclass's __init__ calls this class's __init__ only on some paths, or not at all (
          item 6): every field of it may be read before it is set (Unset.fields), so each has its
          bit in fields_set_ (Decl.base_init_shape) *)
  mutable skips_base_init : bool;
      (** its own __init__ calls its base's only on some paths, or not at all (item 6) *)
  mutable maybe_unset : string list;
      (** its own fields that may be read before they are set (Unset.classes), in field order: one
          assigned after super().__init__() where the base's __init__ lets `self` be seen, or
          after a `return`. Each has a bit in the class's fields_set_, which a write sets and a
          read checks (CPython's AttributeError) *)
  mutable tparams : Syntax.Ast.type_param list;  (** a generic class's type parameters (class Box[T]) *)
  mutable targs : ty list;  (** an instance of a generic class (Box[int]): its type arguments *)
  mutable origin : cls option;
      (** an instance: the generic class, whose fields and methods (in its type parameters) it
          has; the instance's own lists stay empty *)
  cself : bool;
      (** typing.Self in the class [origin]: the class of the object a method runs on, as an
          instance of [origin] below it (Types.self_class). In C++ and in the VM it is [origin] *)
  mutable selfty : cls option;  (** the class's Self, once an annotation or a method names it *)
  mutable deq : bool;  (** @dataclass(eq=...): generates __eq__ (eq_) *)
  mutable dorder : bool;  (** @dataclass(order=True): generates < <= > >= (lt_, le_, gt_, ge_) *)
  mutable dhash : bool;  (** generates __hash__ from its fields: eq and frozen, or unsafe_hash *)
  mutable drepr : bool;  (** @dataclass(repr=...): generates __repr__ (repr_) *)
  mutable dfields : field list;
      (** a dataclass's fields in CPython's order: its dataclass base's first (a field redefined
          keeps its place, with the new options), then its own; InitVars among them *)
  mutable classvars : const list;  (** ClassVar[T] = constant: static constexpr members *)
  mutable moved : (string * string) list;
      (** its other constants (NAMES = ["a", "b"]): each a variable or a constant of its module,
          by that one's hidden name (Class_consts) *)
  mutable finals : string list;  (** those of its constants that are Final *)
  mutable subclasses : cls list;  (** the user classes deriving from it directly *)
  mutable dinit : meth option;
      (** the __init__ @dataclass generates, as the method a subclass's super().__init__(...)
          calls (it is in no method list) *)
  mutable dnoinit : bool;
      (** @dataclass(init=False): no __init__ is generated; the class writes its own *)
  mutable ordered : bool;  (** a dataclass compared with < <= > >=: needs lt_ and the others *)
  mutable hashed : bool;  (** a dataclass hashed by its fields as a key or element: needs hash_key *)
  mutable ckind : ckind;  (** a NamedTuple, a TypedDict or a Protocol: what its class syntax declares *)
  mutable dslots : bool;  (** @dataclass(slots=True): vars() of one is CPython's TypeError *)
  mutable dstr : meth option;
      (** the default __str__ of the class that first defines __repr__ (or generates one) with no
          __str__ above: object.__str__, which calls __repr__. A subclass's __str__
          overrides it, so str(), print and f-strings always make the virtual call. It is in no
          method list; its C++ str_() is written once something calls it ([dstr_used]) *)
  mutable dstr_used : bool;
  mutable dfmt : meth option;
      (** the default __format__ of the topmost class with a __str__, a __repr__ or a generated
          __repr__, where it has no __format__: object.__format__, which is str(self) for an
          empty spec. In no method list; written once called ([dfmt_used]) *)
  mutable dfmt_used : bool;
  mutable mark : int;  (** of no meaning but to the function that is joining sets of classes ([new_mark]) *)
}

(* What a class statement declares besides a plain class or dataclass (COMPILER.md, "Structural
   types"). *)
and ckind =
  | CKPlain
  | CKNamedTuple  (** class P(NamedTuple): a frozen dataclass that is also a tuple *)
  | CKTypedDict of string list  (** class M(TypedDict): a dict of fixed str keys; those not required *)
  | CKProtocol  (** class P(Protocol): a type a class has by its members (structural) *)
  | CKErased of cls
      (** the generic wrapper P_of[T] the compiler makes for Protocol P: a value of a class that
          conforms, stored as a P (type erasure) *)

and field = {
  fname : string;
  fty : ty;
  mutable fdefault : expr option;  (** dataclass default, or a constant initial value *)
  floc : loc;
  fopts : field_opts;
}

(* What dataclasses.field(...) says of a dataclass field (an ordinary class's take the
   defaults). *)
and field_opts = {
  finit : bool;  (** a parameter of the generated __init__ (field(init=False): not) *)
  frepr : bool;  (** in the generated __repr__ *)
  fcompare : bool;  (** compared by the generated __eq__ and order methods *)
  fhash : bool option;  (** field(hash=...): None follows compare *)
  fkw_only : bool;  (** a keyword-only parameter (kw_only=True, or after KW_ONLY) *)
  ffactory : H1.Tree.expr option;
      (** field(default_factory=f): an expression making a new value, checked where the value is
          needed ([] for list, {} for dict, a call of a class or function, a lambda's body) *)
  mutable ffactory_x : expr option;  (** that expression checked, for a field not in __init__ *)
  finitvar : bool;  (** an InitVar: a parameter of __init__ passed to __post_init__, not stored *)
  ftags_src : H1.Tree.expr list;  (** the extras of its Annotated[T, ...] annotation, as written *)
  mutable ftags : tagv list;  (** those extras as constants (N5), once the checker resolved them *)
  fmeta_src : (string * H1.Tree.expr) list;  (** field(metadata={...}), as written *)
  mutable fmeta : (string * tagv) list;  (** that metadata as constants *)
}

(* A constant reflection keeps (N5): an Annotated extra or a metadata value. A literal, an
   Enum member, or a value struct (a frozen value dataclass) made of constants, its fields in
   order. *)
and tagv =
  | TagInt of int64
  | TagFloat of float * string
  | TagBool of bool
  | TagStr of string
  | TagNone
  | TagEnum of enum_ * int
  | TagValue of cls * tagv list

and meth = {
  mname : string;
  mcls : cls;
  msig : signature;
  mutable mbody : stmt list;
  mloc : loc;
  mdoc : string option;
  mast : H1.Tree.funcdef;
  mutable mraises : cls list;
  mutable mfails : bool;
  mutable mvirtual : bool;  (** virtual: a host class's, or overridden by a subclass *)
  mutable moverrides : meth list;  (** the methods of subclasses that override it *)
  mnoalloc : loc option;  (** claimed @noalloc (SPEC.md 4.5) *)
  mnoraise : loc option;  (** claimed @noraise (SPEC.md 4.5) *)
  mutable munsafe : unsafe option;  (** why it may allocate (the @noalloc claim) *)
  mutable mhost : extern option;
      (** a host class's method (from a stub): its C++ name (Class::name) and @allocates, called
          through snakehead::host_call, or host_method_virtual (specification 5.2 B17, B18) *)
  mutable mmono : (ty list * meth) list;
      (** a constrained generic method checked once per combination of its constraints (the
          method form of Hir.func.mono: each an explicit specialisation of the member template);
          empty otherwise *)
}

and signature = { params : param list; ret : ty }

and param = { pname : string; pty : ty; pdefault : expr option; pvar : var; pkind : pkind }

(** How a call passes a parameter: by position or keyword; only by position (before /); only by
    keyword (after * or *args); or *args itself, whose value (a tuple[T, ...]) collects the
    extra positional arguments; or **kwargs (dynamic code only), a dict[str, T] of the keyword
    arguments no parameter names *)
and pkind = Positional | PosOnly | KwOnly | VarArgs | KwArgs

(* -- variables -------------------------------------------------------------------- *)

and var = {
  vname : string;
  vty : ty;
  vid : int;
  mutable raw : bool;  (** a range()-proven counter: std::int64_t *)
  mutable boxed : bool;
      (** shared with a closure that assigns it (nonlocal), or reads it after it changes: it
          lives in a heap cell (snakehead::Cell) the function and its closures share *)
  mutable cname_ : string;  (** its C++ name *)
  mutable vglobal : string option;
      (** a module variable: the C++ module it belongs to (declared at namespace scope there,
          assigned by the module's initialisation, read from any function) *)
  mutable vmaybe : bool;
      (** a module variable the module's top may leave unassigned when a function reads it (on
          some paths only, Check.check_init_order): a flag the top sets with it is tested where
          a function reads it, CPython's NameError where it is not set *)
  mutable vforward : string option;
      (** a local of a function that a closure reads before the function assigns it (Check.forward_ref):
          the hidden name of its flag, set after the assignment and tested by each such read *)
}

(* -- functions -------------------------------------------------------------------- *)

and func = {
  name : string;
  fsig : signature;
  mutable body : stmt list;
  floc_ : loc;
  fdoc : string option;
  fast : H1.Tree.funcdef;
  generator : ty option;  (** the element type of a generator *)
  mutable raises : cls list;
  mutable fails : bool;
  mutable extern : extern option;  (** a host function *)
  noalloc : loc option;  (** claimed @noalloc (SPEC.md 4.5) *)
  noraise : loc option;  (** claimed @noraise (SPEC.md 4.5) *)
  mutable unsafe : unsafe option;  (** why it may allocate (the @noalloc claim) *)
  mutable captures : var list;  (** a closure's outer locals, read only *)
  mutable captures_self : cls option;  (** a closure in a method that reads self *)
  fmod : string;  (** the C++ module defining it; empty for host functions *)
  fcname : string option;
      (** its C++ name where the compiler composed [name] from a class's (an Enum's method
          Suit_str_, a generator method): composed from the class's C++ name, not escaped
          again (Context.func_cname); None: Names.cpp of [name] *)
  mutable mono : (ty list * func) list;
      (** a constrained generic function checked once per combination of its constraints (each
          a function of those types, emitted as an explicit specialisation); empty otherwise *)
  mutable keyed : string * string * Syntax.Ast.loc * string;
      (** what [func_key] made of it, after the module, the name and the place it made it of: a copy with others has one of its own *)
}

and extern = { cpp : string; reenters : bool; allocates : bool  (** @allocates: on the script heap *) }

(* Why a function breaks a claim (@noalloc, or @noraise, SPEC.md 4.5): its first site [at] that
   breaks it, the functions called from there down to the root site, and what the root does. *)
and unsafe = { at : loc; path : string list; root_at : loc; root : string }

(* -- expressions ------------------------------------------------------------------ *)

and expr = { e : edesc; ty : ty; loc : loc }

and edesc =
  | Int of int64
  | BigInt of Syntax.Bigint.t
      (** an int beyond 64 bits, a literal's or a constant's folded exactly (big integers on,
          docs/design/integers.md section 1, rule 7) *)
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
  | Pack of (expr * bool) list
      (** a call's extra positional arguments, collected for its *args parameter (a
          tuple[T, ...]): each a value, or (true) a list or tuple spread out (`*xs`) *)
  | Format of fpart list
  | ToFloat of expr  (** an int used as a float *)
  | Widen of expr
      (** a value of a storage type read as what it holds: a fixed-width value as an int or a float,
          a Literal's as its type's, a TMaybe's as a `T | None` (or a `T | None` stored as one) *)
  | ToUnion of int * expr  (** a value as the union's member with this index *)
  | WidenUnion of expr  (** a union of some of the members as the union: the member it holds *)
  | UnionCast of expr  (** a union local narrowed to some of its members, as the union of those *)
  | UnionGet of expr * int  (** a union local narrowed to the member with this index *)
  | IsInstance of expr * int  (** isinstance(x, T): x, a union, holds the member with this index *)
  | InstanceOf of expr * cls
      (** isinstance(x, C) of an object (or None): x is not None and its type is C or derives from it *)
  | NarrowedAs of expr * cls * string option * none_use
      (** a field narrowed by isinstance() to a subclass, read again as it: a TypeError if it
          holds another object by now (4.3 row 10), or None where its use (the last part) reads
          or stores an attribute: CPython's AttributeError, as NotNone's; with an attribute's
          name (the third part), an object read for an attribute only that subclass has
          (getattr): CPython's AttributeError otherwise *)
  | TypeOf of expr  (** type(x) *)
  | TypeRef of ty  (** a class (or a built-in type) named as a value: int, Shape *)
  | Closure of func  (** a nested def or a lambda, with the outer locals it reads (captures) *)
  | FuncRef of func  (** a module function as a value *)
  | GenericRef of func * ty list  (** a generic function as a value, with its type arguments *)
  | BoundMethod of expr * meth  (** obj.method as a value: the object is read now *)
  | NotNone of expr * none_use
      (** a field narrowed by `is not None`, read again: None by now raises as its use says
          (SPEC.md 4.3 row 11) *)
  | HasField of expr * field * bool
      (** hasattr(x, "f") of a field of x's class (item 6): whether it is set, which only a
          field that may be read before it is set (checked_field) can be not; with true, x may be
          None (and is then not set). Otherwise True, or `x is not None` *)
  | CallValue of expr * expr list * int list
      (** a call of a function value: the callee first, then the arguments (by parameter), and
          the order they are evaluated in (a nested function called with keywords) *)
  | Truth of expr  (** a non-bool condition *)
  | IsNone of expr * bool  (** x is None (true) / is not None (false) *)
  | Operator of string * cls * meth * expr * expr  (** a user operator on a value struct *)
  | EnumMember of enum_ * int  (** Color.RED: the enum and the member's position *)
  | Comp of stmt list * var
      (** a comprehension (or any() / all() of a generator expression, or `x := e`) where an expression may
          appear: the statements that build the hidden local, then its value *)
  | Bytes of string  (** a bytes literal: its bytes *)

and fpart = FLit of string | FValue of expr | FFixed of expr * int

(* What a narrowed field read again (NotNone) is used for, which decides what None raises then *)
and none_use =
  | Passed  (** passed on or stored: a TypeError (4.3 row 11) *)
  | Attr of string  (** its attribute or method read: CPython's AttributeError *)
  | AttrStore of string  (** its attribute stored: CPython's AttributeError for a store *)
  | KeyOf  (** a TMaybe's value looked up in a dict of Ts: CPython's KeyError *)
  | Raises of string  (** a TMaybe's value where a T is needed: a TypeError with this text *)

and const = {
  kname : string;
  kty : ty;
  kvalue : expr;
  kint : int64 option;
  kmod : string;  (** its C++ module; empty for a constant of the runtime's *)
  kruntime : runtime_const option;  (** a constant the runtime defines, in no module of the program's *)
  kcls : cls option;  (** a class's ClassVar: a static member of its struct *)
}

and runtime_const =
  | SysArgv
  | HostValue of string  (** a module variable of a host API (a stub's `name: Annotated[T, cpp("ns::name")]`): its C++ name *)

and callee =
  | Func of func
  | Generic of func * ty list  (** a generic function, with its type arguments in order *)
  | Method of meth  (** the receiver is the first argument *)
  | GenericMethod of meth * ty list  (** a generic method, with its type arguments in order *)
  | Super of meth  (** a base class's method through super().m(...): never virtual; the receiver (self) first *)
  | Ctor of cls * int  (** the class, and the allocation site's id (fresh_site): the escape analysis's key *)
  | Builtin of builtin

(* A built-in: what it is, and its facts (Builtins.info_of), which the checker attaches and
   every later pass reads. *)
and builtin = { bk : bkind; info : builtin_info }

(* What becomes of a list of dynamic code when typed code is given a new list made of it (Semantic.Given) *)
and lent =
  | LKeep  (** typed code holds the new one: a change of the old one is a TypeError from then on *)
  | LRead  (** it only reads it: nothing *)
  | LHold  (** it reads it, and dynamic code may run meanwhile: as LKeep, until give_back *)
  | LBack  (** it changes it and does not keep it: as LHold, and give_back puts the items into the old one *)
  | LRefuse  (** it changes it, and more: a TypeError where it is given *)
  | LBytes  (** no list: a standard function's `data: bytes`, which takes what holds bytes, as they are at the call *)
  | LLoop  (** the copy of a loop that is written for a list of such items (Typed_loops): it reads and changes it, and no code of the program's runs meanwhile *)

and bkind =
  | Print of bool * bool  (** to stderr; with sep and end (print(sep=..., end=...)), the first two arguments *)
  | Len
  | ParseInt
  | ParseIntBase  (** int(s, base): s, base; base is a constant the checker accepts *)
  | FloatToInt
  | Abs
  | RandomRandom
  | RandomSeed
  | ThirdPartyNotices  (** snakehead.third_party_notices() *)
  | Append  (** list.append: the list is the first argument *)
  | DictView of string  (** d.keys(), d.values(), d.items() *)
  | Contains of bool  (** container, x: `x in c`, negated for `not in`; evaluated x first *)
  | DictLit  (** k1, v1, k2, v2, ... *)
  | DictMerge  (** into, other: a dict display's {**other}, merged into `into`, given back *)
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
  | EnumOf of enum_  (** Color(value): a ValueError when no member has it *)
  | EnumNamed of enum_  (** Color[name]: a KeyError when no member has the name *)
  | EnumAll of enum_  (** the members, only as what `for c in Color` iterates *)
  | ClassObject of cls
      (** the class itself as the receiver of its static and class methods (`C.m()`): an object of
          the class that no __init__ ran on, one for the class, read for its type alone *)
  | Runtime
      (** any other function or method of the runtime's (or a helper generated next to an Enum):
          all there is to it is in its info *)
  | AssertFail  (** a failed assert: an AssertionError, with the message if there is one *)
  | StoreFixed of fixed  (** f32(x), f64(x): f32 rounds (an OverflowError beyond its range) *)
  | WrapFixed of fixed  (** i32(x), wrap_i32(x): x modulo the width *)
  | GenOp of string
      (** a generator value's operation, the generator first: "next" (next(g)), "next_or"
          (next(g, default)), "send", "throw", "close"; "copy": a copy of it, or None where
          another function made it than the second argument (itertools.tee) *)
  | Round  (** round(x) of a float: an int *)
  | RoundDigits of ty  (** round(x, n) of an int or a float (the type) *)
  | DivMod of ty  (** divmod(a, b) of ints or floats (the type) *)
  | PowMod  (** pow(base, exp, mod) of ints *)
  | Hash of ty  (** hash(x) of a value of the type *)
  | IterOp of string
      (** an iterator of iter(), reversed(), map() and filter(): "iter" (of a list), "reversed"
          (of a list), "map" (the function, then the sources), "filter" (the function, then
          the source), "filter_true" (filter(None, source)), "zip" (the sources), "enumerate"
          (the source, then the start); "borrow": a source held elsewhere,
          which closing the iterator leaves alone *)
  | FrozenSetOf  (** frozenset(xs) of a list or a set *)
  | RangeLast  (** the first value of reversed(range(start, stop, step)): start, stop, step *)
  | Dyn of string
      (** an operation of dynamic code on Anys (docs/design/microcontroller.md, 9.8): "add",
          "lt", "truth", "getattr:NAME", "callmethod:NAME", "call", "getitem", "str", ... Its
          arguments are Anys; its result an Any, or a bool, int or str where the name says so.
          Only the register VM runs it. *)
  | DynTo of ty * lent
      (** an Any of dynamic code where a T is expected: read as a T, or TypeError("expected T,
          got U"); a float takes an int, an Optional None. A list becomes a new one: what happens to
          the list it was made of is [lent]'s *)
  | AnyBox  (** a value stored as Any (a snakehead::Any): the box is a value; what it makes: Effects.boxed_anew *)
  | AnyIs of ty  (** isinstance(x, T) of an Any x (T an int, float, bool, str, list[Any], dict[str, Any] or a class); a Literal of int with no value: type(x) is int (Typed_loops) *)
  | AnyGet of ty
      (** an Any narrowed to T, read as a T: checked again (a TypeError where it holds
          another type: a bool narrowed to int, a field changed since the test) *)
  | Narrow of ty
      (** snakehead.narrow(T, x): x (an Any, an object or a union) as T, its member or subclass, or
          TypeError("expected T, got U") *)
  | JobSubmit
      (** executor.submit(f, *args) (jobs.hpp): the executor, the function (a FuncRef of a module
          function), then its arguments, sendable values each *)
  | JobOp of string
      (** a Future's method, the Future first: "result", "done"; or the executor's "shutdown", the
          executor and the wait flag *)
  | ExecutorNew  (** InterpreterPoolExecutor() or InterpreterPoolExecutor(max_workers), an int *)
  | Reflect of string * ty option
      (** a reflective operation (step 1; COMPILER.md, Reflection): the runtime's
          snakehead::reflect::NAME, with a type as its template argument and that type's
          descriptor as its last argument where the result is typed (reflect.get) *)

(* What a built-in is and does, for every pass after the checker. *)
and builtin_info = {
  bcall : bcpp;  (** how C++ calls it *)
  bfails : bool;  (** its own operation can fail (Effects.builtin_raises: the classes) *)
  balloc : string option;  (** what it allocates, as @noalloc reports it ("allocates a list") *)
  bwaits : bool;  (** it may wait, in a program with threads: another thread may collect meanwhile what the calling one
                      holds, whose callers keep it in a frame (Effects.find_stops) *)
  level : level;  (** its side effects, for the evaluation order *)
  writes_receiver : bool;  (** writes its first argument (a container) *)
  args_escape : args_escape;  (** what it does with its arguments (the escape analysis) *)
}

(* How the C++ calls a built-in, with its arguments in parameter order. *)
and bcpp =
  | CFunc of string
      (** a function, by its full C++ name: the runtime's (snakehead::len), or a helper generated next
          to an Enum, found by argument-dependent lookup (enum_value_) *)
  | CMethod of string  (** a method of the first argument, called with the others *)
  | CForm  (** a form the lowering writes itself (print, a literal, a checked conversion) *)

(* Pure < Ordered (output, the random stream: order among themselves matters) < Heap (writes
   state other code can see, or runs code that might). *)
and level = Pure | Ordered | Heap

and args_escape =
  | ArgsPrinted  (** only read, or printed: a __str__ that keeps its object makes that escape *)
  | ArgsStored of string  (** the arguments after the first are stored in it ("stored in a list"); all of them in the exception the call makes *)
  | ArgsPassed  (** passed to code the analysis cannot see *)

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
  | Yield of expr * var option  (** the value; the local that takes what send() passed (x = yield v) *)
  | YieldFrom of expr * var option  (** the generator delegated to; the local taking its return value *)
  | Await of expr * var option
      (** in an async def: a coroutine (run inside this one, as yield from) or a host awaitable;
          the local taking the result *)
  | SuperInit  (** super().__init__() of a built-in or host base: nothing to do *)
  | BaseInit of meth * expr list * int list
      (** super().__init__(args) of a user base class: a call of the base's init_ on self, where it
          is (two-phase construction) *)

(* an except clause: the classes it matches (one, a tuple's, or BaseException for a bare except)
   and the class of its `as` name (the one class, or the nearest base of a tuple's); [hunbind]:
   the function's local of the `as` name's name, which the clause's end deletes, as CPython's
   does (a parameter or a local reused as the name: Defassign rejects a read after the clause) *)
and handler = { htype : cls; hclasses : cls list; hvar : var option; hunbind : var option; hbody : stmt list; hloc : loc }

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
  host_imports : host_import list;
  private_names : string list;  (** not exported from the C++ module *)
  stmt_locs : (int, loc) Hashtbl.t;  (** node id -> Python location *)
  mutable closures : (func * func) list;  (** each closure and the module function it is in, inner ones first *)
  mutable method_closures : (func * cls) list;  (** closures in methods, with the class *)
  imports : string list;  (** the program's own modules it imports (C++ module names) *)
}

(* -- the program ------------------------------------------------------------------ *)

type program = {
  name : string;  (** the executable's and the source map's name *)
  root : module_;  (** the first module (the one with main) *)
  modules : module_ list;  (** every module, each after the ones it imports; the first module last *)
}

(* The program's functions: the modules' own, then the closures in functions, then those in
   methods (the whole-program analyses walk them in this order). *)
let program_funcs (p : program) =
  List.concat_map (fun m -> List.filter_map (function IFunc f -> Some f | _ -> None) m.items) p.modules
  @ List.concat_map (fun m -> List.map fst m.closures) p.modules
  @ List.concat_map (fun m -> List.map fst m.method_closures) p.modules

let program_classes (p : program) =
  List.concat_map (fun m -> List.filter_map (function IClass c -> Some c | _ -> None) m.items) p.modules

let program_meths (p : program) = List.concat_map (fun c -> c.methods) (program_classes p)

(* -- modules ---------------------------------------------------------------------- *)

(* The module being checked, analysed or lowered (its C++ name), set by enter_mod: the escape
   report names it, and the lowering qualifies other modules' names. Lifetime: until the next
   enter_mod. *)
let cur_mod = ref ""

(* Each module's file (for errors) and its names that are not exported from its C++ module.
   Lifetime: one program (Front.load_program resets them and the next table). *)
let mod_files : (string, string) Hashtbl.t = Hashtbl.create 8
let mod_private : (string, string list) Hashtbl.t = Hashtbl.create 8

(* The module variables some function rebinds (`global x`), by module and name: a call may
   change them, so a read of one is not stable against a call (Cpp_shape.stable). *)
let rebound_vars : (string * string, unit) Hashtbl.t = Hashtbl.create 8
let is_rebound (v : var) = match v.vglobal with Some m -> Hashtbl.mem rebound_vars (m, v.vname) | None -> false

(* The read of an attribute both a class and its objects have (Check.instance_attribute): the
   object's field it reads where it is set *)
let own_attribute_read (x : expr) = match x.e with
  | Comp (b, _) -> (
    match List.rev b with
    | { s = If ({ e = HasField _; _ }, [ { s = Assign (_, ({ e = Field _; _ } as y)); _ } ], _); _ } :: _ -> Some y
    | _ -> None)
  | _ -> None

(* A place a call may change between a test of it and a read: a field, a local a nested function
   assigns, a module variable a function rebinds, and in a program with threads any module variable,
   which another thread may store into (T7). A narrowed read of one is checked again. *)
let may_change (x : expr) = match x.e with
  | Field _ -> true
  | Local v -> v.boxed || is_rebound v || (v.vglobal <> None && Syntax.Threads.atomic ())
  | _ -> own_attribute_read x <> None

(* Each module's Python name, for its exceptions' type names (CPython prints
   inventory.StockError); not the first module's, which runs as __main__. *)
let mod_pynames : (string, string) Hashtbl.t = Hashtbl.create 8

(* ... as its classes say it *)
let class_module (c : cls) =
  match Hashtbl.find_opt mod_pynames c.cmod with
  | Some "re._constants" -> Some "re"   (* re.PatternError's own __module__ = "re" *)
  | m -> m

(* A function's name as its own code and errors say it: a built-in as a value (stdlib/_dyn_builtins.py)
   is max, where the module calls it max_ *)
let built_ins_module = "_dyn_builtins"
let func_shown (f : func) =
  let n = String.length f.name in
  if f.fmod = built_ins_module && n > 1 && f.name.[n - 1] = '_' then String.sub f.name 0 (n - 1) else Syntax.Redefined.written_name f.name

(* A class's name as CPython prints an uncaught exception of it. *)
let exc_type_name (c : cls) =
  let n = Syntax.Redefined.written_name c.cname in
  match class_module c with Some p when p <> "builtins" -> p ^ "." ^ n | _ -> n

(* Each host class's Python module (its stub's), by its C++ name. Lifetime: the process (a
   stub is read once). *)
let host_pymods : (string, string) Hashtbl.t = Hashtbl.create 8

(* The host methods a stub declares @property (read-only: a script reads `obj.name`, which
   calls the method), by their C++ names. Lifetime: the process (a stub is read once). *)
let host_properties : (string, unit) Hashtbl.t = Hashtbl.create 8

(* The host methods a stub declares @not_overridable("why"), by their C++ names: a script class
   may not override them, and the checker says why. *)
let host_no_override : (string, string) Hashtbl.t = Hashtbl.create 8

let is_host_property (m : meth) =
  match m.mhost with Some h -> Hashtbl.mem host_properties h.cpp | None -> false

(* A script class's read-only property: a method decorated @property, which a script reads as
   `obj.name` (a call of the method on the object; reflection's step 2 reads it by name). *)
let is_user_property (m : meth) =
  m.mhost = None && List.exists (H1.Tree.is_name "property") m.mast.decorators

(* A method called on the class as well as on an object of it: decorated @staticmethod (it has
   no self) or @classmethod (its `cls` is the class of the receiver, type(self)). It is a method
   as any other, virtual where a subclass overrides it; `C.m()` runs it on [ClassObject]. *)
let has_decorator n (m : meth) =
  m.mhost = None && List.exists (H1.Tree.is_name n) m.mast.decorators

(** A parameter's default: of a method's **kwargs, [pdefault] is no such value but the name, self or cls, that a keyword
    argument of a call may not have (Decl.plain_signature; the runtimes look when they bind dynamic code's calls) *)
let default_of_param p = match p.pkind with KwArgs -> None | _ -> p.pdefault

let is_static_method m = has_decorator "staticmethod" m
let is_class_method m = has_decorator "classmethod" m
let is_class_level m = is_static_method m || is_class_method m

let is_property (m : meth) = is_host_property m || is_user_property m

(* Where a property is (for the checker's messages): "a host class" or the class's name *)
let property_owner (m : meth) = if is_host_property m then "a host class" else m.mcls.cname

(* The setters of the host properties a script may also write (`@name.setter` in the stub), by
   their getters' C++ names: `obj.name = v` calls the setter, a host method of one argument
   that is not among its class's methods (a script cannot call it by name). *)
let host_setters : (string, meth) Hashtbl.t = Hashtbl.create 8

let host_setter (m : meth) =
  match m.mhost with Some h -> Hashtbl.find_opt host_setters h.cpp | None -> None

(* A special method of a host class that the language's operations call, `@cpp("ns::Pads::len") def
   __len__`: the stub names its C++, whose name is another. (One a hand-written stub declares
   without @cpp is a method like any other, which no operation calls.) *)
let last_part q =
  match String.rindex_opt q ':' with Some i -> String.sub q (i + 1) (String.length q - i - 1) | None -> q
let is_host_special (m : meth) =
  match m.mhost with
  | Some h -> String.starts_with ~prefix:"__" m.mname && last_part h.cpp <> m.mname
  | None -> false

(* The C++ method behind a host container's __getitem__, by its C++ name: a loop calls it as it is,
   with an index it knows to be in range; __getitem__ tests the index first. *)
let host_unchecked : (string, meth) Hashtbl.t = Hashtbl.create 8

(* The setter of a script class's property (`@x.setter`): a method of the same class of one
   argument, under a hidden name (which a traceback shows as the property's). *)
let setter_prefix = "$set_"

(* A method's name in a traceback *)
(* The name of a method behind a bridge (bridges, below): `$own_4_plus_B` for B's plus, the 4 its length *)
let own_prefix = "$own_"

let shown_own n =
  let k = String.length own_prefix in
  if String.starts_with ~prefix:own_prefix n then
    let u = String.index_from n k '_' in
    String.sub n (u + 1) (int_of_string (String.sub n k (u - k)))
  else n

let shown_method (m : meth) =
  if String.starts_with ~prefix:setter_prefix m.mname then
    let k = String.length setter_prefix in String.sub m.mname k (String.length m.mname - k)
  else shown_own m.mname

let property_setter (m : meth) =
  if m.mhost <> None then host_setter m
  else List.find_opt (fun (s : meth) -> s.mname = setter_prefix ^ m.mname) m.mcls.methods

(* A host property's getter or setter: host code that reads or writes the host's own state. *)
let is_host_accessor (m : meth) =
  is_host_property m
  || (match m.mhost with
      | Some h -> Hashtbl.fold (fun _ (s : meth) found -> found || (Option.get s.mhost).cpp = h.cpp) host_setters false
      | None -> false)


(* A class's __module__, as its descriptor has it and its type id is made from: the
   program's first module is __main__; built-in exceptions are builtins'; a host class, an
   exception class a host declares included, is its stub's module's. *)
let py_module_of (c : cls) =
  match c.chost with
  | Some q -> Option.value (Hashtbl.find_opt host_pymods q) ~default:""
  | None when c.cbuiltin -> "builtins"
  | None -> Option.value (class_module c) ~default:"__main__"

(* A type id as the runtime makes it (snakehead::type_id): FNV-1a, 64 bits, of "module.name". *)
let type_id md name =
  let prime = 0x100000001b3L in
  let step h ch = Int64.mul (Int64.logxor h (Int64.of_int (Char.code ch))) prime in
  String.fold_left step 0xcbf29ce484222325L (md ^ "." ^ name)

(* Every class the program declares (its modules' and its host stubs'), for what is decided
   over the whole program (closed world): which subclasses have an attribute (hasattr).
   Lifetime: one program (Front.load_program resets it). *)
let all_classes : cls list ref = ref []

(* The hasattr(), getattr() and setattr() calls answered from the subclasses having the
   attribute, as the checker saw them (its module and the ones before it): the module's file,
   the place, the class of the object, the attribute and those subclasses. Checked again once
   the whole program is (Check.recheck_attributes). *)
let attr_checks : (string * loc * cls * string * cls list) list ref = ref []

(* What an __exit__ may return: a type whose truth runs no code of the program's (an object's own
   __bool__ would), or the Any of dynamic code. *)
let exit_truth_known (t : ty) = match t with
  | TNone | TBool | TInt | TFloat | TStr | TList _ | TDict _ | TSet _ | TAny | TLiteral ((TBool | TInt | TStr), _) -> true
  | _ -> false

(* Whether what an __exit__ returns may be true: not None's nor Literal[False]'s. *)
let exit_returns_truth (exit_ : meth) = match exit_.msig.ret with
  | TNone -> false
  | TLiteral (TBool, ls) -> List.mem (LBool true) ls
  | _ -> true

(* Whether the __exit__ of a with's manager [m] may swallow the exception that leaves its body: it
   returns a bool, or, in dynamic code, whatever it likes; and [m] is no call of a @contextmanager
   function that every exception passes through (Ctxmgr.passes_on; not a method, which a subclass
   may override). *)
let exit_may_swallow (m : expr) (exit_ : meth) =
  let passes_on = match m.e with
    | Call ((Func f | Generic (f, _)), _, _) ->
      Hashtbl.mem Syntax.Ctxmgr.passes_on (Option.value (Hashtbl.find_opt mod_files f.fmod) ~default:"", f.floc_)
    | _ -> false in
  exit_returns_truth exit_ && not passes_on

(* A class's ancestors, nearest first (its base, its base's base...). *)
let strict_ancestors (c : cls) =
  let rec go acc = function Some b -> go (b :: acc) b.base | None -> List.rev acc in
  go [] c.base

(* Enter a module: errors from here on are reported in its file. *)
let enter_mod m =
  cur_mod := m;
  match Hashtbl.find_opt mod_files m with Some f -> Syntax.Diag.file := f | None -> ()

(* The C++ namespace of a module: its dotted C++ module name under the program's own root
   namespace "snk". A C or C++ library declares its names at global scope (dup2 in
   <unistd.h>, the macro errno): a namespace spelled as the Python module is named would meet
   them, while one under "snk" meets none. "snk" holds no "__" (C++ reserves those names) and
   is not the runtime's "snakehead" (a module named str would be snakehead::str, the runtime's
   class). The dotted name stays: snk::geometry::vec. *)
let namespace_of m =
  let dotted = String.concat "::" (String.split_on_char '.' m) in
  if dotted = "" then "snk" else "snk::" ^ dotted

(* -- helpers ---------------------------------------------------------------------- *)

(* The statements' ids (the source map's nodes): unique for the life of the process. *)
let next_id = ref 0

let fresh_id () =
  incr next_id;
  !next_id

(* The ids of allocation sites (a constructor call), for the whole program: apart from the
   statements' ids, which the source map is written from. *)
let next_site = ref 0

let fresh_site () =
  incr next_site;
  !next_site

(* The construction of a program's exception class (SPEC.md 4.2: BaseException.__new__ keeps the
   positional arguments as args), by its allocation site: [Boxed], a class with no __init__ of
   its own, whose call's arguments are its args, each an Any; [Leading k], one with an __init__,
   whose first k arguments (the positional ones) are its args as well, boxed where it is made. *)
type exception_args = Boxed | Leading of int

let exception_sites : (int, exception_args) Hashtbl.t = Hashtbl.create 16

(* Keys of functions and methods in the analyses' tables: closures may share a name, not a
   place; two modules may have a function or class of one name. *)
let func_key (f : func) =
  let md, name, loc, key = f.keyed in
  if key <> "" && loc.line = f.floc_.line && loc.col = f.floc_.col && String.equal name f.name && String.equal md f.fmod then key
  else begin
    let key = String.concat ":" [ "f"; f.fmod; f.name; string_of_int f.floc_.line; string_of_int f.floc_.col ] in
    f.keyed <- (f.fmod, f.name, f.floc_, key);
    key
  end
let not_keyed = ("", "", Syntax.Ast.no_loc, "")
let meth_key (m : meth) = String.concat "" [ "m:"; m.mcls.cmod; ":"; m.mcls.cname; "."; m.mname ]

(* The built-in exception groups, classes of stdlib/snakehead_groups.py (Syntax.Except_star). ExceptionGroup has a second base, as no
   other class has: it is an Exception *)
let groups_module = "snakehead_groups"
let is_base_group c = c.cmod = groups_module && c.cname = "BaseExceptionGroup"
let is_group c = c.cmod = groups_module && c.cname = "ExceptionGroup"
let is_exception d = d.cbuiltin && d.cname = "Exception"

let rec subclass c d = c == d || (is_group c && is_exception d) || match c.base with Some b -> subclass b d | None -> false

(* Whether an except clause takes an exception of class [c]. *)
let handles (h : handler) c = List.exists (fun d -> subclass c d) h.hclasses

(* The nearest class both [c] and [d] derive from (a tuple clause's `as` name). *)
let rec common_base c d =
  if subclass d c then c
  else match (is_group c, List.find_opt is_exception (d :: strict_ancestors d), c.base) with
    | true, Some e, _ -> e
    | _, _, Some b -> common_base b d
    | _ -> c

(* Whether class [k] declares attribute [a] itself: a field, a method or a ClassVar. *)
let own_attribute (k : cls) a =
  List.exists (fun (f : field) -> f.fname = a) k.fields
  || List.exists (fun (m : meth) -> m.mname = a) k.methods
  || List.exists (fun (x : const) -> x.kname = a) k.classvars
  || List.mem_assoc a k.moved

(* The classes declared so far that derive from [c] and have attribute [a] themselves ([own]),
   and derive from no other class below [c] that has it: what hasattr(x, a) of a [c] tests. *)
let attr_subclasses ~own (c : cls) a =
  List.filter (fun k ->
      k != c && subclass k c && own k
      && not (List.exists (fun b -> b != c && subclass b c && own b) (strict_ancestors k)))
    (List.rev !all_classes)
(* The type parameters the compiler makes for a function's Protocol parameters (def f(s: Shape)
   is a template of Shape_s, bounded by Shape): each one's Protocol, which messages name. Lifetime:
   one program (the names hold the parameter's, so they never meet). *)
let protocol_tvars : (string, cls) Hashtbl.t = Hashtbl.create 8

(* A type None is a value of (a type parameter or Any may be None too): `x = yield v` whose x
   cannot hold None raises TypeError where next() or send(None) resumed it (SPEC.md 7.4). *)
let holds_none = function
  | TNone | TOptional _ | TAny | TVar _ -> true
  | TUnion ts -> List.mem TNone ts
  | _ -> false

(* A dict view's type name, as typeshed has it (and CPython's repr: dict_keys([...])). *)
let dview_name = function VKeys -> "dict_keys" | VValues -> "dict_values" | VItems -> "dict_items"

(* The elements a dict view iterates: the keys, the values, or (key, value) tuples. *)
let dview_elt w k v = match w with VKeys -> k | VValues -> v | VItems -> TTuple [ k; v ]

(* What a program calls a class of stdlib/ that stands for an instance of a generic one (Types.given_class):
   the generic class's name and the argument, Popen and str of _snk_class_Popen_str *)
let given_name (c : cls) =
  let p = "_snk_class_" in
  if not (String.starts_with ~prefix:p c.cname) then None else
  let n = String.sub c.cname (String.length p) (String.length c.cname - String.length p) in
  Option.map (fun i -> (String.sub n 0 i, String.sub n (i + 1) (String.length n - i - 1))) (String.rindex_opt n '_')

(* typing.NewType's `UserId = NewType("UserId", int)`: a Literal type of its base whose one value stands for the name, no
   value of the program: "$new:module.UserId" *)
let new_type_mark = "$new:"
let is_new_type = function LStr s -> String.starts_with ~prefix:new_type_mark s | _ -> false

(* A type as Python writes it; [q]: what a class or an enum of a module is called (the module, its name) *)
let rec ty_name_by q = function
  | TClass { cself = true; _ } -> "Self"
  | TClass c when given_name c <> None -> let g, a = Option.get (given_name c) in g ^ "[" ^ a ^ "]"
  | TInt -> "int"
  | TFloat -> "float"
  | TBool -> "bool"
  | TStr -> "str"
  | TBytes -> "bytes"
  | TByteArray -> "bytearray"
  | TArray t -> "array[" ^ ty_name_by q t ^ "]"
  | TNone -> "None"
  | TList t -> "list[" ^ ty_name_by q t ^ "]"
  | TTuple ts -> "tuple[" ^ String.concat ", " (List.map (ty_name_by q) ts) ^ "]"
  | TTupleOf t -> "tuple[" ^ ty_name_by q t ^ ", ...]"
  | TClass { origin = Some g; targs; _ } -> q g.cmod g.cname ^ "[" ^ String.concat ", " (List.map (ty_name_by q) targs) ^ "]"
  | TClass ({ tparams = _ :: _; _ } as c) ->   (* the generic class itself, in its own members *)
    q c.cmod c.cname ^ "[" ^ String.concat ", " (List.map (fun (p : Syntax.Ast.type_param) -> p.tname) c.tparams) ^ "]"
  | TClass c -> if c.cbuiltin then c.cname else q c.cmod c.cname
  | TOptional t -> ty_name_by q t ^ " | None"
  | TIter t -> "Iterator[" ^ ty_name_by q t ^ "]"
  | TGen (y, s, r) -> "Generator[" ^ ty_name_by q y ^ ", " ^ ty_name_by q s ^ ", " ^ ty_name_by q r ^ "]"
  | TCoro t -> "Coroutine[None, None, " ^ ty_name_by q t ^ "]"
  | TJob t -> "Future[" ^ ty_name_by q t ^ "]"
  | TExecutor -> "InterpreterPoolExecutor"
  | TDict (k, v) -> "dict[" ^ ty_name_by q k ^ ", " ^ ty_name_by q v ^ "]"
  | TDictView (w, k, v) -> dview_name w ^ "[" ^ ty_name_by q k ^ ", " ^ ty_name_by q v ^ "]"
  | TSet t -> "set[" ^ ty_name_by q t ^ "]"
  | TFrozenSet t -> "frozenset[" ^ ty_name_by q t ^ "]"
  | TExcType -> "type[BaseException]"
  | TTraceback -> "TracebackType"
  | TEnum e -> q e.emod e.ename
  | TFixed k -> fixed_name k
  | TUnion ts -> String.concat " | " (List.map (ty_name_by q) ts)
  | TFunc (ps, r) -> "Callable[[" ^ String.concat ", " (List.map (ty_name_by q) ps) ^ "], " ^ ty_name_by q r ^ "]"
  | TAny -> "Any"
  | TVar n when Hashtbl.mem protocol_tvars n -> (Hashtbl.find protocol_tvars n).cname
  | TVar n -> (match String.index_opt n '\'' with Some i -> String.sub n 0 i | None -> n)
  | TType t -> "type[" ^ ty_name_by q t ^ "]"
  | TLiteral (_, []) -> "Never"
  | TLiteral (_, ls) when List.exists is_new_type ls ->
    String.concat " | " (List.map (function LStr s as l when is_new_type l -> (let k = String.rindex s '.' in String.sub s (k + 1) (String.length s - k - 1)) | l -> lit_name (TNone) l) ls)
  | TLiteral (b, ls) -> "Literal[" ^ String.concat ", " (List.map (lit_name b) ls) ^ "]"
  | TMaybe t -> ty_name_by q t ^ " | Any"

(* A Literal's value as Python writes it (mypy's form: 'a', 1, True, Color.RED). *)
and lit_name b = function
  | LInt n -> Int64.to_string n
  | LBool v -> if v then "True" else "False"
  | LStr s -> "'" ^ String.escaped s ^ "'"
  | LEnum k -> (match b with TEnum en -> en.ename ^ "." ^ fst (List.nth en.members k) | _ -> string_of_int k)

and fixed_name = function
  | I8 -> "i8" | I16 -> "i16" | I32 -> "i32" | I64 -> "i64"
  | U8 -> "u8" | U16 -> "u16" | U32 -> "u32" | U64 -> "u64" | F32 -> "f32" | F64 -> "f64"

let ty_name t = ty_name_by (fun _ name -> name) t

let fixed_of_name = function
  | "i8" -> Some I8 | "i16" -> Some I16 | "i32" -> Some I32 | "i64" -> Some I64
  | "u8" -> Some U8 | "u16" -> Some U16 | "u32" -> Some U32 | "u64" -> Some U64 | "f32" -> Some F32 | "f64" -> Some F64
  | _ -> None

let fixed_is_float = function F32 | F64 -> true | _ -> false

(* The range of a fixed-width integer type. *)
let fixed_range = function
  | I8 -> (-128L, 127L) | I16 -> (-32768L, 32767L) | I32 -> (-2147483648L, 2147483647L)
  | I64 -> (Syntax.Int_mode.min_value (), Syntax.Int_mode.max_value ())
  | U8 -> (0L, 255L) | U16 -> (0L, 65535L) | U32 -> (0L, Int64.min 4294967295L (Syntax.Int_mode.max_value ()))
  | U64 -> (0L, Syntax.Int_mode.max_value ())   (* what an int can hold; a u64 itself goes up to 2**64 - 1 *)
  | F32 | F64 -> (0L, 0L)

(* Whether a value of the width may be none an int holds (SPEC.md 3.3): a u64; with an int of 32 bits an i64 and a u32
   too. A comparison, a print or a division then takes the fixed-width value itself, and any other
   read as an int is tested where an int has a fixed size (OverflowError). *)
let past_int k = k = U64 || (Syntax.Int_mode.narrow () && (k = I64 || k = U32))

(* What a fixed-width value reads as. *)
let widened = function F32 | F64 -> TFloat | _ -> TInt

(* A type whose values are pointers (an object, a generator, a function...): `T | None` of it
   is a null pointer. *)
let is_reference = function
  | TClass c -> not c.value
  | TExcType | TTraceback | TIter _ | TGen _ | TCoro _ | TJob _ | TExecutor | TFunc _ | TType _ -> true
  | _ -> false

(* What a `T | Any` (TMaybe) is held as: a `T | None`. *)
let or_none = function
  | (TOptional _ | TNone) as t -> t
  | TUnion ts when List.mem TNone ts -> TUnion ts
  | TUnion ts -> TUnion (ts @ [ TNone ])
  | t -> if is_reference t then TOptional t else TUnion [ t; TNone ]

(* (a `T | Any` is the type a `T | None` is: mypy takes either for the other, inside a container
   too, and they are held alike) *)
(* A number that no class has as its mark yet: the classes that are given it are those of one set, until the next is asked for *)
let last_mark = ref 0
let new_mark () = incr last_mark; !last_mark

let rec equal_ty a b =
  match (a, b) with
  | TMaybe x, _ -> equal_ty (or_none x) b
  | _, TMaybe y -> equal_ty a (or_none y)
  | TList x, TList y | TArray x, TArray y | TTupleOf x, TTupleOf y | TOptional x, TOptional y | TIter x, TIter y | TSet x, TSet y | TFrozenSet x, TFrozenSet y | TCoro x, TCoro y | TJob x, TJob y -> equal_ty x y
  | TGen (a, b, c), TGen (d, e, f) -> equal_ty a d && equal_ty b e && equal_ty c f
  | TGen _, _ | _, TGen _ -> false
  | TDict (a, b), TDict (c, d) -> equal_ty a c && equal_ty b d
  | TDictView (w, a, b), TDictView (w', c, d) -> w = w' && equal_ty a c && equal_ty b d
  | TDictView _, _ | _, TDictView _ -> false
  | TTuple xs, TTuple ys -> List.length xs = List.length ys && List.for_all2 equal_ty xs ys
  | TClass c, TClass d -> c == d
  | TEnum x, TEnum y -> x == y
  | TEnum _, _ | _, TEnum _ -> false
  | TUnion xs, TUnion ys -> List.length xs = List.length ys && List.for_all2 equal_ty xs ys
  | TUnion _, _ | _, TUnion _ -> false
  | TFunc (xs, r), TFunc (ys, s) -> List.length xs = List.length ys && List.for_all2 equal_ty xs ys && equal_ty r s
  | TFunc _, _ | _, TFunc _ -> false
  | TType x, TType y -> equal_ty x y
  | TType _, _ | _, TType _ -> false
  | TLiteral (x, ls), TLiteral (y, ms) -> equal_ty x y && List.sort compare ls = List.sort compare ms
  | TLiteral _, _ | _, TLiteral _ -> false
  | _ -> a = b

let rec mentions_var n = function
  | TVar m -> m = n
  | TClass c -> List.exists (mentions_var n) c.targs
  | TList t | TTupleOf t | TSet t | TFrozenSet t | TOptional t | TIter t | TCoro t | TJob t | TType t | TMaybe t -> mentions_var n t
  | TGen (y, s, r) -> List.exists (mentions_var n) [ y; s; r ]
  | TDict (a, b) | TDictView (_, a, b) -> mentions_var n a || mentions_var n b
  | TTuple ts | TUnion ts -> List.exists (mentions_var n) ts
  | TFunc (ps, r) -> List.exists (mentions_var n) ps || mentions_var n r
  | _ -> false

(* Whether a type names typing.Self *)
let rec mentions_self = function
  | TClass c -> c.cself || List.exists mentions_self c.targs
  | TList t | TTupleOf t | TSet t | TFrozenSet t | TOptional t | TIter t | TCoro t | TJob t | TType t -> mentions_self t
  | TGen (y, s, r) -> List.exists mentions_self [ y; s; r ]
  | TDict (a, b) | TDictView (_, a, b) -> mentions_self a || mentions_self b
  | TTuple ts | TUnion ts -> List.exists mentions_self ts
  | TFunc (ps, r) -> List.exists mentions_self ps || mentions_self r
  | _ -> false

(* A Self inside another type (list[Self], Box[Self]), not Self itself or Self | None *)
let self_inside = function
  | TClass { cself = true; _ } | TOptional (TClass { cself = true; _ }) -> false
  | t -> mentions_self t

let rec has_type_var = function
  | TVar _ -> true
  | TClass c -> List.exists has_type_var c.targs
  | TList t | TTupleOf t | TSet t | TFrozenSet t | TOptional t | TIter t | TCoro t | TJob t | TType t | TMaybe t -> has_type_var t
  | TGen (y, s, r) -> List.exists has_type_var [ y; s; r ]
  | TDict (a, b) | TDictView (_, a, b) -> has_type_var a || has_type_var b
  | TTuple ts | TUnion ts -> List.exists has_type_var ts
  | TFunc (ps, r) -> List.exists has_type_var ps || has_type_var r
  | _ -> false

(* A Literal type or a `T | Any` as the type C++ holds it as; other types as they are. *)
let base_ty = function TLiteral (b, _) -> b | TMaybe t -> or_none t | t -> t


let is_flag (en : enum_) = en.ekind = EFlag || en.ekind = EIntFlag

(* The members a Flag iterates and counts: those of one bit (others name combinations). *)
let canonical_members (en : enum_) =
  if not (is_flag en) then en.members
  else List.filter (fun (_, v) -> match v with EInt k -> k > 0L && Int64.logand k (Int64.sub k 1L) = 0L | EStr _ -> false) en.members

let is_value_ty = function
  | TInt | TFloat | TBool | TEnum _ | TFixed _ | TLiteral ((TInt | TBool | TEnum _), _) -> true
  | TClass c -> c.value
  | _ -> false

(* A class as its definition: an instance of a generic class (Box[int]) is the generic class
   (Box[T]), whose fields and methods it has. *)
let generic_of c = match c.origin with Some g -> g | None -> c

(* The class of [c]'s chain that is [g] or an instance of it: `Box[int]` for Box, seen from
   `class IntBox(Box[int])`. [g] itself where there is none. *)
let as_seen_from (c : cls) (g : cls) =
  let g = generic_of g in
  let rec up (k : cls) = if generic_of k == g then Some k else match k.base with Some b -> up b | None -> None in
  Option.value (up c) ~default:g

(* Whether [c] derives from [g] or from an instance of it: IntBox(Box[int]) from Box *)
let rec derives (c : cls) (g : cls) =
  generic_of c == generic_of g || match c.base with Some b -> derives b g | None -> false

(* The class whose objects a Self's are, for a test of an object's class; another as it is. *)
let unself c = if c.cself then generic_of c else c

(* Whether [c] is an instance of a generic class (not a class's Self). *)
let is_instance_cls c = c.origin <> None && not c.cself

let is_namedtuple c = (generic_of c).ckind = CKNamedTuple
let is_typeddict c = match (generic_of c).ckind with CKTypedDict _ -> true | _ -> false
let is_protocol c = (generic_of c).ckind = CKProtocol

(* A TypedDict's key [name]: whether it is required (a key not required may be missing). *)
let td_required c name = match (generic_of c).ckind with CKTypedDict nr -> not (List.mem name nr) | _ -> true

(* The tuple-order methods of NamedTuples that comparisons use ("lt_", "le_", "gt_", "ge_"), by
   class (module and name): only those are generated. Lifetime: one program. *)
let nt_order_used : (string * string * string, unit) Hashtbl.t = Hashtbl.create 8

(* A NamedTuple whose fields order it as a tuple does (<, <=, >, >=): ints, floats, strs and
   bools, or Literals of them. A nan is the same as one of its bits (SPEC.md 4.3 row 8). *)
let nt_ordered c =
  is_namedtuple c && List.for_all (fun f -> match f.fty with TInt | TFloat | TStr | TBool | TLiteral ((TInt | TStr | TBool), _) -> true | _ -> false) c.fields


(* The user classes a type names (their definitions), onto [acc]. *)
let rec classes_in_ty acc = function
  | TClass c when not c.cbuiltin -> generic_of c :: List.fold_left classes_in_ty acc c.targs
  | TList t | TTupleOf t | TOptional t | TMaybe t | TIter t | TSet t | TFrozenSet t -> classes_in_ty acc t
  | TTuple ts | TUnion ts -> List.fold_left classes_in_ty acc ts
  | TDict (k, v) | TDictView (_, k, v) -> classes_in_ty (classes_in_ty acc k) v
  | TFunc (ps, r) -> List.fold_left classes_in_ty acc (r :: ps)
  | _ -> acc

(* An override of another signature than its base's (a result of a subclass, more parameters, with
   defaults) is two methods: the bridge, of the base's name and signature, which a call through the
   base reaches, and the method itself under a hidden name, which the bridge calls (Decl.make_bridge).
   Each bridge with its method. Lifetime: one run of the checker. *)
let bridges : (meth * meth) list ref = ref []

(* Whether the member [n] that [c] has from the class [o] is a standard module's own: [o] says so, or a class between them whose
   namesake in CPython lacks what those beside it have (GzipFile has no _fp, LZMAFile has) *)
let rec ours_at (c : cls) (o : cls) n =
  let c = generic_of c and o = generic_of o in
  !Syntax.Own_member.is_ours c.cmod c.cname n || (c != o && match c.base with Some b -> ours_at b o n | None -> false)

(* What [find] gives for a member's name of the class [c]. A name of the program's own (Syntax.Own_member) that no class of the chain
   has may be written so for another class's sake: then the member of the name as written, but not a standard module's own *)
let member_of owner find (c : cls) name =
  let ours x n = ours_at c (owner x) n in
  match find c name with
  | None when Syntax.Own_member.is_own name ->
    let n = Syntax.Own_member.unmarked name in
    (match find c n with
     | Some x when not (ours x n) -> Some x
     | _ -> None)
  | x -> x

let rec plain_method_ c name =
  let c = generic_of c in
  match List.find_opt (fun m -> m.mname = name) c.methods with
  | Some m -> Some m
  | None -> ( match c.base with Some b -> plain_method_ b name | None -> None)
let plain_method c name = member_of (fun m -> m.mcls) plain_method_ c name

(* The method [name] an object of a [c] has: of a bridge, the method behind it, or what a class at
   or above [c] overrides that with *)
let rec find_method c name =
  match plain_method c name with
  | Some m when !bridges <> [] -> (match List.assq_opt m !bridges with Some w -> find_method c w.mname | None -> Some m)
  | m -> m

(* A static method outside any family of overrides: in C++, a static member function. *)
let static_member (m : meth) =
  is_static_method m && not m.mvirtual
  && match Option.bind m.mcls.base (fun b -> plain_method b m.mname) with Some bm -> not bm.mvirtual | None -> true

(* Whether a value of type [a] may be one of type [b], as a call of a function value sees it
   (Effects, Check.check_init_order): type parameters match any type. *)
let rec ty_match a b =
  match (a, b) with
  | TVar _, _ | _, TVar _ -> true
  | TList x, TList y | TArray x, TArray y | TTupleOf x, TTupleOf y | TOptional x, TOptional y | TIter x, TIter y | TSet x, TSet y | TFrozenSet x, TFrozenSet y -> ty_match x y
  | TDict (a, b), TDict (c, d) -> ty_match a c && ty_match b d
  | TDictView (w, a, b), TDictView (w', c, d) -> w = w' && ty_match a c && ty_match b d
  | TTuple xs, TTuple ys | TUnion xs, TUnion ys -> List.length xs = List.length ys && List.for_all2 ty_match xs ys
  | TFunc (xs, r), TFunc (ys, s) -> List.length xs = List.length ys && List.for_all2 ty_match xs ys && ty_match r s
  | TClass c, TClass d -> generic_of c == generic_of d && (c.targs = [] || d.targs = [] || List.for_all2 ty_match c.targs d.targs)
  | _ -> equal_ty a b

let rec field_and_owner c name =
  let c = generic_of c in
  match List.find_opt (fun f -> f.fname = name) c.fields with
  | Some f -> Some (c, f)
  | None -> ( match c.base with Some b -> field_and_owner b name | None -> None)
(* (what an inference run does with each field that is read: Implicit) *)
let field_read : (field -> unit) option ref = ref None
let find_field c name =
  let f = Option.map snd (member_of fst field_and_owner c name) in
  (match !field_read, f with Some note, Some f -> note f | _ -> ());
  f

(* Whether the member that [c] has by the name [n] is a standard module's own *)
let has_ours c n =
  match field_and_owner c n with
  | Some (o, _) -> ours_at c o n
  | None -> (match plain_method_ c n with Some m -> ours_at c m.mcls n | None -> false)

(* Whether the program has a member of its own at or above [c] by the name [n] of a standard module's private one *)
let own_beside c n =
  let n = n ^ Syntax.Own_member.mark in
  field_and_owner c n <> None || plain_method_ c n <> None

(* A ClassVar of [c] or of a class above it. *)
let rec find_classvar c name =
  let c = generic_of c in
  match List.find_opt (fun (k : const) -> k.kname = name) c.classvars with
  | Some k -> Some k
  | None -> ( match c.base with Some b -> find_classvar b name | None -> None)

(* The class of [c]'s chain, the nearest first, whose body binds [name] as a constant. *)
let rec const_owner c name =
  let c = generic_of c in
  if List.exists (fun (k : const) -> k.kname = name) c.classvars || List.mem_assoc name c.moved then Some c
  else match c.base with Some b -> const_owner b name | None -> None

(* The options of a field nothing configures: an ordinary class's, a plain dataclass field's. *)
let plain_fopts () =
  { finit = true; frepr = true; fcompare = true; fhash = None; fkw_only = false; ffactory = None; ffactory_x = None;
    finitvar = false; ftags_src = []; ftags = []; fmeta_src = []; fmeta = [] }

(* Whether the program reflects at all (R2 = b): any computed getattr/hasattr/setattr,
   snakehead.reflect call, dataclasses.fields() or vars(). Then every class gets a member table.
   Lifetime: one program (Front.load_program resets it). *)
let program_reflects = ref false

(* A dataclass's stored fields in CPython's order (its InitVars left out). *)
let dc_fields c = List.filter (fun f -> not f.fopts.finitvar) (generic_of c).dfields

(* A field outside __init__ (init=False) with no default, which __post_init__ assigns (Defassign.check_meth) *)
let by_post_init (f : field) = not f.fopts.finit && f.fdefault = None && f.fopts.ffactory = None && not f.fopts.finitvar

(* Whether a dataclass field takes part in the generated __hash__: field(hash=...), else as it
   takes part in __eq__. *)
let hash_field f = match f.fopts.fhash with Some h -> h | None -> f.fopts.fcompare

(* What makes an object of [c]: an __init__ of its own or inherited, or the one a dataclass
   generates (the nearest dataclass's, when no class below it has an __init__). *)
let rec init_source c =
  let c = generic_of c in
  match List.find_opt (fun m -> m.mname = "__init__") c.methods with
  | Some m -> `Own m
  | None -> if c.dataclass then `Gen c else match c.base with Some b -> init_source b | None -> `None

(* Whether [m] is the __init__ a dataclass generates (cls.dinit), which has no body. *)
let is_dinit (m : meth) = match m.mcls.dinit with Some d -> d == m | None -> false

(* The default __str__ or __format__ a class inherits (Hir.cls.dstr, dfmt): the nearest above it
   (it is at most one: a class below a default's has no default of its own). *)
let rec find_default (pick : cls -> meth option) c =
  let c = generic_of c in
  match pick c with
  | Some m -> Some m
  | None -> ( match c.base with Some b -> find_default pick b | None -> None)

(* The default __ne__ of a class: object's, `not self == other`, which a class gets where it
   has no __ne__ and a class below it writes one: the topmost class of the program above that
   one. A virtual ne_ in the C++ (Decls.default_ne_method) that the subclasses' __ne__
   override; recorded with the first such __ne__, whose signature they all share
   (Decl.overrides rejects another). *)
let ne_defaults : (cls * meth) list ref = ref []

(* The default __ne__ [c] has or inherits: the __ne__ that fixed its signature. *)
let rec find_ne_default c =
  let c = generic_of c in
  match List.assq_opt c !ne_defaults with
  | Some m -> Some m
  | None -> ( match c.base with Some b -> find_ne_default b | None -> None)

let is_default_text (m : meth) =
  (match m.mcls.dstr with Some d -> d == m | None -> false) || (match m.mcls.dfmt with Some d -> d == m | None -> false)

(* The __str__ str(), print and f-strings call on an object of [c]: its own or inherited one, or
   the default one above it (a virtual call either way). *)
let str_method c = match find_method c "__str__" with Some m -> Some m | None -> find_default (fun k -> k.dstr) c

(* The __format__ format() and f-strings call on an object of [c]: its own or inherited one, or
   the default one above it. *)
let format_method c = match find_method c "__format__" with Some m -> Some m | None -> find_default (fun k -> k.dfmt) c

(* What runs when an object of [c] is made: its __init__, or a dataclass's __post_init__ (the
   generated __init__ calls it). *)
let ctor_meth c =
  match init_source c with
  | `Own m -> Some m
  | `Gen d -> find_method d "__post_init__"
  | `None -> None

(* Whether making an object of [c] runs an init_ after allocating it (two-phase construction,
   specification 4.2): the class whose __init__ makes it, its own, inherited or generated, is
   made in two phases. *)
let init_two_phase c =
  match init_source c with
  | `Own m -> (generic_of m.mcls).two_phase
  | `Gen d -> (generic_of d).two_phase
  | `None -> false

(* The class that declares field [name] of [c] (a field of a base is its base's). *)
let rec field_owner c name =
  let g = generic_of c in
  if List.exists (fun f -> f.fname = name) g.fields then Some g
  else match g.base with Some b when not b.cbuiltin && b.chost = None -> field_owner b name | _ -> None

(* The class attributes objects are given a value of their own of (`self.x = v` over a class body's
   `x = 0`), by module, class and name: the class binds x, and has a field x too, which an object
   reads where it is set. Lifetime: one program (Front.load_program). *)
let instance_attributes : (string * string * string, unit) Hashtbl.t = Hashtbl.create 8
let is_instance_attribute (c : cls) name = Hashtbl.mem instance_attributes (c.cmod, c.cname, name)

(* Whether the field [name] of [c] is one *)
let has_class_value (c : cls) name = match field_owner c name with Some g -> is_instance_attribute g name | None -> false

(* A field with a set bit (cls.maybe_unset): the class that declares it and the field's bit in
   that class's fields_set_. A write sets the bit; whether a read tests it is checked_field. *)
let bit_field c name =
  match field_owner c name with
  | Some g when List.mem name g.maybe_unset ->
    let rec index i = function
      | [] -> None
      | n :: rest -> if n = name then Some (g, i) else index (i + 1) rest in
    index 0 g.maybe_unset
  | _ -> None

(* What class [k] itself says about the class attribute a read of field [name] finds on an
   object of [k] or of a class below it that has not set the field (review, round 2; as
   CPython 3.14's attribute lookup, probed in tests/cases/super_init_skipped_class_default*.py):
   - a slots=True dataclass that lists the field: no class attribute (its slot descriptor takes
     the name, and an empty slot raises AttributeError);
   - a dataclass that declares the field in its own body with a constant default (init=False
     with default= too): that default;
   - anything else (a redeclaration without a default or with a default_factory, an inherited
     field, a plain class): nothing of its own; the class above decides. *)
let default_decision ?(computed = fun _ -> false) (k : cls) name =
  let g = generic_of k in
  match List.find_opt (fun f -> f.fname = name && not f.fopts.finitvar) g.dfields with
  | Some _ when g.dataclass && g.dslots -> `Nothing
  | Some f when g.dataclass ->
    let inherited = match g.base with
      | Some b -> List.exists (fun h -> h == f) (generic_of b).dfields
      | None -> false in
    if (not inherited) && ((f.fdefault <> None && f.fopts.ffactory = None) || computed f) then `Value f else `Pass
  | _ -> `Pass

(* The class attribute a read of field [name] finds on an object whose class is [k], searching
   [k] and then its bases: the field record holding the default, or none. *)
let rec class_default_of ?computed (k : cls) name =
  match default_decision ?computed k name with
  | `Value f -> Some f
  | `Nothing -> None
  | `Pass -> (
    match (generic_of k).base with
    | Some b when not b.cbuiltin && b.chost = None -> class_default_of ?computed b name
    | _ -> None)

(* The variable that holds the default of a dataclass's field where that is no constant, in dynamic code: computed where the
   class is (Dynamic.defaults), and what each object is given, as a factory's value is *)
let computed_default (f : field) =
  match f.fopts.ffactory_x with
  | Some { e = Local ({ vglobal = Some _; _ } as v); _ } when String.starts_with ~prefix:Syntax.Made.dyn_default v.vname -> Some v
  | _ -> None

(* ... and class_default_of with those too: what the class itself has of the field *)
let class_field_of (k : cls) name = class_default_of ~computed:(fun f -> computed_default f <> None) k name

(* The fields with a set bit that some class of the program gives a class default
   (Unset.classes): the class that declares the field and its name. Each object records, beside
   the field's set bit, whether its own class gives one (its "default" bit, set by the class's
   C++ constructor, which also stores the default in the member): a read tests both bits. *)
let defaultable : (cls * string) list ref = ref []

let is_defaultable (g : cls) name = List.exists (fun ((h : cls), n) -> h == generic_of g && n = name) !defaultable

(* A field whose reads are checked: every field with a set bit (a read tests its set bit, and
   its default bit where it is defaultable). The class that declares it and its bit. *)
let checked_field c name = bit_field c name

(* The u64 words of [c]'s fields_set_: one bit for each field of its maybe_unset, one word up
   to 64 of them, an array of them past that. *)
let set_words (c : cls) = (List.length c.maybe_unset + 63) / 64

(* The words of [c]'s default bits, after its set words in the same array (fields_set_): as many
   as the set words where a field of [c] is defaultable, else none. *)
let default_words (c : cls) = if List.exists (fun ((h : cls), _) -> h == generic_of c) !defaultable then set_words c else 0

(* The Protocols whose attribute a bound class may leave unset (item 6):
   the Protocol and the attribute, read through a set bit (Unset.protocol_bindings). *)
let proto_checked : (cls * string) list ref = ref []

(* The classes whose field such a Protocol reads: the class that declares it and the field,
   which gives its set bit to the Protocol (`<field>_set_bit_()`). *)
let bits_exposed : (cls * string) list ref = ref []

(* by name: the checker's tables may hold another copy of a Protocol's record *)
let proto_checked_attr (p : cls) name = List.exists (fun ((q : cls), n) -> q.cname = p.cname && q.cmod = p.cmod && n = name) !proto_checked

(* The Protocol a value of type [t] is read through: an erased value's, or a function's
   Protocol parameter's (a template of the class). *)
let protocol_of (t : ty) =
  match t with
  | TClass c when c.ckind = CKProtocol -> Some c
  | TVar n -> Hashtbl.find_opt protocol_tvars n
  | _ -> None

(* A read of field [name] of [o] that may find it not set: CPython's AttributeError, an error. *)
let checked_read (o : expr) name =
  match (protocol_of o.ty, o.ty) with
  | Some p, _ -> proto_checked_attr p name
  | None, TClass c when not c.value -> checked_field c name <> None
  | _ -> false

(* HasField's answer when it needs no test: x's field is never unset (true), and x is not None
   (or None is tested by itself). *)
let has_field_static (x : expr) (f : field) =
  match x.ty with
  | TClass c | TOptional (TClass c) when not c.value -> checked_field c f.fname = None
  | _ -> true

(* The fields a class pattern reads (case C(n=...)), by file and the sub-pattern's place: a field
   not set yet would be no match in CPython, which the checked read cannot give (item 6;
   Unset.pattern_reads) *)
let pattern_fields : (string * loc, unit) Hashtbl.t = Hashtbl.create 16

let mk e ty loc = { e; ty; loc }

(* The names of code that the compiler put in the place of its call (Opt.Inline): $in1_x. A Comp whose value is one is that code,
   and no comprehension: it has no loop, and does what its statements do. *)
let taken_in_name k base = Printf.sprintf "$in%d_%s" k base
let taken_in (v : var) = String.length v.vname > 3 && String.starts_with ~prefix:"$in" v.vname && v.vname.[3] >= '0' && v.vname.[3] <= '9'

(* -- walking -------------------------------------------------------------------- *)

(* A walker over the HIR is written as its special cases, then the default over the children:

     let rec f x = match x.e with
       | Local v -> ...           (* what this walker looks for *)
       | _ -> List.exists f (children x)

   The children functions below match every constructor (no catch-all), and
   compiler/ocaml/tests/hir/hir_children.ml checks each constructor's children, so every walker written this
   way walks a new constructor once it is added here. *)

(* The expressions directly inside an expression: every operand of every constructor, in the
   order the constructor holds them (a call's arguments in parameter order). A comprehension's
   statements are not expressions: comp_blocks finds them, and statement walkers see them as
   blocks of the statement holding the expression. A closure's body is its own function's; a
   constant's value is its definition's. *)
let children (x : expr) =
  match x.e with
  | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | None_ | Local _ | Const _ | Self | EnumMember _ | TypeRef _ -> []

  | Closure _ | FuncRef _ | GenericRef _ | Comp _ -> []
  | Call (_, xs, _) | And xs | Or xs | ListLit xs | TupleLit xs | Chain (xs, _) -> xs
  | Field (y, _, _) | Neg y | Not y | ToFloat y | Widen y | ToUnion (_, y) | WidenUnion y | UnionCast y | UnionGet (y, _) | IsInstance (y, _) | Truth y | IsNone (y, _)
  | BoundMethod (y, _) | NotNone (y, _) | InstanceOf (y, _) | NarrowedAs (y, _, _, _) | TypeOf y | HasField (y, _, _) -> [ y ]

  | Arith (_, a, b) | Compare (_, a, b) | Index (a, b) | Operator (_, _, _, a, b) -> [ a; b ]
  | IfExp (a, b, c) -> [ a; b; c ]
  | Format ps -> List.filter_map (function FLit _ -> None | FValue y | FFixed (y, _) -> Some y) ps
  | CallValue (c, xs, _) -> c :: xs
  | Pack xs -> List.map fst xs

(* The same operands in the order they are evaluated (a call's: its [order]). `and`, `or`, a
   chained comparison and a conditional expression may leave their later ones out. *)
let evaluated (x : expr) =
  let given xs order =
    let a = Array.of_list xs in
    let first = List.filter (fun i -> i >= 0 && i < Array.length a) order in
    let named = Array.make (Array.length a) false in   (* (a table's display has thousands) *)
    List.iter (fun i -> named.(i) <- true) first;
    List.map (Array.get a) (first @ List.filter (fun i -> not named.(i)) (List.init (Array.length a) Fun.id)) in
  match x.e with
  | Call (_, xs, order) -> given xs order
  | CallValue (c, xs, order) -> c :: given xs order
  | _ -> children x

(* An expression and those inside it, outermost first (not into comprehensions or closures). *)
let rec exists_expr p (x : expr) = p x || List.exists (exists_expr p) (children x)
let rec iter_expr f (x : expr) = f x; List.iter (iter_expr f) (children x)
let rec fold_expr f acc (x : expr) = List.fold_left (fold_expr f) (f acc x) (children x)

(* The expressions a statement holds directly. *)
let stmt_exprs (s : stmt) =
  match s.s with
  | Assign (_, x) | AugLocal (_, _, x) | Unpack (_, x) | ExprStmt x | Yield (x, _) | YieldFrom (x, _) | Await (x, _) -> [ x ]
  | SetField (o, _, _, x) | AugField (o, _, _, _, x) -> [ o; x ]
  | SetIndex (l, i, x) | AugIndex (l, i, _, x) -> [ l; i; x ]
  | If (c, _, _) | While (c, _) -> [ c ]
  | ForRange (_, a, b, _, _) -> [ a; b ]
  | ForList (_, x, _) | ForIter (_, x, _) -> [ x ]
  | Return x | Raise (x, _) -> Option.to_list x
  | With (m, _, _, _, _) -> [ m ]
  | BaseInit (_, xs, _) -> xs
  | Try _ | Break | Continue | Pass | SuperInit -> []

(* The expressions a statement holds, in the order they are evaluated: a store's value before its
   target's object and index. *)
let stmt_operands (s : stmt) =
  match s.s with
  | SetField (o, _, _, x) -> [ x; o ]
  | SetIndex (l, i, x) -> [ x; l; i ]
  | BaseInit (_, xs, order) -> evaluated { e = CallValue ({ e = None_; ty = TNone; loc = s.sloc }, xs, order); ty = TNone; loc = s.sloc } |> List.tl
  | _ -> stmt_exprs s

(* The blocks a statement holds itself (a try's: its body, its handlers' bodies, its else, its
   finally). *)
let stmt_blocks (s : stmt) =
  match s.s with
  | If (_, a, b) -> [ a; b ]
  | While (_, b) | ForRange (_, _, _, _, b) | ForList (_, _, b) | ForIter (_, _, b) | With (_, _, _, _, b) -> [ b ]
  | Try (b, hs, o, f) -> (b :: List.map (fun h -> h.hbody) hs) @ [ o; f ]
  | Assign _ | SetField _ | SetIndex _ | AugLocal _ | AugField _ | AugIndex _ | Unpack _ | ExprStmt _ | Return _
  | Break | Continue | Pass | Raise _ | Yield _ | YieldFrom _ | Await _ | SuperInit | BaseInit _ -> []

(* The statement with each of those blocks changed *)
let map_blocks f (s : stmt) =
  match s.s with
  | If (c, a, b) -> { s with s = If (c, f a, f b) }
  | While (c, b) -> { s with s = While (c, f b) }
  | ForRange (v, x, y, step, b) -> { s with s = ForRange (v, x, y, step, f b) }
  | ForList (v, x, b) -> { s with s = ForList (v, x, f b) }
  | ForIter (v, x, b) -> { s with s = ForIter (v, x, f b) }
  | With (m, v, enter, exit, b) -> { s with s = With (m, v, enter, exit, f b) }
  | Try (b, hs, o, fin) -> { s with s = Try (f b, List.map (fun h -> { h with hbody = f h.hbody }) hs, f o, f fin) }
  | Assign _ | SetField _ | SetIndex _ | AugLocal _ | AugField _ | AugIndex _ | Unpack _ | ExprStmt _ | Return _
  | Break | Continue | Pass | Raise _ | Yield _ | YieldFrom _ | Await _ | SuperInit | BaseInit _ -> s

(* The statements of the comprehensions in an expression (not those inside them, which are
   found from their own statements). *)
let rec comp_blocks (x : expr) =
  match x.e with Comp (b, _) -> [ b ] | _ -> List.concat_map comp_blocks (children x)

(* The children of a statement: its blocks, then the statements of the comprehensions in its
   expressions. *)
let sub_blocks (s : stmt) = stmt_blocks s @ List.concat_map comp_blocks (stmt_exprs s)

(* A statement and those inside it (comprehensions' included), outermost first. *)
let rec exists_stmt p (s : stmt) = p s || List.exists (List.exists (exists_stmt p)) (sub_blocks s)
let rec iter_stmt f (s : stmt) = f s; List.iter (List.iter (iter_stmt f)) (sub_blocks s)
let rec fold_stmt f acc (s : stmt) = List.fold_left (List.fold_left (fold_stmt f)) (f acc s) (sub_blocks s)

(* The variables a statement assigns or deletes itself, its nested blocks' left out: every
   constructor is named, so that a new one that binds has to say so here. (A handler's name in
   [Raise] is read.) *)
let binds (s : stmt) : var list =
  match s.s with
  | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> [ v ]
  | Unpack (vs, _) -> vs
  | With (_, v, _, _, _) | Yield (_, v) | YieldFrom (_, v) | Await (_, v) -> Option.to_list v
  | Try (_, hs, _, _) -> List.concat_map (fun h -> Option.to_list h.hvar @ Option.to_list h.hunbind) hs
  | SetField _ | SetIndex _ | AugField _ | AugIndex _ | ExprStmt _ | If _ | While _ | Return _ | Break | Continue | Pass | Raise _
  | SuperInit | BaseInit _ -> []

(* Every expression a block holds, its nested blocks' included. *)
let rec block_exprs (b : stmt list) =
  List.concat_map (fun (s : stmt) -> stmt_exprs s @ List.concat_map block_exprs (sub_blocks s)) b

(* Those of its own statements only, not of the comprehensions' in its expressions: for a walk that
   goes into a Comp itself, which would meet what is inside n of them 2^n times. *)
let rec own_exprs (b : stmt list) =
  List.concat_map (fun (s : stmt) -> stmt_exprs s @ List.concat_map own_exprs (stmt_blocks s)) b
let rec iter_own_stmt f (s : stmt) = f s; List.iter (List.iter (iter_own_stmt f)) (stmt_blocks s)

(* The parameters of the lambda that Check.check_lambda puts around one with defaults that are no constants *)
let lambda_default = "_dyn_default_"

(* The names CPython gives a module's closures as values (their __qualname__): the function, the
   method (Class.m) or the closure whose body holds each, then ".<locals>." and its own name
   (<lambda> for a lambda). *)
let closure_qualnames (m : module_) : (func * string) list =
  (* (a decorated function by its own name: Syntax.Decorate) *)
  let written name (l : Syntax.Ast.loc) = Option.value (Syntax.Ctxmgr.source_name ?file:(Hashtbl.find_opt mod_files m.mod_name) name l.line) ~default:name in
  let own (f : func) = if f.name = "lambda" then "<lambda>" else written f.name f.floc_ in
  let holds body (c : func) =
    List.exists (exists_stmt (fun s ->
        List.exists (exists_expr (fun (x : expr) -> match x.e with Closure g -> g == c | _ -> false)) (stmt_exprs s))) body in
  let inner = List.map fst m.closures @ List.map fst m.method_closures in
  let outers =
    List.concat_map (function
        | IFunc f -> [ (f.body, fun () -> written f.name f.floc_) ]
        | IClass k -> List.map (fun (me : meth) -> (me.mbody, fun () -> k.cname ^ "." ^ written me.mname me.mloc)) k.methods
        | _ -> []) m.items in
  (* what holds each closure, the first in the list: every body is walked once, and not once for each closure *)
  let holders bodies =
    let first : (string, func * int) Hashtbl.t = Hashtbl.create 64 in
    List.iteri (fun i (maker, body) ->
        let expr (x : expr) = match x.e with
          | Closure g when not (match maker with Some m -> m == g | None -> false) ->
            let k = func_key g in
            if not (List.exists (fun (h, _) -> h == g) (Hashtbl.find_all first k)) then Hashtbl.add first k (g, i)
          | _ -> () in
        List.iter (iter_stmt (fun s -> List.iter (iter_expr expr) (stmt_exprs s))) body) bodies;
    fun (c : func) -> Option.map snd (List.find_opt (fun (h, _) -> h == c) (Hashtbl.find_all first (func_key c))) in
  let inner_ = Array.of_list inner and outers_ = Array.of_list outers in
  let holder_inner = holders (List.map (fun (g : func) -> (Some g, g.body)) inner)
  and holder_outer = holders (List.map (fun (body, _) -> (None, body)) outers) in
  let memo = ref [] in
  let rec qual (c : func) =
    let around = lazy (Option.map (fun i -> inner_.(i)) (holder_inner c)) in
    match List.assq_opt c !memo with
    | Some q -> q
    (* (a lambda inside the one that holds its defaults: that one's name) *)
    | None when (match Lazy.force around with Some { fsig = { params = p :: _; _ }; _ } -> String.starts_with ~prefix:lambda_default p.pname | _ -> false) ->
        qual (Option.get (Lazy.force around))
    | None ->
        let parent =
          match Lazy.force around with
          | Some g -> Some (qual g)
          | None -> (
              match holder_outer c with
              | Some i -> Some (snd outers_.(i) ())
              | None -> Option.map (fun (o : func) -> written o.name o.floc_) (List.assq_opt c m.closures)) in
        (* (one made at the module's top, in no function: by its name alone, or a class attribute's of dynamic code by its class) *)
        let of_class () =
          let rec attr_of (s : stmt) = match s.s with
            | Assign (v, _) when holds [ s ] c -> (match Syntax.Made.parts v.vname with Some (k, [ cls; _ ]) when k = Syntax.Made.class_attr -> Some cls | _ -> None)
            | _ -> List.find_map (List.find_map attr_of) (sub_blocks s) in
          List.find_map (function IFunc { name = "$init"; body; _ } -> List.find_map attr_of body | _ -> None) m.items in
        let q = match parent with
          (* (a decorated method's, which a function of the module makes: by its class. Dynamic.decorated_methods) *)
          | Some p when String.starts_with ~prefix:Syntax.Made.of_class p ->
            let n = String.length Syntax.Made.of_class in String.sub p n (String.length p - n) ^ "." ^ own c
          (* (one of a loop's, which a function there makes: as if that were not there. Dynamic.defaults) *)
          | Some _ when (match Lazy.force around with Some g -> String.starts_with ~prefix:Syntax.Made.in_loop g.name | None -> false) ->
            let q = qual (Option.get (Lazy.force around)) and mark = Syntax.Made.in_loop in
            let rec at i = if String.sub q i (String.length mark) = mark then i else at (i - 1) in
            String.sub q 0 (at (String.length q - String.length mark)) ^ own c
          | Some p when String.starts_with ~prefix:Syntax.Made.in_loop p -> own c
          | Some p when p <> "$init" -> p ^ ".<locals>." ^ own c
          | _ -> (match of_class () with Some k -> k ^ "." ^ own c | None -> own c) in
        let q = Syntax.Redefined.written_name q in
        memo := (c, q) :: !memo;
        q in
  List.map (fun c -> (c, qual c)) inner
