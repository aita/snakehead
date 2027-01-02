(* SPDX-License-Identifier: MIT *)
(* The flow of types (Flow): what a place can hold, the places, and the state of a solving. *)

module A = Syntax.Ast

type unit_in = { cname : string; py : string; path : string; display : string; ast : A.module_; imports : (string * (string * string)) list;
                 reachable : string list;
                 deps : string list;  (** the modules it imports, by Python name *)
                 root : bool;  (** the program's main module, which no other imports *)
                 std : bool  (** a standard module: typed code that is not followed. Its functions give what their hints say *) }

(* What a place can hold: a value of a built-in type, an object of a class (its own, not one below it), a
   function, a method of an object or of a class, a class, a container by the place that makes it *)
type atom =
  | Int | Float | Bool | Str | Bytes | Barr   (** bytearray *) | None_ | Range
  | Arr of bool   (** an array.array: of floats, or of ints, which its typecode says for good *)
  | Exc of string   (** an object of a built-in exception, or of a class below it that is not the program's *)
  | Not_impl   (** NotImplemented: what an operator's method gives to say that the other operand's is asked *)
  | Obj of int * int   (** a class and a context: the place that made the object, 0 for whichever *)
  | Cls of int
  | Fn of int | Bound of int * int * int | Bound_cls of int * int
  | Lst of int | Dct of int | St of int | Tup of int * int   (** a tuple with its length *)
  | Tups of int   (** a tuple whose length is not known: tuple(xs), t[i:]. Its items are one place, as a list's *)
  | Iter of int   (** what gives the items of a group one after the other *)
  | Meth of atom * string   (** a method of a list, a dict, a set, a str or a bytes as a value: `put = out.append` *)
  | Std of string * string   (** an object of a standard module's class (io, BufferedReader), or of one below it there: its methods give what their hints say *)

module S = Set.Make (struct type t = atom let compare = compare end)
type v = Top | Of of S.t

let cap = match Option.bind (Sys.getenv_opt "SNAKEHEAD_FLOW_CAP") int_of_string_opt with Some n -> n | None -> 16   (* a set of more is anything *)
let none = Of S.empty
let one a = Of (S.singleton a)
let of_list l = Of (S.of_list l)
(* The members of both, taken as sets alone (union and join, below, are what the solving uses) *)
let union_alone a b = match a, b with
  | Top, _ | _, Top -> Top
  | Of x, Of y -> if S.is_empty y then a else if S.is_empty x then b else let s = S.union x y in if S.cardinal s > cap then Top else Of s
(* What a place whose hint is a type parameter holds of [v]: a bool may be an int there and an int a float; of a container the items may be
   converted so, which its own places do not say *)
let in_param v = match v with
  | Top -> Top
  | Of x when S.exists (function Int | Float | Bool | Str | Bytes | None_ | Obj _ -> false | _ -> true) x -> Top
  | Of x ->
    let more = if S.mem Bool x then [ Int; Float ] else if S.mem Int x then [ Float ] else [] in
    List.fold_left (fun v a -> union_alone v (one a)) v more
let atoms = function Top -> [] | Of s -> S.elements s
let same a b = match a, b with Top, Top -> true | Of x, Of y -> S.equal x y | _ -> false
let empty = function Of s -> S.is_empty s | Top -> false

type key =
  | Var of int * string   (** a function's parameter or local *)
  | Glob of string * string
  | Field of int * int * string   (** a class, a context, a name *)
  | Cattr of int * string
  | Ret of int | Default of int * string
  | Elem of int | Dkey of int | Item of int * int
  | Wild of string   (** what is stored as [.name] into what may be any object *)
  | Shape of int   (** no values: who looked a name up in a class reads it, and is looked at again when the class's bases are found *)
  | Named of int * string   (** of a function's `**kwargs`, the dict of the first number: what calls give under this name *)
  | Rest of int   (** ... and what the program stores in it otherwise, under whatever name *)
  | Names of int   (** no values: who passes the whole dict on, and is looked at again when a call gives another name *)
  | Paired of int * string   (** what a parameter holds in the calls that make this tuple of `*args` *)
  | Foreign of string * string   (** no values: anything, once other code than the module's own body binds the variable *)
  | Parsed of string   (** what the results of argparse hold under the name, in the whole program; "*": anything, as the program does to a parser what is not followed. "=n": what argparse itself puts under the name n into an object of the
                           program's; "=*": anything happens to that object, "=": no values, who reads which names there are *)
  | Ctxs of int | Sites of int   (** no values: who read a field of whichever object of a class, the items of whichever list of a place *)

type place = { mutable v : v; readers : (int, unit) Hashtbl.t }

(* (anything, once a slice is a value in the program) *)
let slices = Wild "<slice>"
(* (what the methods of this name of a comparison give, of whatever class of the program) *)
let compared n = Wild ("<" ^ n ^ ">")
let comparisons = [ "__eq__"; "__ne__"; "__lt__"; "__le__"; "__gt__"; "__ge__" ]
(* (those that only an order asks for: what they are given is followed, as an operator's operand is) *)
let order_methods = [ "__lt__"; "__le__"; "__gt__"; "__ge__" ]

type kind = Plain | Static | Class_method | Getter | Setter
(* A written hint: of built-in types, whose values the compiled program may convert to (an int given as a float),
   so the place holds those beside what comes; one that leaves the value as it is (none, Any, object, a class of the
   program, such a class or None, a Callable); any other, whose place is not followed *)
type ann = Prims of v | As_given | Unknown
  | Of_param   (** a type parameter of the program's, or None: the value, or what the type it stands for makes of a number (in_param) *)
type body = Def of A.funcdef | Lam of A.arguments * A.expr | Module of A.stmt list
type fn = {
  id : int; u : unit_in; loc : A.loc; body : body; name : string;
  parent : int option;   (** the function around it, whose locals it sees *)
  cls : int option; kind : kind;
  locals : (string, unit) Hashtbl.t;
  gen : bool;   (** a generator or a coroutine *)
  is_async : bool;   (** what a call of it gives is not followed *)
  ext : bool;   (** written in C++ (@cpp): its body says nothing, its hints all *)
  ret_ann : ann; anns : (string * ann) list;   (** what the written hints of its result and parameters say *)
  mutable reached : bool; mutable queued : bool; mutable opened : bool;
  mutable result_leaves : bool;   (** what is not followed calls it: its result goes there *)
  mutable as_value : bool;   (** it is in some place's set: more than its own name calls it *)
  ictx : int;   (** the context it is looked at for: a method for the objects of one making place. 0: for any *)
  orig : int;   (** the function it is a copy of, for a context; itself *)
  fsplit : bool;   (** looked at once for each place that calls it: it makes objects that are kept apart *)
}

type cls = {
  cid : int; cu : unit_in; cdef : A.classdef; cloc : A.loc; top : bool;
  mutable bases : int list; mutable outside : bool;   (** a base that is no class of the program, but object *)
  mutable excs : string list;   (** the built-in exceptions among its bases and theirs *)
  mutable raised_ : bool;   (** an opaque class that may be an exception *)
  mutable opaque : bool;   (** made or looked up in a way that is not followed *)
  mutable mro : int list;
  methods : (string, int) Hashtbl.t;   (** a name of its body, each def of it *)
  setters : (string, int) Hashtbl.t;
  binds : (string, unit) Hashtbl.t;   (** the names its body assigns *)
  mutable made : bool; mutable any_makes : bool;
  mutable below_list : bool;   (** list is its base, or that of one: an object of it is a list, whose items are one place for the class *)
  mutable tuple_of : string list option;   (** the fields of a NamedTuple, or of one among its bases: an object is a tuple, whose items are one place each for the class *)
  mutable enum : bool;   (** an Enum: the names its body assigns are its members, objects of it *)
  mutable action : bool;   (** argparse.Action is its base, or that of one: what argparse does with its objects is followed (acts) *)
  split : bool;   (** its objects are kept apart by the place that makes them *)
  mutable above_std : string list;   (** the standard modules, by Python name, that a class above it is of; "*" where that is not known *)
}

(* What a standard module does with the objects it is given: the attributes that its code names, and whether it reads and stores others
   by names that it computes *)
type uses = { reads : (string, unit) Hashtbl.t; stores : (string, unit) Hashtbl.t; reads_any : bool; stores_any : bool;
              holds : bool   (** it keeps what it is given in variables of a module's *) }
(* What went somewhere, for what may be reached from there (reach_of): the values, and whether anything is among them *)
type gone = { mutable what : S.t; mutable any : bool }
(* A name that argparse stores (each with what those before it do): as it is; one more than what is there (`count`); a copy of what is there, with more in it (`append`) *)
type dest_kind = Put | One_more | Longer

(* What the names that an expression computes may be: all of them, or what each begins with *)
type names_known = Texts of string list | Begin of string list

type state = {
  units : (string, unit_in) Hashtbl.t;   (** by Python name *)
  by_cname : (string, unit_in) Hashtbl.t;
  tops : (string, (string, unit) Hashtbl.t) Hashtbl.t;   (** the names a module's top binds, by C++ name *)
  places : (key, place) Hashtbl.t;
  mutable fns : fn array; mutable nfns : int;
  fn_at : (string * A.loc * int, int) Hashtbl.t;
  mutable classes : cls array; mutable ncls : int;
  cls_at : (string * A.loc, int) Hashtbl.t;
  sites : (string * A.loc * int * int, int) Hashtbl.t; mutable nsites : int;
  made_as : (int, string) Hashtbl.t;   (** a dict or a list that is an object of collections: its class (Counter ...), by the place itself *)
  site_orig : (int, int) Hashtbl.t; site_insts : (int, int) Hashtbl.t;   (** a place of a copy's body: the place itself; and back *)
  ctxs : (int * int, int) Hashtbl.t; ctx_site : (int, int) Hashtbl.t;   (** a context: a making place, and that of the object or call around it *)
  cls_ctxs : (int, int) Hashtbl.t; per_cls : (int, int) Hashtbl.t;
  insts : (int * int, int) Hashtbl.t;
  makes : (int * int, unit) Hashtbl.t;   (** a function, a class that a call in it makes an object of *)
  mutable limit : int;   (** the runs of a body after which the contexts are given up *)
  targets : (string * A.loc, key) Hashtbl.t;   (** the local that a for or a tuple of targets binds, by the place of its name there *)
  values : (string * A.loc, v) Hashtbl.t;   (** what the expression at a place of a module gives, in any function's copy (only with [convert]) *)
  receivers : (string * A.loc, v) Hashtbl.t;   (** what the object of an attribute or of a method call is, by the module and the object's place *)
  todo : int Queue.t;
  wild_read : (string, unit) Hashtbl.t; wild_stored : (string, unit) Hashtbl.t;
  leaky : (key, unit) Hashtbl.t;   (** places whose values the runtime may call of itself: a class's attribute of a special name *)
  first_bound : (string * string, int) Hashtbl.t;   (** the line of a module's first statement that surely binds a name of its top *)
  left : (int, unit) Hashtbl.t;   (** the classes of which an object has gone where it is not followed *)
  lib_reads : (string, unit) Hashtbl.t; lib_stores : (string, unit) Hashtbl.t;   (** the attributes that the standard modules' code names, of what may be an object given to it *)
  mutable deep_copies : bool;   (** copy.deepcopy is called *)
  mutable replaces : bool;   (** copy.replace is called, or may be *)
  mutable copied : bool;   (** a function of copy is given something of the program's: it reads and stores every field of what it copies *)
  copies_plainly : bool;   (** no class of the program says how it is copied: copy.copy and copy.deepcopy give what they are given *)
  mixed : (int, unit) Hashtbl.t;   (** the classes of which an object is in a place that holds anything, and none is known to have left *)
  mutable strangers : bool;   (** a comparison or __contains__ of the program's runs: it holds, as anything, objects that have not left *)
  strange : (int, unit) Hashtbl.t;   (** the classes that count as among those *)
  mutable any_types : bool;   (** the class of what may be anything is asked for *)
  mutable any_given : bool;   (** what may be anything goes to code that is not followed *)
  gone_through : (int, unit) Hashtbl.t;   (** the classes whose objects something goes through by __getitem__, with ints *)
  mutable all_index : bool;   (** a text that is not known names what to index (`"{0.x[a]}".format(o)`): it may be any object *)
  mutable any_index : bool;   (** what may be anything is indexed, or gone through: it may be an object of a class among [mixed] *)
  mutable any_called : bool;   (** a value that may be anything was called: it may be such a class *)
  spread : (int, string list) Hashtbl.t;   (** the dicts of `**kwargs`, each with the names that calls give *)
  replaced : (key, unit) Hashtbl.t;   (** the names of standard modules that the program's own code gives a value *)
  deleted : (string, unit) Hashtbl.t;   (** the attributes that a del may take from a class *)
  by_name : (string, unit) Hashtbl.t;   (** the attributes that getattr, setattr, hasattr or delattr name by a constant *)
  any_dict : (int, unit) Hashtbl.t;   (** the classes of whose objects a dict of the attributes is asked for (vars(o), o.__dict__): what is stored there, and read *)
  (* What is done by computed names to an object that may be anything, but for its class: of that name, or below it (surely). "": any class *)
  mutable only_reads : (string * string) list;   (** ... and what the names begin with *)
  mutable only_stores : (string * string) list;
  mutable only_dicts : string list;
  globals_out : (string, unit) Hashtbl.t;   (** the modules, by C++ name, whose globals() the program asks for *)
  class_names : (string * string, unit) Hashtbl.t;   (** the classes of the modules' tops: a module's C++ name, the class's *)
  named : (string, key) Hashtbl.t;   (** a field's or class attribute's places, by its name *)
  methods_named : (string, int) Hashtbl.t;
  sides : (string * A.loc, bool) Hashtbl.t;   (** the first statements of the sides of an `if` that some copy of a function has settled (settled): whether one comes there *)
  positioned : (int, unit) Hashtbl.t;   (** the lists whose items are known by their places too, `[x, y, name]` and list() of a tuple, by the place itself (at_place) *)
  tags : (int * int, string option list) Hashtbl.t;   (** the texts that are written at a place of a tuple's displays, `("line", x, y)`; None: something else is (tagged) *)
  rests : (int, int * (string * int) list) Hashtbl.t;   (** what `f, *args = t` leaves for args, of each tuple t may be: that tuple, and the names beside with their items *)
  lone_given : (key, v) Hashtbl.t;   (** what the assignments give whose values are not in the name's place yet (lone) *)
  uses : (string, uses) Hashtbl.t;   (** of each standard module, by Python name *)
  feeders : (string, string list) Hashtbl.t;   (** the standard modules whose objects a standard module may have: its own, those that import it, those that keep what they are given *)
  given : (string, gone) Hashtbl.t;   (** what the program gives a standard module: arguments, attributes, variables *)
  outs : (string, unit) Hashtbl.t;   (** the standard modules of which the program has an object that is not followed *)
  (* Whether what may be anything may be a result of argparse, and a parser of its or an action; the modules that are given a result ("": such an object) *)
  mutable parsed_out : bool; mutable parser_out : bool; parsed_to : (string, unit) Hashtbl.t;
  dests : (string, dest_kind) Hashtbl.t;   (** the names that argparse stores into what parse_args() fills, and how *)
  mutable parse_out : bool;   (** a parser's parse_args is a value that may be anything: what it is called with is not seen *)
  made_bare : bool Lazy.t;   (** the program names __new__, which makes an object without its __init__ *)
  class_stars : (int, string list) Hashtbl.t;   (** the classes that have attributes stored by a name that is computed, and what those names begin with: Cattr (c, "*" ^ prefix) *)
  act_dests : (int, string list) Hashtbl.t;   (** the names that the actions of a class of the program are of (acts) *)
  filled : (int, unit) Hashtbl.t;   (** the classes of the program of which an object is given to parse_args() to be filled. -1: what may be anything *)
  to_any : gone;   (** what the program gives such an object, or puts into it *)
  to_named : (string, gone) Hashtbl.t;   (** ... gives a method of this name, or stores under it *)
  raised : gone;
  put : (key, gone) Hashtbl.t;   (** what the program's own statements put into a container, by its place itself: one that has left holds anything *)
  aliased : (int, unit) Hashtbl.t;   (** the containers that are in a place that holds anything: more may be put into them there *)
  active : (string, unit) Hashtbl.t;   (** the standard modules that some object of the program may come to *)
  lib_of : (int, string list) Hashtbl.t;   (** the standard modules that an object of a class of the program may come to, where it is known which classes' do (reach_of); the sets above and below are of those where it is not *)
  mutable lib_read_any : bool; mutable lib_store_any : bool;   (** ... one that reads, stores attributes by names that it computes *)
  inert : (string * A.loc, unit) Hashtbl.t;   (** arguments that are a built-in or a library's function or class: `type=int` *)
  stars : (int, string list) Hashtbl.t;   (** the classes of whose objects attributes are stored by a name that is computed: what those names begin with. -1: of what may be anything *)
  named_reads : (int, unit) Hashtbl.t;   (** ... are read so *)
  computed_at : (string * int * string, string list * (int, unit) Hashtbl.t * string list ref) Hashtbl.t;   (** where a name of an attribute is computed, and by what: what the names begin with, the classes it is asked of, those that what may be anything else is surely of (only_reads) *)
  mutable catches : bool;   (** a clause gives a name to what it catches *)
  mutable any_reads : string list;   (** what the names begin with by which an attribute of what may be anything is read *)
  mutable cur : int;   (** the function being looked at *)
  mutable steps : int;
}

let st : state option ref = ref None
let s () = Option.get !st

let fn_of id = (s ()).fns.(id)
let cls_of id = (s ()).classes.(id)

type ctx = { f : int; in_cls : int option; comp : (string * key) list;
             narrow : (string * (atom -> bool)) list;   (** what a test lets through of a local, where the tests holds *)
             last : (string * (bool * v Lazy.t)) list;   (** what the statement that bound a name last gave it, up to the next that may; whether only what follows there reads it (lone) *)
             loops : (A.expr * A.expr * A.stmt list) list;   (** the for loops around, the innermost first: their targets, what they go over, their bodies *)
             spreading : bool;   (** among the arguments of a call that is looked at once for each tuple it spreads *)
             beside : (int * int) option   (** a function whose `*args` is spread in the call looked at, and the tuple it is taken as *) }

type name = Place of key | Builtin of string
