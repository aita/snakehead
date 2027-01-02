(* SPDX-License-Identifier: MIT *)
(* The flow of types over the whole program (docs/design/flow-types.md).

   For every place of a program (a parameter, a local, a result, a field by its object's own class, a module
   variable, a class attribute, the elements of a list, dict, set or tuple by the place that makes it) the set
   of what it can hold as the program runs: the least sets that the program's assignments, calls, stores and
   returns allow, found without regard to the order of the definitions. Only what a call reaches is looked at.

   A set is an upper bound, so every way a value can come to a place is followed, or the place is [Top]:
   anything. What goes into a [Top] place, or into code that is not followed, has left: a function among
   it may be called with anything from then on, a container be given anything (leave).

   The sets are written as hints where the type inference would be asked (Infer): the checker stays the
   judge, and a hint that it does not take is left out of the next load (reject). *)
module A = Syntax.Ast
module W = Syntax.Ast_walk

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

(* -- places ------------------------------------------------------------------------------- *)

let new_named : (unit -> unit) ref = ref (fun () -> ())   (* (a name of an attribute that was not known before: what goes by computed names looks again) *)
let place k =
  let s = s () in
  match Hashtbl.find_opt s.places k with
  | Some p -> p
  | None ->
    let p = { v = none; readers = Hashtbl.create 2 } in
    Hashtbl.replace s.places k p;
    (match k with
     | Field (_, _, n) | Cattr (_, n) ->
       let fresh = not (Hashtbl.mem s.named n) in
       Hashtbl.add s.named n k; if fresh || (match k with Field (_, x, _) -> x = 0 | _ -> true) then !new_named ()
     | _ -> ());
    p

let get1 k =
  let p = place k in
  let s = s () in
  if s.cur >= 0 && not (Hashtbl.mem p.readers s.cur) then Hashtbl.replace p.readers s.cur ();
  p.v

(* Contexts. An object of a class that is kept apart has the place that made it, and so have the lists, dicts,
   sets and tuples that a method makes for it. Context 0 of a class, and the place itself of a copy's, stand for
   whichever of them: what is read there is what any of them holds, what is stored there any of them may hold. *)
let whichever k =
  let s = s () in
  match k with
  | Field (c, x, n) when x <> 0 -> Some (Field (c, 0, n))
  | Elem g -> (match Hashtbl.find_opt s.site_orig g with Some o -> Some (Elem o) | None -> None)
  | Dkey g -> (match Hashtbl.find_opt s.site_orig g with Some o -> Some (Dkey o) | None -> None)
  | Item (g, i) -> (match Hashtbl.find_opt s.site_orig g with Some o -> Some (Item (o, i)) | None -> None)
  | _ -> None
let each_of k =
  let s = s () in
  if Hashtbl.length s.ctxs = 0 then None
  else match k with
    | Field (c, 0, n) -> Some (Ctxs c, List.map (fun x -> Field (c, x, n)) (Hashtbl.find_all s.cls_ctxs c))
    | Elem g when not (Hashtbl.mem s.site_orig g) -> Some (Sites g, List.map (fun i -> Elem i) (Hashtbl.find_all s.site_insts g))
    | Dkey g when not (Hashtbl.mem s.site_orig g) -> Some (Sites g, List.map (fun i -> Dkey i) (Hashtbl.find_all s.site_insts g))
    | Item (g, j) when not (Hashtbl.mem s.site_orig g) -> Some (Sites g, List.map (fun i -> Item (i, j)) (Hashtbl.find_all s.site_insts g))
    | _ -> None

let enqueue id =
  let s = s () in
  let f = s.fns.(id) in
  if not f.queued then (f.queued <- true; Queue.add id s.todo)

let () = new_named := (fun () -> match Hashtbl.find_opt (s ()).places (Wild "*") with Some p -> Hashtbl.iter (fun id () -> enqueue id) p.readers | None -> ())

let reach id = let f = fn_of id in if not f.reached && not f.ext then (f.reached <- true; enqueue id)

let params (a : A.arguments) = a.posonlyargs @ a.args
let all_params (a : A.arguments) = params a @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg
let args_of (f : fn) = match f.body with Def d -> d.fargs | Lam (a, _) -> a
                                 | Module _ -> { A.posonlyargs = []; args = []; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] }

let special n = String.length n > 4 && String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n

(* SNAKEHEAD_FLOW_WHY=1: each place that comes to hold anything, as it does, with the function looked at then *)
let why = ref false
let at_line = ref 0
let shown_atom : (atom -> string) ref = ref (fun _ -> "?")
let anything_in = ref false   (* whether an expression inside the one looked at gave anything *)
let told_places : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 16
let key_text = function
  | Var (id, n) -> Printf.sprintf "%s of %s:%d" n (fn_of id).name (fn_of id).loc.line
  | Glob (m, n) -> m ^ "." ^ n
  | Field (c, x, n) -> Printf.sprintf "%s.%s%s" (s ()).classes.(c).cdef.cname n (if x = 0 then "" else Printf.sprintf " (made at %d)" x)
  | Cattr (c, n) -> Printf.sprintf "class %s.%s" (s ()).classes.(c).cdef.cname n
  | Ret id -> Printf.sprintf "result of %s:%d" (fn_of id).name (fn_of id).loc.line
  | Default (id, n) -> Printf.sprintf "default of %s of %s" n (fn_of id).name
  | Elem g -> Printf.sprintf "items of %d" g | Dkey g -> Printf.sprintf "keys of %d" g | Item (g, i) -> Printf.sprintf "item %d of %d" i g
  | Named (g, n) -> Printf.sprintf "%s of the keywords of %d" n g | Rest g -> Printf.sprintf "other keywords of %d" g | Names g -> Printf.sprintf "names of %d" g
  | Paired (g, n) -> Printf.sprintf "%s beside the arguments of %d" n g | Foreign (m, n) -> Printf.sprintf "%s.%s from elsewhere" m n
  | Parsed n -> "argparse's " ^ n
  | Wild n -> "any ." ^ n | Shape c -> Printf.sprintf "shape of %d" c | Ctxs c -> Printf.sprintf "contexts of %d" c | Sites g -> Printf.sprintf "copies of %d" g
let told k =
  let s = s () in
  prerr_endline (Printf.sprintf "flow: anything in %s (at %s)" (key_text k)
                   (if s.cur < 0 then "-" else Printf.sprintf "%s:%d, in %s" (Filename.basename (fn_of s.cur).u.path) !at_line (fn_of s.cur).name))

let touch k = Hashtbl.iter (fun id () -> enqueue id) (place k).readers

(* The members of a set that is over the cap, each as whichever of its kind *)
let rec whole_atom a =
  let st = s () in
  let o g = match Hashtbl.find_opt st.site_orig g with Some o -> o | None -> g in
  match a with
  | Obj (c, _) -> Obj (c, 0) | Bound (c, _, f) -> Bound (c, 0, f)
  | Lst g -> Lst (o g) | Dct g -> Dct (o g) | St g -> St (o g) | Tup (g, n) -> Tup (o g, n) | Tups g -> Tups (o g) | Iter g -> Iter (o g)
  | Meth (a, n) -> Meth (whole_atom a, n)
  | a -> a
let squeeze (x : S.t) = if Hashtbl.length (s ()).ctxs = 0 then x else S.map whole_atom x
(* Whether a value is one of [x], a name's set may have it without its context *)
let among (x : S.t) = let x = S.map whole_atom x in fun a -> S.mem (whole_atom a) x
(* A set of tuples, lists and the like and a few others beside, or of named functions and classes, as the entries of a table are, may have a few more *)
let too_many s =
  let n = S.cardinal s in
  n > cap && (n > 4 * cap || not (S.cardinal (S.filter (function Tup _ | Lst _ | Dct _ | St _ -> false | _ -> true) s) <= 4
                                  || S.for_all (function Fn f -> (match (fn_of f).body with Def _ -> true | _ -> false) | Cls _ -> true | _ -> false) s))
let union a b = match a, b with
  | Top, _ | _, Top -> Top
  | Of x, Of y ->
    if S.is_empty y then a else if S.is_empty x then b
    else let s = S.union x y in
      if not (too_many s) then Of s else let s = squeeze s in if too_many s then Top else Of s

(* The place of a container itself, of a copy's *)
let whole_site g = Option.value (Hashtbl.find_opt (s ()).site_orig g) ~default:g
(* the class of collections that a list's or a dict's place makes: such an object holds and gives its items as they do, and is no hint's list or dict *)
let made_as g = Hashtbl.find_opt (s ()).made_as (whole_site g)

(* Types.proved; SNAKEHEAD_FLOW_CONVERT=0: without it *)
let convert = Sys.getenv_opt "SNAKEHEAD_FLOW_CONVERT" <> Some "0"
(* (what is not known may be None, as any other value: Wider_hints) *)
let may_hold_none = function Of v -> S.mem None_ v | Top -> !Wider_hints.level = All
let site_ : (unit_in -> A.loc -> int -> int) ref = ref (fun _ _ _ -> assert false)

(* The list that an object of a class below list is, for what is done with it as one: of the object's context, if it has one *)
let own_items c x = let k = cls_of c in !site_ k.cu k.cloc x
let as_list = function
  | Obj (c, x) when (cls_of c).below_list && not (cls_of c).opaque -> Lst (own_items c x)
  | Obj (c, _) when (cls_of c).tuple_of <> None && not (cls_of c).opaque -> Tup (own_items c 0, List.length (Option.get (cls_of c).tuple_of))
  | a -> a
(* The fields of a NamedTuple that is followed *)
let named_fields c = let k = cls_of c in if k.opaque then None else k.tuple_of
let is_named = function Obj (c, _) -> named_fields c <> None | _ -> false
let as_tuple a = if is_named a then as_list a else a
let as_tuples = function Top -> Top | Of x when S.exists is_named x -> Of (S.map as_tuple x) | v -> v
let field_at c n = match named_fields c with None -> None | Some fs -> Option.map (fun i -> Item (own_items c 0, i)) (List.find_index (( = ) n) fs)
let as_lists = function Top -> Top | Of x -> Of (S.map as_list x)
let number_methods = [ "bit_length"; "bit_count"; "to_bytes"; "from_bytes"; "as_integer_ratio"; "conjugate"; "is_integer"; "hex"; "fromhex"; "from_number" ]
(* Solving for Hint_conflicts alone (doubted) *)
let doubt = ref false
(* getattr, setattr and hasattr where the program has one as a value: it is called with what may be anything *)
let by_value : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 8
(* The vars(x) and x.__dict__ of the program that nothing is stored into: `sorted(vars(x))`, `vars(x).items()`, `**vars(x)` (note_only_read) *)
let only_read : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 8
(* (what stands for the module that is given what the program has copied by copy.deepcopy: given) *)
let deep_copied = "copy.deepcopy"
let list_names = [ "append"; "extend"; "insert"; "remove"; "pop"; "clear"; "index"; "count"; "sort"; "reverse"; "copy" ]

(* What a computed name begins with; one that is known whole among them is written with a mark at its end (exactly) *)
let exactly n = n ^ "\000"
let whole_name p = let l = String.length p in if l > 0 && p.[l - 1] = '\000' then Some (String.sub p 0 (l - 1)) else None
let begins_with prefix n = match whole_name prefix with Some m -> m = n | None -> String.starts_with ~prefix n
(* Whether a name may begin with both *)
let meet p q = match whole_name p, whole_name q with
  | Some m, _ -> begins_with q m | _, Some m -> begins_with p m
  | None, None -> String.starts_with ~prefix:p q || String.starts_with ~prefix:q p

(* The attributes that argparse.Action's own code gives its objects, and its methods *)
let action_names = [ "option_strings"; "dest"; "nargs"; "const"; "default"; "type"; "choices"; "required"; "help"; "metavar"; "deprecated"; "container";
                     "format_usage"; "_get_kwargs"; "_get_args" ]

(* ... and those that its module's code reads of one *)
let read_of_action n = match Hashtbl.find_opt (s ()).uses "argparse" with Some x -> Hashtbl.mem x.reads n | None -> false

(* What the standard modules do with the objects of the class *)
let libs_of c = let s = s () in List.filter_map (fun m -> Hashtbl.find_opt s.uses m) (Option.value (Hashtbl.find_opt s.lib_of c) ~default:[])
let any_lib c = let s = s () in Hashtbl.mem s.left c || Hashtbl.mem s.strange c
let read_by_lib c n =
  let s = s () in
  (s.lib_read_any || Hashtbl.mem s.lib_reads n) && any_lib c || List.exists (fun (x : uses) -> x.reads_any || Hashtbl.mem x.reads n) (libs_of c)

(* A class in the body of the class [b] has a name of the module's top, `B.n` *)
let nested b n =
  let k = cls_of b in
  let q = k.cdef.cname ^ "." ^ n in
  match Hashtbl.find_opt (s ()).tops k.cu.cname with
  | Some t when Hashtbl.mem t q -> Some (Glob (k.cu.cname, q))
  | _ -> None

(* [add k v]: the place holds [v] too. What comes into a place that holds anything has left. *)
(* ([quiet]: a container is opened, which puts no value of the program's into it) *)
let rec add ?(def = false) ?(quiet = false) ?(by_name = false) ?(placed = false) k v =
  (* (at a place of a list that is not told: at any) *)
  (match k with Elem g when not placed && Hashtbl.mem (s ()).positioned (whole_site g) -> add ~quiet:true (Item (g, -1)) v | _ -> ());
  (match k with
   | Glob (m, _) when (s ()).cur >= 0 && not (fn_of (s ()).cur).u.std && (match Hashtbl.find_opt (s ()).by_cname m with Some u -> u.std | None -> true) ->
     Hashtbl.replace (s ()).replaced k ()
   | _ -> ());
  (match k with
   | Glob (m, n) when (s ()).cur >= 0 && (let f = fn_of (s ()).cur in f.u.cname <> m || (match f.body with Module _ -> false | _ -> true)) -> add ~quiet:true (Foreign (m, n)) Top
   | _ -> ());
  (match k with Elem g when not by_name && Hashtbl.mem (s ()).spread g -> add ~quiet:true (Rest g) v | _ -> ());
  (match k with
   | Field (c, _, n) when not quiet ->
     let s = s () and k = Field (c, 0, n) in
     note_gone (match Hashtbl.find_opt s.put k with Some g -> g | None -> let g = { what = S.empty; any = false } in Hashtbl.replace s.put k g; g) v
   | (Elem g | Dkey g | Item (g, _)) when not quiet ->
     let s = s () in
     let o = whole_site g in
     let k = match k with Elem _ -> Elem o | Dkey _ -> Dkey o | Item (_, i) -> Item (o, i) | k -> k in
     note_gone (match Hashtbl.find_opt s.put k with Some g -> g | None -> let g = { what = S.empty; any = false } in Hashtbl.replace s.put k g; g) v
   | _ -> ());
  let p = place k in
  if not def then List.iter (function Fn f | Bound (_, _, f) | Bound_cls (_, f) -> (fn_of f).as_value <- true | _ -> ()) (atoms v);
  let old = p.v in
  let v = match k with
    | (Field (_, _, n) | Cattr (_, n)) when Hashtbl.mem (s ()).wild_read n -> leave v; v
    | Field (c, _, _) when Hashtbl.mem (s ()).any_dict c -> leave v; v
    | Field (c, _, n) when read_by_lib c n -> leave v; v
    | Field (c, _, n) when (cls_of c).action && read_of_action n -> leave v; v
    | Field (c, _, n) when asked_by_any () && read_so c n && in_any c -> mix v; v
    | Cattr _ when Hashtbl.mem (s ()).leaky k -> leave v; v
    | Glob (m, _) when Hashtbl.length (s ()).globals_out > 0 && Hashtbl.mem (s ()).globals_out m -> leave v; v
    | Elem g when Hashtbl.mem (s ()).leaky (Elem (Option.value (Hashtbl.find_opt (s ()).site_orig g) ~default:g)) -> leave v; v
    | (Elem g | Dkey g | Item (g, _)) when Hashtbl.mem (s ()).leaky (Sites (whole_site g)) -> if not quiet then (if not (plain v) then given_any (); leave v); v
    | _ -> v in
  (* (what whichever of them holds as anything, each holds as anything) *)
  let v = match whichever k with Some w when (place w).v = Top -> mix v; Top | _ -> v in
  let now = union old v in
  if not (same now old) then begin
    p.v <- now;
    if now = Top && !why then begin
      told k;
      match old, v with
      | Of x, Of y -> prerr_endline ("flow: too many there: " ^ String.concat "," (List.map (function Tup (g, n) -> Printf.sprintf "tuple of %d at %d" n g | a -> !shown_atom a) (S.elements (S.union x y))))
      | _ -> ()
    end;
    if now = Top then begin
      mix old; mix v;
      (match whichever k with Some w -> add ~quiet:true w Top | None -> ());
      (match each_of k with Some (_, ks) -> List.iter (fun i -> add ~quiet:true i Top) ks | None -> ())
    end;
    Hashtbl.iter (fun id () -> enqueue id) p.readers
  end
  else if now = Top then mix v

(* A list as a record, `t = [x, y, name]` and later `t[0]`: its items by their places, beside all of them together. Item (g, i) is what the
   display gave the place [i] and what `t[i] = v` stores there with a constant; Item (g, -1) what came by any other way, at whatever
   place. What moves items to other places (`del t[i]`, `insert`, `sort`, `t * 2`) ends that for good: Item (g, -2) holds something then *)
and put_at g i v =
  let s = s () in
  let o = whole_site g in
  if not (Hashtbl.mem s.positioned o) then begin
    if not (empty (place (Elem g)).v && empty (place (Elem o)).v) then moved g;
    Hashtbl.replace s.positioned o ()
  end;
  add ~quiet:true (Item (g, i)) v;
  add ~placed:true (Elem g) v
and moved g = add ~quiet:true (Item (whole_site g, -2)) (one Int)
and at_place g i =
  if Hashtbl.mem (s ()).positioned (whole_site g) && empty (get (Item (whole_site g, -2))) then join (get (Item (g, i))) (get (Item (g, -1)))
  else get (Elem g)
(* The items of the list at other places than they had: a list of its own *)
and moved_items v = List.iter (function Lst g when Hashtbl.mem (s ()).positioned (whole_site g) -> moved g | _ -> ()) (atoms v)

and get k =
  let v = get1 k in
  match whichever k with
  | Some w -> join v (get1 w)
  | None -> (match each_of k with
      | Some (n, ks) -> ignore (get1 n); List.fold_left (fun a i -> join a (get1 i)) v ks
      | None -> v)

(* What may be either: where that is anything, the members that are known are among it, and have left *)
and join a b =
  let r = union a b in
  if r = Top then (mix a; mix b);
  r
and joins l = List.fold_left join none l

(* A parameter takes a value: what its hint makes of it *)
and give id n v =
  match List.assoc_opt n (fn_of id).anns with
  | None | Some As_given -> add (Var (id, n)) v
  | Some (Prims p) -> add (Var (id, n)) (join p v)
  | Some Of_param -> let held = in_param v in if held = Top then leave v; add (Var (id, n)) held
  | Some Unknown -> leave v; add (Var (id, n)) Top

(* A value that goes where it is not followed: what may be done with it there is taken as done *)
and leave v = List.iter leave_atom (atoms v)

(* Whether an object of the class may be in a place that holds anything *)
and in_any c =
  let s = s () in
  let k = cls_of c in
  k.opaque || k.any_makes || Hashtbl.mem s.left c || Hashtbl.mem s.mixed c || Hashtbl.mem s.strange c
and begins_so n prefixes = List.exists (fun prefix -> begins_with prefix n) prefixes
(* What is done by a computed name to what is surely of a class is done to [c]: where [only] is that class, or one above [c] *)
and is_only c only = only = "" || (let own = Syntax.Nested.own_name (cls_of c).cdef.cname in only = own || Dynamic.derives own only)
and asked_by_any () = (s ()).any_reads <> [] || (s ()).only_reads <> []
and read_so c n = begins_so n (s ()).any_reads || List.exists (fun (only, p) -> begins_with p n && is_only c only) (s ()).only_reads

(* An object of the NamedTuple [c] may be made of anything, in code that is not followed or by a _replace() or _make() that is not seen *)
and named_open c =
  Option.iter (fun fs -> List.iteri (fun i _ -> add ~quiet:true (Item (own_items c 0, i)) Top) fs) (named_fields c)
(* An object of the class [c] may be anything's now: what the program does with such by names that it computes *)
and read_computed c =
  let s = s () in
  if asked_by_any () && not (cls_of c).opaque then begin
    if named_fields c <> None then (named_open c; items_leave (own_items c 0));
    let read_so = read_so c in
    Hashtbl.iter (fun (k : key) (p : place) -> match k with Field (d, _, n) when d = c && read_so n -> mix p.v | _ -> ()) (Hashtbl.copy s.places);
    List.iter (fun b ->
        let k = cls_of b in
        Hashtbl.iter (fun n m -> if read_so n then begin
            let f = fn_of m in
            if f.kind <> Static then give m (self_name f) (one (match f.kind with Class_method -> Cls c | _ -> Obj (c, 0)));
            open_fn ~self:false m end) k.methods;
        Hashtbl.iter (fun n () -> if read_so n then (mix (place (Cattr (b, n))).v; Option.iter (fun k -> mix (get k)) (nested b n))) k.binds) (cls_of c).mro
  end;
  List.iter (fun (only, p) -> if is_only c only then begin
      star c p Top;
      List.iter (fun b -> Hashtbl.iter (fun n m -> if begins_with p n then open_fn ~self:true m) (cls_of b).setters) (cls_of c).mro end) s.only_stores;
  if List.exists (is_only c) s.only_dicts then begin
    dict_read c;
    (* (the class itself, whose dict nothing is stored into) *)
    if (cls_of c).any_makes && List.mem "" s.only_dicts then
      Hashtbl.iter (fun n () ->
          dict_shows c n) (cls_of c).binds
  end
and dict_shows c n =
  let s = s () in
  let key = Cattr (c, n) in
  if not (Hashtbl.mem s.leaky key) then (Hashtbl.replace s.leaky key (); leave (place key).v);
  Option.iter (fun k -> leave (get k)) (nested c n)

(* A dict of the attributes of the objects of [c] is asked for *)
and dict_read c =
  let s = s () in
  if not (Hashtbl.mem s.any_dict c) then begin
    Hashtbl.replace s.any_dict c ();
    List.iter leave (Hashtbl.fold (fun k (p : place) acc -> match k with Field (d, _, _) when d = c -> p.v :: acc | _ -> acc) s.places []);
    star c "" Top
  end
and all_computed () =
  for c = 0 to (s ()).ncls - 1 do if in_any c then read_computed c done
(* A value in a place that holds anything, among the code that is followed. What that code does with an object of the program
   there is taken as done by the names it uses (wild_read and the like); it is as one that has left only where what may be
   anything goes on to code that is not followed *)
and mix v = List.iter (function
    | (Lst g | St g | Dct g | Tup (g, _) | Tups g) as a -> Hashtbl.replace (s ()).aliased (whole_site g) (); if (s ()).any_given then leave_atom a else opened_items a
    | Obj (c, _) as a ->
      let s = s () in
      if (cls_of c).below_list then opened_items (as_list a)
      (* (nothing is put into a tuple; what it holds may be reached from there) *)
      else if is_named a then items_leave (own_items c 0);
      if s.any_given then leave_atom a
      else if not (Hashtbl.mem s.left c || Hashtbl.mem s.mixed c) then (Hashtbl.replace s.mixed c (); read_computed c; if s.any_called then made_by_any c; if s.any_index then operated ~items_alone:true c)
    | a -> leave_atom a) (atoms v)
and leave_atom = function
  | Fn f -> open_fn ~self:true f
  | Bound (c, x, f) -> let f = inst f x in give f (self_name (fn_of f)) (one (Obj (c, x))); open_fn ~self:false f
  | Bound_cls (c, f) -> give f (self_name (fn_of f)) (one (Cls c)); open_fn ~self:false f
  | Cls c -> open_cls c
  | (Lst g | St g | Dct g | Tup (g, _) | Tups g) as a -> items_leave g; opened_items a
  (* (it can only be asked for the next: what it gives leaves, nothing is put in) *)
  | Iter g ->
    let s = s () in
    let g = Option.value (Hashtbl.find_opt s.site_orig g) ~default:g in
    if not (Hashtbl.mem s.leaky (Elem g)) then begin
      Hashtbl.replace s.leaky (Elem g) ();
      List.iter (fun g -> leave (place (Elem g)).v) (g :: Hashtbl.find_all s.site_insts g)
    end
  | Obj (c, _) ->
    let s = s () in
    if !why && not (Hashtbl.mem s.left c) then
      prerr_endline (Printf.sprintf "flow: an object of %s has left (at %s)" (cls_of c).cdef.cname
                       (if s.cur < 0 then "-" else Printf.sprintf "%s:%d, in %s" (Filename.basename (fn_of s.cur).u.path) !at_line (fn_of s.cur).name));
    if not (Hashtbl.mem s.left c) then (Hashtbl.replace s.left c (); if (cls_of c).below_list then leave_atom (as_list (Obj (c, 0))) else if named_fields c <> None then items_leave (own_items c 0); lib_uses c; read_computed c; operated c; if s.any_called then made_by_any c)
  | Std ("argparse", "Namespace") -> (s ()).parsed_out <- true
  | Std (m, _) -> put_out m
  | Meth (a, _) -> (match a with Std ("argparse", _) -> parse_goes () | _ -> ()); leave_atom a
  | Int | Float | Bool | Str | Bytes | Barr | Arr _ | None_ | Range | Exc _ | Not_impl -> ()

(* A parser's parse_args is where it is not followed: what it is called with may be anything, and is filled *)
and parse_goes () =
  let s = s () in
  if not s.parse_out then begin s.parse_out <- true; touch (Parsed "=out") end

(* The program has an object of the standard module [m] that is not followed: what it does with one that may be anything may give it to that module *)
and put_out m =
  let s = s () in
  if m = "argparse" then s.parser_out <- true;
  if not (Hashtbl.mem s.outs m) then begin
    Hashtbl.replace s.outs m ();
    if !why then prerr_endline (Printf.sprintf "flow: an object of %s may be anything (at %s)" m (if s.cur < 0 then "-" else Printf.sprintf "%s:%d" (Filename.basename (fn_of s.cur).u.path) !at_line))
  end
and note_gone (g : gone) v = match v with
  | Top -> g.any <- true
  | Of x -> S.iter (fun a -> match a with
      | Int | Float | Bool | Str | Bytes | Barr | Arr _ | None_ | Range | Not_impl | Exc _ | Std _ -> ()
      | a -> g.what <- S.add (whole_atom a) g.what) x
and given_to m v =
  let s = s () in
  parsed_goes m v;
  note_gone (match Hashtbl.find_opt s.given m with Some g -> g | None -> let g = { what = S.empty; any = false } in Hashtbl.replace s.given m g; g) v
and to_any v = parsed_goes "" v; note_gone (s ()).to_any v
and to_named n v =
  let s = s () in
  parsed_goes "" v;
  note_gone (match Hashtbl.find_opt s.to_named n with Some g -> g | None -> let g = { what = S.empty; any = false } in Hashtbl.replace s.to_named n g; g) v
and parsed_goes m v = match v with
  | Of x when S.mem (Std ("argparse", "Namespace")) x -> Hashtbl.replace (s ()).parsed_to m ()
  | _ -> ()

(* What is done to a container may put anything into it *)
and opened_items = function
  | Lst g | St g | Tups g -> add ~quiet:true (Elem g) Top
  | Dct g -> add ~quiet:true (Dkey g) Top; add ~quiet:true (Elem g) Top
  | Tup (g, n) -> for i = 0 to n - 1 do add ~quiet:true (Item (g, i)) Top done
  | _ -> ()

(* A value that leads to nothing but itself: a number, a str and the like, a container of those. (One that has left was judged then, and
   what comes into it is as it comes: add) *)
and plain ?(depth = 0) = function
  | Top -> false
  | Of x -> S.for_all (function
      | Int | Float | Bool | Str | Bytes | Barr | Arr _ | None_ | Range | Not_impl -> true
      | Lst g | St g | Dct g | Tup (g, _) | Tups g when Hashtbl.mem (s ()).leaky (Sites (whole_site g)) -> true
      | Lst g | St g | Tups g -> depth < 3 && plain ~depth:(depth + 1) (get (Elem g))
      | Dct g -> depth < 3 && plain ~depth:(depth + 1) (get (Dkey g)) && plain ~depth:(depth + 1) (get (Elem g))
      | Tup (g, n) -> depth < 3 && List.for_all (fun i -> plain ~depth:(depth + 1) (get (Item (g, i)))) (List.init n Fun.id)
      | _ -> false) x

(* The container goes to code that is not followed, and what it holds with it: what it holds now, in whichever copy, and what comes
   into it later (add) *)
and items_leave g =
  let s = s () in
  let o = whole_site g in
  if not (Hashtbl.mem s.leaky (Sites o)) then begin
    Hashtbl.replace s.leaky (Sites o) ();
    let all = o :: Hashtbl.find_all s.site_insts o in
    let held k = match Hashtbl.find_opt s.places k with
      | Some p -> if not (plain p.v) then given_any (); leave p.v
      | None -> () in
    List.iter (fun g ->
        held (Elem g); held (Dkey g);
        let rec from i = if Hashtbl.mem s.places (Item (g, i)) then (held (Item (g, i)); from (i + 1)) in
        from 0) all
  end

(* copy.replace() is called, or may be: it makes an object of a NamedTuple of anything *)
and any_replaced () =
  let s = s () in
  if not s.replaces then (s.replaces <- true; for c = 0 to s.ncls - 1 do named_open c done)

(* A function that anything may call: its parameters hold anything ([self]: the first too) *)
and open_fn ~self id =
  let f = fn_of id in
  (* (one of a standard module, or in C++: its body is not looked at, and what it is given has left) *)
  if f.ext then begin
    f.opened <- true;
    if f.u.std && f.u.py = "copy" then ((s ()).copied <- true; if f.name = "deepcopy" then ((s ()).deep_copies <- true; given_to deep_copied Top); if f.name = "replace" then any_replaced ())
  end
  else if not f.opened || self then begin
    let first = not f.opened in
    f.opened <- true;
    let ps = all_params (args_of f) in
    let ps = if self || f.cls = None || f.kind = Static then ps else (match ps with _ :: r -> r | [] -> []) in
    if !why && first && not f.u.std then
      prerr_endline (Printf.sprintf "flow: called by anything: %s:%d %s (at %s)" f.u.path f.loc.line f.name
                       (if (s ()).cur < 0 then "-" else Printf.sprintf "%s:%d" (Filename.basename (fn_of (s ()).cur).u.path) !at_line));
    if first || self then List.iter (fun (x : A.arg) -> give id x.name Top) ps;
    if first then enqueue id;   (* (its result goes to what calls it) *)
    reach id
  end

(* A class that anything may make an object of, or derive a class from that is not followed: every method of
   its order may run, for any object *)
and open_cls c =
  let k = cls_of c in
  if not k.any_makes then (k.any_makes <- true; read_computed c);
  named_open c;
  if not k.opaque then begin
    made c;
    List.iter (fun b -> Hashtbl.iter (fun _ m -> open_fn ~self:true m) (cls_of b).methods;
                Hashtbl.iter (fun _ m -> open_fn ~self:true m) (cls_of b).setters) k.mro
  end

(* An object of the class [c] may be a standard module's to use: that module's code calls the methods and reads and
   stores the attributes that it names (a Handler's filter(record), a file's seek(0)) *)
and operated ?(items_alone = false) c =
  let k = cls_of c in
  if not k.opaque then
    List.iter (fun b -> Hashtbl.iter (fun n m ->
        if (List.mem n item_methods || not items_alone && (n = "__call__" || List.mem n (Lazy.force operator_methods) || List.mem n order_methods || n = "__iter__" || n = "__next__")) && (fn_of m).kind = Plain then (give m (self_name (fn_of m)) (one (Obj (c, 0))); open_fn ~self:false m))
        (cls_of b).methods) k.mro

(* What may be anything is indexed: it may be an object that is in such a place and has not left *)
and any_indexed () =
  let s = s () in
  if not s.any_index then begin
    s.any_index <- true;
    Hashtbl.iter (fun c () -> operated ~items_alone:true c) (Hashtbl.copy s.mixed)
  end

(* What [v] may be is indexed by code that is not followed, with anything (`"%(key)s" % v`) *)
and indexed_by_any v = match v with
  | Top -> any_indexed ()
  | Of s -> S.iter (function Obj (c, _) -> operated ~items_alone:true c | _ -> ()) s

(* Any object of the program's may be indexed so, whatever leads to it *)
and all_indexed () =
  let s = s () in
  if not s.all_index then begin
    s.all_index <- true;
    for c = 0 to s.ncls - 1 do if s.classes.(c).made then operated ~items_alone:true c done
  end

(* Something that may lead to anything is given to code that is not followed (goes): the objects that are in a place that holds
   anything have left. Where the program's own comparisons run, whose other operand is
   anything, that may be an object that has not left: then every object counts as one that has *)
and given_any () =
  let s = s () in
  if not s.any_given then begin
    s.any_given <- true;
    if !why then prerr_endline (Printf.sprintf "flow: what may be anything goes where it is not followed (at %s)"
                                  (if s.cur < 0 then "-" else Printf.sprintf "%s:%d" (Filename.basename (fn_of s.cur).u.path) !at_line));
    Hashtbl.iter (fun c () -> leave_atom (Obj (c, 0))) (Hashtbl.copy s.mixed);
    strangers_leave ()
  end
and types_asked () =
  let s = s () in
  if not s.any_types then (s.any_types <- true; strangers_leave ())
and strangers_leave () =
  let s = s () in
  (* (its class is called only by what asks for the class) *)
  if s.strangers && (s.any_given || s.any_types) then
    for c = 0 to s.ncls - 1 do
      if s.classes.(c).made then begin
        if s.any_types then leave_atom (Obj (c, 0))
        else if not (Hashtbl.mem s.strange c || Hashtbl.mem s.left c) then (Hashtbl.replace s.strange c (); lib_uses c; read_computed c; operated c)
      end
    done

and lib_uses c =
  let s = s () in
  let k = cls_of c in
  let action = k.action in
  let libs = libs_of c and anywhere = any_lib c in
  let reads n = read_by_lib c n || action && read_of_action n in
  let store_any = anywhere && s.lib_store_any || List.exists (fun (x : uses) -> x.stores_any) libs in
  let stores = (if anywhere then [ s.lib_stores ] else []) @ List.map (fun (x : uses) -> x.stores) libs in
  if not k.opaque && (action || libs <> [] || s.lib_read_any || s.lib_store_any || Hashtbl.length s.lib_reads > 0) then
    List.iter (fun b ->
        let k = cls_of b in
        let run n m = let f = fn_of m in
          if f.kind <> Static then give m (self_name f) (one (match f.kind with Class_method -> Cls c | _ -> Obj (c, 0)));
          ignore n; open_fn ~self:false m in
        Hashtbl.iter (fun n m -> if reads n then run n m) k.methods;
        Hashtbl.iter (fun n m -> if store_any || List.exists (fun t -> Hashtbl.mem t n) stores then run n m) k.setters;
        Hashtbl.iter (fun n () ->
            let key = Cattr (b, n) in
            if reads n && not (Hashtbl.mem s.leaky key) then (Hashtbl.replace s.leaky key (); leave (place key).v)) k.binds;
        if b = c then begin
          (* (what argparse gives an action is anything as it is: not_followed) *)
          List.iter (Hashtbl.iter (fun n () -> if not (k.action && List.mem n action_names) then add ~quiet:true (Field (c, 0, n)) Top)) stores;
          Hashtbl.iter (fun key (p : place) -> match key with Field (d, _, n) when d = c && reads n -> leave p.v | _ -> ()) (Hashtbl.copy s.places);
          if store_any then star ~quiet:true c "" Top
        end) k.mro

(* A class whose object is not followed any more, in a program that calls what may be anything: that may be the
   object, or its class, called to make another *)
and made_by_any c =
  let k = cls_of c in
  named_open c;
  if not k.opaque then
    List.iter (fun b -> List.iter (fun m -> give m (self_name (fn_of m)) (one (Obj (c, 0))); open_fn ~self:false m)
                  (Hashtbl.find_all (cls_of b).methods "__init__" @ List.filter (fun m -> (fn_of m).kind = Plain) (Hashtbl.find_all (cls_of b).methods "__call__"))) k.mro

(* Of the objects of the class [c] attributes are stored by names that are computed, each of which begins with [prefix]: a field of any such name holds [v] too *)
and star ?(quiet = false) c prefix v =
  let s = s () in
  let known = Option.value (Hashtbl.find_opt s.stars c) ~default:[] in
  let key p = if c < 0 then Wild ("*" ^ p) else Field (c, 0, "*" ^ p) in
  if not (List.mem prefix known) then (Hashtbl.replace s.stars c (prefix :: known); Hashtbl.iter (fun id () -> enqueue id) (place (key "*")).readers);
  add ~quiet (key prefix) v
(* ... what such a store may have put there under the name [n] *)
and named_later c n =
  let s = s () in
  let of_ c key = match ignore (get1 (key "*")); Hashtbl.find_opt s.stars c with
    | Some prefixes -> joins (List.filter_map (fun p -> if begins_with p n then Some (get (key p)) else None) prefixes)
    | None -> none in
  join (of_ c (fun p -> Field (c, 0, "*" ^ p)))
    (match of_ (-1) (fun p -> Wild ("*" ^ p)) with Of x when S.is_empty x -> none | v -> if List.exists in_any (cls_of c).mro || in_any c then v else none)

(* setattr(C, n, v): an attribute of the class, which its objects have too, and the classes below it *)
and class_star c prefix v =
  let s = s () in
  let known = Option.value (Hashtbl.find_opt s.class_stars c) ~default:[] in
  if not (List.mem prefix known) then (Hashtbl.replace s.class_stars c (prefix :: known); touch (Cattr (c, "*")));
  add (Cattr (c, "*" ^ prefix)) v;
  (* (what reads the name of what may be anything has it) *)
  leave v
and class_later c n =
  let s = s () in
  joins (List.concat_map (fun b ->
      ignore (get1 (Cattr (b, "*")));
      List.filter_map (fun p -> if begins_with p n then Some (get (Cattr (b, "*" ^ p))) else None) (Option.value (Hashtbl.find_opt s.class_stars b) ~default:[])) (cls_of c).mro)

and self_name (f : fn) = match params (args_of f) with x :: _ -> x.name | [] -> ""

(* The copy of a class's method for the objects of one context *)
and inst m x =
  let f = fn_of m in
  if x = 0 || f.cls = None || f.ictx <> 0 || f.orig <> m then m
  else begin
    let s = s () in
    match Hashtbl.find_opt s.insts (m, x) with
    | Some i -> i
    | None ->
      let id = s.nfns in
      let g = { f with id; ictx = x; reached = false; queued = false; opened = false; result_leaves = false; as_value = false } in
      if id >= Array.length s.fns then s.fns <- Array.append s.fns (Array.make (max 64 id) g);
      s.fns.(id) <- g; s.nfns <- id + 1;
      Hashtbl.replace s.insts (m, x) id;
      id
  end

(* ... and those of an index *)
and item_methods = [ "__getitem__"; "__setitem__" ]
and operator_methods = lazy (List.concat_map (fun n -> [ "__" ^ n ^ "__"; "__r" ^ n ^ "__"; "__i" ^ n ^ "__" ])
                               [ "add"; "sub"; "mul"; "matmul"; "truediv"; "mod"; "pow"; "lshift"; "rshift"; "or"; "xor"; "and"; "floordiv" ])

(* The first object of a class is made: the methods that the runtime calls of itself may run, with anything *)
and made ?(again = false) c =
  let k = cls_of c in
  if again || not k.made then begin
    k.made <- true;
    if k.excs <> [] then touch (Shape (-1));
    List.iter (fun b ->
        Hashtbl.iter (fun n m ->
            (* (an operator's own is called where an operator is, with what is there: binop) *)
            if List.mem n (Lazy.force operator_methods) then ()
            (* (an order's where a comparison is, or what sorts: compare_, ordered) *)
            else if List.mem n order_methods && (fn_of m).kind = Plain && not k.outside then ()
            (* (an index's is called where an index is: eval, assign; and with ints by what goes through the object: items, walked) *)
            else if List.mem n item_methods && (fn_of m).kind = Plain && not k.outside && not (s ()).all_index then ()
            (* (one of a call where the object is called: call_value, or anything that may be the object: made_by_any, operated) *)
            else if n = "__call__" && (fn_of m).kind = Plain && not k.outside then ()
            (* (what they give goes to what iterates: items) *)
            else if (n = "__iter__" || n = "__next__") && (fn_of m).kind = Plain && List.length (params (args_of (fn_of m))) = 1 then (give m (self_name (fn_of m)) (one (Obj (c, 0))); reach m)
            else if (special n && n <> "__init__") || List.mem n Unreached.called_by_runtime then begin
              let f = fn_of m in
              if f.kind <> Static then give m (self_name f) (one (Obj (c, 0)));
              (* (run() of a thread, keys() of what dict() is given and the like are called without arguments) *)
              if List.mem n [ "run"; "keys"; "flush"; "close"; "fileno"; "mro" ] then (reach m; f.result_leaves <- true; enqueue m)
              else begin
                open_fn ~self:false m;
                if not (s ()).strangers && List.mem n ("__contains__" :: comparisons) then ((s ()).strangers <- true; strangers_leave ())
              end
            end) (cls_of b).methods;
        (* (a special method that the class body gives as a value: `__eq__ = same`) *)
        Hashtbl.iter (fun n () ->
            let key = Cattr (b, n) in
            if (special n || List.mem n Unreached.called_by_runtime) && not (Hashtbl.mem (s ()).leaky key) then begin
              Hashtbl.replace (s ()).leaky key ();
              leave (place key).v
            end) (cls_of b).binds) k.mro;
    strangers_leave ();
    if Hashtbl.mem (s ()).left c then operated c
  end

(* -- the program's functions and classes --------------------------------------------------- *)

let rec site ?(here = true) ?ictx (u : unit_in) (l : A.loc) n =
  let s = s () in
  let x = match ictx with Some x -> x | None -> if here && s.cur >= 0 then s.fns.(s.cur).ictx else 0 in
  match Hashtbl.find_opt s.sites (u.cname, l, n, x) with
  | Some g -> g
  | None ->
    let o = if x <> 0 then Some (site ~here:false u l n) else None in
    let g = s.nsites in
    s.nsites <- g + 1; Hashtbl.replace s.sites (u.cname, l, n, x) g;
    Option.iter (fun o ->
        Hashtbl.replace s.site_orig g o; Hashtbl.add s.site_insts o g;
        (* (what whichever of them holds as anything, the new one does) *)
        touch (Sites o)) o;
    g

let () = site_ := (fun u l x -> site ~ictx:x u l 12)

(* The classes and functions whose objects are kept apart, by their places: found by a first solving without *)
let split_classes : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 16
let split_fns : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 16
(* ... and of these the functions that are given such an object and give one back: one that a method of an object calls is the object's, as
   its methods are. The places that call each copy so *)
let split_passes : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 16
let passed : (int * int, int) Hashtbl.t = Hashtbl.create 16
let max_contexts = 1024 and max_of_class = 48

(* The context of what the call at [at] makes, in the function looked at: the call's place and that of the
   context around it. 0 where there are too many. *)
let context c (at : int) =
  let s = s () in
  let around = if s.cur < 0 then -1 else match Hashtbl.find_opt s.ctx_site s.fns.(s.cur).ictx with Some p -> p | None -> -1 in
  let x = match Hashtbl.find_opt s.ctxs (at, around) with
    | Some x -> x
    | None ->
      if Hashtbl.length s.ctxs >= max_contexts then 0
      else (let x = Hashtbl.length s.ctxs + 1 in Hashtbl.replace s.ctxs (at, around) x; Hashtbl.replace s.ctx_site x at; x) in
  if x = 0 || c < 0 then x
  else if List.mem x (Hashtbl.find_all s.cls_ctxs c) then x
  else begin
    let n = Option.value (Hashtbl.find_opt s.per_cls c) ~default:0 in
    if n >= max_of_class then 0
    else begin
      Hashtbl.replace s.per_cls c (n + 1); Hashtbl.add s.cls_ctxs c x;
      touch (Ctxs c);
      x
    end
  end

(* The names a body binds as a scope: assigned, defined, imported, caught, less those it says are of another *)
let binds ?(imports = true) (body : A.stmt list) =
  let names = W.assigned_names body in
  Hashtbl.iter (fun n () -> Hashtbl.replace names n ()) (W.handler_names body);
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.ClassDef c -> Hashtbl.replace names c.cname ()
     | (A.Import als | A.ImportFrom (_, als, _)) when imports ->
       List.iter (fun (a : A.alias) -> Hashtbl.replace names (match a.asname with Some n -> n | None -> List.hd (String.split_on_char '.' a.aname)) ()) als
     | A.Delete ts -> List.iter (fun (t : A.expr) -> match t.desc with A.Name n -> Hashtbl.replace names n () | _ -> ()) ts
     | _ -> ());
    List.iter (fun (e : A.expr) -> List.iter (fun n -> Hashtbl.replace names n ()) (W.walrus_in e)) (W.own_exprs s);
    List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt body;
  names

let rec yields (body : A.stmt list) =
  List.exists (fun (s : A.stmt) ->
      List.exists (W.exists_expr (fun (e : A.expr) -> match e.desc with A.Yield _ | A.YieldFrom _ | A.Await _ -> true | _ -> false))
        (List.filter (fun (e : A.expr) -> match e.desc with A.Lambda _ -> false | _ -> true) (W.own_exprs s))
      || List.exists yields (W.blocks s)) body

(* Whether what becomes of the value is not followed *)
let lost a v = match a with Unknown -> true | Of_param -> in_param v = Top | Prims _ | As_given -> false
let annotation_of : (?ext:bool -> unit_in -> A.expr option -> ann) ref = ref (fun ?ext:_ _ _ -> As_given)
let transparent (d : A.expr) = match d.desc with A.Name ("abstractmethod" | "final" | "override") | A.Attribute (_, ("abstractmethod" | "final" | "override")) -> true | _ -> false
let is_cpp (d : A.expr) = match d.desc with A.Call ({ desc = A.Name "cpp" | A.Attribute (_, "cpp"); _ }, _, _) | A.Name "cpp" -> true | _ -> false

(* What a generator gives, one after the other *)
let given_by (f : fn) = site ~ictx:f.ictx f.u f.loc 9

let rec new_fn (u : unit_in) loc body name ~parent ~cls ~kind =
  let s = s () in
  (* (a function of a copy's body is of the copy) *)
  let ictx = match parent with Some p -> (fn_of p).ictx | None -> 0 in
  match Hashtbl.find_opt s.fn_at (u.cname, loc, ictx) with
  | Some id -> id
  | None ->
    let orig = if ictx = 0 then None else Some (new_fn u loc body name ~parent:(Option.map (fun p -> (fn_of p).orig) parent) ~cls ~kind) in
    let id = s.nfns in
    let locals, gen = match body with
      | Def d ->
        let l = binds d.body in
        List.iter (fun n -> Hashtbl.remove l n) (W.nonlocal_names d.body);
        List.iter (fun (n, _) -> Hashtbl.remove l n) (W.global_decls d.body);
        List.iter (fun (x : A.arg) -> Hashtbl.replace l x.name ()) (all_params d.fargs);
        (l, d.is_async || yields d.body)
      | Lam (a, _) -> let l = Hashtbl.create 4 in List.iter (fun (x : A.arg) -> Hashtbl.replace l x.name ()) (all_params a); (l, false)
      | Module _ -> (Hashtbl.create 1, false) in
    let ext, ret_ann, anns = match body with
      | Def d ->
        let ext = u.std || List.exists is_cpp d.decorators in
        (ext, (if d.fname = "__init__" then As_given else !annotation_of ~ext u d.returns),
         List.filter_map (fun (x : A.arg) -> match x.annotation with Some _ -> Some (x.name, !annotation_of u x.annotation) | None -> None) (all_params d.fargs))
      | _ -> (false, As_given, []) in
    let fsplit = ictx = 0 && parent = None && Hashtbl.mem split_fns (u.cname, loc) in
    let f = { id; u; loc; body; name; parent; cls; kind; locals; gen; is_async = (match body with Def d -> d.is_async | _ -> false); ext; ret_ann; anns; reached = false; queued = false; opened = false; result_leaves = false; as_value = false;
              ictx; orig = Option.value orig ~default:id; fsplit } in
    if id >= Array.length s.fns then s.fns <- Array.append s.fns (Array.make (max 64 id) f);
    s.fns.(id) <- f; s.nfns <- id + 1;
    Hashtbl.replace s.fn_at (u.cname, loc, ictx) id;
    id

(* The copy of a function for the place that calls it *)
let inst_at id x =
  let f = fn_of id in
  if x = 0 || not f.fsplit then id
  else begin
    let s = s () in
    match Hashtbl.find_opt s.insts (id, x) with
    | Some i -> i
    | None ->
      let i = s.nfns in
      let g = { f with id = i; ictx = x; fsplit = false; reached = false; queued = false; opened = false; result_leaves = false; as_value = false } in
      if i >= Array.length s.fns then s.fns <- Array.append s.fns (Array.make (max 64 i) g);
      s.fns.(i) <- g; s.nfns <- i + 1;
      Hashtbl.replace s.insts (id, x) i;
      i
  end

(* C3's order of a class and those above it; none where the bases allow no such order *)
let linearise c bases =
  let rec merge seqs =
    let seqs = List.filter (fun l -> l <> []) seqs in
    if seqs = [] then Some []
    else
      match List.find_opt (fun h -> not (List.exists (fun l -> List.mem h (List.tl l)) seqs)) (List.map List.hd seqs) with
      | None -> None
      | Some h -> Option.map (fun r -> h :: r) (merge (List.map (fun l -> if List.hd l = h then List.tl l else l) seqs)) in
  Option.map (fun r -> c :: r) (merge (List.map (fun b -> (cls_of b).mro) bases @ [ bases ]))

(* What of a class body's is not followed: the class is then one of which nothing is known *)
let unfollowed = [ "__new__"; "__getattr__"; "__getattribute__"; "__setattr__"; "__delattr__"; "__init_subclass__"; "__set_name__"; "__class_getitem__";
                   "__get__"; "__set__"; "__delete__"; "__slots__"; "__match_args__"; "__instancecheck__"; "__subclasscheck__"; "__prepare__" ]
(* The names of a class's `__slots__`, which its body says with constants: its objects have those fields and no others, and the class has an object of its
   own for each (slot_of) *)
let slots (c : A.classdef) =
  (* (a private name is another in the class) *)
  let text (x : A.expr) = match x.desc with A.Constant (A.Str t) when not (String.starts_with ~prefix:"__" t) -> Some t | _ -> None in
  match List.filter (fun (x : A.stmt) -> Hashtbl.mem (W.assigned_names [ x ]) "__slots__") c.cbody with
  | [ { s = A.Assign ([ { desc = A.Name _; _ } ], x) | A.AnnAssign ({ desc = A.Name _; _ }, _, Some x, _); _ } ] ->
    (match x.desc with
     | A.Constant (A.Str _) -> Option.map (fun t -> [ t ]) (text x)
     | A.Tuple xs | A.List xs -> let ts = List.filter_map text xs in if List.compare_lengths ts xs = 0 then Some ts else None
     | _ -> None)
  | _ -> None
let exceptions = lazy (let t = Hashtbl.create 64 in List.iter (fun (n, _) -> Hashtbl.replace t n ()) Exceptions.classes; t)
(* (what CPython 3.14's built-in exceptions have beside the special names) *)
let exception_names = [ "add_note"; "args"; "characters_written"; "code"; "derive"; "encoding"; "end"; "end_lineno"; "end_offset"; "errno"; "exceptions";
                        "filename"; "filename2"; "lineno"; "message"; "msg"; "name"; "name_from"; "obj"; "object"; "offset"; "path"; "print_file_and_line";
                        "reason"; "split"; "start"; "strerror"; "subgroup"; "text"; "value"; "with_traceback" ]

(* Whether the built-in exception [m] is [n] or below it *)
let exc_below m n =
  let rec up (c : Hir.cls) = c.cname = n || (match c.base with Some b -> up b | None -> false) in
  match List.assoc_opt m Exceptions.classes with Some c -> up c | None -> m = n

(* -- names -------------------------------------------------------------------------------- *)

(* The locals of a function that a function or class inside it binds too (nonlocal), and those that a := binds: what a
   test said of one may hold no more in the same expression (`x is not None and ((x := x.next) is None or f(x))`) *)
let rebound_of : (int, (string, unit) Hashtbl.t) Hashtbl.t = Hashtbl.create 64
let rebound id =
  match Hashtbl.find_opt rebound_of id with
  | Some t -> t
  | None ->
    let t = Hashtbl.create 2 in
    let rec inner (b : A.stmt list) = List.iter (fun (x : A.stmt) -> match x.s with
        | A.Nonlocal ns -> List.iter (fun n -> Hashtbl.replace t n ()) ns
        | A.FunctionDef d -> inner d.body
        | A.ClassDef c -> inner c.cbody
        | _ -> List.iter inner (W.blocks x)) b in
    let rec outer (b : A.stmt list) = List.iter (fun (x : A.stmt) -> match x.s with
        | A.FunctionDef d -> inner d.body
        | A.ClassDef c -> inner c.cbody
        | _ -> List.iter outer (W.blocks x)) b in
    let rec walrus (e : A.expr) =
      (match e.desc with A.NamedExpr ({ desc = A.Name n; _ }, _) -> Hashtbl.replace t n () | _ -> ());
      List.iter walrus (W.children e) in
    let rec exprs (b : A.stmt list) = List.iter (fun (x : A.stmt) -> List.iter walrus (W.own_exprs x); match x.s with
        | A.FunctionDef _ | A.ClassDef _ -> ()
        | _ -> List.iter exprs (W.blocks x)) b in
    (match (fn_of id).body with Def d -> outer d.body; exprs d.body | Lam (_, e) -> walrus e | Module b -> exprs b);
    Hashtbl.replace rebound_of id t;
    t

(* A name that a body assigns more than once, each time for a use of its own (`args = parse(); ...; args = TABLE[name]; f( *args)`):
   the assignments whose value no statement reads but those after it in its own block, up to the next assignment there. What such
   a one gives is not in the name's place while the program is solved (it is put there at the end), and what reads the name there
   reads that alone. Not a name that is bound in another way too, that a function, a class or a generator expression inside the
   body reads, or that another module imports. *)
let rec free_names (d : A.arguments) (body : A.stmt list) =
  let own = binds body and out = Hashtbl.create 16 in
  List.iter (fun n -> Hashtbl.remove own n) (W.nonlocal_names body @ List.map fst (W.global_decls body));
  List.iter (fun (x : A.arg) -> Hashtbl.replace own x.name ()) (all_params d);
  let note n = if not (Hashtbl.mem own n) then Hashtbl.replace out n () in
  List.iter note (W.nonlocal_names body @ List.map fst (W.global_decls body));
  names_read ~note body;
  out
and names_read ~note (body : A.stmt list) =
  let rec expr (e : A.expr) = (match e.desc with A.Name n -> note n | _ -> ()); List.iter expr (W.children e) in
  let rec stmt (st : A.stmt) =
    List.iter expr (W.own_exprs st);
    (match st.s with
     | A.FunctionDef d ->
       List.iter expr (d.decorators @ Unreached.defaults d);
       Hashtbl.iter (fun n () -> note n) (free_names d.fargs d.body)
     | A.ClassDef c -> List.iter expr (c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords @ c.cdecorators); names_read ~note c.cbody
     | A.Delete ts -> List.iter expr ts
     | _ -> ());
    List.iter (List.iter stmt) (W.blocks st) in
  List.iter stmt body

let lone_values ~barred (body : A.stmt list) : (A.loc * string, unit) Hashtbl.t =
  let out = Hashtbl.create 2 in
  let times = Hashtbl.create 16 and bad = Hashtbl.create 16 in
  let ban n = Hashtbl.replace bad n () in
  let rec inner (e : A.expr) =
    (match e.desc with
     | A.Lambda _ | A.GeneratorExp _ -> ignore (W.exists_expr (fun (x : A.expr) -> (match x.desc with A.Name n -> ban n | _ -> ()); false) e)
     | A.ListComp (_, gs) | A.SetComp (_, gs) | A.DictComp (_, _, gs) -> List.iter (fun (g : A.comprehension) -> List.iter ban (W.target_names g.target)) gs
     | A.NamedExpr (t, _) -> List.iter ban (W.target_names t)
     | _ -> ());
    List.iter inner (W.children e) in
  let rec stmt (st : A.stmt) =
    List.iter inner (W.own_exprs st);
    (match st.s with
     | A.Assign ([ { desc = A.Name n; _ } ], _) -> Hashtbl.replace times n (1 + Option.value (Hashtbl.find_opt times n) ~default:0)
     | A.FunctionDef d -> names_read ~note:ban [ st ]; ban d.fname
     | A.ClassDef c -> names_read ~note:ban [ st ]; ban c.cname
     | A.If _ | A.While _ | A.Try _ | A.Match _ | A.For _ | A.With _ ->
       (* (what the statement itself binds, not those in its blocks) *)
       let bare = match st.s with
         | A.For (t, _, _, _) -> W.target_names t
         | A.With (its, _) -> List.concat_map (fun (w : A.withitem) -> List.concat_map W.target_names (Option.to_list w.optional_vars)) its
         | A.Try (_, hs, _, _) -> List.filter_map (fun (h : A.handler) -> h.hname) hs
         | A.Match (_, cases) -> List.concat_map (fun (c : A.match_case) -> W.pattern_names c.pattern) cases
         | _ -> [] in
       List.iter ban bare
     | _ -> Hashtbl.iter (fun n () -> ban n) (binds [ st ]));
    List.iter (List.iter stmt) (W.blocks st) in
  List.iter stmt body;
  List.iter ban (W.nonlocal_names body @ List.map fst (W.global_decls body));
  let names = Hashtbl.fold (fun n k acc -> if k > 1 && not (Hashtbl.mem bad n || barred n) then n :: acc else acc) times [] in
  let of_name n =
    let reads (e : A.expr) = W.exists_expr (fun (x : A.expr) -> x.desc = A.Name n) e in
    let rec deep (st : A.stmt) = (match st.s with
        | A.Assign ([ { desc = A.Name m; _ } ], x) when m = n -> reads x
        | A.FunctionDef d -> List.exists reads (d.decorators @ Unreached.defaults d)
        | _ -> List.exists reads (W.own_exprs st)) || List.exists (List.exists deep) (W.blocks st) in
    let rec binds_it (st : A.stmt) = (match st.s with A.Assign ([ { desc = A.Name m; _ } ], _) -> m = n | _ -> false) || List.exists (List.exists binds_it) (W.blocks st) in
    (* (whether what the name holds before the block may be read in it) *)
    let rec entry (b : A.stmt list) = match b with
      | [] -> `Passes
      | st :: rest -> (match one_ st with `Passes -> entry rest | r -> r)
    and one_ (st : A.stmt) =
      let all l = if List.mem `Read l then `Read else `Passes in
      match st.s with
      | A.Assign ([ { desc = A.Name m; _ } ], x) when m = n -> if reads x then `Read else `Bound
      | A.If (c, a, b) -> if reads c then `Read else (match entry a, entry b with `Read, _ | _, `Read -> `Read | `Bound, `Bound -> `Bound | _ -> `Passes)
      | A.While (c, a, b) -> if reads c then `Read else all [ entry a; entry b ]
      | A.For (t, it, a, b) -> if reads t || reads it then `Read else all [ entry a; entry b ]
      | A.With (_, b) -> if List.exists reads (W.own_exprs st) then `Read else entry b
      | _ -> if deep st then `Read else `Passes in
    (* ([past]: that nothing the block's end or a jump out of it leads to reads the name before it is bound) *)
    let rec block ~past (b : A.stmt list) = match b with
      | [] -> ()
      | st :: rest ->
        let past_here = past && entry rest <> `Read in
        (match st.s with
         | A.Assign ([ { desc = A.Name m; _ } ], _) when m = n ->
           let rec seen = function
             | (x : A.stmt) :: rest -> (match x.s with A.Assign ([ { desc = A.Name m; _ } ], _) when m = n -> true | _ -> not (binds_it x) && seen rest)
             | [] -> true in
           if past && seen rest then Hashtbl.replace out (st.sloc, n) ()
         | A.While (c, a, b) -> let past = past_here && not (reads c) && entry a <> `Read && entry b <> `Read in block ~past a; block ~past:past_here b
         | A.For (_, _, a, b) -> let past = past_here && entry a <> `Read && entry b <> `Read in block ~past a; block ~past:past_here b
         | A.Try _ -> ()
         | _ -> List.iter (block ~past:past_here) (W.blocks st));
        block ~past rest in
    block ~past:true body in
  List.iter of_name names;
  out

(* (by the name too: what is written out of one statement, an `async for`, has assignments of several names at its place) *)
let lone_of : (int, (A.loc * string, unit) Hashtbl.t) Hashtbl.t = Hashtbl.create 64
let lone id n (l : A.loc) =
  let f = fn_of id in
  let found = match Hashtbl.find_opt lone_of f.orig with
    | Some t -> t
    | None ->
      let t = match f.body with
        | Def d -> lone_values ~barred:(fun _ -> false) d.body
        | Module b when not f.u.std ->
          let taken = Hashtbl.fold (fun _ (u : unit_in) acc -> List.filter_map (fun (_, (m, x)) -> if m = f.u.py then Some x else None) u.imports @ acc) (s ()).units [] in
          lone_values ~barred:(fun n -> List.mem n taken) b
        | _ -> Hashtbl.create 1 in
      Hashtbl.replace lone_of f.orig t; t in
  Hashtbl.mem found (l, n)

type ctx = { f : int; in_cls : int option; comp : (string * key) list;
             narrow : (string * (atom -> bool)) list;   (** what a test lets through of a local, where the tests holds *)
             last : (string * (bool * v Lazy.t)) list;   (** what the statement that bound a name last gave it, up to the next that may; whether only what follows there reads it (lone) *)
             loops : (A.expr * A.expr * A.stmt list) list;   (** the for loops around, the innermost first: their targets, what they go over, their bodies *)
             spreading : bool;   (** among the arguments of a call that is looked at once for each tuple it spreads *)
             beside : (int * int) option   (** a function whose `*args` is spread in the call looked at, and the tuple it is taken as *) }

(* A parameter that nothing in the function binds again, nor a function inside it *)
let fixed_params : (int, (string, unit) Hashtbl.t) Hashtbl.t = Hashtbl.create 16
let fixed id n =
  let f = fn_of id in
  match f.body with
  | Def d ->
    let bound = match Hashtbl.find_opt fixed_params f.orig with
      | Some t -> t
      | None -> let t = binds d.body in Hashtbl.replace fixed_params f.orig t; t in
    List.exists (fun (x : A.arg) -> x.name = n) (all_params d.fargs) && not (Hashtbl.mem bound n || Hashtbl.mem (rebound f.orig) n)
  | Lam _ | Module _ -> false

type name = Place of key | Builtin of string

(* The variable of another module that a module's name is, through the imports *)
let rec global (u : unit_in) n depth =
  let s = s () in
  if (match Hashtbl.find_opt s.tops u.cname with Some t -> Hashtbl.mem t n | None -> false) then Place (Glob (u.cname, n))
  else match List.assoc_opt n u.imports with
    | Some (m, x) when depth < 20 -> (match Hashtbl.find_opt s.units m with Some v -> global v x (depth + 1) | None -> Builtin "")
    | _ -> Builtin n

(* Whether the module's name [n], which it binds by no other statement, is array.array; or the module array *)
let array_imports : (string, (string * bool) list) Hashtbl.t = Hashtbl.create 8
let array_name ?(modul = false) (u : unit_in) n =
  let known = match Hashtbl.find_opt array_imports u.cname with
    | Some l -> l
    | None ->
      let l = List.concat_map (fun (x : A.stmt) -> match x.s with
          | A.ImportFrom (Some "array", names, _) ->
            List.filter_map (fun (a : A.alias) -> if a.aname = "array" || a.aname = "ArrayType" then Some (Option.value a.asname ~default:a.aname, false) else None) names
          | A.Import names -> List.filter_map (fun (a : A.alias) -> if a.aname = "array" then Some (Option.value a.asname ~default:"array", true) else None) names
          | _ -> []) u.ast.body in
      Hashtbl.replace array_imports u.cname l; l in
  List.mem (n, modul) known && not (List.mem (n, not modul) known) && (match global u n 0 with Builtin _ -> true | Place _ -> false)

(* The class of collections that the module's name (or its `collections.Counter`) is, one whose objects are followed as lists and dicts *)
let collection_imports : (string, string list) Hashtbl.t = Hashtbl.create 8
let collection_name (u : unit_in) (f : A.expr) =
  let f = match f.desc with A.Subscript (f, _) -> f | _ -> f in
  let followed x = if List.mem x [ "Counter"; "defaultdict"; "OrderedDict"; "deque" ] then Some x else None in
  let named n = match global u n 0 with
    | Place (Glob (m, x)) -> (match Hashtbl.find_opt (s ()).by_cname m with Some v when v.std && v.py = "collections" -> followed x | _ -> None)
    | _ -> None in
  match f.desc with
  | A.Name n -> named n
  | A.Attribute ({ desc = A.Name m; _ }, x) ->
    let modules = match Hashtbl.find_opt collection_imports u.cname with
      | Some l -> l
      | None ->
        let l = List.concat_map (fun (x : A.stmt) -> match x.s with
            | A.Import names -> List.filter_map (fun (a : A.alias) -> if a.aname = "collections" then Some (Option.value a.asname ~default:"collections") else None) names
            | _ -> []) u.ast.body in
        Hashtbl.replace collection_imports u.cname l; l in
    if List.mem m modules && not (match Hashtbl.find_opt (s ()).tops u.cname with Some t -> Hashtbl.mem t m | None -> false) then followed x else None
  | _ -> None

(* Whether a class or a function of the module has a type parameter of the name *)
let type_parameters : (string, A.module_ * (string, unit) Hashtbl.t) Hashtbl.t = Hashtbl.create 8
let type_parameter (u : unit_in) n =
  not u.std && begin
    let found = match Hashtbl.find_opt type_parameters u.cname with
      | Some (m, t) when m == u.ast -> t
      | _ ->
        let t = Hashtbl.create 4 in
        let rec stmt (x : A.stmt) =
          (match x.s with
           | A.ClassDef c -> List.iter (fun (p : A.type_param) -> if p.tbound = None then Hashtbl.replace t p.tname ()) c.ctype_params; List.iter stmt c.cbody
           | A.FunctionDef d -> List.iter (fun (p : A.type_param) -> if p.tbound = None then Hashtbl.replace t p.tname ()) d.type_params; List.iter stmt d.body
           | _ -> List.iter (List.iter stmt) (W.blocks x)) in
        List.iter stmt u.ast.body;
        Hashtbl.replace type_parameters u.cname (u.ast, t); t in
    Hashtbl.mem found n
  end

(* What a written hint says (ann) *)
let rec annotation ?(ext = false) (u : unit_in) (e : A.expr option) =
  let annotation = annotation ~ext in
  let library n = match global u n 0 with Builtin _ -> true | Place (Glob (m, _)) -> (match Hashtbl.find_opt (s ()).by_cname m with Some v -> v.std && v.py = "typing" | None -> false) | Place _ -> false in
  (* (a list of ints and the like: in a place of its own, whose items are what the hint says. What typed code that is not
     followed gives so is as its hint says; elsewhere only where the hint says all of it) *)
  let holds (e : A.expr) n mk (parts : (key * A.expr) list) =
    let rec boxes (x : A.expr) = (match x.desc with A.Name ("Any" | "object" | "Callable" | "type" | "Self") -> true | _ -> false) || List.exists boxes (W.children x) in
    let boxed = List.exists (fun (_, x) -> boxes x) parts in
    let parts = List.map (fun (k, x) -> (k, annotation u (Some x))) parts in
    (* (of classes, with nothing in it that a hint converts, an int to a float: what comes is what is there. A `list[Any]` of typed code
       holds boxes, which a list of ints does not) *)
    let kept = function As_given -> true | Prims (Of x) -> not (S.mem Float x) && S.for_all (function Lst _ | Dct _ | St _ | Tup _ | Iter _ -> false | _ -> true) x | _ -> false in
    if not ext && not boxed && List.exists (fun (_, a) -> a = As_given) parts && List.for_all (fun (_, a) -> kept a) parts then As_given
    else if not ext && List.exists (fun (_, a) -> match a with Prims _ -> false | _ -> true) parts then Unknown
    else (ignore n; ignore e; List.iter (fun (k, a) -> add k (match a with Prims p -> p | _ -> Top)) parts; Prims (one mk)) in
  match e with
  | None -> As_given
  | Some e ->
    match e.desc with
    | A.Name "bytearray" -> Prims (one Barr)
    | A.Subscript ({ desc = A.Name n; _ }, { desc = A.Name ("int" | "float" as x); _ }) when array_name u n -> Prims (one (Arr (x = "float")))
    | A.Subscript ({ desc = A.Name (("list" | "set" | "frozenset" | "List" | "Set") as n); _ }, x) when library n ->
      let g = site ~here:false u e.loc (if n = "list" || n = "List" then 10 else 11) in
      holds e n (if n = "list" || n = "List" then Lst g else St g) [ (Elem g, x) ]
    | A.Subscript ({ desc = A.Name (("Iterator" | "Generator") as n); _ }, x) when library n ->
      let g = site ~here:false u e.loc 12 in
      holds e n (Iter g) [ (Elem g, match x.desc with A.Tuple (x :: _) -> x | _ -> x) ]
    | A.Subscript ({ desc = A.Name (("dict" | "Dict") as n); _ }, { desc = A.Tuple [ k; x ]; _ }) when library n ->
      let g = site ~here:false u e.loc 13 in
      holds e n (Dct g) [ (Dkey g, k); (Elem g, x) ]
    | A.Subscript ({ desc = A.Name (("tuple" | "Tuple") as n); _ }, { desc = A.Tuple xs; _ })
      when library n && not (List.exists (fun (x : A.expr) -> match x.desc with A.Constant A.Ellipsis | A.Starred _ -> true | _ -> false) xs) ->
      let g = site ~here:false u e.loc 14 in
      holds e n (Tup (g, List.length xs)) (List.mapi (fun i x -> (Item (g, i), x)) xs)
    | A.Name "int" -> Prims (one Int) | A.Name "float" -> Prims (one Float) | A.Name "str" -> Prims (one Str)
    | A.Name "bool" -> Prims (one Bool) | A.Name "bytes" -> Prims (one Bytes)
    | A.Constant A.None_ -> Prims (one None_)
    (* (the mark that a class's constant has: Class_consts) *)
    | _ when Class_consts.mark_of e <> None -> (match Class_consts.mark_of e with Some (_, Some t) -> annotation u (Some t) | _ -> As_given)
    | A.Name ("Final" | "ClassVar" as n) when library n -> As_given
    | A.Subscript ({ desc = A.Name ("Final" | "ClassVar" as n); _ }, x) when library n -> annotation u (Some x)
    | A.Name ("Any" | "object" | "Callable" | "Self") | A.Subscript ({ desc = A.Name ("Callable" | "type"); _ }, _) -> As_given
    | A.Constant (A.Str text) ->   (* (a hint in quotes says what it says without them) *)
      (match W.parse_string_annotation e.loc text with
       | { desc = A.Constant (A.Str _); _ } -> Unknown
       | x -> annotation u (Some x)
       | exception _ -> Unknown)
    | A.Subscript ({ desc = A.Name "Optional"; _ }, x) when (match global u "Optional" 0 with Builtin _ -> true | Place _ -> false) ->
      (match annotation u (Some x) with
       | Prims p -> Prims (join p (one None_))
       | (As_given | Of_param | Unknown) as a -> a)
    | A.Name n when type_parameter u n && (match global u n 0 with Place (Glob (m, x)) -> not (Hashtbl.mem (s ()).class_names (m, x)) | _ -> true) -> Of_param
    | A.Name n | A.Subscript ({ desc = A.Name n; _ }, _) ->
      (match global u n 0 with
       | Place (Glob (m, x)) when Hashtbl.mem (s ()).class_names (m, x)
                                  && (match e.desc, Hashtbl.find_opt (s ()).by_cname m with A.Name _, Some v when v.std -> v.py <> "typing" | _, Some v -> not v.std | _ -> true) -> As_given
       | Place (Glob (m, ("BinaryIO" | "TextIO"))) when (match Hashtbl.find_opt (s ()).by_cname m with Some v -> v.std | None -> false) -> As_given
       | Builtin ("BinaryIO" | "TextIO") -> As_given
       | _ -> Unknown)
    | A.BinOp (a, A.BitOr, b) -> (match annotation u (Some a), annotation u (Some b) with
        | Prims x, Prims y -> Prims (join x y)
        | (As_given | Of_param as a), Prims (Of y) when S.equal y (S.singleton None_) -> a
        | Prims (Of x), (As_given | Of_param as a) when S.equal x (S.singleton None_) -> a
        | _ -> Unknown)
    | _ -> Unknown

let under a v = match a with Prims p -> join p v | As_given -> v | Of_param -> in_param v | Unknown -> Top
let () = annotation_of := (fun ?(ext = false) u e -> annotation ~ext u e)

(* Whether the program names `register`, by which a class of abc's takes in one that is not below it. Kept for the state it is of *)
let registering : (state * bool) option ref = ref None
let registers () =
  let s = s () in
  match !registering with
  | Some (t, b) when t == s -> b
  | _ ->
    let named = Hashtbl.fold (fun _ (u : unit_in) any -> any || not u.std && (
        let found = ref false in
        let rec expr (e : A.expr) =
          (match e.desc with A.Attribute (_, "register") | A.Constant (A.Str "register") -> found := true | _ -> ());
          List.iter expr (W.children e) in
        let rec stmt (st : A.stmt) =
          List.iter expr (W.stmt_exprs st); List.iter (List.iter stmt) (W.blocks st);
          match st.s with
          | A.FunctionDef d -> List.iter expr d.decorators; List.iter stmt d.body
          | A.ClassDef c -> List.iter expr c.cdecorators; List.iter stmt c.cbody
          | _ -> () in
        List.iter stmt u.ast.body; !found)) s.by_cname false in
    registering := Some (s, named); named

let resolve (ctx : ctx) n =
  match List.assoc_opt n ctx.comp with
  | Some k -> Place k
  | None ->
    let own_cls = match ctx.in_cls with Some c when Hashtbl.mem (cls_of c).binds n -> Some (Place (Cattr (c, n))) | _ -> None in
    match own_cls with
    | Some p -> p
    | None ->
      let rec up id =
        let f = fn_of id in
        if Hashtbl.mem f.locals n then Place (Var (id, n))
        else match f.parent with Some p -> up p | None -> global f.u n 0 in
      up ctx.f

(* -- the standard modules' classes ------------------------------------------------------------ *)

(* The class [c] of the standard module [py], as written there; found once for a solving (solve1) *)
let std_found : (string * string, (unit_in * A.classdef) option) Hashtbl.t = Hashtbl.create 32
let std_class py c =
  match Hashtbl.find_opt std_found (py, c) with
  | Some found -> found
  | None ->
    let found = match Hashtbl.find_opt (s ()).units py with
      | Some u when u.std -> List.find_map (fun (x : A.stmt) -> match x.s with A.ClassDef d when d.cname = c -> Some (u, d) | _ -> None) u.ast.body
      | _ -> None in
    Hashtbl.replace std_found (py, c) found; found

(* The standard module's own class or function that the name [n] of the module [u] is *)
let std_name (u : unit_in) n =
  match global u n 0 with
  | Place (Glob (m, x)) -> (match Hashtbl.find_opt (s ()).by_cname m with Some v when v.std -> Some (v, x) | _ -> None)
  | _ -> None

(* The classes above one, in order, itself first; true where one of them is not known *)
let std_line py c =
  let unknown = ref false in
  let rec line seen (py, c) =
    if List.mem (py, c) seen then seen else
      match std_class py c with
      | None -> unknown := true; seen
      | Some (u, d) ->
        List.fold_left (fun seen (b : A.expr) -> match b.desc with
            | A.Name "object" | A.Subscript ({ desc = A.Name ("Generic" | "Protocol"); _ }, _) | A.Name ("ABC" | "Protocol") -> seen
            | A.Name n | A.Subscript ({ desc = A.Name n; _ }, _) -> (match std_name u n with Some (v, x) -> line seen (v.py, x) | None -> unknown := true; seen)
            | _ -> unknown := true; seen) (seen @ [ (py, c) ]) d.bases in
  let l = line [] (py, c) in
  (l, !unknown)

(* The names of the standard modules' classes that a class of the program is below, with those above them there: a value whose hint
   says one of them may be an object of the program's, whose methods are its own. For a solving *)
let std_derived : (string, unit) Hashtbl.t = Hashtbl.create 16
let find_derived (units : unit_in list) =
  Hashtbl.reset std_found; Hashtbl.reset std_derived;
  let last (b : A.expr) = match (match b.desc with A.Subscript (b, _) -> b | _ -> b).desc with
    | A.Name n | A.Attribute (_, n) -> (match String.rindex_opt n '.' with Some i -> String.sub n (i + 1) (String.length n - i - 1) | None -> n)
    | _ -> "" in
  let rec classes f (b : A.stmt list) = List.iter (fun (x : A.stmt) -> (match x.s with
      | A.ClassDef c -> f c; classes f c.cbody | A.FunctionDef d -> classes f d.body | _ -> ()); List.iter (classes f) (W.blocks x)) b in
  let above = Hashtbl.create 64 in
  List.iter (fun u -> if u.std then classes (fun c -> List.iter (fun b -> Hashtbl.add above c.cname (last b)) c.bases) u.ast.body) units;
  let rec note n = if n <> "" && not (Hashtbl.mem std_derived n) then (Hashtbl.replace std_derived n (); List.iter note (Hashtbl.find_all above n)) in
  List.iter (fun u -> if not u.std then classes (fun c -> List.iter (fun b -> note (last b)) c.bases) u.ast.body) units

(* An object of the class: anything where the program may have one of its own, or where dynamic code has another form of it (Twins) *)
let std_object py c =
  if Hashtbl.mem std_derived c || List.mem_assoc py Syntax.Twins.names && List.mem c (List.assoc py Syntax.Twins.names) || List.mem py [ "typing"; "enum"; "_enum" ]
     (* (a slice is what an index asks for, and a view's own index gives an int, which the compiler alone knows; one that is called is a function to the program: functools.singledispatch) *)
     || c = "slice" || c = "memoryview" || std_class py c = None || snd (std_line py c)
     || List.exists (fun (m, c) -> match std_class m c with
         | Some (_, d) -> List.exists (fun (x : A.stmt) -> match x.s with A.FunctionDef d -> d.fname = "__call__" | _ -> false) d.cbody
         | None -> false) (fst (std_line py c)) then Top
  else one (Std (py, c))

(* What a hint of the standard module [u] says, [self] of its Self *)
let rec std_hint ?(self = Top) (u : unit_in) (e : A.expr) : v =
  match !annotation_of ~ext:true u (Some e) with
  | Prims p -> p
  | _ ->
    match e.desc with
    | A.Constant (A.Str text) -> (match W.parse_string_annotation e.loc text with { desc = A.Constant (A.Str _); _ } -> Top | x -> std_hint ~self u x | exception _ -> Top)
    | A.Name "Self" -> self
    | A.Name n | A.Subscript ({ desc = A.Name n; _ }, _) when n <> "Optional" -> (match std_name u n with Some (v, x) -> std_object v.py x | None -> Top)
    | A.Subscript ({ desc = A.Name "Optional"; _ }, x) -> join0 (std_hint ~self u x) (one None_)
    | A.BinOp (a, A.BitOr, b) -> join0 (std_hint ~self u a) (std_hint ~self u b)
    | _ -> Top
and join0 a b = match a, b with Of x, Of y -> Of (S.union x y) | _ -> Top

(* What the function [n] of a body gives by its hints: of one with overloads, what any of them does *)
let std_gives ?self ?(property = false) (u : unit_in) (body : A.stmt list) n : v option =
  let defs = List.filter_map (fun (x : A.stmt) -> match x.s with A.FunctionDef d when d.fname = n -> Some d | _ -> None) body in
  let named x (d : A.expr) = match d.desc with A.Name y | A.Attribute (_, y) -> x = y | _ -> false in
  let overloads = List.filter (fun (d : A.funcdef) -> List.exists (named "overload") d.decorators) defs in
  let is_property (d : A.funcdef) = List.exists (named "property") d.decorators in
  let ok (d : A.funcdef) = not d.is_async && is_property d = property
                           && List.for_all (fun x -> transparent x || is_cpp x || named "overload" x || named "property" x || named "classmethod" x || named "staticmethod" x) d.decorators in
  match if overloads <> [] then overloads else defs with
  | [] -> None
  | ds when List.for_all ok ds -> Some (List.fold_left (fun v (d : A.funcdef) -> join0 v (match d.returns with Some h -> std_hint ?self u h | None -> Top)) none ds)
  | _ -> Some Top

(* The method [n] of an object of a standard module's class, called; or its attribute *)
let std_member ~called py c n : v =
  let self = one (Std (py, c)) in
  let rec look = function
    | [] -> Top
    | (py, c) :: rest ->
      match std_class py c with
      | None -> Top
      | Some (u, d) ->
        match std_gives ~self ~property:(not called) u d.cbody n with
        | Some v -> v
        | None ->
          let field = List.find_map (fun (x : A.stmt) -> match x.s with
              | A.AnnAssign ({ desc = A.Name m; _ }, h, _, _) when m = n -> Some (std_hint ~self u h)
              | A.Assign (ts, _) when List.exists (fun t -> List.mem n (W.target_names t)) ts -> Some Top
              | _ -> None) d.cbody in
          match field with
          | Some v -> if called then Top else v
          | None -> look rest in
  look (fst (std_line py c))

(* -- what the built-in types' methods and the built-in functions give ------------------------ *)

let str_methods =
  let t = Hashtbl.create 64 in
  let put v = List.iter (fun n -> Hashtbl.replace t n v) in
  put (one Str) [ "join"; "upper"; "lower"; "strip"; "lstrip"; "rstrip"; "replace"; "format"; "capitalize"; "title"; "center"; "ljust"; "rjust"; "zfill";
                  "casefold"; "swapcase"; "expandtabs"; "removeprefix"; "removesuffix" ];
  put (one Bool) [ "startswith"; "endswith"; "isdigit"; "isalpha"; "isalnum"; "isspace"; "isupper"; "islower"; "isnumeric"; "isdecimal"; "isidentifier";
                   "isascii"; "isprintable"; "istitle" ];
  put (one Int) [ "find"; "rfind"; "index"; "rindex"; "count" ];
  put (one Bytes) [ "encode" ];
  t

let bytes_methods = lazy (
  let t = Hashtbl.create 64 in
  let put v = List.iter (fun n -> Hashtbl.replace t n v) in
  put (one Str) [ "decode"; "hex" ];
  put (one Bool) [ "startswith"; "endswith"; "isdigit"; "isalpha"; "isalnum"; "isspace"; "isupper"; "islower"; "isascii"; "istitle" ];
  put (one Int) [ "find"; "rfind"; "index"; "rindex"; "count" ];
  t)
(* (those that give bytes of bytes, a new bytearray of a bytearray) *)
let same_bytes = [ "join"; "upper"; "lower"; "strip"; "lstrip"; "rstrip"; "replace"; "capitalize"; "title"; "center"; "ljust"; "rjust"; "zfill"; "swapcase";
                   "expandtabs"; "removeprefix"; "removesuffix"; "translate" ]

(* The methods that do what a built-in does: `o.__setattr__(n, v)`, `object.__getattribute__(o, n)`. (object.__setattr__ has a way of its own) *)
let as_built_in (f : A.expr) (args : A.expr list) (kws : A.keyword list) =
  let starred = List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) args in
  match f.desc, args with
  | _ when starred || kws <> [] -> None
  | A.Attribute ({ desc = A.Name "object"; _ }, ("__getattribute__" | "__delattr__" as m)), [ _; _ ] -> Some ((if m = "__delattr__" then "delattr" else "getattr"), args)
  | A.Attribute ({ desc = A.Name "object"; _ }, _), _ -> None
  (* (`vars(x)` and `x.__dict__`, as Dynamic.module_ writes them) *)
  | A.Name ("_dyn_vars_of" | "_dyn_vars_to_sort"), [ _ ] -> Some ("vars", args)
  (* (`Base.__setattr__(self, n, v)`; a method that Base has is of a class that is not followed) *)
  | A.Attribute (_, ("__setattr__" as m)), [ _; _; _ ] | A.Attribute (_, ("__getattribute__" | "__delattr__" as m)), [ _; _ ] ->
    Some ((match m with "__setattr__" -> "setattr" | "__delattr__" -> "delattr" | _ -> "getattr"), args)
  | A.Attribute (o, "__setattr__"), [ _; _ ] -> Some ("setattr", o :: args)
  | A.Attribute (o, "__getattribute__"), [ _ ] -> Some ("getattr", o :: args)
  | A.Attribute (o, "__delattr__"), [ _ ] -> Some ("delattr", o :: args)
  | _ -> None

let stores_by_object (f : A.expr) = match f.desc with A.Attribute ({ desc = A.Name "object"; _ }, "__setattr__") -> true | _ -> false
let builtin_names = lazy (
  let t = Hashtbl.create 256 in
  List.iter (fun n -> Hashtbl.replace t n ()) (String.split_on_char ' '
    "abs aiter all anext any ascii bin bool breakpoint bytearray bytes callable chr classmethod compile complex copyright credits delattr dict dir divmod \
     enumerate eval exec exit filter float format frozenset getattr globals hasattr hash help hex id input int isinstance issubclass iter len license list \
     locals map max memoryview min next object oct open ord pow print property quit range repr reversed round set setattr slice sorted staticmethod str sum \
     super tuple type vars zip Ellipsis NotImplemented");
  List.iter (fun (n, _) -> Hashtbl.replace t n ()) Exceptions.classes;
  t)

let op_name : A.binop -> string = function
  | A.Add -> "add" | A.Sub -> "sub" | A.Mult -> "mul" | A.MatMult -> "matmul" | A.Div -> "truediv" | A.Mod -> "mod" | A.Pow -> "pow"
  | A.LShift -> "lshift" | A.RShift -> "rshift" | A.BitOr -> "or" | A.BitXor -> "xor" | A.BitAnd -> "and" | A.FloorDiv -> "floordiv"

let number = function Int | Bool | Float -> true | _ -> false

(* The classes of the standard modules whose objects only hold what the program gives: what is read of one is no object of the module's *)
let only_holds = [ ("argparse", "Namespace") ]

(* What makes another NamedTuple of one, or of its class; and what every one has beside its fields *)
let named_makers = [ "_replace"; "_make"; "__replace__" ]
let named_own = named_makers @ [ "_asdict"; "_fields"; "_field_defaults"; "count"; "index" ]
(* The special methods that a NamedTuple's body may have and still be the tuple of its fields *)
let named_special = [ "__repr__"; "__str__"; "__format__"; "__doc__"; "__slots__"; "__module__"; "__qualname__"; "__annotations__" ]

(* Whether something may look into an object that functools.wraps or functools.partial gives: __wrapped__, func, args, keywords, by their names or by what
   lists or computes names; by the units of a state, once *)
let looked : (state * bool) option ref = ref None
let looked_into () = match !looked with
  | Some (of_, b) when of_ == s () -> b
  | _ ->
    let names = [ "__wrapped__"; "func"; "args"; "keywords"; "__dict__"; "__closure__"; "__code__" ] in
    let found = ref false in
    let rec expr (e : A.expr) =
      (match e.desc with
       | A.Attribute (_, n) when List.mem n names -> found := true
       | A.Constant (A.Str n) when List.mem n names -> found := true
       | A.Name ("vars" | "dir" | "locals" | "globals") -> found := true
       | A.Call ({ desc = A.Name "getattr"; _ }, _ :: { desc = A.Constant _; _ } :: _, _) -> ()
       | A.Call ({ desc = A.Name "getattr"; _ }, _, _) -> found := true
       | _ -> ());
      List.iter expr (W.children e) in
    let rec stmt (x : A.stmt) =
      List.iter expr (match x.s with
          | A.FunctionDef d -> d.decorators @ Unreached.defaults d
          | A.ClassDef c -> c.bases @ c.cdecorators
          | A.Delete ts -> ts
          | _ -> W.own_exprs x);
      match x.s with
      | A.FunctionDef d -> List.iter stmt d.body
      | A.ClassDef c -> List.iter stmt c.cbody
      | A.Match _ -> found := true   (* (case partial(func=f)) *)
      | _ -> List.iter (List.iter stmt) (W.blocks x) in
    Hashtbl.iter (fun _ (u : unit_in) -> if not u.std then List.iter stmt u.ast.body else if List.mem u.py [ "inspect"; "pickle"; "_dyn_pickle"; "unittest.mock" ] then found := true) (s ()).units;
    looked := Some (s (), !found); !found

(* -- expressions --------------------------------------------------------------------------- *)

let rec every_expr f (e : A.expr) = f e; List.iter (every_expr f) (W.children e)
let rec every_stmt f (b : A.stmt list) = List.iter (fun (x : A.stmt) -> f x;
    match x.s with
    | A.FunctionDef d -> every_stmt f d.body
    | A.ClassDef c -> every_stmt f c.cbody
    | _ -> List.iter (every_stmt f) (W.blocks x)) b
let exprs_of (x : A.stmt) = match x.s with
  | A.FunctionDef d -> d.decorators @ Unreached.defaults d
  | A.ClassDef c -> c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords @ c.cdecorators
  | A.Delete ts -> ts
  | _ -> W.own_exprs x
let exprs_in f (b : A.stmt list) = every_stmt (fun x -> List.iter (every_expr f) (exprs_of x)) b

let array_item floats = one (if floats then Float else Int)

let rec items v = joins (List.map (function
    | Lst g | St g | Iter g | Tups g -> get (Elem g)
    | Dct g -> get (Dkey g)
    | Tup (g, n) -> joins (List.init n (fun i -> get (Item (g, i))))
    | Str -> one Str
    | Bytes | Barr | Range -> one Int
    | Arr floats -> array_item floats
    | Cls c when (cls_of c).enum -> one (Obj (c, 0))
    | Obj _ as a when is_named a -> items (one (as_list a))
    | Obj (c, x) as a when as_list a <> a -> get (Elem (own_items c x))
    | Obj (c, x) as a ->
      (match own_method c x "__iter__" [ one a ] with
       | Some r -> nexts r
       | None ->
         if ((cls_of c).outside || (cls_of c).action) then Top
         else (Hashtbl.replace (s ()).gone_through c (); match own_method c x "__getitem__" [ one a; one Int ] with Some r -> r | None -> none))
    | Std (m, c) -> (match std_member ~called:true m c "__iter__" with Top -> Top | r -> nexts r)
    | _ -> none) (atoms v))
  |> fun r -> if v = Top then (iterated (); Top) else r

(* An object of any class is iterated: what its methods give may be anywhere *)
and iterated () =
  wild_read "__iter__"; wild_read "__next__"; any_indexed ()

(* What goes through an object of the class [c], which has no __iter__, asks its __getitem__ for 0, 1, 2 and so on *)
and by_index c =
  let k = cls_of c in
  if not (k.opaque || k.outside) && static_binding c "__iter__" = None then
    (Hashtbl.replace (s ()).gone_through c (); Option.iter leave (own_method c 0 "__getitem__" [ one (Obj (c, 0)); one Int ]))

(* A built-in goes through [v], and what the items are is not asked: `x in v`, any(v) *)
and walked v = match v with
  | Top -> iterated ()
  | Of s -> S.iter (function Obj (c, _) as a when as_list a = a -> by_index c | _ -> ()) s

(* What next() gives of a value: of an object, what its __next__ does *)
and nexts v = if v = Top then (iterated (); Top) else joins (List.map (function
    | Iter g -> get (Elem g)
    | Std (m, c) -> std_member ~called:true m c "__next__"
    | Obj (c, x) as a -> Option.value (own_method c x "__next__" [ one a ]) ~default:none
    | _ -> Top) (atoms v))

(* The special method [n] of the class [c], called by the runtime for an object of it; none where no class of its order
   has one. One that is no plain method, or of a class that is not followed, is anything *)
and own_method c x n (args : v list) : v option =
  let unknown () = List.iter leave args; Some Top in
  if (cls_of c).opaque then unknown ()
  else match static_binding c n with
    | Some ms when List.for_all (fun m -> (fn_of m).kind = Plain) ms -> Some (joins (List.map (fun m -> call_fn (inst m x) args [] ~star:false) ms))
    | Some _ -> unknown ()
    | None ->
      if List.exists (fun b -> Hashtbl.mem (cls_of b).binds n || nested b n <> None) (cls_of c).mro then unknown ()
      else if List.mem n order_methods && List.exists (fun b -> let k = cls_of b in Hashtbl.mem Total_ordering.marked (k.cu.cname, k.cdef.cname)) (cls_of c).mro then
        (* (functools.total_ordering makes it: it asks the first that the class has, and gives that or a bool) *)
        Option.bind (List.find_opt (fun m -> static_binding c m <> None) order_methods) (fun m -> Option.map (fun r -> join r (one Bool)) (own_method c x m args))
      else None

(* How the class [c]'s objects answer the name [n]: what the classes of its order define, the nearest first *)
and static_binding c n =
  ignore (get (Shape c));
  let rec go = function
    | [] -> None
    | b :: r -> (match Hashtbl.find_all (cls_of b).methods n with [] -> if nested b n <> None then None else go r | ms -> Some ms) in
  go (cls_of c).mro

(* What the classes of [c]'s order hold as the attribute [n]: those down to the first whose body binds it *)
and class_values ~through c n =
  let rec upto = function
    | [] -> []
    | b :: r -> if (Hashtbl.mem (cls_of b).binds n || nested b n <> None) && not (Hashtbl.mem (s ()).deleted n) then [ b ] else b :: upto r in
  joins (List.map (fun b ->
      let v = join (get (Cattr (b, n))) (match nested b n with Some k -> get k | None -> none) in
      match through with
      | None -> v
      | Some (o, x) -> (match v with Top -> Top | Of s -> Of (S.map (function Fn f when (fn_of f).cls = None -> Bound (o, x, f) | a -> a) s)))
      (upto (cls_of c).mro))

(* What an Enum gives its members, where the class's body says it: a name is a str, the values' type is that of the constants *)
and enum_gives (k : cls) n =
  match n with
  | "name" | "_name_" -> Some Str
  | "value" -> Option.map (function `Int -> Int | `Float -> Float | `Str -> Str) (List.find_map (fun b -> Enum_twins.value_kind (cls_of b).cdef) k.mro)
  | _ -> None
(* (whether nothing stores an attribute of the name) *)
and empty_named n = Hashtbl.find_all (s ()).named n <> [] && not (List.for_all (fun k -> empty (get k)) (Hashtbl.find_all (s ()).named n))

(* A name that an object or a class answers in a way that is not followed: a special name that no class of
   its order binds, or one that a built-in exception has *)
and not_followed (k : cls) n =
  ignore (get (Shape k.cid));
  let bound () = List.exists (fun b -> Hashtbl.mem (cls_of b).binds n) k.mro in
  (special n || (k.outside && (k.enum || List.mem n exception_names))) && not (bound ())
  || k.action && List.mem n action_names

(* What a call of the function gives *)
and ret m =
  let f = fn_of m in
  if f.is_async then Top
  else match f.ret_ann with
    | Prims p when f.gen && not f.ext -> join p (one (Iter (given_by f)))
    | As_given when f.gen && not f.ext -> one (Iter (given_by f))
    | Prims p -> if f.ext then p else join p (get (Ret m))
    | As_given when not f.ext -> get (Ret m)
    | Of_param when not (f.ext || f.gen) -> in_param (get (Ret m))
    | _ -> Top

(* An object of the NamedTuple [c] is made of what the iterable [v] gives *)
and named_from c v =
  let g = own_items c 0 in
  Option.iter (fun fs ->
      let n = List.length fs in
      List.iteri (fun i _ -> add (Item (g, i)) (match as_tuples v with
          | Of x when S.for_all (function Tup (h, m) -> m = n && not (is_rest h) | _ -> false) x -> joins (List.map (function Tup (h, _) -> get (Item (h, i)) | _ -> none) (S.elements x))
          | v -> items v)) fs) (named_fields c);
  made c; one (Obj (c, 0))
(* ... of these arguments, over [before] where it is a _replace() *)
and named_made ?(replaced = false) c (pos : v list) kw ~star =
  let fs = Option.get (named_fields c) and g = own_items c 0 in
  if star || replaced && pos <> [] then (named_open c; goes ~star (pos @ List.map snd kw))
  else begin
    List.iteri (fun i f -> match List.nth_opt pos i, List.assoc_opt f kw with
        | Some v, _ | None, Some v -> add (Item (g, i)) v
        | None, None -> if not replaced then add (Item (g, i)) (class_values ~through:None c f)) fs;
    (* (one that is no field: a TypeError) *)
    List.iter (fun (k, v) -> if not (List.mem k fs) then leave v) kw
  end;
  made c; one (Obj (c, 0))

and wild_read n =
  let s = s () in
  if not (Hashtbl.mem s.wild_read n) then begin
    Hashtbl.replace s.wild_read n ();
    if List.mem n named_makers then for c = 0 to s.ncls - 1 do named_open c done;
    List.iter (fun c -> Option.iter (fun k -> leave (get k)) (field_at c n)) (List.init s.ncls Fun.id);
    List.iter (fun k -> leave (place k).v) (Hashtbl.find_all s.named n);
    List.iter (fun m -> open_fn ~self:true m) (Hashtbl.find_all s.methods_named n)
  end

and attribute v n =
  if v = Top then (if n = "__class__" then types_asked (); wild_read n; Top)
  else joins (List.map (fun a -> match a with
      | Obj (c, x) ->
        let k = cls_of c in
        if k.opaque then (wild_read n; Top)
        else if field_at c n <> None then get (Option.get (field_at c n))
        else if named_fields c <> None && List.mem n named_own then (if List.mem n named_makers then named_open c; items_leave (own_items c 0); Top)
        else begin
          let found = match static_binding c n with
            | Some ms -> joins (List.map (fun m -> let f = fn_of m in match f.kind with
                | Getter -> call_fn (inst m x) [ one a ] [] ~star:false
                | Plain | Setter -> one (Bound (c, x, m))
                | Static -> one (Fn m)
                | Class_method -> one (Bound_cls (c, m))) ms)
            | None -> none in
          let r = joins [ found; get (Field (c, x, n)); get (Wild n); named_later c n; class_later c n; class_values ~through:(Some (c, x)) c n ] in
          (* (a list's method as a value) *)
          if k.below_list && (List.mem n list_names || special n && empty r) then (leave_atom a; Top) else
          (match if k.enum && empty r && not (empty_named "_value_") then enum_gives k n else None with
           | Some a -> one a
           | None -> if not_followed k n then (leave r; Top) else r)
        end
      | Cls c ->
        let k = cls_of c in
        if k.opaque then (wild_read n; Top)
        else if field_at c n <> None || named_fields c <> None && List.mem n named_own then (if List.mem n named_makers then named_open c; Top)
        else begin
          let found = match static_binding c n with
            | Some ms -> joins (List.map (fun m -> let f = fn_of m in match f.kind with
                | Class_method -> one (Bound_cls (c, m))
                | Getter | Setter -> Top
                | Plain | Static -> one (Fn m)) ms)
            | None -> none in
          let slot = List.exists (fun b -> let b = (cls_of b).cdef in match slots b with Some l -> List.mem n l | None -> false) k.mro in
          let found = if slot then Top else found in
          let r = joins [ found; get (Wild n); class_later c n; (if k.any_makes then named_later c n else none); class_values ~through:None c n ] in
          if not_followed k n then (leave r; Top) else r
        end
      | None_ when not (special n) -> none   (* (an AttributeError) *)
      | Std (m, c) ->
        (match (match get (Wild n) with
             | Of w when S.is_empty w ->
               if (m, c) = ("argparse", "Namespace") && not (special n) then parsed n
               else if m = "argparse" && parses n then one (Meth (Std (m, c), n))
               else std_member ~called:false m c n
             | _ -> Top) with
         | Top -> if not (List.mem (m, c) only_holds) then put_out m; Top
         | v -> v)
      | Fn _ | Bound _ | Bound_cls _ when n = "__name__" || n = "__qualname__" -> one Str   (* (that nothing but a str is stored into) *)
      | (Lst _ | Dct _ | St _ | Str | Bytes) as a when not (special n) -> one (Meth (a, n))
      | a -> leave_atom a; Top   (* (a method of a built-in type as a value: it may change a list as it is called) *)) (atoms v))

(* -- names that are computed: setattr(o, n, v), getattr(o, n), vars(o) --

   Of an object of a known class, any attribute of that class's objects. Of what may be anything, of each class of which an object
   is where it is not followed, or comes there later (read_computed): the others' are followed, so that none of them is there. *)

(* The class of the program that the expression [e] is surely an object of, or of one below it, though what it holds is not followed: a parameter with
   the class as its hint, which the program checks, a method's own object, a local that is made once, by a call of the class *)
and class_of_object (ctx : ctx) (e : A.expr) : string option =
  let s = s () in
  (* (not a Protocol, which an object of any class may be: its bases say it) *)
  let of_program ?(made = false) u (h : A.expr) = match h.desc with
    | A.Name n | A.Constant (A.Str n) -> (match global u n 0 with
        | Place (Glob (m, x)) -> (match Hashtbl.find_opt s.by_cname m with
            | Some v when not v.std ->
              let same (d : A.expr) = transparent d || (match d.desc with
                  | A.Name ("dataclass" | "total_ordering") | A.Call ({ desc = A.Name "dataclass"; _ }, _, _) -> true | _ -> false) in
              let protocol (b : A.expr) = W.exists_expr (fun (e : A.expr) -> match e.desc with A.Name "Protocol" | A.Attribute (_, "Protocol") -> true | _ -> false) b in
              let one = List.filter_map (fun (st : A.stmt) -> match st.s with A.ClassDef k when k.cname = x -> Some k | _ -> None) v.ast.body in
              (match one with
               | [ k ] when not (List.exists protocol k.bases) && (not made || List.for_all same k.cdecorators) -> Some (Syntax.Nested.own_name x)
               | _ -> None)
            | _ -> None)
        | _ -> None)
    | _ -> None in
  match e.desc with
  | A.Name n -> (match resolve ctx n with
      | Place (Var (id, n)) ->
        let f = fn_of id in
        (match f.body with
         | Def d when fixed id n ->
           (match List.find_opt (fun (x : A.arg) -> x.name = n) (params d.fargs @ d.fargs.kwonlyargs), f.cls with
            | Some { annotation = Some h; _ }, _ -> of_program f.u h
            | Some x, Some c when (f.kind = Plain || f.kind = Getter || f.kind = Setter) && (match params d.fargs with p :: _ -> p == x | [] -> false) ->
              Some (Syntax.Nested.own_name (cls_of c).cdef.cname)
            | _ -> None)
         | Def d when not (Hashtbl.mem (rebound f.orig) n) && not (List.exists (fun (x : A.arg) -> x.name = n) (all_params d.fargs)) ->
           let given = ref [] and others = ref false in
           every_stmt (fun x -> match x.s with
               | A.Assign ([ { desc = A.Name m; _ } ], { desc = A.Call (c, _, _); _ }) when m = n -> given := c :: !given
               | _ -> if Hashtbl.mem (binds [ { x with s = (match x.s with
                   | A.FunctionDef d -> A.FunctionDef { d with body = [] }
                   | A.If (c, _, _) -> A.If (c, [], []) | A.For (t, i, _, _) -> A.For (t, i, [], []) | A.While (c, _, _) -> A.While (c, [], [])
                   | A.With (i, _) -> A.With (i, [])
                   | A.Try (_, hs, _, _) -> A.Try ([], List.map (fun (h : A.handler) -> { h with hbody = [] }) hs, [], [])
                   | s -> s) } ]) n then others := true) d.body;
           (match !given with
            (* (what the class gives is its object: no __new__, and no decorator that gives another thing) *)
            | [ ({ desc = A.Name _; _ } as c) ] when not !others && not (Hashtbl.mem s.methods_named "__new__") -> of_program ~made:true f.u c
            | _ -> None)
         | _ -> None)
      | _ -> None)
  | _ -> None

(* ... "" where that is not known, of what [e] gives, [v] *)
and surely (ctx : ctx) (e : A.expr) v = if v = Top then Option.value (class_of_object ctx e) ~default:"" else ""

(* An attribute of the name [n] may be taken away: what a class above has under it may show again *)
and deletes n =
  if not (Hashtbl.mem (s ()).deleted n) then begin
    Hashtbl.replace (s ()).deleted n ();
    List.iter touch (Hashtbl.find_all (s ()).named n)
  end
and fresh_list (ctx : ctx) (e : A.expr) v = let g = site (fn_of ctx.f).u e.loc 0 in add (Elem g) v; one (Lst g)

(* globals() of the module [u]: each of its variables goes where it is not followed *)
and all_globals (u : unit_in) =
  let s = s () in
  if not (Hashtbl.mem s.globals_out u.cname) then begin
    Hashtbl.replace s.globals_out u.cname ();
    List.iter leave (Hashtbl.fold (fun k (p : place) l -> match k with Glob (m, _) when m = u.cname -> p.v :: l | _ -> l) s.places [])
  end

(* vars(o), o.__dict__ *)
and dict_of (ctx : ctx) (e : A.expr) (o : A.expr) (v : v) =
  let s = s () in
  let only = surely ctx o v in
  computes ctx e { e with desc = A.Name "vars" } v only [ "" ];
  match v with
  | Top -> if not (List.mem only s.only_dicts) then (s.only_dicts <- only :: s.only_dicts; all_computed ())
  | Of l -> S.iter (function
      | Obj (c, _) -> ignore (get (Shape c)); dict_read c
      | Std ("argparse", "Namespace") as a -> if not (Hashtbl.mem only_read ((fn_of ctx.f).u.cname, e.loc)) then (unparsed ~known:true (); leave_atom a)
      (* (which nothing stores into) *)
      | Cls c when not (cls_of c).opaque ->
        ignore (get (Shape c));
        Hashtbl.replace s.named_reads c ();
        leave_atom (Cls c);
        Hashtbl.iter (fun n () -> dict_shows c n) (cls_of c).binds
      | a -> leave_atom a) l

(* -- what argparse's parse_args() gives ------------------------------------------------------

   An object that holds under each name what some add_argument() of the program says: `type`, `default`, `action`, `nargs`, `const`. Which parser it is of
   is not asked: a name holds what any of the program's parsers may put there, subcommands and groups too, and what the program stores there itself
   (Parsed). Where the program does something else to a parser or an action, every name holds anything (unparsed); what the parsers' text says of
   that is asked at the start (plain_parsers), what becomes of them at the end (parsers_astray). Numbers, texts, bools and None alone are told: a
   list that argparse makes is one of dynamic code's. *)
and unparsed ?(known = false) () =
  (* (an action that is not followed has what parse_args() fills; [known]: only a name or a value is not known) *)
  if not known then add (Parsed "=*") Top;
  if !why && empty (get (Parsed "*")) then prerr_endline (Printf.sprintf "flow: what argparse gives is not known (at %s)" (if (s ()).cur < 0 then "-" else Printf.sprintf "%s:%d" (Filename.basename (fn_of (s ()).cur).u.path) !at_line));
  add (Parsed "*") Top
and as_parsed v = match v with
  | Of x when S.for_all (function Int | Float | Bool | Str | None_ -> true | _ -> false) x -> v
  | _ -> Top
and parsed n =
  let s = s () in
  ignore (get1 (Wild "*"));
  let later = match Hashtbl.find_opt s.stars (-1) with Some ps -> begins_so n ps | None -> false in
  if later || not (empty (get (Parsed "*"))) then Top else get (Parsed n)

(* argparse puts [v] under the name [n] into what parse_args() fills *)
(* ([there]: into an object that has the name already, where the default is not) *)
and puts ?(kind = Put) ?there n v =
  let s = s () in
  (match Hashtbl.find_opt s.dests n with
   | Some k when k >= kind -> ()
   | _ -> Hashtbl.replace s.dests n kind; touch (Parsed "="));
  add (Parsed ("=" ^ n)) v;
  add (Parsed ("+" ^ n)) (Option.value there ~default:v)

(* Whether each object of the class has an attribute [n] before anything but its own __init__ has the object: a name of a class body, or one that
   __init__ stores before it does anything with `self` but store into it and read from it *)
and has_surely c n =
  let s = s () in
  let mro = (cls_of c).mro in
  let rec leaks me (e : A.expr) = match e.desc with
    | A.Name x -> x = me
    | A.Call ({ desc = A.Attribute ({ desc = A.Name x; _ }, _); _ }, _, _) when x = me -> true
    | A.Attribute ({ desc = A.Name _; _ }, _) -> false
    | A.Lambda _ | A.Yield _ | A.YieldFrom _ | A.Await _ -> true
    | _ -> List.exists (leaks me) (W.children e) in
  (* (the order of the classes from [order] on: what its first __init__ does. Some true: it stores the name; Some false: it has ended without; None: it does not say) *)
  let rec init order = match order with
    | [] -> Some false
    | b :: rest -> (match Hashtbl.find_all (cls_of b).methods "__init__" with
        | [] -> if Hashtbl.mem (cls_of b).binds "__init__" then None else init rest
        | [ m ] -> (match (fn_of m).body with Def d when not (fn_of m).gen -> body (self_name (fn_of m)) rest d.body | _ -> None)
        | _ -> None)
  and body me rest = function
    | [] -> Some false
    | (x : A.stmt) :: more ->
      let itself (t : A.expr) = t.desc = A.Attribute (A.mk (A.Name me) t.loc, n) || (match t.desc with A.Attribute ({ desc = A.Name y; _ }, m) -> y = me && m = n | _ -> false) in
      let plain (t : A.expr) = match t.desc with A.Attribute ({ desc = A.Name _; _ }, _) | A.Name _ -> true | _ -> false in
      (match x.s with
       | A.Assign (ts, v) when not (leaks me v) && List.for_all plain ts && not (List.exists (fun (t : A.expr) -> t.desc = A.Name me) ts) ->
         if List.exists itself ts then Some true else body me rest more
       | A.AnnAssign (t, _, Some v, _) when not (leaks me v) && plain t && t.desc <> A.Name me -> if itself t then Some true else body me rest more
       | A.Expr { desc = A.Constant _; _ } | A.Pass -> body me rest more
       | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, "__init__"); _ }, xs, ks); _ }
         when not (List.exists (leaks me) xs || List.exists (fun (k : A.keyword) -> leaks me k.value) ks) ->
         (match init rest with Some false -> body me rest more | r -> r)
       | _ -> None) in
  ignore (get (Shape c)); ignore (get1 (Field (c, 0, "*")));
  (* (a property may raise the AttributeError that says there is none) *)
  let in_body b = List.exists (fun (x : A.stmt) -> match x.s with
      | A.Assign (ts, _) -> List.exists (fun (t : A.expr) -> t.desc = A.Name n) ts
      | A.AnnAssign (t, _, Some _, _) -> t.desc = A.Name n
      | A.FunctionDef d -> d.fname = n && d.decorators = []
      | _ -> false) (cls_of b).cdef.cbody in
  let getter = List.exists (fun b -> List.exists (fun m -> (fn_of m).kind = Getter) (Hashtbl.find_all (cls_of b).methods n)) mro in
  not (getter || Hashtbl.mem s.deleted n || Hashtbl.mem s.any_dict c || Lazy.force s.made_bare)
  && empty (joins (class_later c "__init__" :: List.map (fun b -> get (Cattr (b, "__init__"))) mro))
  && (List.exists in_body mro || init mro = Some true)

(* parse_args() stores into [v], an object that the program gives it, each of those names. It asks first whether the object has one *)
and fills v =
  let s = s () in
  let apart = match v with Top -> v | Of x -> Of (S.filter (function None_ | Std ("argparse", "Namespace") -> false | _ -> true) x) in
  (* (one of argparse's own that the program made: what the first defaults are, as a wrong command line leaves them) *)
  (match v with
   | Of x when S.mem (Std ("argparse", "Namespace")) x ->
     ignore (get1 (Parsed "="));
     Hashtbl.iter (fun n _ -> add (Parsed n) (get (Parsed ("=" ^ n)))) (Hashtbl.copy s.dests)
   | _ -> ());
  if not (empty apart) then begin
    ignore (get1 (Wild "*")); ignore (get1 (Parsed "="));
    add (Parsed "=<objects>") apart;
    List.iter (fun c -> if not (Hashtbl.mem s.filled c) then Hashtbl.replace s.filled c ())
      (match apart with Top -> [ -1 ] | Of x -> List.filter_map (function Obj (c, _) | Cls c -> Some c | _ -> Some (-1)) (S.elements x));
    if not (empty (get (Parsed "=*"))) then (leave apart; store_named apart "" [ "" ] Top)
    else if not (empty (get (Parsed "*"))) then store_named apart "" [ "" ] Top
    else
      Hashtbl.iter (fun n kind ->
          List.iter (fun (apart, given) ->
          let old = match kind with Put -> ignore (attribute apart n); none | One_more | Longer -> attribute apart n in
          let more = match kind, old with
            | Put, _ -> none
            | One_more, Of x when S.for_all (function Int | Bool | None_ -> true | _ -> false) x -> if S.is_empty x then none else one Int
            | One_more, Of x when S.for_all (function Int | Bool | None_ | Float -> true | _ -> false) x -> Of (S.of_list [ Int; Float ])
            | _ -> leave old; Top in
          Hashtbl.replace s.by_name n ();
          let v = join more (get (Parsed (given ^ n))) in
          store apart n v;
          store_named apart "" [ exactly n ] v)
            (match apart with
             | Top -> [ (Top, "=") ]
             | Of x -> List.map (fun a -> (one a, match a with Obj (c, _) when not (cls_of c).opaque && empty (get (Parsed "=<parsers>")) && has_surely c n -> "+" | _ -> "=")) (S.elements x)))
        (Hashtbl.copy s.dests)
  end

(* -- an action of the program's own, `class Up(argparse.Action)` --

   argparse makes its object with what add_argument() is given, and calls it with the parser, what it fills, the values and the option as it is on the
   command line. The names that it stores by `self.dest` are those of the arguments that have it for an action. *)

(* The classes that `action=...` gives: None where it may be another thing *)
and own_actions (ctx : ctx) (kws : A.keyword list) =
  match List.find_opt (fun (k : A.keyword) -> k.arg = Some "action") kws with
  | None | Some { value = { desc = A.Constant _; _ }; _ } -> None
  | Some k -> (match eval ctx k.value with
      | Of x when S.for_all (function Cls c -> (cls_of c).action && not (cls_of c).opaque | _ -> false) x -> Some (List.filter_map (function Cls c -> Some c | _ -> None) (S.elements x))
      | _ -> None)
(* Whether the objects of the class have the [n] that add_argument() is given (`dest`, `default`), as far as the program goes: each __init__ hands it on once, and nothing stores another *)
and keeps_given c n =
  let s = s () in
  let hands (d : A.funcdef) =
    let calls = ref [] and spread = ref 0 and uses = ref 0 in
    let kwarg = match d.fargs.kwarg with Some k -> k.name | None -> "" in
    exprs_in (fun e -> match e.desc with
        | A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, "__init__"); _ }, xs, ks) -> calls := (xs, ks) :: !calls
        | A.Name x when x = kwarg && x <> "" -> incr uses
        | _ -> ()) d.body;
    let own = List.exists (fun (a : A.arg) -> a.name = n) (all_params d.fargs) and bound = Hashtbl.mem (W.assigned_names d.body) in
    match !calls with
    | [ (xs, ks) ] when List.for_all (fun (x : A.expr) -> match x.desc with A.Starred _ -> false | _ -> true) xs ->
      let itself (x : A.expr) = x.desc = A.Name n && own && not (bound n) in
      List.iter (fun (k : A.keyword) -> if k.arg = None then (if k.value.desc = A.Name kwarg then incr spread else spread := 10)) ks;
      let order = [ "option_strings"; "dest"; "nargs"; "const"; "default" ] in
      (match List.find_opt (fun (m, _) -> m = n) (List.filteri (fun i _ -> i < List.length xs) (List.mapi (fun i m -> (m, i)) order)) with
       | Some (_, i) -> itself (List.nth xs i)
       | None -> List.length xs <= List.length order
                 && (match List.find_opt (fun (k : A.keyword) -> k.arg = Some n) ks with
                     | Some k -> itself k.value
                     | None -> not own && !spread = 1 && !uses = 1 && not (bound kwarg)))
    | _ -> false in
  let inits = List.concat_map (fun b -> Hashtbl.find_all (cls_of b).methods "__init__") (cls_of c).mro in
  let other = joins (get (Wild n) :: named_later c n :: List.map (fun b -> get (Field (b, 0, n))) (cls_of c).mro) in
  ignore (get (Shape c)); ignore s;
  empty other && List.for_all (fun m -> match (fn_of m).body with Def d -> hands d | _ -> false) inits
  && not (List.exists (fun b -> let k = cls_of b in Hashtbl.mem k.binds "__init__" && Hashtbl.find_all k.methods "__init__" = []) (cls_of c).mro)

(* add_argument(..., action=C): argparse makes an object of [c], and calls it *)
and acts (ctx : ctx) (e : A.expr option) c dest values (kws : A.keyword list) =
  let s = s () in
  let u = (fn_of ctx.f).u in
  let self = one (Obj (c, 0)) in
  let key = Parsed ("=<dests>" ^ string_of_int c) in
  (match dest with
   | Some d ->
     let known = Option.value (Hashtbl.find_opt s.act_dests c) ~default:[] in
     if not (List.mem d known) then (Hashtbl.replace s.act_dests c (d :: known); touch key)
   | None -> add key Top);
  made c; lib_uses c;
  let at = match e with Some e -> e.loc | None -> (cls_of c).cloc in
  (* (a list that argparse makes: one of dynamic code's) *)
  let strings = let g = site u at 21 in Hashtbl.replace s.leaky (Sites (whole_site g)) (); add ~quiet:true (Elem g) Top; one (Lst g) in
  let given = List.filter_map (fun (k : A.keyword) -> match k.arg with
      | Some n when not (List.mem n [ "action"; "dest" ]) -> Some (n, eval ctx k.value) | _ -> None) kws in
  (* (set_defaults() says another, argument_default one for all: unparsed) *)
  let given = if empty (get (Parsed "=<defaults>")) then given else ("default", Top) :: List.remove_assoc "default" given in
  let given = if List.mem_assoc "required" given then given else ("required", one Bool) :: given in
  List.iter (fun m ->
      let takes n = (args_of (fn_of m)).kwarg <> None || List.exists (fun (a : A.arg) -> a.name = n) (all_params (args_of (fn_of m))) in
      ignore (call_fn m [ self ] (("option_strings", strings) :: ("dest", one Str) :: List.filter (fun (n, _) -> n <> "required" || takes n) given) ~star:false))
    (Option.value (static_binding c "__init__") ~default:[]);
  let values = if static_binding c "__init__" = None && List.for_all (keeps_given c) [ "nargs"; "type"; "const"; "default"; "choices" ] then values else Top in
  let parser_ = std_object "argparse" "ArgumentParser" in
  let filled = join (std_object "argparse" "Namespace") (get (Parsed "=<objects>")) in
  let call = attribute self "__call__" in
  ignore (call_value call [ parser_; filled; values; Of (S.of_list [ Str; None_ ]) ] [] ~star:false)

(* The names that `self.dest` of such a class's method may be *)
and dests_of (ctx : ctx) (e : A.expr) = match e.desc with
  | A.Attribute ({ desc = A.Name x; _ }, "dest") ->
    let f = fn_of ctx.f in
    (match f.cls with
     | Some c when (cls_of c).action && f.kind = Plain && x = self_name f && not (Hashtbl.mem (match f.body with Def d -> W.assigned_names d.body | _ -> Hashtbl.create 1) x) ->
       (match get (Var (ctx.f, x)) with
        | Of o when S.for_all (function Obj (c, _) -> (cls_of c).action && not (cls_of c).opaque | _ -> false) o ->
          let cs = List.filter_map (function Obj (c, _) -> Some c | _ -> None) (S.elements o) in
          if List.for_all (fun c -> empty (get (Parsed ("=<dests>" ^ string_of_int c))) && keeps_given c "dest") cs
          then Some (List.sort_uniq compare (List.concat_map (fun c -> Option.value (Hashtbl.find_opt (s ()).act_dests c) ~default:[]) cs))
          else None
        | _ -> None)
     | _ -> None)
  | _ -> None

(* A call of a parser's parse_args() and the like: what it gives is the object that it fills, its own where the program gives none *)
and parses n = List.mem n [ "parse_args"; "parse_known_args"; "parse_intermixed_args"; "parse_known_intermixed_args" ]
and parse_called (ctx : ctx) (e : A.expr) n (pos : v list) (kw : (string * v) list) =
  let u = (fn_of ctx.f).u in
  let line = match pos with x :: _ -> Some x | [] -> List.assoc_opt "args" kw in
  Option.iter (fun v -> given_to "argparse" v; goes ~star:false [ v ]) line;
  let given = match pos with _ :: x :: _ -> Some x | _ -> List.assoc_opt "namespace" kw in
  Option.iter fills given;
  let own = std_object "argparse" "Namespace" in
  let result = match given with
    | None -> own
    | Some Top -> Top
    | Some (Of x) when S.mem None_ x -> join own (Of (S.remove None_ x))
    | Some v -> v in
  if List.mem n [ "parse_known_args"; "parse_known_intermixed_args" ] then begin
    let t = site u e.loc 0 and l = site u e.loc 1 in
    add (Elem l) (one Str); add (Item (t, 0)) result; add (Item (t, 1)) (one (Lst l));
    one (Tup (t, 2))
  end else result

(* argparse's own name that the expression is: SUPPRESS *)
and of_argparse (ctx : ctx) (e : A.expr) = match e.desc with
  | A.Name n -> (match resolve ctx n with
      | Place (Glob (m, x)) -> (match Hashtbl.find_opt (s ()).by_cname m with Some u when u.py = "argparse" -> Some (match String.rindex_opt x '.' with Some i -> String.sub x (i + 1) (String.length x - i - 1) | None -> x) | _ -> None)
      | _ -> None)
  | _ -> None

(* add_argument(...) *)
and adds_argument ?at (ctx : ctx) (args : A.expr list) (kws : A.keyword list) =
  let text (e : A.expr) = match e.desc with A.Constant (A.Str t) -> Some t | _ -> None in
  let kw n = List.find_map (fun (k : A.keyword) -> if k.arg = Some n then Some k.value else None) kws in
  let names = List.filter_map text args in
  let suppressed e = of_argparse ctx e = Some "SUPPRESS" in
  let action = match kw "action" with
    | None -> Some "store"
    | Some e -> (match text e with Some t -> Some t | None ->
        if of_argparse ctx e = Some "BooleanOptionalAction" then Some "optional" else if own_actions ctx kws <> None then Some "own" else None) in
  let own = Option.value (own_actions ctx kws) ~default:[] in
  let nothing_known () = List.iter (fun c -> acts ctx at c None Top kws) own in
  let optional = List.exists (String.starts_with ~prefix:"-") names in
  let bare n =
    let rec from i = if i < String.length n && n.[i] = '-' then from (i + 1) else i in
    let i = from 0 in
    String.map (fun c -> if c = '-' then '_' else c) (String.sub n i (String.length n - i)) in
  let dest = match kw "dest" with
    | Some e when suppressed e -> Some None
    | Some e -> Option.map Option.some (text e)
    | None when not optional -> (match names with [ n ] -> Some (Some n) | _ -> None)
    | None -> let long = List.filter (String.starts_with ~prefix:"--") names in
      Some (Some (bare (match long with n :: _ -> n | [] -> List.hd names))) in
  if List.length names <> List.length args || List.exists (fun (k : A.keyword) -> k.arg = None) kws then begin
    nothing_known ();
    unparsed ~known:(action <> None && List.for_all (fun (k : A.keyword) -> k.arg <> None) kws
                     && List.for_all (fun (x : A.expr) -> match x.desc with A.Starred _ -> false | _ -> true) args) ()
  end
  else match action, dest with
    | Some ("help" | "version"), _ -> ()
    | _, Some None -> nothing_known ()
    | None, _ -> unparsed ()
    | _, None -> nothing_known (); unparsed ~known:true ()
    | Some action, Some (Some dest) ->
      let ev e = eval ctx e in
      let typed = lazy (match kw "type" with
          | None | Some { desc = A.Constant A.None_; _ } -> one Str
          | Some { desc = A.Name n; _ } when (match resolve ctx n with Builtin _ -> true | _ -> false) ->
            (match n with "int" -> one Int | "float" -> one Float | "str" -> one Str | "bool" -> one Bool | _ -> Top)
          | Some e -> (match ev e with
              | Of x as f when not (S.is_empty x) && S.for_all (function Fn f -> not (fn_of f).ext && not (fn_of f).is_async | Bound _ | Bound_cls _ -> true | _ -> false) x -> as_parsed (call_value f [ one Str ] [] ~star:false)
              | Of x when S.is_empty x -> none
              | _ -> Top)) in
      (* (a text that is a default is converted as one that is given) *)
      let converted v = match v with
        | Of x when S.mem Str x -> join0 (Of (S.remove Str x)) (Lazy.force typed)
        | v -> v in
      let given ~absent n = match kw n with
        | None -> absent
        | Some e when suppressed e -> none
        | Some e -> converted (as_parsed (ev e)) in
      let required = match kw "required" with Some { desc = A.Constant (A.Bool true); _ } -> true | _ -> false in
      let default ~absent () = if required then none else given ~absent "default" in
      let v = match action with
        | "own" when own = [] -> none   (* (the class is not known yet) *)
        | "own" ->
          let values = match kw "nargs" with
            | None -> Lazy.force typed
            | Some e when text e = Some "?" -> join0 (Lazy.force typed) (join0 (given ~absent:(one None_) "const") (default ~absent:(one None_) ()))
            | _ -> Top in
          List.iter (fun c -> acts ctx at c (Some dest) values kws) own;
          if List.for_all (fun c -> keeps_given c "default") own then given ~absent:(one None_) "default" else Top
        | "store" ->
          let nargs = match kw "nargs" with None | Some { desc = A.Constant A.None_; _ } -> `One | Some e -> (match text e with Some "?" -> `Maybe | _ -> `Several) in
          (match nargs with
           | `One -> join0 (Lazy.force typed) (if optional then default ~absent:(one None_) () else none)
           | `Maybe -> join0 (Lazy.force typed) (join0 (given ~absent:(one None_) "const") (default ~absent:(one None_) ()))
           | `Several -> Top)
        | "store_true" | "store_false" -> join0 (one Bool) (default ~absent:(one Bool) ())
        | "optional" -> join0 (one Bool) (default ~absent:(one None_) ())
        | "store_const" -> join0 (given ~absent:(one None_) "const") (default ~absent:(one None_) ())
        | "count" -> (match given ~absent:(one None_) "default" with
            | Of x when S.for_all (function Int | Bool | None_ -> true | _ -> false) x -> join0 (one Int) (default ~absent:(one None_) ())
            | _ -> Top)
        | _ -> Top in
      if action <> "own" || own <> [] then add (Parsed dest) v;
      (* (the default is there first as it is written, whatever follows, and stays where the command line is wrong) *)
      let first = match kw "default" with
        | Some e when suppressed e -> none
        | Some e -> as_parsed (ev e)
        | None -> if action = "store_true" || action = "store_false" then one Bool else one None_ in
      if action <> "own" || own <> [] then
      puts ~kind:(match action with "count" -> One_more | "append" | "append_const" | "extend" -> Longer | _ -> Put)
          ~there:(match action with
              (* (a default that is a text is converted where the object holds that very text) *)
              | "store" -> (match kw "nargs" with
                  | None | Some { desc = A.Constant A.None_; _ } -> Lazy.force typed
                  | Some e when text e = Some "?" -> join0 (Lazy.force typed) (join0 (given ~absent:(one None_) "const") (if optional then none else default ~absent:(one None_) ()))
                  | _ -> Top)
              | "store_true" | "store_false" | "optional" -> one Bool
              | "store_const" -> given ~absent:(one None_) "const"
              | "own" when kw "type" <> None -> Lazy.force typed
              | "count" | "own" -> none
              | _ -> Top) dest (join first v);
      if not (List.mem action [ "store"; "store_true"; "store_false"; "optional"; "store_const"; "count"; "append"; "append_const"; "extend"; "own" ]) then unparsed ()

(* What is called of a parser, a group of its or the like, or of what may be one *)
and parser_called ?at (ctx : ctx) n (args : A.expr list) (kws : A.keyword list) =
  match n with
  | "add_argument" -> adds_argument ?at ctx args kws
  | "set_defaults" ->
    add (Parsed "=<defaults>") (one Int);
    List.iter (fun (k : A.keyword) -> match k.arg with
        | Some n -> let v = as_parsed (eval ctx k.value) in add (Parsed n) v; puts ~there:none n v
        | None -> unparsed ~known:true ()) kws
  | "add_subparsers" ->
    add (Parsed "=<parsers>") (one Int);
    (match List.find_opt (fun (k : A.keyword) -> k.arg = Some "dest") kws with
     | None when args = [] && List.for_all (fun (k : A.keyword) -> k.arg <> None && k.arg <> Some "action") kws -> ()
     | Some { value = { desc = A.Constant (A.Str d); _ }; _ } when args = [] && List.for_all (fun (k : A.keyword) -> k.arg <> None && k.arg <> Some "action") kws ->
       let required = List.exists (fun (k : A.keyword) -> k.arg = Some "required" && k.value.desc = A.Constant (A.Bool true)) kws in
       add (Parsed d) (if required then one Str else Of (S.of_list [ Str; None_ ]));
       puts d (Of (S.of_list [ Str; None_ ]))
     | _ -> unparsed ())
  | "register" -> unparsed ()
  | _ -> ()

and store v n x =
  if v = Top then begin
    let s = s () in
    if not (Hashtbl.mem s.wild_stored n) then begin
      Hashtbl.replace s.wild_stored n ();
      List.iter (fun m -> if (fn_of m).kind = Setter then open_fn ~self:true m) (Hashtbl.find_all s.methods_named n)
    end;
    (* (the object may be a library's, whose own code reads it: a defaultdict calls its default_factory) *)
    add (Wild n) x; to_named n x; goes ~star:false [ x ]
  end
  else List.iter (function
      | Std ("argparse", "Namespace") ->
        add (Parsed n) (as_parsed x); leave x;
        (* (a subcommand's results, which an action of the program's may have put there, are copied into what parse_args() fills) *)
        if not (empty (get (Parsed "=<parsers>"))) then puts n (as_parsed x)
      | Std (m, _) ->
        if m = "argparse" && not (List.mem n [ "description"; "epilog"; "usage"; "prog"; "help"; "metavar"; "title"; "choices"; "formatter_class" ]) then unparsed ();
        given_to m x; leave x
      | Obj (c, o) ->
        let k = cls_of c in
        if k.opaque then (add (Wild n) x; goes ~star:false [ x ])
        else (match List.find_map (fun b -> match Hashtbl.find_all (cls_of b).setters n with [] -> None | ms -> Some ms) k.mro with
            | Some ms ->
              List.iter (fun m -> ignore (call_fn (inst m o) [ one (Obj (c, o)); x ] [] ~star:false)) ms;
              (* (a class attribute over the property, `C.n = v`: then the object has its own) *)
              if List.exists (fun b -> not (empty (get (Cattr (b, n))))) k.mro then add (Field (c, o, n)) x
            | None -> add (Field (c, o, n)) x)
      | Cls c -> if (cls_of c).opaque then (add (Wild n) x; goes ~star:false [ x ]) else add (Cattr (c, n)) x
      | _ -> leave x) (atoms v)

(* getattr(o, n) of a name that is computed, each of which it may be begins with one of [prefixes]: what the attributes of those names hold. One that
   may begin with "_" may be what every object has (`__class__`, `__dict__`, `__init__`) *)
and read_named v only prefixes =
  let s = s () in
  ignore (get1 (Wild "*"));
  let every = List.exists (fun p -> p = "" || String.starts_with ~prefix:"_" p && String.length p < 3 && String.starts_with ~prefix:p "__" || String.starts_with ~prefix:"__" p) prefixes in
  let of_atom a = match a with
    | Obj (c, _) | Cls c when not (cls_of c).opaque ->
      let k = cls_of c in
      Hashtbl.replace s.named_reads c ();
      ignore (get (Shape c));
      let names = Hashtbl.create 16 in
      let note n = if begins_so n prefixes then Hashtbl.replace names n () in
      List.iter (fun b -> let k = cls_of b in
                  Hashtbl.iter (fun n _ -> note n) k.methods; Hashtbl.iter (fun n () -> note n) k.binds) k.mro;
      Hashtbl.iter (fun n keys -> match keys with Field (d, _, _) when d = c -> note n | _ -> ()) s.named;
      (* (a NamedTuple's fields, and what every one has: `getattr(P, "_ma" + "ke")` makes one of anything) *)
      Option.iter (fun fs -> List.iter note (fs @ named_own)) (named_fields c);
      let star = Option.value (Hashtbl.find_opt s.stars c) ~default:[] in
      let stored = joins (List.map (fun p -> if List.exists (meet p) prefixes then get (Field (c, 0, "*" ^ p)) else none) star) in
      joins (stored :: (if (k.outside || k.action) then Top else none) :: Hashtbl.fold (fun n () l -> if String.starts_with ~prefix:"*" n then l else attribute (one a) n :: l) names [])
    | None_ when not every -> none
    | Std (m, c) -> if not (List.mem (m, c) only_holds) then put_out m; Top
    | (Int | Float | Bool | Str | Bytes | Barr | Range) when not every -> Top
    | a -> leave_atom a; Top in
  match v with
  | Of x -> let r = joins (List.map of_atom (S.elements x)) in if every && not (S.is_empty x) then join r Top else r
  | Top ->
    let fresh = List.filter (fun p -> not (List.mem p s.any_reads || List.mem (only, p) s.only_reads)) prefixes in
    if fresh <> [] then begin
      if only = "" then s.any_reads <- fresh @ s.any_reads else s.only_reads <- List.map (fun p -> (only, p)) fresh @ s.only_reads;
      types_asked ();
      all_computed ()
    end;
    Top

(* hasattr(o, n) of such a name: the properties run, and nothing gets what the object holds *)
and has_named v prefixes =
  let s = s () in
  ignore (get1 (Wild "*"));
  let getters c = Hashtbl.fold (fun n m l -> if (fn_of m).kind = Getter && begins_so n prefixes then m :: l else l) (cls_of c).methods [] in
  match v with
  | Top -> for c = 0 to s.ncls - 1 do List.iter (fun m -> open_fn ~self:true m) (getters c) done
  | Of os -> S.iter (function
      | Obj (c, o) when not (cls_of c).opaque ->
        ignore (get (Shape c));
        List.iter (fun b -> List.iter (fun m -> ignore (call_fn (inst m o) [ one (Obj (c, o)) ] [] ~star:false)) (getters b)) (cls_of c).mro
      | a -> leave_atom a) os

(* setattr(o, n, x) of such a name *)
and store_named v only prefixes x =
  let s = s () in
  ignore (get1 (Wild "*"));
  let setters c = List.concat_map (fun b -> Hashtbl.fold (fun n m l -> if begins_so n prefixes then m :: l else l) (cls_of b).setters []) (cls_of c).mro in
  match v with
  | Top when only <> "" ->
    let fresh = List.filter (fun p -> not (List.mem (only, p) s.only_stores)) prefixes in
    if fresh <> [] then (s.only_stores <- List.map (fun p -> (only, p)) fresh @ s.only_stores; all_computed ());
    to_any x; goes ~star:false [ x ]
  | Top ->
    List.iter (fun p -> star (-1) p x) prefixes;
    for c = 0 to s.ncls - 1 do List.iter (fun m -> open_fn ~self:true m) (Hashtbl.fold (fun n m l -> if begins_so n prefixes then m :: l else l) (cls_of c).setters []) done;
    to_any x; goes ~star:false [ x ]
  | Of os -> S.iter (function
      | Obj (c, o) when not (cls_of c).opaque ->
        ignore (get (Shape c));
        List.iter (fun m -> ignore (call_fn (inst m o) [ one (Obj (c, o)); x ] [] ~star:false)) (setters c);
        List.iter (fun p -> star c p x) prefixes
      | Obj _ -> List.iter (fun p -> star (-1) p x) prefixes; to_any x; goes ~star:false [ x ]
      | Std (m, c) -> if m = "argparse" then unparsed ~known:(c = "Namespace") (); given_to m x; leave x
      | Cls c when not (cls_of c).opaque ->
        ignore (get (Shape c));
        List.iter (fun p -> class_star c p x) prefixes;
        Hashtbl.iter (fun n () -> if begins_so n prefixes then add (Cattr (c, n)) x) (cls_of c).binds
      | Cls _ -> List.iter (fun p -> star (-1) p x) prefixes; to_any x; goes ~star:false [ x ]
      | a -> leave x; leave_atom a) os

(* For the report (reach_lines) *)
and computes (ctx : ctx) (e : A.expr) (f : A.expr) v only prefixes =
  let s = s () in
  let k = ((fn_of ctx.f).u.display, (A.written e.loc).line, (match f.desc with A.Name n -> n | _ -> "")) in
  let _, classes, any = match Hashtbl.find_opt s.computed_at k with
    | Some x -> x
    | None -> let x = (prefixes, Hashtbl.create 2, ref []) in Hashtbl.replace s.computed_at k x; x in
  match v with Top -> if not (List.mem only !any) then any := only :: !any | Of x -> S.iter (function Obj (c, _) | Cls c -> Hashtbl.replace classes c () | _ -> ()) x

(* What the names that an expression gives begin with: each whole name where they are all known *)
and names_of (ctx : ctx) (e : A.expr) : names_known =
  let both (a : names_known) (b : names_known) : names_known = match a, b with
    | Texts a, Texts b -> Texts (a @ b)
    | (Texts a | Begin a), (Texts b | Begin b) -> Begin (a @ b) in
  let consts (xs : A.expr list) = let ts = List.filter_map (fun (x : A.expr) -> match x.desc with A.Constant (A.Str t) -> Some t | _ -> None) xs in
    if xs <> [] && List.length ts = List.length xs then Some ts else None in
  let rec display depth (x : A.expr) = match x.desc with
    | A.Tuple xs | A.List xs -> consts xs
    (* (a tuple's items are for good; a list that has a name may be given others) *)
    | A.Name n when depth < 4 -> (match only_value ctx n with Some ({ A.desc = A.Tuple _ | A.Name _; _ } as x) -> display (depth + 1) x | _ -> None)
    | _ -> None in
  (* (a variable of the module in the module's own statements, which nothing else binds) *)
  let at_top n = match resolve ctx n with
    | Place (Glob (m, k)) -> let f = fn_of ctx.f in k = n && f.u.cname = m && (match f.body with Module _ -> true | _ -> false) && not (Hashtbl.mem (rebound f.orig) n) && empty (get (Foreign (m, n)))
    | _ -> false in
  let rec go depth (e : A.expr) = match e.desc with
    | A.Constant (A.Str t) -> Texts [ t ]
    | A.IfExp (_, a, b) when depth < 6 -> both (go (depth + 1) a) (go (depth + 1) b)
    | A.Name n when depth < 6 ->
      (match only_value ctx n with
       | Some x -> go (depth + 1) x
       | None ->
         (match List.find_opt (fun ((t : A.expr), _, body) -> t.desc = A.Name n && (narrowable ctx n || at_top n) && W.binding_sites body n = 0) ctx.loops with
          | Some (_, it, _) -> (match display 0 it with Some ts -> Texts ts | None -> Begin [ "" ])
          | None -> Begin [ "" ]))
    | _ -> Begin [ Unreached.begins e ] in
  go 0 e

(* A call of the function [id]: its parameters take the arguments, by place and by name; one that is not
   given takes its default. [star]: the call spreads a sequence or a dict, so any parameter may take anything.
   [way]: the place of a call that is written in the program, with the tuple that it spreads, if it does (call). Such a call
   with more arguments than the function takes, or without one that it needs, is a TypeError and runs nothing: of the functions and
   the tuples that meet in a call `f( *args)`, only those that fit are followed *)
and call_fn ?way ?(noted = false) id (pos : v list) (kw : (string * v) list) ~star =
  let f = fn_of id in
  if f.ext && f.u.std && f.u.py = "copy" then ((s ()).copied <- true; if f.name = "deepcopy" then ((s ()).deep_copies <- true; List.iter (given_to deep_copied) (pos @ List.map snd kw)); if f.name = "replace" then any_replaced ());
  let copyable = function Top -> false | Of x -> S.for_all (function Bound _ | Bound_cls _ | Iter _ -> false | _ -> true) x in
  match pos with
  (* (a copy holds what the thing itself holds: the same place) *)
  | x :: memo when f.ext && f.u.std && f.u.py = "copy" && (f.name = "copy" || f.name = "deepcopy") && kw = [] && not star
                   && (s ()).copies_plainly && copyable x -> List.iter leave memo; x
  | _ ->
  let a = args_of f in
  let ps = params a in
  let given = List.length pos and own = List.length ps in
  let needed i (p : A.arg) = i >= given && i < own - List.length a.defaults && not (List.mem_assoc p.name kw) in
  if way <> None && not (star || f.ext) && (given > own && a.vararg = None || List.exists Fun.id (List.mapi needed ps)) then none
  else begin
  if f.ext then (if f.u.std && not noted then List.iter (given_to f.u.py) (pos @ List.map snd kw); goes ~star (pos @ List.map snd kw));
  (* (the tuple that `*args` is, of each place that calls the function: what else the call gives is kept beside it) *)
  let gathered = match a.vararg with
    | Some { annotation = None; _ } when not (star || f.ext) -> Some (site ~ictx:f.ictx f.u f.loc (match way with Some w -> - 2 - w | None -> - 1))
    | _ -> None in
  let give id n v = give id n v; Option.iter (fun g -> add (Paired (g, n)) v) gathered in
  let default (p : A.arg) = match List.assoc_opt p.name kw with
    | Some x -> give id p.name x
    | None -> give id p.name (get (Default (f.orig, p.name))) in
  let rec bind (ps : A.arg list) pos =
    match ps, pos with
    | p :: ps, x :: pos -> give id p.name x; bind ps pos
    | [], rest ->
      (match gathered, a.vararg with
       | Some g, Some x -> List.iteri (fun i v -> add (Item (g, i)) v) rest; add (Var (id, x.name)) (one (Tup (g, List.length rest)))
       | _ -> List.iter leave rest)
    | ps, [] ->
      List.iter default ps;
      (match gathered, a.vararg with Some g, Some x -> add (Var (id, x.name)) (one (Tup (g, 0))) | _ -> ()) in
  bind ps pos;
  List.iter default a.kwonlyargs;
  let known = List.map (fun (p : A.arg) -> p.name) (ps @ a.kwonlyargs) in
  (match a.kwarg with
   | Some x when not (star || f.ext || x.annotation <> None) ->
     let g = keywords f in
     add (Var (id, x.name)) (one (Dct g));
     let taken = List.map (fun (p : A.arg) -> p.name) (a.args @ a.kwonlyargs) in
     List.iter (fun (n, v) -> if not (List.mem n taken) then named g n v) kw
   | _ ->
     List.iter (fun (n, x) -> if not (List.mem n known) then leave x) kw;
     List.iter (fun (x : A.arg) -> add (Var (id, x.name)) Top) (Option.to_list a.kwarg));
  if gathered = None then List.iter (fun (x : A.arg) -> add (Var (id, x.name)) Top) (Option.to_list a.vararg);
  if star then List.iter (fun (p : A.arg) -> give id p.name Top) (ps @ a.kwonlyargs);
  reach id;
  (* (the hint says a float, and dynamic code has another form of it, whose result takes the type of the data: the mean of
     [1, 2, 3] is 2; Check_generics.result_by_values) *)
  if f.ext && f.u.std && f.u.py = "statistics" && List.mem f.name (Option.value (List.assoc_opt f.u.py Syntax.Twins.names) ~default:[]) then
    (match pos, kw with
     | [ x ], [] when not star && f.name <> "harmonic_mean" && (match items x with Of y -> S.for_all (fun a -> a = Float) y | Top -> false) -> ret id
     | _ -> Top)
  else ret id
  end

(* The dict that `**kwargs` of the function is: one for all of its calls *)
and keywords (f : fn) =
  let g = site ~ictx:0 f.u f.loc 8 in
  if not (Hashtbl.mem (s ()).spread g) then (Hashtbl.replace (s ()).spread g []; add (Dkey g) (one Str));
  g
and named g n v =
  let s = s () in
  let names = Hashtbl.find s.spread g in
  if not (List.mem n names) then (Hashtbl.replace s.spread g (n :: names); touch (Names g));
  add (Named (g, n)) v;
  add ~by_name:true (Elem g) v
(* The items of the dict [g] that [key] reads, where it is a constant *)
and under_key g (key : A.expr option) =
  match key with
  | Some { desc = A.Constant (A.Str n); _ } when Hashtbl.mem (s ()).spread g -> join (get (Named (g, n))) (get (Rest g))
  | _ -> get (Elem g)

(* What is given to code that is not followed. What is no number, str and the like, nor a container of those (plain), may lead there to more than its set tells: an
   iterator, a container or an object to what may be anything, a function to what it gives. So one of those is enough for all
   that is in a place that holds anything to count as given (given_any); of a spread argument it is not known what it is *)
and goes ~star vs =
  if star || not (List.for_all (fun v -> plain v) vs) then given_any ();
  List.iter leave vs

and call_value ?at ?way v pos kw ~star =
  (* (the context of what the call makes, for the class [c], or for a function: -1) *)
  let made_at c = match at with Some g -> context c g | None -> 0 in
  if v = Top then begin
    let s = s () in
    List.iter to_any (pos @ List.map snd kw);
    goes ~star (pos @ List.map snd kw);
    if not s.any_called then (s.any_called <- true; Hashtbl.iter (fun c () -> made_by_any c) (Hashtbl.copy s.left); Hashtbl.iter (fun c () -> made_by_any c) (Hashtbl.copy s.mixed));
    Top
  end
  else joins (List.map (function
      | Fn f ->
        let g = fn_of f and st = s () in
        let caller = if st.cur >= 0 then st.fns.(st.cur).ictx else 0 in
        call_fn ?way (if not g.fsplit then f
                      else match at with
                        | Some p when caller <> 0 && Hashtbl.mem split_passes (g.u.cname, g.loc) ->
                          if not (List.mem p (Hashtbl.find_all passed (f, caller))) then Hashtbl.add passed (f, caller) p;
                          inst_at f caller
                        | _ -> inst_at f (made_at (-1))) pos kw ~star
      | Bound (c, x, f) -> call_fn ?way (inst f x) (one (Obj (c, x)) :: pos) kw ~star
      | Bound_cls (c, f) -> call_fn ?way (if (fn_of f).fsplit then inst_at f (made_at (-1)) else f) (one (Cls c) :: pos) kw ~star
      | Cls c ->
        let k = cls_of c in
        if k.opaque then (List.iter to_any (pos @ List.map snd kw); List.iter (fun m -> List.iter (given_to m) (pos @ List.map snd kw)) k.above_std; goes ~star (pos @ List.map snd kw); Top)
        (* (a class with a __new__: what that gives, Syntax.New_method) *)
        else if static_binding c Syntax.New_method.make <> None then begin
          made c;
          joins (List.map (fun m -> call_fn m (one (Cls c) :: pos) kw ~star) (Option.get (static_binding c Syntax.New_method.make)))
        end
        else if named_fields c <> None then begin
          let st = s () in
          if st.cur >= 0 && at <> None then Hashtbl.replace st.makes ((fn_of st.cur).orig, c) ();
          named_made c pos kw ~star
        end
        (* (Loud("Animal", "ant bee") is a class below the Enum, whose members its methods get) *)
        else if k.enum && (star || List.length pos + List.length kw > 1) then (made c; goes ~star (pos @ List.map snd kw); open_cls c; Top)
        else begin
          made c;
          let st = s () in
          if st.cur >= 0 && at <> None then Hashtbl.replace st.makes ((fn_of st.cur).orig, c) ();
          let x = if k.split then made_at c else 0 in
          (* (an exception's args keep them all, whatever its __init__ does) *)
          if k.excs <> [] then goes ~star (pos @ List.map snd kw);
          (match static_binding c "__init__" with
           | Some ms -> List.iter (fun m -> ignore (call_fn ?way (inst m x) (one (Obj (c, x)) :: pos) kw ~star)) ms
           | None ->
             (* (given as a value in a class body, or by none: object's, a built-in exception's) *)
             if List.exists (fun b -> Hashtbl.mem (cls_of b).binds "__init__") k.mro then ignore (call_value ?way (class_values ~through:(Some (c, x)) c "__init__") pos kw ~star)
             else if k.below_list && not star && kw = [] then List.iter (fun v -> add (Elem (own_items c x)) (items v)) pos
             else (List.iter leave pos; List.iter (fun (_, x) -> leave x) kw));
          one (Obj (c, x))
        end
      | Obj (c, x) when not (cls_of c).opaque && not (cls_of c).outside
                        && (match static_binding c "__call__" with Some ms -> List.for_all (fun m -> (fn_of m).kind = Plain) ms | None -> false) ->
        joins (List.map (fun m -> call_fn ?way (inst m x) (one (Obj (c, x)) :: pos) kw ~star) (Option.get (static_binding c "__call__")))
      | Obj (c, _) ->
        List.iter leave pos; List.iter (fun (_, x) -> leave x) kw;
        (match static_binding c "__call__" with
         | Some ms when not (cls_of c).opaque -> joins (List.map ret ms)
         | _ -> Top)
      | Std (m, _) -> List.iter (given_to m) (pos @ List.map snd kw); put_out m; goes ~star (pos @ List.map snd kw); Top
      (* (called where its place is not known: map(out.append, xs); a call that is written is call_with's) *)
      | Meth (Std ("argparse", _), n) when parses n && not star ->
        (* (where the call is not known: what it gives is anything) *)
        Option.iter fills (match pos with _ :: x :: _ -> Some x | _ -> List.assoc_opt "namespace" kw);
        List.iter (given_to "argparse") (match pos with x :: _ -> [ x ] | [] -> []); put_out "argparse"; goes ~star pos; Top
      | Meth (a, _) as m -> leave_atom m; leave_atom a; goes ~star (pos @ List.map snd kw); Top
      | _ -> none) (atoms v))

(* A method of a list, dict, set, tuple or str, called *)
and method_call (ctx : ctx) (e : A.expr) a n (pos : v list) kw =
  let arg i = match List.nth_opt pos i with Some x -> x | None -> none in
  let last () = match List.rev pos with x :: _ -> x | [] -> none in
  let first = match e.desc with A.Call (_, x :: _, _) -> Some x | _ -> None in
  let unknown groups = List.iter (fun k -> add k Top) groups; List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; Top in
  let items_ () = match a with Lst g -> get (Elem g) | _ -> Top in
  let key () = match List.assoc_opt "key" kw with
    | None -> ordered (items_ ())
    | Some k ->
      if (match k with Of s -> S.mem None_ s | Top -> true) then ordered (items_ ());
      ordered (call_value k [ items_ () ] [] ~star:false) in
  match a, n with
  | Std ("argparse", _), _ when parses n -> parse_called ctx e n pos kw
  (* (a call that spreads what is not known) *)
  | Std ("argparse", _), _ -> fills Top; List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; put_out "argparse"; Top
  (* (an int | list[int] whose list is appended to: the int has no such method, so that call is an AttributeError and takes nothing) *)
  | (Int | Float | Bool | None_), _ when not (List.mem n number_methods || String.starts_with ~prefix:"__" n) -> none
  | (Str | Bytes), ("append" | "extend" | "insert" | "remove" | "pop" | "clear" | "sort" | "reverse" | "copy" | "add" | "update" | "keys" | "values" | "items" | "get") -> none
  (* (of an object of collections: what its class has beside a list's or a dict's) *)
  | Lst g, "appendleft" when made_as g <> None -> add (Elem g) (last ()); one None_
  | Lst g, "extendleft" when made_as g <> None -> add (Elem g) (items (arg 0)); one None_
  | Lst g, "popleft" when made_as g <> None -> get (Elem g)
  | Lst g, "rotate" when made_as g <> None -> List.iter leave pos; one None_
  | Dct g, "update" when made_as g <> None -> put_into g ~counts:(made_as g = Some "Counter") pos kw; one None_
  | Dct g, "subtract" when made_as g = Some "Counter" -> put_into g ~counts:true pos kw; one None_
  | Dct g, "elements" when made_as g = Some "Counter" -> let i = site (fn_of ctx.f).u e.loc 0 in add (Elem i) (get (Dkey g)); one (Iter i)
  | Dct g, "most_common" when made_as g = Some "Counter" ->
    let u = (fn_of ctx.f).u in
    let i = site u e.loc 0 and t = site u e.loc 1 in
    List.iter leave pos;
    add (Item (t, 0)) (get (Dkey g)); add (Item (t, 1)) (get (Elem g)); add (Elem i) (one (Tup (t, 2))); one (Lst i)
  | Dct g, "move_to_end" when made_as g = Some "OrderedDict" -> List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; one None_
  | Lst g, ("append" | "insert") -> if n = "insert" then moved_items (one a); add (Elem g) (last ()); one None_
  | Lst g, "extend" -> add (Elem g) (items (arg 0)); one None_
  | Lst g, "pop" -> if pos <> [] then moved_items (one a); get (Elem g)
  | Lst _, "sort" -> moved_items (one a); key (); one None_
  | (Lst _ | St _ | Dct _), ("remove" | "clear" | "reverse" | "discard") -> moved_items (one a); one None_
  | (Lst _ | Tup _ | Tups _), ("index" | "count") -> one Int
  | (Lst _ | St _ | Dct _), "copy" -> one a
  | St g, "add" -> add (Elem g) (arg 0); one None_
  | St g, "pop" -> get (Elem g)
  | St g, "update" -> List.iter (fun x -> add (Elem g) (items x)) pos; one None_
  | Dct g, "get" -> joins [ under_key g first; (if List.length pos > 1 then arg 1 else one None_) ]
  | Dct g, "pop" -> join (under_key g first) (arg 1)
  | Dct g, "setdefault" -> add (Dkey g) (arg 0); add (Elem g) (if List.length pos > 1 then arg 1 else one None_); get (Elem g)
  | Dct g, "keys" -> let i = site (fn_of ctx.f).u e.loc 0 in add (Elem i) (get (Dkey g)); one (Iter i)
  | Dct g, "values" -> let i = site (fn_of ctx.f).u e.loc 0 in add (Elem i) (get (Elem g)); one (Iter i)
  | Dct g, "items" ->
    let u = (fn_of ctx.f).u in
    let i = site u e.loc 0 and t = site u e.loc 1 in
    add (Item (t, 0)) (get (Dkey g)); add (Item (t, 1)) (get (Elem g)); add (Elem i) (one (Tup (t, 2))); one (Iter i)
  | Dct g, "update" ->
    List.iter (fun x -> if x = Top then (add (Dkey g) Top; add (Elem g) Top)
                else List.iter (function Dct h -> add (Dkey g) (get (Dkey h)); add (Elem g) (get (Elem h)) | a -> leave_atom a; add (Dkey g) Top; add (Elem g) Top) (atoms x)) pos;
    List.iter (fun (_, x) -> add (Dkey g) (one Str); add (Elem g) x) kw; one None_
  | Str, ("split" | "rsplit" | "splitlines") -> let g = site (fn_of ctx.f).u e.loc 0 in add (Elem g) (one Str); one (Lst g)
  | Str, _ -> if n = "join" then List.iter walked pos; (match Hashtbl.find_opt str_methods n with Some r -> r | None -> List.iter leave pos; Top)
  | Iter g, "__next__" -> get (Elem g)
  | Iter g, "send" -> List.iter leave pos; get (Elem g)
  | Barr, ("append" | "extend" | "insert" | "clear" | "reverse" | "remove") -> one None_
  | Barr, "pop" -> one Int
  | Barr, "copy" -> one Barr
  | Arr _, ("append" | "extend" | "insert" | "reverse" | "remove" | "byteswap" | "frombytes" | "fromlist") -> List.iter leave pos; one None_
  | Arr floats, "pop" -> array_item floats
  | Arr _, ("index" | "count") -> List.iter leave pos; one Int
  | Arr floats, "tolist" -> let g = site (fn_of ctx.f).u e.loc 0 in add (Elem g) (array_item floats); one (Lst g)
  | Arr _, "tobytes" -> one Bytes
  | (Bytes | Barr), ("split" | "rsplit" | "splitlines") -> let g = site (fn_of ctx.f).u e.loc 0 in add (Elem g) (one a); one (Lst g)
  | (Bytes | Barr), _ when List.mem n same_bytes -> List.iter leave pos; one a
  | (Bytes | Barr), _ -> List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; (match Hashtbl.find_opt (Lazy.force bytes_methods) n with Some r -> r | None -> Top)
  | Int, ("bit_length" | "bit_count") -> one Int
  | (Int | Float), "is_integer" -> one Bool
  | St g, ("union" | "intersection" | "difference" | "symmetric_difference") ->
    let h = site (fn_of ctx.f).u e.loc 0 in
    add (Elem h) (get (Elem g)); List.iter (fun x -> add (Elem h) (items x)) pos; one (St h)
  | (Lst g | St g | Iter g | Tups g), _ -> unknown [ Elem g ]
  | Dct g, _ -> unknown [ Dkey g; Elem g ]
  | Tup (g, k), _ -> unknown (List.init k (fun i -> Item (g, i)))
  | _ -> unknown []

(* What the dicts [v] hold is put into the dict [g]; false where [v] may be something else *)
and into_dict g v = match v with
  | Of s when S.for_all (function Dct _ -> true | _ -> false) s ->
    S.iter (function Dct h -> add (Dkey g) (get (Dkey h)); add (Elem g) (get (Elem h)) | _ -> ()) s; true
  | _ -> false

and builtin (ctx : ctx) (e : A.expr) n (pos : v list) (kw : (string * v) list) =
  if n = Dynamic.wraps_mark || n = Dynamic.partial_mark then begin
    let given = List.hd (if n = Dynamic.wraps_mark then List.rev pos else pos) in
    if not (looked_into ()) && (match given with Of x -> S.for_all (function Fn f -> not (fn_of f).ext | _ -> false) x | Top -> false) then given
    else begin
      List.iter (fun v -> given_to "_dyn_functools" v; to_any v) pos; goes ~star:false pos;
      (* (update_wrapper() gives an object what the function has) *)
      if given <> Top then store_named given "" [ "" ] Top;
      Top
    end
  end else
  let u = (fn_of ctx.f).u in
  (* (a library's function, or what may be one, that the built-in calls with what it is given beside it) *)
  let by_itself = List.mem n [ "len"; "str"; "repr"; "ascii"; "type"; "isinstance"; "id"; "hash"; "bool"; "int"; "float"; "callable"; "list"; "tuple"; "range"; "chr"; "ord"; "enumerate"; "zip" ]
                  || n = "print" && List.for_all (fun (k, _) -> k = "sep" || k = "end" || k = "flush") kw in
  if not by_itself && List.exists (function Top -> true | Of x -> S.exists (function Std _ -> true | Fn f -> (fn_of f).ext | _ -> false) x) (pos @ List.map snd kw) then
    List.iter (fun v -> to_any v; to_any (match v with Of x when S.exists (function Lst _ | St _ | Dct _ | Tup _ | Tups _ | Iter _ | Obj _ -> true | _ -> false) x -> items v | _ -> none)) (pos @ List.map snd kw);
  let pos = if List.mem n [ "len"; "sorted"; "sum"; "list"; "tuple"; "set"; "frozenset"; "enumerate"; "reversed"; "zip"; "any"; "all"; "min"; "max"; "iter"; "map"; "filter"; "dict" ]
    && List.length pos = List.length (match e.desc with A.Call (_, xs, _) -> xs | _ -> []) && not (List.mem n [ "min"; "max" ] && List.length pos > 1) then List.map as_lists pos else pos in
  let arg i = match List.nth_opt pos i with Some x -> x | None -> none in
  let numbers v = match v with Top -> Top | Of s -> Of (S.map (function Bool -> Int | a -> a) (S.filter number s)) in
  let fresh mk from = let g = site u e.loc 0 in add (Elem g) from; one (mk g) in
  let called f xs = ignore (call_value f xs [] ~star:false) in
  let given k = List.assoc_opt k kw in
  let by_key xs = match given "key" with
    | None -> ordered xs
    | Some k ->
      if (match k with Of s -> S.mem None_ s | Top -> true) then ordered xs;
      ordered (call_value k [ xs ] [] ~star:false) in
  (* (a call with a keyword or a number of arguments that the rules below do not know is not followed) *)
  let takes least most names =
    let k = List.length pos in
    k >= least && k <= most && List.for_all (fun (x, _) -> List.mem x names) kw in
  let known = match n with
    | "print" -> takes 0 max_int [ "sep"; "end"; "file"; "flush" ]
    | "min" | "max" -> takes 1 max_int [ "key"; "default" ]
    | "sum" -> takes 1 2 [ "start" ] | "sorted" -> takes 1 1 [ "key"; "reverse" ] | "enumerate" -> takes 1 2 [ "start" ]
    | "zip" -> takes 0 max_int [ "strict" ] | "map" -> takes 2 max_int [ "strict" ]
    | "round" -> takes 1 2 [ "ndigits" ] | "iter" | "next" -> takes 1 2 [] | "filter" -> takes 2 2 []
    | "abs" | "reversed" -> takes 1 1 [] | "list" | "set" | "frozenset" -> takes 0 1 []
    | _ -> true in
  match if known then n else "" with
  | "len" | "ord" | "hash" | "id" -> one Int
  | "print" ->
    (* (its file is the program's own object perhaps, whose write and flush are called) *)
    Option.iter (fun f -> List.iter (fun m -> match attribute f m with Of s when S.is_empty s -> () | w -> called w [ one Str ]) [ "write" ];
                  (match attribute f "flush" with Of s when S.is_empty s -> () | w -> called w [])) (given "file");
    List.iter (fun k -> Option.iter leave (given k)) [ "sep"; "end"; "file"; "flush" ];
    one None_
  (* (a property is asked) *)
  | "hasattr" -> List.iter leave pos; one Bool
  | "all" | "any" -> List.iter walked pos; one Bool
  | "isinstance" | "issubclass" | "callable" | "bool" -> one Bool
  | "int" -> one Int
  | "float" -> one Float
  (* (an object's own __str__ or __repr__ may give one of a class below str: Syntax.Str_results) *)
  | "str" | "repr" | "ascii" when Syntax.Str_results.active ()
                                  && (match arg 0 with Of s -> S.exists (function Int | Float | Bool | Str | Bytes | None_ -> false | _ -> true) s | Top -> true) -> Top
  | "str" | "repr" | "chr" | "hex" | "bin" | "oct" | "ascii" | "format" | "input" -> one Str
  | "bytes" -> List.iter walked pos; one Bytes
  | "bytearray" -> List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; one Barr
  | "range" -> one Range
  | "abs" -> (match arg 0 with Of s when S.for_all number s -> numbers (arg 0) | v -> leave v; Top)
  | "round" ->
    (* (round(x) and round(x, None) are an int, round(x, n) is of x's type) *)
    let digits = match given "ndigits" with Some d -> d | None -> arg 1 in
    (match arg 0 with
     | Of s when S.for_all number s ->
       let none_ = digits = Of S.empty || (match digits with Top -> true | Of d -> S.mem None_ d)
       and some = (match digits with Top -> true | Of d -> S.exists (fun a -> a <> None_) d) in
       (match digits with Of d when S.for_all (fun a -> number a || a = None_) d -> () | d -> leave d);
       join (if none_ then one Int else none) (if some then numbers (arg 0) else none)
     | _ -> List.iter leave pos; leave digits; Top)
  | "min" | "max" ->
    let xs = (match pos with [ x ] -> items x | xs -> joins xs) in
    by_key xs;
    join xs (match given "default" with Some d -> d | None -> none)
  | "sum" ->
    (* (of no items it is the start itself, a bool as well) *)
    let start = match given "start" with Some d -> d | None -> if List.length pos > 1 then arg 1 else one Int in
    (match items (arg 0), start with
     | Of s, Of t when S.for_all number s && S.for_all number t -> join (numbers (Of (S.union s t))) start
     | a, b -> asked_by_name "add"; leave a; leave b; Top)
  | "sorted" -> let xs = items (arg 0) in by_key xs; fresh (fun g -> Lst g) xs
  (* (of a tuple, its items at their places) *)
  | "list" when (match arg 0 with Of x -> not (S.is_empty x) && S.for_all (function Tup (g, n) -> n > 0 && n <= 64 && not (is_rest g) | _ -> false) x | Top -> false) ->
    let g = site u e.loc 0 in
    S.iter (function Tup (t, n) -> for i = 0 to n - 1 do put_at g i (get (Item (t, i))) done | _ -> ()) (match arg 0 with Of x -> x | Top -> S.empty);
    one (Lst g)
  | "list" -> fresh (fun g -> Lst g) (items (arg 0))
  | "set" | "frozenset" -> fresh (fun g -> St g) (items (arg 0))
  (* (iter(f, sentinel): what f gives) *)
  | "iter" when List.length pos = 2 -> leave (arg 1); fresh (fun g -> Iter g) (call_value (arg 0) [] [] ~star:false)
  | "iter" when (match arg 0 with Of s -> S.exists (function Obj _ -> true | _ -> false) s | Top -> false) ->
    (* (of an object, what its __iter__ gives) *)
    joins (List.map (function
        | Obj (c, x) as a when not (cls_of c).outside -> (match own_method c x "__iter__" [ one a ] with Some r -> r | None -> fresh (fun g -> Iter g) (items (one a)))
        | a -> fresh (fun g -> Iter g) (items (one a))) (atoms (arg 0)))
  | "iter" -> fresh (fun g -> Iter g) (items (arg 0))
  | "reversed" when (match arg 0 with Of s -> S.exists (function Obj _ -> true | _ -> false) s | Top -> false) -> leave (arg 0); Top
  | "reversed" -> fresh (fun g -> Iter g) (items (arg 0))
  | "next" -> join (nexts (arg 0)) (arg 1)
  | "pow" -> asked_by_name "pow"; List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; Top
  | _ when Hashtbl.mem (Lazy.force exceptions) n && not (List.mem n [ "BaseExceptionGroup"; "ExceptionGroup" ]) -> List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; one (Exc n)
  | "enumerate" ->
    let t = site u e.loc 1 in
    add (Item (t, 0)) (one Int); add (Item (t, 1)) (items (arg 0)); fresh (fun g -> Iter g) (one (Tup (t, 2)))
  | "zip" ->
    let t = site u e.loc 1 in
    List.iteri (fun i x -> add (Item (t, i)) (items x)) pos; fresh (fun g -> Iter g) (one (Tup (t, List.length pos)))
  | "map" -> (match pos with f :: xs -> fresh (fun g -> Iter g) (call_value f (List.map items xs) [] ~star:false) | [] -> Top)
  | "filter" -> let xs = items (arg 1) in called (arg 0) [ xs ]; fresh (fun g -> Iter g) xs
  | "dict" when pos = [] && kw = [] -> let g = site u e.loc 0 in one (Dct g)
  | "dict" when List.length pos <= 1 ->
    let g = site u e.loc 0 in
    let pairs = function
      | Of s when S.for_all (function Lst _ | St _ | Iter _ | Tup _ -> true | _ -> false) s ->
        (match items (Of s) with
         | Of ts when S.for_all (function Tup (_, 2) -> true | _ -> false) ts ->
           S.iter (function Tup (t, _) -> add (Dkey g) (get (Item (t, 0))); add (Elem g) (get (Item (t, 1))) | _ -> ()) ts; true
         | _ -> false)
      | _ -> false in
    if List.for_all (fun x -> into_dict g x || pairs x) pos then begin
      List.iter (fun (_, x) -> add (Dkey g) (one Str); add (Elem g) x) kw;
      one (Dct g)
    end
    else (List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; Top)
  (* (of a tuple, itself) *)
  | "tuple" when List.length pos <= 1 && kw = [] ->
    if pos = [] then one (Tup (site u e.loc 0, 0))
    else begin
      let tuples, others = match arg 0 with Of x -> S.partition (function Tup (g, _) -> not (is_rest g) | Tups _ -> true | _ -> false) x | Top -> S.empty, S.empty in
      if arg 0 <> Top && S.is_empty others then Of tuples else join (Of tuples) (fresh (fun g -> Tups g) (items (if arg 0 = Top then Top else Of others)))
    end
  | "tuple" -> List.iter (fun x -> leave (items x)) pos; Top
  | "type" when List.length pos = 1 -> (match arg 0 with
      | Of s when not (S.is_empty s) && S.for_all (function Obj _ -> true | _ -> false) s -> Of (S.map (function Obj (c, _) -> Cls c | a -> a) s)
      | v -> if v = Top then types_asked (); leave v; Top)
  | _ -> List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; Top

(* What a power gives, [v] but for this: of a float it may be a complex number (Syntax.Complex_forms) *)
and power (u : unit_in) loc (op : A.binop) l r v =
  let float = function Top -> true | Of s -> S.mem Float s in
  if op = A.Pow && Hashtbl.mem Syntax.Complex_forms.open_powers (u.display, Syntax.Complex_forms.place loc) && float r then Top else v

(* An operator of two values. Of an object it is its class's special method, which is called with anything
   (made), so the other operand leaves; what it gives is the method's result *)
and binop (op : A.binop) l r =
  (* (a list + or * anything is a new list, of a class below it too) *)
  let l, r = if op = A.Add || op = A.Mult then as_lists l, as_lists r else l, r in
  let name = op_name op in
  (* (NotImplemented is no result: the other operand's method is asked) *)
  let special_ (c, x) n other =
    let r = match own_method c x n [ one (Obj (c, x)); other ] with
      | Some r -> r
      | None -> if (cls_of c).outside then (leave other; Top) else none in
    match r with Top -> leave other; Top | Of s -> Of (S.remove Not_impl s) in
  (* (a text with `%(key)s` asks the other operand for the key) *)
  if op = A.Mod && (match l with Top -> true | Of s -> S.exists (function Str | Bytes | Barr -> true | _ -> false) s) then indexed_by_any r;
  moved_items l; moved_items r;
  match l, r with
  (* (the other may be an object of any class, whose method runs) *)
  | Top, x | x, Top -> asked_by_name name; to_any x; leave x; Top
  | Of x, Of y ->
    joins (List.concat_map (fun a -> List.map (fun b ->
        match a, b, op with
        | (Int | Bool), (Int | Bool), A.Div -> one Float
        | (Int | Bool), (Int | Bool), A.Pow -> of_list [ Int; Float ]
        | Bool, Bool, (A.BitAnd | A.BitOr | A.BitXor) -> one Bool
        | (Int | Bool), (Int | Bool), _ -> one Int
        | (Int | Bool | Float), (Int | Bool | Float), _ -> one Float
        | Str, Str, A.Add | Str, (Int | Bool), A.Mult | (Int | Bool), Str, A.Mult | Str, _, A.Mod -> one Str
        | Bytes, (Bytes | Barr), A.Add | Bytes, (Int | Bool), A.Mult | (Int | Bool), Bytes, A.Mult | Bytes, _, A.Mod -> one Bytes
        | Barr, (Bytes | Barr), A.Add | Barr, (Int | Bool), A.Mult | (Int | Bool), Barr, A.Mult | Barr, _, A.Mod -> one Barr
        | Arr f, Arr g, A.Add when f = g -> one a
        | Arr _, (Int | Bool), A.Mult -> one a
        | (Int | Bool), Arr _, A.Mult -> one b
        | Lst g, Lst h, A.Add -> of_list [ Lst g; Lst h ]   (* (a new list, of either's items) *)
        | Lst g, (Int | Bool), A.Mult | (Int | Bool), Lst g, A.Mult -> one (Lst g)
        | Dct g, Dct h, A.BitOr when made_as g = None && made_as h = None -> of_list [ Dct g; Dct h ]
        | St g, St h, (A.BitOr | A.BitAnd | A.Sub | A.BitXor) -> of_list [ St g; St h ]
        (* (a number of times that the object's __index__ gives) *)
        | ((Lst _ | Str | Bytes) as x), Obj (d, y), A.Mult | Obj (d, y), ((Lst _ | Str | Bytes) as x), A.Mult ->
          join (one x) (join (special_ (d, y) "__rmul__" (one x)) (special_ (d, y) "__mul__" (one x)))
        | Tups g, (Int | Bool), A.Mult | (Int | Bool), Tups g, A.Mult -> one (Tups g)
        | Tup _, Obj _, A.Mult | Obj _, Tup _, A.Mult -> leave_atom a; leave_atom b; Top
        | Obj (c, x), Obj (d, y), _ -> join (special_ (c, x) ("__" ^ name ^ "__") (one b)) (special_ (d, y) ("__r" ^ name ^ "__") (one a))
        | Obj (c, x), _, _ -> special_ (c, x) ("__" ^ name ^ "__") (one b)
        | _, Obj (d, y), _ -> special_ (d, y) ("__r" ^ name ^ "__") (one a)
        | Std (m, c), Std (n, d), _ ->
          let l = std_member ~called:true m c ("__" ^ name ^ "__") and r = std_member ~called:true n d ("__r" ^ name ^ "__") in
          if l = Top then Top else (match r with Top when (match std_gives_any n d ("__r" ^ name ^ "__") with false -> true | true -> false) -> l | r -> join l r)
        | Std (m, c), _, _ -> given_to m (one b); leave_atom b; std_member ~called:true m c ("__" ^ name ^ "__")
        | _, Std (n, d), _ -> given_to n (one a); leave_atom a; std_member ~called:true n d ("__r" ^ name ^ "__")
        | Cls _, _, _ | _, Cls _, _ -> Top   (* (a union of types) *)
        | None_, _, _ | _, None_, _ -> none   (* (a TypeError) *)
        (* (so is that of any two of the built-in types that the rules above do not have: b"a" + 1, what `t[i] + 1` is for the names in a record) *)
        | (Int | Bool | Float | Str | Bytes | Barr | Lst _ | Tup _ | Tups _), (Int | Bool | Float | Str | Bytes | Barr | Lst _ | Tup _ | Tups _), _
          when not (match a, b with (Tup _ | Tups _), (Tup _ | Tups _ | Int | Bool) | (Int | Bool), (Tup _ | Tups _) -> true | _ -> false) -> none
        | _ -> leave_atom a; leave_atom b; Top) (S.elements y)) (S.elements x))

and compare_ (ops : A.cmpop list) (vs : v list) =
  (* (`xs.append == xs.append`: a method is equal to another read of it, where the list is the one object that an Any holds) *)
  List.iter (function Of x -> S.iter (function Meth _ as a -> leave_atom a | _ -> ()) x | Top -> ()) vs;
  List.iteri (fun i v -> match v with
      | Top -> List.iteri (fun j x -> if abs (i - j) = 1 then to_any x) vs
      | Of x -> S.iter (function Std (m, _) -> List.iteri (fun j x -> if abs (i - j) = 1 then given_to m x) vs | _ -> ()) x) vs;
  let vs = List.map as_lists vs in
  (* (two lists or tuples in order give what the items that differ first give) *)
  let equal = List.for_all (function A.Eq | A.NotEq -> true | _ -> false) ops in
  let rec plain_ d = function
    | Obj _ | Cls _ -> false
    | Lst g when not equal -> d < 3 && deep d (get (Elem g))
    | Tups g when not equal -> d < 3 && deep d (get (Elem g))
    | Tup (g, n) when not equal -> d < 3 && List.for_all (fun i -> deep d (get (Item (g, i)))) (List.init n Fun.id)
    | _ -> true
  and deep d = function Top -> false | Of s -> S.for_all (plain_ (d + 1)) s in
  let plain = plain_ 0 in
  (* (each two neighbours: a chain gives what one of its comparisons does) *)
  let special_ n a b = match a with
    | Obj (c, x) -> own_method c x n [ one a; one b ]
    | _ -> None in
  let ask a n b m =
    let l = special_ n a b and r = special_ m b a in
    let of_ = function Some (Of s) -> Of (S.remove Not_impl s) | Some Top -> Top | None -> none in
    (* (where neither says anything, identity decides; a method that does not answer leaves it to the other) *)
    let silent = function None -> true | Some (Of s) -> S.mem Not_impl s | Some Top -> false in
    joins [ of_ l; of_ r; (if silent l || silent r then one Bool else none) ] in
  let two (op : A.cmpop) l r =
    match op, l, r with
    | (A.Is | A.IsNot), _, _ -> one Bool
    | (A.In | A.NotIn), _, _ -> walked r; one Bool
    | _, Of x, Of y when S.for_all plain x && S.for_all plain y -> one Bool
    | _, Of x, Of y when S.for_all (function Lst _ | Tup _ | Tups _ -> true | _ -> false) (S.filter (fun a -> not (plain a)) (S.union x y)) -> leave l; leave r; Top
    | _, Of x, Of y ->
      joins (List.concat_map (fun a -> List.map (fun b ->
          match op, a, b with
          | _, (Lst _ | Tup _ | Tups _), (Lst _ | Tup _ | Tups _) when not (plain a && plain b) -> leave_atom a; leave_atom b; Top
          | A.Eq, _, _ -> ask a "__eq__" b "__eq__"
          (* (without a __ne__ it is the other of what __eq__ says, a bool) *)
          | A.NotEq, _, _ -> join (ask a "__ne__" b "__ne__") (one Bool)
          | A.Lt, _, _ -> ask a "__lt__" b "__gt__"
          | A.LtE, _, _ -> ask a "__le__" b "__ge__"
          | A.Gt, _, _ -> ask a "__gt__" b "__lt__"
          | A.GtE, _, _ -> ask a "__ge__" b "__le__"
          | _ -> one Bool) (S.elements y)) (S.elements x))
    (* (what may be anything: a bool, or what a comparison of the program's classes gives; the libraries' give bools) *)
    | _ ->
      leave l; leave r;
      (match op with A.Eq | A.NotEq -> () | A.Lt | A.Gt -> List.iter wild_read [ "__lt__"; "__gt__" ] | _ -> List.iter wild_read [ "__le__"; "__ge__" ]);
      let names = match op with
        | A.Eq -> [ "__eq__" ] | A.NotEq -> [ "__ne__" ] | A.Lt | A.Gt -> [ "__lt__"; "__gt__" ] | _ -> [ "__le__"; "__ge__" ] in
      joins (one Bool :: List.map (fun n -> get (compared n)) names) in
  let rec go ops vs = match ops, vs with
    | op :: ops, a :: (b :: _ as rest) -> join (two op a b) (if ops = [] then none else go ops rest)
    | _ -> none in
  go ops vs

(* Whether a standard module's class has the method *)
and std_gives_any m c n =
  List.exists (fun (m, c) -> match std_class m c with Some (u, d) -> std_gives u d.cbody n <> None | None -> true) (fst (std_line m c))

(* The values [v] are put in order (sorted(), min()): each may be compared with each *)
and ordered v =
  match as_tuples v with
  | Top -> List.iter wild_read [ "__lt__"; "__gt__" ]
  | Of s ->
    let objects = S.filter (function Obj _ -> true | _ -> false) s in
    (* (their items may be compared: what has a method that this asks for has left, plain values have none) *)
    let rec plain depth a = match a with
      | Int | Float | Bool | Str | Bytes | Barr | None_ | Arr _ -> true
      | Lst _ | Tup _ | Tups _ when depth < 4 -> (match items (one a) with Top -> false | Of s -> S.for_all (plain (depth + 1)) s)
      | _ -> false in
    S.iter (function Lst _ | Tup _ | Tups _ as a when not (plain 0 a) -> leave_atom a | _ -> ()) s;
    if not (S.is_empty objects) then
      S.iter (fun a -> match a with
          | Obj (c, x) -> List.iter (fun n -> ignore (own_method c x n [ one a; v ])) [ "__lt__"; "__gt__" ]
          | _ -> ()) objects

(* An operator's method runs that may be of any class *)
and asked_by_name name = List.iter wild_read [ "__" ^ name ^ "__"; "__r" ^ name ^ "__"; "__i" ^ name ^ "__" ]

(* -- tests -------------------------------------------------------------------------------- *)

(* A local of the function looked at that only its own body binds: what a test said of it holds until the body
   assigns it *)
and narrowable (ctx : ctx) n =
  not (List.mem_assoc n ctx.comp)
  && (match resolve ctx n with Place (Var (f, m)) -> f = ctx.f && m = n | _ -> false)
  && not (Hashtbl.mem (rebound (fn_of ctx.f).orig) n)

and under_ (ctx : ctx) l = if l = [] then ctx else { ctx with narrow = l @ ctx.narrow }
and narrowed (ctx : ctx) n v =
  if ctx.narrow = [] then v
  else match v with
    | Top -> Top
    | Of s -> Of (List.fold_left (fun s (m, p) -> if m = n then S.filter p s else s) s ctx.narrow)

(* (a str or an int that is written: an int's text begins with what no text of a str's tag does here) *)
and tag_text (x : A.expr) = match x.desc with
  | A.Constant (A.Str t) -> Some ("s" ^ t)
  | A.Constant (A.Int t) -> Option.map (fun n -> "i" ^ string_of_int n) (int_of_string_opt t)
  | _ -> None

(* `for depth, kind, thing in seen:`: in the loop, the tuples of which [k] is an item, the place there, and the other names with theirs, where
   nothing in the body binds them: they are of one tuple there *)
and unpacked_with (ctx : ctx) (x : A.expr) =
  match x.desc with
  | A.Name k when narrowable ctx k ->
    (match List.find_opt (fun ((t : A.expr), _, _) -> List.mem k (W.target_names t)) ctx.loops with
     | Some ({ desc = (A.Tuple ts | A.List ts); _ }, it, body)
       when W.binding_sites body k = 0 && List.exists (fun (t : A.expr) -> t.desc = A.Name k) ts
            && not (List.exists (fun (t : A.expr) -> match t.desc with A.Starred _ -> true | _ -> false) ts) ->
       let own n = narrowable ctx n && W.binding_sites body n = 0 in
       let places = List.filter_map Fun.id (List.mapi (fun i (t : A.expr) -> match t.desc with A.Name n when own n -> Some (n, i) | _ -> None) ts) in
       let n = List.length ts in
       (match items (eval ctx it) with
        | Of v when S.for_all (function Tup (g, m) -> m = n && not (is_rest g) | None_ -> true | _ -> false) v ->
          Some (List.assoc k places, List.remove_assoc k places, List.filter_map (function Tup (g, _) -> Some g | _ -> None) (S.elements v))
        | _ -> None)
     | _ -> None)
  | _ -> None

(* The name and the place that an expression reads of a tuple in it: `op[0]`, or k of `for op in ops: k = op[0]`, where nothing else in the
   loop binds either *)
and tagged (ctx : ctx) (x : A.expr) =
  let place (x : A.expr) = match x.desc with
    | A.Subscript ({ desc = A.Name n; _ }, { desc = A.Constant (A.Int i); _ }) when narrowable ctx n -> Option.map (fun i -> (n, i)) (int_of_string_opt i)
    | _ -> None in
  match x.desc with
  | A.Name k when narrowable ctx k ->
    (* (`k = op[0]` at the top of the loop's own body, or of the function's for a parameter) *)
    let given (b : A.stmt list) = List.find_map (fun (st : A.stmt) -> match st.s with
        | A.Assign ([ { desc = A.Name m; _ } ], v) when m = k -> place v
        | _ -> None) b in
    let in_loop = List.find_map (fun ((t : A.expr), _, body) ->
        if W.binding_sites body k = 0 then None
        else Some (match given body with
            | Some (n, i) when W.binding_sites body k = 1 && List.mem n (W.target_names t) && W.binding_sites body n = 0 -> Some (n, i)
            | _ -> None)) ctx.loops in
    (match in_loop, (fn_of ctx.f).body with
     | Some found, _ -> found
     | None, Def d when W.binding_sites d.body k = 1 -> (match given d.body with Some (n, i) when fixed ctx.f n -> Some (n, i) | _ -> None)
     | _ -> None)
  | _ -> place x

(* What a condition lets through of the locals it tests, where it is true and where it is false: `x is None`,
   `x is not None`, `x` (no None where true), isinstance(x, C), `not`, `and`, `or` *)
and cond (ctx : ctx) (c : A.expr) : (string * (atom -> bool)) list * (string * (atom -> bool)) list =
  let name (x : A.expr) = match x.desc with A.Name n when narrowable ctx n -> Some n | _ -> None in
  let is_none = function None_ -> true | _ -> false in
  match c.desc with
  | A.Compare (x, [ (A.Is | A.IsNot) as op ], [ { desc = A.Constant A.None_; _ } ]) ->
    (match name x with
     | Some n ->
       let yes = [ (n, is_none) ] and no = [ (n, fun a -> not (is_none a)) ] in
       if op = A.Is then (yes, no) else (no, yes)
     | None -> ([], []))
  | A.Name _ -> (match name c with Some n -> ([ (n, fun a -> not (is_none a)) ], []) | None -> ([], []))
  (* (`op[0] == "line"` of a tuple whose displays say what is there) *)
  | A.Compare ({ desc = A.Constant (A.Str _ | A.Int _); _ } as t, [ (A.Eq | A.NotEq) as op ], [ x ]) when (match x.desc with A.Constant _ -> false | _ -> true) ->
    cond ctx { c with desc = A.Compare (x, [ op ], [ t ]) }
  | A.Compare (x, [ (A.Eq | A.NotEq | A.In | A.NotIn) as op ], [ t ]) ->
    let texts = match op, t.desc with
      | (A.Eq | A.NotEq), A.Constant (A.Str _ | A.Int _) -> Option.map (fun t -> [ t ]) (tag_text t)
      | (A.In | A.NotIn), (A.Tuple ts | A.List ts | A.Set ts) ->
        let texts = List.filter_map tag_text ts in
        if List.compare_lengths texts ts = 0 then Some texts else None
      | _ -> None in
    let is_ = function Some t -> List.mem t (Option.value texts ~default:[]) | None -> false in
    let tags_at (g, i) = Hashtbl.find_opt (s ()).tags (whole_site g, i) in
    let may (g, i) = match tags_at (g, i) with Some ts -> List.exists (fun t -> t = None || is_ t) ts | None -> true
    and may_not (g, i) = match tags_at (g, i) with Some ts -> not (List.for_all is_ ts) | None -> true in
    let turned (yes, no) = if op = A.Eq || op = A.In then (yes, no) else (no, yes) in
    (match (if texts = None then None else unpacked_with ctx x) with
    | Some (i, beside, gs) ->
      (* (what the other names hold where it is so: the items of the tuples that have it) *)
      let side which = List.map (fun (m, j) ->
          match joins (List.filter_map (fun g -> if which (g, i) then Some (get (Item (g, j))) else None) gs) with
          | Top -> (m, fun _ -> true)
          | Of held -> (m, among held)) beside in
      turned (side may, side may_not)
    | None ->
    (match texts, (if texts = None then None else tagged ctx x) with
     | Some _, Some (n, i) ->
       let at which = function Tup (g, k) when i < k && not (is_rest g) -> which (g, i) | _ -> true in
       turned ([ (n, at may) ], [ (n, at may_not) ])
     | _ -> ([], [])))
  | A.UnaryOp (A.Not, x) -> let yes, no = cond ctx x in (no, yes)
  | A.BoolOp (A.And, xs) -> (List.concat_map (fun x -> fst (cond ctx x)) xs, [])
  | A.BoolOp (A.Or, xs) -> ([], List.concat_map (fun x -> snd (cond ctx x)) xs)
  | A.Call ({ desc = A.Name "isinstance"; _ }, [ x; t ], []) when (match resolve ctx "isinstance" with Builtin _ -> true | _ -> false) ->
    (match name x, instance_of ctx t with
     | Some n, Some (surely, maybe) -> ([ (n, maybe) ], [ (n, fun a -> not (surely a)) ])
     | _ -> ([], []))
  | _ -> ([], [])

(* What a method always answers: `return True` or `return False` is all its body *)
and answer m =
  let f = fn_of m in
  match f.body with
  | Def d when f.kind = Plain && not (f.gen || f.is_async || f.ext) ->
    (match List.filter (fun (x : A.stmt) -> match x.s with A.Expr { desc = A.Constant (A.Str _); _ } -> false | _ -> true) d.body with
     | [ { s = A.Return (Some { desc = A.Constant (A.Bool b); _ }); _ } ] -> Some b
     | _ -> None)
  | _ -> None

(* `x.is_point()`, a method that each class answers with a constant, and `x is None`: what the condition is for the objects x holds, true or false or either,
   and nothing before x holds one. None: another condition, or not known. (What is found grows with the set of x.) *)
and settled (ctx : ctx) (c : A.expr) : bool list option =
  match c.desc with
  (* (`if data is not None` of a parameter that no call gives anything: what the side would call is not called) *)
  | A.Compare (({ desc = A.Name n; _ } as x), [ (A.Is | A.IsNot) as op ], [ { desc = A.Constant A.None_; _ } ]) when narrowable ctx n ->
    (match eval ctx x with
     | Top -> None
     | Of s -> Some (List.sort_uniq compare (List.map (fun a -> (a = None_) = (op = A.Is)) (S.elements s))))
  | A.UnaryOp (A.Not, x) -> Option.map (List.map not) (settled ctx x)
  | A.Call ({ desc = A.Attribute (o, n); _ }, [], []) when not (special n) && List.exists (fun m -> answer m <> None) (Hashtbl.find_all (s ()).methods_named n) ->
    (match eval ctx o with
     | Top -> None
     | Of os ->
       let answers = List.map (function
           | None_ -> Some []   (* (an AttributeError) *)
           | Obj _ as a ->
             (match attribute (one a) n with
              | Of ms when S.for_all (function Bound (_, _, m) -> answer m <> None | _ -> false) ms ->
                Some (List.filter_map (function Bound (_, _, m) -> answer m | _ -> None) (S.elements ms))
              | _ -> None)
           | _ -> None) (S.elements os) in
       if List.mem None answers then None else Some (List.sort_uniq compare (List.concat (List.filter_map Fun.id answers))))
  | _ -> None

(* Whether a side of an `if` is looked at; the first of its statements says so for never_runs *)
and side (ctx : ctx) (live : bool) (body : A.stmt list) =
  (match body with
   | [] -> ()
   | st :: _ ->
     let t = (s ()).sides and k = ((fn_of ctx.f).u.cname, st.sloc) in
     if live || not (Hashtbl.mem t k) then Hashtbl.replace t k live);
  live

(* isinstance with [t]: the values that surely are instances, and those that may be. An object of a class that
   is not followed, or with a base outside the program, may be one of anything. *)
and instance_of (ctx : ctx) (t : A.expr) : ((atom -> bool) * (atom -> bool)) option =
  let unknown = function Obj (c, _) -> let k = cls_of c in ignore (get1 (Shape c)); k.opaque || (k.outside || k.action) | Std _ -> true | _ -> false in
  let builtin_ pm = Some (pm, fun a -> pm a || unknown a) in
  match t.desc with
  | A.Tuple ts ->
    let parts = List.map (instance_of ctx) ts in
    if parts = [] || List.exists (fun x -> x = None) parts then None
    else (let parts = List.filter_map Fun.id parts in
          Some ((fun a -> List.exists (fun (s, _) -> s a) parts), fun a -> List.exists (fun (_, m) -> m a) parts))
  | A.Name n when (match resolve ctx n with Builtin _ -> true | _ -> false) ->
    (match n with
     | "int" -> builtin_ (function Int | Bool -> true | _ -> false)
     | "float" -> builtin_ (function Float -> true | _ -> false)
     | "bool" -> builtin_ (function Bool -> true | _ -> false)
     | "str" -> builtin_ (function Str -> true | _ -> false)
     | "bytes" -> builtin_ (function Bytes -> true | _ -> false)
     | "list" -> (fun pm -> Some (pm, fun a -> pm a || unknown a || (match a with Lst _ -> true | _ -> false))) (function Lst g -> made_as g = None | Obj (c, _) -> (cls_of c).below_list | _ -> false)
     | "dict" -> builtin_ (function Dct _ -> true | _ -> false)
     | "tuple" -> builtin_ (function Tup _ | Tups _ -> true | a -> is_named a)
     | "bytearray" -> builtin_ (function Barr -> true | _ -> false)
     | _ when Hashtbl.mem (Lazy.force exceptions) n ->
       let below = function Exc m -> exc_below m n | Obj (c, _) -> List.exists (fun m -> exc_below m n) (cls_of c).excs | _ -> false in
       Some (below, fun a -> below a || unknown a || (match a with Exc _ -> true | _ -> false))
     | "set" | "frozenset" -> Some ((fun _ -> false), fun a -> (match a with St _ -> true | _ -> false) || unknown a)
     | _ -> None)
  | _ ->
    (match eval ctx t with
     | Of s when S.cardinal s = 1 ->
       (match S.choose s with
        | Cls c when not (cls_of c).opaque ->
          let below d = ignore (get1 (Shape d)); List.mem c (cls_of d).mro in
          Some ((function Obj (d, _) -> not (cls_of d).opaque && below d | _ -> false),
                (function Obj (d, _) -> (cls_of d).opaque || below d | _ -> false))
        | _ -> None)
     | _ -> None)

(* (over the copies of a function, and the times it is looked at) *)
and receives (u : unit_in) (l : A.loc) v =
  let t = (s ()).receivers in
  Hashtbl.replace t (u.cname, l) (match Hashtbl.find_opt t (u.cname, l) with Some old -> union old v | None -> v)

and eval (ctx : ctx) (e : A.expr) : v =
  if not convert then eval_ ctx e
  else begin
    let above = !anything_in in
    anything_in := false;
    let v = eval_ ctx e in
    if !why then begin
      (* (an expression that gives anything, where nothing in it does: what no rule follows) *)
      let u = (fn_of ctx.f).u in
      let read = match e.desc with
        | A.Name _ | A.Attribute _ | A.Subscript _ -> true
        | A.Call (f, _, _) -> (match Hashtbl.find_opt (s ()).values (u.cname, f.loc) with
            | Some (Of x) -> S.exists (function Fn f | Bound (_, _, f) | Bound_cls (_, f) -> not (fn_of f).ext | _ -> false) x
            | _ -> false)
        | _ -> false in
      if v = Top && not !anything_in && not read && not u.std && not (Hashtbl.mem told_places (u.cname, e.loc)) then begin
        Hashtbl.replace told_places (u.cname, e.loc) ();
        prerr_endline (Printf.sprintf "flow: not followed: %s:%d:%d-%d:%d" u.path e.loc.line e.loc.col e.loc.end_line e.loc.end_col)
      end
    end;
    anything_in := above || v = Top;
    gives ctx e.loc v;
    v
  end

(* t + (x,), t * n of tuples: a tuple of the items of both, by their places where each side is one tuple alone *)
and joined (u : unit_in) (loc : A.loc) op l r =
  let tuples = function Of x when not (S.is_empty x) -> S.for_all (function Tup (g, _) -> not (is_rest g) | Tups _ -> true | _ -> false) x | _ -> false in
  let number = function Of x when not (S.is_empty x) -> S.for_all (fun a -> a = Int || a = Bool) x | _ -> false in
  let of_any vs = let g = site u loc 17 in List.iter (fun v -> add (Elem g) (items v)) vs; Some (one (Tups g)) in
  match op, l, r with
  | A.Add, Of x, Of y when tuples l && tuples r ->
    let g = site u loc 18 in
    (match S.elements x, S.elements y with
     | [ Tup (a, n) ], [ Tup (b, m) ] when a <> g && b <> g && n + m <= 32 ->
       List.iteri (fun i k -> add (Item (g, i)) (get k)) (List.init n (fun i -> Item (a, i)) @ List.init m (fun i -> Item (b, i)));
       Some (one (Tup (g, n + m)))
     | _ -> of_any [ l; r ])
  | A.Mult, _, _ when tuples l && number r -> of_any [ l ]
  | A.Mult, _, _ when tuples r && number l -> of_any [ r ]
  | _ -> None

(* The displays inside a long one, `TABLE = {1: (b"a", 0), 2: (b"b", 1), ...}`: those of one shape are one place, or the set of what the table
   holds would be past what is told apart (too_many) *)
and share_sites (u : unit_in) (xs : A.expr list) =
  let s = s () in
  let x = if s.cur >= 0 then s.fns.(s.cur).ictx else 0 in
  let shape (e : A.expr) = match e.desc with
    | A.Tuple xs when not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs) -> Some (0, List.length xs)
    | A.List _ -> Some (1, 0) | A.Dict _ -> Some (2, 0) | A.Set _ -> Some (3, 0)
    | _ -> None in
  let shapes = List.sort_uniq compare (List.filter_map shape xs) in
  List.iter (fun k ->
      match List.filter (fun e -> shape e = Some k) xs with
      | (first : A.expr) :: (second :: _ as rest) when not (Hashtbl.mem s.sites (u.cname, second.loc, 0, x)) ->
        let g = site u first.loc 0 in
        List.iter (fun (e : A.expr) ->
            Hashtbl.replace s.sites (u.cname, e.loc, 0, x) g;
            if x <> 0 then Hashtbl.replace s.sites (u.cname, e.loc, 0, 0) (whole_site g)) rest;
        let all = first :: rest in
        let items (e : A.expr) = match e.desc with A.Tuple xs | A.List xs | A.Set xs -> xs | A.Dict (_, vs) -> vs | _ -> [] in
        if fst k = 0 then List.iter (fun i -> share_sites u (List.map (fun e -> List.nth (items e) i) all)) (List.init (snd k) Fun.id)
        else share_sites u (List.concat_map items all)
      | _ -> ()) shapes

(* What the expression at [loc] gives, or the operation of an augmented assignment there *)
and gives (ctx : ctx) (loc : A.loc) v =
  if convert then begin
    (* (a list that is taken as a tuple proves no tuple) *)
    let v = match v with Of x when S.exists (function Tup (g, _) -> is_rest g | _ -> false) x -> Top | _ -> v in
    let t = (s ()).values and k = ((fn_of ctx.f).u.cname, loc) in
    Hashtbl.replace t k (match Hashtbl.find_opt t k with Some old -> union old v | None -> v)
  end

(* (str(x), f"{x}" and the like of an object whose __str__ may give one of a class below str: that object) *)
and eval_ (ctx : ctx) (e : A.expr) : v =
  let v = eval_written ctx e in
  if not (Syntax.Str_results.active ()) || v = Top then v
  else match Syntax.Str_results.text_of e with
    | None -> v
    | Some x -> (match eval_written ctx x with
        | Of xs when S.for_all (function Int | Float | Bool | Str | Bytes | Barr | None_ | Range | Arr _ | Lst _ | Dct _ | St _ | Tup _ | Tups _ -> true | _ -> false) xs -> v
        | _ -> Top)
and eval_written (ctx : ctx) (e : A.expr) : v =
  let u = (fn_of ctx.f).u in
  let ev = eval ctx in
  match e.desc with
  | A.Constant c -> (match c with
      | A.Int _ -> one Int | A.Float _ -> one Float | A.Str _ -> one Str | A.Bytes _ -> one Bytes | A.Bool _ -> one Bool | A.None_ -> one None_
      | A.Imag _ | A.Ellipsis -> Top)
  | A.JoinedStr xs -> List.iter (fun x -> ignore (ev x)) xs; one Str
  | A.FormattedValue (x, _, spec) -> ignore (ev x); Option.iter (fun x -> ignore (ev x)) spec; one Str
  (* (the mark of a variable without a value yet: no program reads it) *)
  | A.Name n when n = Dynamic.unbound_name -> none
  | A.Name "slice" when (match resolve ctx "slice" with Builtin _ -> true | _ -> false) -> sliced (); Top
  | A.Name "NotImplemented" when (match resolve ctx "NotImplemented" with Builtin _ -> true | _ -> false) -> one Not_impl
  | A.Name n when (match List.assoc_opt n ctx.last with Some (alone, _) -> alone | None -> false) -> narrowed ctx n (Lazy.force (snd (List.assoc n ctx.last)))
  | A.Name n -> (match resolve ctx n with
      | Place (Cattr (c, _) as k) ->
        (* (a class body reads the name of the scope around it until it binds its own) *)
        joins [ get k; of_list (List.map (fun m -> Fn m) (Hashtbl.find_all (cls_of c).methods n)); eval { ctx with in_cls = None } e ]
      | Place (Glob (m, _) as k) when Hashtbl.mem (Lazy.force builtin_names) n ->
        (* (a module's name that is a built-in's too is the built-in until the module binds it) *)
        let cur = fn_of ctx.f in
        let before = match Hashtbl.find_opt (s ()).first_bound (m, n) with
          | None -> true
          | Some line -> (match cur.body with Module _ -> cur.u.cname = m && e.loc.line <= line | _ -> false) in
        if before then join (get k) Top else get k
      | Place (Var (id, _) as k) ->
        (match ctx.beside with
         | Some (f, g) when f = id && fixed id n && not (List.mem_assoc n (fn_of id).anns)
                            && (let a = args_of (fn_of id) in List.exists (fun (x : A.arg) -> x.name = n) (params a @ a.kwonlyargs)) ->
           narrowed ctx n (get (Paired (g, n)))
         | _ -> narrowed ctx n (get k))
      | Place (Glob (m, _) as k) ->
        let v = get k in
        (match Hashtbl.find_opt (s ()).by_cname m with
         | Some v' when v'.std && v = Top && u.cname <> m && not (Hashtbl.mem (s ()).inert (u.cname, e.loc)) -> put_out v'.py
         | _ -> ());
        narrowed ctx n v
      | Place k -> narrowed ctx n (get k)
      | Builtin b ->
        if Hashtbl.mem by_value (u.cname, e.loc) then begin
          computes ctx e e Top "" [ "" ];
          match b with
          | "getattr" -> ignore (read_named Top "" [ "" ])
          | "hasattr" -> has_named Top [ "" ]
          | "setattr" -> store_named Top "" [ "" ] Top
          | _ -> ()
        end;
        Top)
  | A.NamedExpr (t, x) -> let v = ev x in assign ctx t v; v
  | A.Lambda (a, b) ->
    let id = new_fn u e.loc (Lam (a, b)) "<lambda>" ~parent:(Some ctx.f) ~cls:None ~kind:Plain in
    defaults ctx id a;
    one (Fn id)
  | A.IfExp (c, a, b) -> ignore (ev c); let yes, no = cond ctx c in join (eval (under_ ctx yes) a) (eval (under_ ctx no) b)
  | A.BoolOp (op, xs) ->
    (* (an operand is reached where those before it were true, of `and`, or false; `or` gives none of them but
       the last where it is None) *)
    let rec go ctx = function
      | [] -> none
      | [ x ] -> eval ctx x
      | x :: rest ->
        let v = eval ctx x in
        let yes, no = cond ctx x in
        let v = if op = A.Or then (match v with Of s -> Of (S.remove None_ s) | Top -> Top) else v in
        join v (go (under_ ctx (if op = A.And then yes else no)) rest) in
    go ctx xs
  | A.UnaryOp (A.Not, x) -> ignore (ev x); one Bool
  | A.UnaryOp (_, x) -> (match ev x with
      | Of s when S.for_all (fun a -> number a || a = None_) s -> Of (S.map (function Bool -> Int | a -> a) (S.remove None_ s))
      | v -> leave v; Top)
  (* (an int to the power of a constant that is not negative is an int) *)
  | A.BinOp (a, A.Pow, { desc = A.Constant (A.Int _); _ }) when (match ev a with Of s -> not (S.is_empty s) && S.for_all (fun a -> a = Int || a = Bool) s | Top -> false) -> one Int
  | A.BinOp (a, op, b) -> let l = ev a in let r = ev b in power u e.loc op l r (match joined u e.loc op l r with Some v -> v | None -> binop op l r)
  (* (the class of a value, compared or named: no object of it is made) *)
  | A.Compare (a, ops, bs) -> compare_ ops (List.map (fun x -> match type_of ctx x with Some y -> ignore (ev y); one Range | None -> ev x) (a :: bs))
  | A.Attribute (x, ("__name__" | "__qualname__" | "__module__")) when type_of ctx x <> None -> ignore (ev (Option.get (type_of ctx x))); one Str
  | A.Attribute (x, "__dict__") -> let xv = latest ctx x in receives u x.loc xv; dict_of ctx e x xv; Top
  | A.Attribute (x, ("__setattr__" | "__getattribute__" | "__delattr__")) when Hashtbl.length by_value > 0 && Hashtbl.mem by_value (u.cname, e.loc) ->
    leave (ev x); by_any_name ctx e; Top
  | A.Attribute (x, n) -> let xv = latest ctx x in receives u x.loc xv; attribute xv n
  | (A.List xs | A.Dict (_, xs) | A.Set xs) when (if List.compare_length_with xs 16 > 0 then share_sites u xs; false) -> Top
  | A.List xs when xs <> [] && List.compare_length_with xs 64 <= 0 && not (List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs) ->
    let g = site u e.loc 0 in
    List.iteri (fun i x -> put_at g i (ev x)) xs;
    one (Lst g)
  | A.List xs | A.Set xs ->
    let g = site u e.loc 0 in
    List.iter (fun (x : A.expr) -> match x.desc with A.Starred y -> add (Elem g) (items (ev y)) | _ -> add (Elem g) (ev x)) xs;
    one (match e.desc with A.List _ -> Lst g | _ -> St g)
  | A.Tuple xs ->
    if List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) xs then (List.iter (fun x -> leave (ev x)) xs; Top)
    else begin
      let g = site u e.loc 0 in
      List.iteri (fun i (x : A.expr) ->
          let tag = tag_text x in
          let known = Option.value (Hashtbl.find_opt (s ()).tags (whole_site g, i)) ~default:[] in
          if not (List.mem tag known) then Hashtbl.replace (s ()).tags (whole_site g, i) (tag :: known);
          add (Item (g, i)) (ev x)) xs;
      one (Tup (g, List.length xs))
    end
  | A.Dict (ks, vs) ->
    let g = site u e.loc 0 in
    List.iter2 (fun k x -> match k with
        | Some k -> add (Dkey g) (ev k); add (Elem g) (ev x)
        | None ->
          let v = ev x in
          if not (into_dict g v) then (leave v; add (Dkey g) Top; add (Elem g) Top)) ks vs;
    one (Dct g)
  | A.ListComp (x, gs) | A.SetComp (x, gs) | A.GeneratorExp (x, gs) ->
    (* (a generator runs later, when a test may hold no more) *)
    let ctx = match e.desc with A.GeneratorExp _ -> { ctx with narrow = []; last = []; beside = None } | _ -> ctx in
    let ctx = comprehension ctx gs in
    let g = site u e.loc 0 in
    add (Elem g) (eval ctx x);
    one (match e.desc with A.ListComp _ -> Lst g | A.SetComp _ -> St g | _ -> Iter g)
  | A.DictComp (k, x, gs) ->
    let ctx = comprehension ctx gs in
    let g = site u e.loc 0 in
    add (Dkey g) (eval ctx k); add (Elem g) (eval ctx x);
    one (Dct g)
  | A.Subscript (x, { desc = A.Slice (a, b, c); _ }) ->
    List.iter (fun x -> Option.iter (fun x -> ignore (ev x)) x) [ a; b; c ];
    (match as_tuples (ev x) with
     | Top -> any_indexed (); sliced (); Top
     | Of s' -> joins (List.map (function
         (* (from another place than the first: a list of its own) *)
         | Lst g when a <> None || c <> None && Hashtbl.mem (s ()).positioned (whole_site g) ->
           let h = site u e.loc 15 in
           add (Elem h) (get (Elem g)); one (Lst h)
         | (Lst _ | Str | Bytes | Barr | Arr _) as a -> one a
         | None_ | Int | Float | Bool -> none   (* (a TypeError) *)
         (* (of a tuple between bounds that are written: the items there, in a tuple of its own) *)
         | Tup (g, n) when c = None && written_bound a <> None && written_bound b <> None ->
           let at d x = match Option.get (written_bound x) with None -> d | Some k -> max 0 (min n (if k < 0 then k + n else k)) in
           let from = at 0 a in
           let m = max 0 (at n b - from) and h = site u e.loc 0 in
           for i = 0 to m - 1 do add (Item (h, i)) (get (Item (g, from + i))) done;
           one (Tup (h, m))
         | Tups g -> one (Tups g)
         | Tup _ as a -> let h = site u e.loc 16 in add (Elem h) (items (one a)); one (Tups h)
         | a -> sliced (); leave_atom a; Top) (S.elements s')))
  | A.Subscript (x, i) ->
    let iv = ev i in
    (* (an index that may be anything may be a slice, where the program has them as values) *)
    let part a = if iv = Top && get slices = Top then one a else none in
    (match as_tuples (ev x) with
     | Top -> any_indexed (); leave iv; Top
     | Of s -> joins (List.map (function
         | Lst g -> join (match i.desc with
             | A.Constant (A.Int k) when (match int_of_string_opt k with Some k -> k < 64 | None -> false) -> at_place g (int_of_string k)
             | _ -> get (Elem g)) (part (Lst g))
         (* (a defaultdict puts a key into itself that it is asked for) *)
         | Dct g -> if made_as g = Some "defaultdict" then add (Dkey g) iv; under_key g (Some i)
         | (Tup _ | Tups _) as a when part a <> none -> leave_atom a; Top
         | Tups g -> get (Elem g)
         | Tup (g, n) -> (match i.desc with
             | A.Constant (A.Int k) when (match int_of_string_opt k with Some k -> k < n | None -> false) -> get (Item (g, int_of_string k))
             | _ -> joins (List.init n (fun k -> get (Item (g, k)))))
         | Str -> one Str
         | (Bytes | Barr) as a -> join (one Int) (part a)
         | Arr floats as a -> join (array_item floats) (part a)
         | Obj (c, x) when (cls_of c).below_list ->
           let g = own_items c x in
           (match i.desc with A.Slice _ -> one (Lst g) | _ -> join (get (Elem g)) (part (Lst g)))
         | Obj (c, x) when not (cls_of c).outside -> Option.value (own_method c x "__getitem__" [ one (Obj (c, x)); iv ]) ~default:none
         | None_ | Int | Float | Bool -> none   (* (a TypeError) *)
         | Std (m, c) -> given_to m iv; leave iv; (match std_member ~called:true m c "__getitem__" with Top -> put_out m; Top | v -> v)
         | Cls c when (cls_of c).enum -> leave iv; one (Obj (c, 0))   (* (a member by its name) *)
         | Cls c -> one (Cls c)   (* (a generic class with its arguments) *)
         | a -> leave iv; leave_atom a; Top) (S.elements s)))
  | A.Call (f, args, kws) -> call ctx e f args kws
  | A.Starred x -> leave (ev x); Top
  (* (what send() gives it is not followed) *)
  | A.Yield x ->
    let v = (match x with Some x -> ev x | None -> one None_) in
    let f = fn_of ctx.f in
    if f.is_async then goes ~star:false [ v ] else add (Elem (given_by f)) v;
    Top
  | A.YieldFrom x -> let v = ev x in add (Elem (given_by (fn_of ctx.f))) (items v); Top
  | A.Await x -> let v = ev x in to_any v; goes ~star:false [ v ]; Top
  | A.Slice (a, b, c) -> List.iter (fun x -> Option.iter (fun x -> ignore (ev x)) x) [ a; b; c ]; Top

(* A slice's bound that is written there: Some None where it has none, None where it is no constant *)
and written_bound (x : A.expr option) = match x with
  | None | Some { desc = A.Constant A.None_; _ } -> Some None
  | Some { desc = A.Constant (A.Int k); _ } -> Option.map Option.some (int_of_string_opt k)
  | Some { desc = A.UnaryOp (A.USub, { desc = A.Constant (A.Int k); _ }); _ } -> Option.map (fun k -> Some (- k)) (int_of_string_opt k)
  | Some _ -> None

and type_of (ctx : ctx) (e : A.expr) = match e.desc with
  | A.Call ({ desc = A.Name "type"; _ }, [ ({ desc; _ } as x) ], []) when (match desc with A.Starred _ -> false | _ -> true)
                                                                       && (match resolve ctx "type" with Builtin _ -> true | _ -> false) -> Some x
  | _ -> None

(* A slice becomes a value that the program can index with: slice(...), what an object's __getitem__ is given *)
and sliced () = add slices Top

and comprehension (ctx : ctx) (gs : A.comprehension list) =
  List.fold_left (fun ctx (g : A.comprehension) ->
      let it = items (eval ctx g.iter) in
      let ctx = { ctx with comp = List.map (fun n -> (n, Var (ctx.f, Printf.sprintf "%s@%d:%d" n g.target.loc.line g.target.loc.col))) (W.target_names g.target) @ ctx.comp } in
      assign ctx g.target it;
      List.iter (fun x -> ignore (eval ctx x)) g.ifs;
      ctx) ctx gs

and defaults (ctx : ctx) id (a : A.arguments) =
  let ps = params a in
  let n = List.length ps - List.length a.defaults in
  let id = (fn_of id).orig in
  List.iteri (fun i (p : A.arg) -> if i >= n then add (Default (id, p.name)) (eval ctx (List.nth a.defaults (i - n)))) ps;
  List.iter2 (fun (p : A.arg) d -> Option.iter (fun d -> add (Default (id, p.name)) (eval ctx d)) d) a.kwonlyargs a.kw_defaults

(* A call that passes on (`f( **kwargs)`) a function's own `**kwargs`, whose names are known: each may be given or not, so the call is looked at with all
   of them and with none *)
and call (ctx : ctx) (e : A.expr) (f : A.expr) (args : A.expr list) (kws : A.keyword list) =
  (* (f( *t) of a tuple: its items, for each tuple it may be; of a call among the arguments of such a one, for each length alone) *)
  let spread = match List.filter (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) args with
    | [ { desc = A.Starred y; _ } ] ->
      (match as_tuples (latest ctx y) with
       (* (none yet: no call yet) *)
       | Of x when S.for_all (function Tup _ | None_ -> true | _ -> false) x ->
         let tuples = List.filter_map (function Tup (g, n) -> Some (g, n) | _ -> None) (S.elements x) in
         let item i (g, _) = get (Item (g, i)) in
         let u = (fn_of ctx.f).u in
         if ctx.spreading then
           Some (List.map (fun n -> (ctx, site ~here:false u e.loc 13, List.init n (fun i -> joins (List.map (item i) (List.filter (fun (_, m) -> m = n) tuples)))))
                   (List.sort_uniq compare (List.map snd tuples)))
         else
           (* (the function's own `*args`: with each tuple go the parameters of the calls that made it) *)
           let own = match y.desc with
             | A.Name n -> (match resolve ctx n with
                 | Place (Var (f, m)) when m = n && fixed f n && (match (args_of (fn_of f)).vararg with Some a -> a.name = n | None -> false) -> Some f
                 | _ -> None)
             | _ -> None in
           (* (of `f, *args = t`, f is the one of the tuple that args is of) *)
           let with_it g = match Hashtbl.find_opt (s ()).rests g with
             | Some (t, beside) when Hashtbl.mem (s ()).site_insts g = false ->
               under_ ctx (List.filter_map (fun (m, j) -> match get (Item (t, j)) with
                   | Of x when S.for_all (function Fn _ | Cls _ -> true | _ -> false) x -> Some (m, fun a -> S.mem a x)
                   | _ -> None) beside)
             | _ -> ctx in
           Some (List.map (fun (g, n) ->
               ({ (with_it g) with spreading = true; beside = Option.map (fun f -> (f, g)) own }, site ~here:false u e.loc (100 + g), List.init n (fun i -> item i (g, n)))) tuples)
       | _ -> None)
    | _ -> None in
  let call_with ctx e f args kws more = match spread with
    | Some ways -> joins (List.map (fun (ctx, way, items) -> call_with ctx e f args kws more ~way ~items:(Some items)) ways)
    | None -> call_with ctx e f args kws more ~way:(site ~here:false (fn_of ctx.f).u e.loc 13) ~items:None in
  let passed_on (k : A.keyword) =
    k.arg <> None
    || (match eval ctx k.value with
        | Of x ->
          S.for_all (function Dct g when Hashtbl.mem (s ()).spread g -> ignore (get1 (Names g)); empty (get (Rest g)) | _ -> false) x
        | _ -> false) in
  if List.exists (fun (k : A.keyword) -> k.arg = None) kws && List.for_all passed_on kws then
    let given = List.concat_map (fun (k : A.keyword) -> if k.arg <> None then [] else
                                     List.concat_map (function
                                         | Dct g -> List.map (fun n -> (n, get (Named (g, n)))) (Hashtbl.find (s ()).spread g)
                                         | _ -> []) (atoms (eval ctx k.value))) kws in
    let kws = List.filter (fun (k : A.keyword) -> k.arg <> None) kws in
    let without = call_with ctx e f args kws [] in
    if given = [] then without else join without (call_with ctx e f args kws given)
  else call_with ctx e f args kws []

(* What `*x` of a call spreads, or the object of `x.name`. Of a name that holds several things it is what the statement that bound it
   last gave, where no other can have come between (`args = parse(); ... args.name ...; args = TABLE[name]; f( *args)`) *)
and latest (ctx : ctx) (x : A.expr) =
  match x.desc with
  | A.Name n when (match List.assoc_opt n ctx.last with Some (alone, _) -> not alone | None -> false) && not (List.mem_assoc n ctx.comp) ->
    let alone = match resolve ctx n with
      | Place (Var _) -> narrowable ctx n
      | Place (Glob (m, k)) ->
        let f = fn_of ctx.f in
        k = n && f.u.cname = m && (match f.body with Module _ -> true | _ -> false) && not (Hashtbl.mem (Lazy.force builtin_names) n || Hashtbl.mem (rebound f.orig) n)
        && empty (get (Foreign (m, n)))
      | _ -> false in
    let several = lazy (match resolve ctx n with Place k -> (match get k with Of s -> S.cardinal s > 1 | Top -> true) | Builtin _ -> false) in
    if alone && Lazy.force several then (let v = narrowed ctx n (Lazy.force (snd (List.assoc n ctx.last))) in gives ctx x.loc v; v) else eval ctx x
  | _ -> eval ctx x

(* locals(): a dict of what the variables of the function and of those around it hold *)
and locals_of (ctx : ctx) (e : A.expr) =
  let f = fn_of ctx.f in
  let rec around (f : fn) = Hashtbl.fold (fun n () l -> (f.id, n) :: l) f.locals [] @ (match f.parent with Some p -> around (fn_of p) | None -> []) in
  match f.body with
  | Def _ when ctx.in_cls = None ->
    let g = site f.u e.loc 0 in
    add (Dkey g) (one Str);
    List.iter (fun (id, n) -> match (fn_of id).body with Module _ -> () | _ -> add (Elem g) (get (Var (id, n)))) (around f);
    one (Dct g)
  | _ -> raise (Unreached.Open (Printf.sprintf "%s:%d: locals() outside a function" (Filename.basename f.u.path) !at_line))
and call_with (ctx : ctx) (e : A.expr) (f : A.expr) (args : A.expr list) (kws : A.keyword list) (more : (string * v) list) ~way ~(items : v list option) =
  match as_built_in f args kws with
  | Some (n, args) ->
    (* (what the class itself may have under the name) *)
    (match f.desc with A.Attribute (o, _) when List.compare_lengths args (match e.desc with A.Call (_, l, _) -> l | _ -> []) = 0 -> ignore (eval ctx o) | _ -> ());
    if resolve ctx "object" <> Builtin "object" || resolve ctx n <> Builtin n then raise (Unreached.Open (Printf.sprintf "%s:%d: %s, where the program has an `object` or a `%s` of its own" (Filename.basename (fn_of ctx.f).u.path) !at_line n n));
    (* (`super().__setattr__(n, v)`: of the method's own object) *)
    let args = match args with
      | { desc = A.Call ({ desc = A.Name "super"; _ }, [], []); loc } :: r when (fn_of ctx.f).cls <> None -> A.mk (A.Name (self_name (fn_of ctx.f))) loc :: r
      | _ -> args in
    (* (the program's stores by a whole name are known by its text where setattr() is called: Dynamic.note_stores. What a method stores is known by this) *)
    (match args with
     | o :: name :: rest when n = "setattr" || n = "delattr" ->
       (match names_of ctx name with
        | Texts ts -> let ov = eval ctx o in store_named ov (surely ctx o ov) (List.map exactly ts) (match rest with v :: _ -> eval ctx v | [] -> none)
        | Begin _ -> ())
     | _ -> ());
    call_built_in ctx e (A.mk (A.Name n) f.loc) args [] [] ~way ~items
  | None -> by_any_name ctx f; call_built_in ctx e f args kws more ~way ~items
(* object.__setattr__ and the like as a value, which is called with who knows what *)
and by_any_name (ctx : ctx) (f : A.expr) = match f.desc with
  | A.Attribute (_, m) when Hashtbl.length by_value > 0 && Hashtbl.mem by_value ((fn_of ctx.f).u.cname, f.loc) ->
    (match m with
     | "__getattribute__" -> ignore (read_named Top "" [ "" ])
     | "__setattr__" -> store_named Top "" [ "" ] Top
     | _ -> store_named Top "" [ "" ] none; List.iter deletes (Hashtbl.fold (fun n _ l -> n :: l) (s ()).named []))
  | _ -> ()
and call_built_in (ctx : ctx) (e : A.expr) (f : A.expr) (args : A.expr list) (kws : A.keyword list) (more : (string * v) list) ~way ~(items : v list option) =
  let ev = eval ctx in
  let inert (x : A.expr) = match x.desc with
    | A.Name n -> (match resolve ctx n with
        | Builtin b -> Hashtbl.mem (Lazy.force builtin_names) b
        | Place (Glob (m, _) as k) -> (match Hashtbl.find_opt (s ()).by_cname m with
            | Some v -> v.std && not (Hashtbl.mem (s ()).replaced k)
                        && List.exists (fun (st : A.stmt) -> match st.s with A.FunctionDef { fname = x; _ } | A.ClassDef { cname = x; _ } -> Glob (m, x) = k | _ -> false) v.ast.body
            | None -> false)
        | Place _ -> false)
    | _ -> false in
  let own_args = args @ List.map (fun (k : A.keyword) -> k.value) kws in
  let u = (fn_of ctx.f).u in
  List.iter (fun (x : A.expr) -> if inert x then Hashtbl.replace (s ()).inert (u.cname, x.loc) ()) own_args;
  (* (what is given to the standard module [m]: not a built-in or a library's function or class that is an argument, `type=int`) *)
  let given_all to_ pos kw =
    if List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) args || List.exists (fun (k : A.keyword) -> k.arg = None) kws || List.length pos <> List.length args || List.length kw <> List.length kws
    then (List.iter to_ pos; List.iter (fun (_, v) -> to_ v) kw; if List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) args || List.exists (fun (k : A.keyword) -> k.arg = None) kws then to_ Top)
    else (List.iter2 (fun x v -> if not (inert x) then to_ v) args pos; List.iter2 (fun (k : A.keyword) (_, v) -> if not (inert k.value) then to_ v) kws kw) in
  (* (a built-in leads to nothing of the program's) *)
  let goes_on pos kw =
    let but (x : A.expr) v = if v = Top && inert x then none else v in
    let pos = if List.length pos = List.length args then List.map2 but args pos else pos
    and kw = if List.length kw = List.length kws then List.map2 (fun (k : A.keyword) (_, v) -> but k.value v) kws kw else List.map snd kw in
    goes ~star:(List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> items = None | _ -> false) args || List.exists (fun (k : A.keyword) -> k.arg = None) kws) (pos @ kw) in
  (* (what it gives back may be an object of its own; not where nothing takes it) *)
  let from m v = if v = Top && not (Hashtbl.mem (s ()).inert (u.cname, e.loc)) then put_out m; v in
  let starred = List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) args in
  let star = (starred && items = None) || List.exists (fun (k : A.keyword) -> k.arg = None) kws in
  let pos () = List.concat_map (fun (x : A.expr) -> match x.desc, items with
      | A.Starred _, Some items -> items
      | A.Starred y, None -> leave (ev y); []
      | _ -> [ ev x ]) args in
  let kw () = List.filter_map (fun (k : A.keyword) -> match k.arg with Some n -> Some (n, ev k.value) | None -> leave (ev k.value); None) kws @ more in
  let cur = fn_of ctx.f in
  let local n = match resolve ctx n with Place (Glob _) | Builtin _ -> false | _ -> true in
  match if star || starred then None else match f.desc with
      | A.Subscript ({ desc = A.Name n; _ }, _) | A.Name n | A.Attribute ({ desc = A.Name n; _ }, _) when local n -> None
      | _ -> collection_name u f with
  | Some cls -> made_collection ctx e cls args (pos ()) (kw ())
  | None ->
  match if star || starred then None else match unpacked ctx e f args with Some v -> Some v | None -> library ctx f args kws with
  | Some v ->
    let pos = pos () and kw = kw () in
    (match f.desc with
     | A.Name n -> (match resolve ctx n with
         | Place (Glob (m, _)) -> (match Hashtbl.find_opt (s ()).by_cname m with Some v when v.std -> given_all (given_to v.py) pos kw | _ -> ())
         | _ -> ())
     | _ -> ());
    (match v with
     | Of x when S.mem (Std ("argparse", "Namespace")) x -> if args <> [] then unparsed ~known:true (); List.iter (fun (n, v) -> add (Parsed n) (as_parsed v)) kw
     | _ -> ());
    goes_on pos kw; v
  | None ->
  match f.desc with
  (* super().name(...): the next class's after the method's own, for each class of self *)
  | A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, n) when cur.cls <> None && (match resolve ctx "super" with Builtin _ -> true | _ -> false) ->
    let own = Option.get cur.cls in
    let pos = pos ()
    and kw =
      if n = "__init__" && (cls_of own).action then
        (* (`**kwargs` of the method's own, which holds what add_argument() is given) *)
        List.filter_map (fun (k : A.keyword) -> match k.arg with
            | Some n -> Some (n, ev k.value)
            | None ->
              (match ev k.value with
               | Of x when S.for_all (function Dct g -> Hashtbl.mem (s ()).spread g && empty (get (Rest g)) | _ -> false) x -> ()
               | v -> leave v); None) kws
      else kw () in
    (match get (Var (ctx.f, self_name cur)) with
     | Top -> goes_on pos kw; Top
     | Of s -> joins (List.map (fun a ->
         let c = match a with Obj (c, x) -> Some (c, x) | Cls c -> Some (c, 0) | _ -> None in
         match c with
         | None -> none
         | Some (c, x) ->
           let rec after = function x :: r -> if x = own then r else after r | [] -> [] in
           (match List.find_map (fun b -> match Hashtbl.find_all (cls_of b).methods n with [] -> None | ms -> Some ms) (after (cls_of c).mro) with
            | Some ms -> joins (List.map (fun m -> if (fn_of m).kind = Static then call_fn ~way m pos kw ~star else call_fn ~way (inst m x) (one a :: pos) kw ~star) ms)
            | None when (cls_of c).below_list && List.mem n list_names -> method_call ctx e (Lst (own_items c x)) (if star || starred then "" else n) pos kw
            (* (argparse.Action's own: it keeps what add_argument() was given, which has gone there already) *)
            | None when (cls_of c).action && n = "__init__" -> List.iter (given_to "argparse") (pos @ List.map snd kw); List.iter leave (pos @ List.map snd kw); one None_
            | None ->
              goes_on pos kw;
              if n = "__init__" then one None_ else if (cls_of c).outside || special n then Top else none)) (S.elements s)))
  (* array(typecode, items) *)
  | A.Name n when array_name u n && (match resolve ctx n with Builtin _ -> true | Place _ -> false) -> made_array ~star:(star || starred) args (pos ()) (kw ())
  | A.Attribute ({ desc = A.Name m; _ }, ("array" | "ArrayType")) when array_name ~modul:true u m && (match resolve ctx m with Builtin _ -> true | Place _ -> false) ->
    made_array ~star:(star || starred) args (pos ()) (kw ())
  | A.Name n when (match resolve ctx n with Builtin _ -> true | _ -> false) ->
    (match n, args with
       | ("getattr" | "setattr" | "hasattr" | "delattr"), _ :: { desc = A.Constant (A.Str x); _ } :: _ -> Hashtbl.replace (s ()).by_name x ()
       | _ -> ());
    (match n, args with
     (* (`getattr( *a)`: of what may be anything, by any name) *)
     | ("getattr" | "hasattr" | "setattr" | "delattr"), _ when star || starred || kws <> [] ->
       let vs = pos () @ List.map snd (kw ()) in
       let o = match vs with o :: _ :: _ when not star -> o | _ -> Top in
       (match n with
        | "getattr" -> ignore (read_named o "" [ "" ])
        | "hasattr" -> has_named o [ "" ]
        | "setattr" -> store_named o "" [ "" ] Top
        | _ -> store_named o "" [ "" ] none; List.iter deletes (Hashtbl.fold (fun n _ l -> n :: l) (s ()).named []));
       goes ~star vs;
       if n = "getattr" then Top else if n = "hasattr" then one Bool else one None_
     | "locals", [] when kws = [] -> locals_of ctx e
     | "getattr", o :: ({ desc = A.Constant (A.Str "__dict__"); _ } :: _ as rest) -> let ov = ev o in List.iter (fun x -> leave (ev x)) rest; dict_of ctx e o ov; Top
     | "getattr", [ o; { desc = A.Constant (A.Str x); _ } ] -> attribute (ev o) x
     | "getattr", [ o; { desc = A.Constant (A.Str x); _ }; d ] -> join (attribute (ev o) x) (ev d)
     (* (a property runs) *)
     | "hasattr", [ o; { desc = A.Constant (A.Str x); _ } ] -> ignore (attribute (ev o) x); one Bool
     | "setattr", [ o; { desc = A.Constant (A.Str x); _ }; v ] -> store (ev o) x (ev v); one None_
     (* (of a name that is computed) *)
     | ("getattr" | "hasattr"), o :: n :: rest when not (star || starred) && kws = [] && List.compare_length_with rest 2 < 0 ->
       let ov = ev o in
       ignore (ev n);
       let v = match (match dests_of ctx n with Some ts -> Texts ts | None -> names_of ctx n) with
         | Texts ts -> List.iter (fun t -> Hashtbl.replace (s ()).by_name t ()) ts; joins (List.map (attribute ov) ts)
         | Begin prefixes when f.desc = A.Name "hasattr" -> has_named ov prefixes; one Bool
         | Begin prefixes -> let only = surely ctx o ov in computes ctx e f ov only prefixes; read_named ov only prefixes in
       let v = List.fold_left (fun v d -> join v (ev d)) v rest in
       if f.desc = A.Name "hasattr" then one Bool else v
     | "setattr", [ o; n; v ] when not (star || starred) && kws = [] ->
       let ov = ev o in
       ignore (ev n);
       (match names_of ctx n with
        | _ when dests_of ctx n <> None ->
          let v = ev v in
          let apart = match ov with Top -> ov | Of x -> Of (S.remove (Std ("argparse", "Namespace")) x) in
          List.iter (fun t -> Hashtbl.replace (s ()).by_name t (); store ov t v; if not (empty apart) then store_named apart (surely ctx o apart) [ exactly t ] v) (Option.get (dests_of ctx n))
        | Texts ts -> List.iter (fun t -> Hashtbl.replace (s ()).by_name t (); store ov t (ev v)) ts
        | Begin prefixes -> let only = surely ctx o ov in computes ctx e f ov only prefixes; store_named ov only prefixes (ev v));
       one None_
     | "delattr", [ o; n ] when not (star || starred) && kws = [] ->
       let ov = ev o in
       ignore (ev n);
       (match names_of ctx n with
        | Texts ts -> List.iter (fun t -> Hashtbl.replace (s ()).by_name t (); deletes t) ts
        | Begin prefixes -> computes ctx e f ov (surely ctx o ov) prefixes; store_named ov (surely ctx o ov) prefixes none;
          ignore (get1 (Wild "*"));
          let of_it k = match k, ov with
            | (Field (c, _, _) | Cattr (c, _)), Of x -> S.exists (function Obj (d, _) -> c = d || List.mem c (cls_of d).mro | Cls d -> c = d | _ -> false) x
            | _ -> true in
          List.iter deletes (Hashtbl.fold (fun n k l -> if begins_so n prefixes && of_it k then n :: l else l) (s ()).named []));
       one None_
     | "globals", [] when kws = [] -> all_globals u; Top
     | "dir", ([] | [ _ ]) when not (star || starred) && kws = [] -> List.iter (fun x -> ignore (ev x)) args; fresh_list ctx e (one Str)
     | "vars", [ o ] when not (star || starred) && kws = [] -> ignore n; let ov = ev o in dict_of ctx e o ov; Top
     | _ -> if star || starred then builtin ctx e "" (pos ()) (kw ()) else builtin ctx e n (pos ()) (kw ()))
  (* object.__setattr__(o, "x", v), as a frozen dataclass's method writes it *)
  | A.Attribute _ when stores_by_object f && kws = [] && not starred && List.length args = 3 ->
    (match args with
     | _ when resolve ctx "object" <> Builtin "object" -> raise (Unreached.Open (Printf.sprintf "%s:%d: __setattr__" (Filename.basename u.path) !at_line))
     | [ o; n; v ] ->
       let ov = ev o in
       ignore (ev n);
       (match names_of ctx n with
        (* (a standard module does it: its store may be of any name) *)
        | Texts ts -> let v = ev v in List.iter (fun t -> Hashtbl.replace (s ()).by_name t (); store ov t v) ts; store_named ov (surely ctx o ov) ts v
        | Begin prefixes -> let only = surely ctx o ov in computes ctx e { f with desc = A.Name "object.__setattr__" } ov only prefixes; store_named ov only prefixes (ev v));
       one None_
     | _ -> Top)
  | A.Attribute (o, n) ->
    let ov = latest ctx o in
    receives u o.loc ov;
    let pos = pos () and kw = kw () in
    (* (what a format's text says is indexed is not known but of a text that is written there and says nothing of it) *)
    if List.mem n [ "format"; "vformat"; "format_map" ]
       && (match ov with Top -> true | Of s -> S.mem Str s)
       && (match o.desc with A.Constant (A.Str t) -> String.contains t '[' | _ -> true) then all_indexed ();
    if List.mem n [ "add_argument"; "set_defaults"; "add_subparsers"; "register" ] && Hashtbl.mem (s ()).uses "argparse"
       && (match ov with Top -> true | Of s -> S.exists (function Std ("argparse", c) -> c <> "Namespace" | _ -> false) s) then parser_called ~at:e ctx n args kws;
    (match ov with
     | Top ->
       if parses n && Hashtbl.mem (s ()).uses "argparse" then fills (if star || starred then Top else joins (pos @ List.map snd kw));
       List.iter (to_named n) (pos @ List.map snd kw); goes_on pos kw; wild_read n; Top
     | Of s -> joins (List.map (fun a -> match a with
         | Obj (c, _) when n = "_replace" && named_fields c <> None -> named_made ~replaced:true c pos kw ~star:(star || starred)
         | Cls c when n = "_make" && named_fields c <> None && List.length pos = 1 && kw = [] && not (star || starred) -> named_from c (List.hd pos)
         | Obj (c, _) when (n = "count" || n = "index") && named_fields c <> None -> List.iter leave pos; items_leave (own_items c 0); one Int
         | Obj (c, x) when (cls_of c).below_list && List.mem n list_names && not (cls_of c).opaque ->
           (* (a value of its own may be there from a store on: before it the list's method is called) *)
           let r = joins [ get (Field (c, x, n)); get (Wild n); named_later c n; class_values ~through:(Some (c, x)) c n ] in
           let own = method_call ctx e (as_list a) (if star || starred then "" else n) pos kw in
           if empty r then own else join own (call_value ~at:(site ~here:false u e.loc 7) ~way r pos kw ~star)
         | Obj _ | Cls _ -> call_value ~at:(site ~here:false u e.loc 7) ~way (attribute (one a) n) pos kw ~star
         | Std ("argparse", c) when parses n && c <> "Namespace" && not (star || starred) && empty (get (Wild n)) -> parse_called ctx e n pos kw
         | Std (m, c) ->
           (* (the class of an action goes where it is followed: acts) *)
           let kw = if m = "argparse" && n = "add_argument" && own_actions ctx kws <> None then List.map (fun (k, v) -> (k, if k = "action" then none else v)) kw else kw in
           if m = "argparse" && parses n then (if star || starred then fills Top else Option.iter fills (match pos with _ :: x :: _ -> Some x | _ -> List.assoc_opt "namespace" kw));
           if not (List.mem (m, c) only_holds) then given_all (given_to m) pos kw;
           goes_on pos kw;
           (match get (Wild n) with
            | Of w when S.is_empty w ->
              (match std_known ctx e m c n with
               | Some v -> v
               | None -> match std_member ~called:true m c n with Top when List.mem (m, c) only_holds -> Top | v -> from m v)
            | _ -> from m Top)
         | Lst _ | Dct _ | St _ | Tup _ | Tups _ | Str | Iter _ | Bytes | Barr | Arr _ | Int | Float -> method_call ctx e a (if star || starred then "" else n) pos kw
         | None_ when not (special n) -> none
         | _ -> List.iter leave pos; List.iter (fun (_, x) -> leave x) kw; Top) (S.elements s)))
  (* (a standard module's function whose name is all that is known: open(name). It is no class or object of the program) *)
  | A.Name n when (match resolve ctx n with
      | Place (Glob (m, _) as k) -> (match Hashtbl.find_opt (s ()).by_cname m with Some u -> u.std | None -> false) && not (Hashtbl.mem (s ()).replaced k) && get k = Top
      | _ -> false) ->
    let pos = pos () and kw = kw () in
    (match resolve ctx n with
     | Place (Glob (m, _)) -> let m = (Hashtbl.find (s ()).by_cname m).py in given_all (given_to m) pos kw; goes_on pos kw; from m Top
     | _ -> Top)
  (* (a standard module's function, whose hints say what it gives) *)
  | A.Name n when (match resolve ctx n with
      | Place (Glob (m, _) as k) -> (match Hashtbl.find_opt (s ()).by_cname m with Some v -> v.std && not (Hashtbl.mem (s ()).replaced k) && v.py <> "copy" | None -> false)
                                    && (match get k with Of x -> S.cardinal x = 1 && S.for_all (function Fn f -> (fn_of f).ext | _ -> false) x | Top -> false)
      | _ -> false) ->
    let id = match ev f with Of x -> (match S.choose x with Fn f -> f | _ -> assert false) | Top -> assert false in
    let pos = pos () and kw = kw () in
    let m = (fn_of id).u.py in
    let v = call_fn ~noted:true id pos kw ~star in
    given_all (given_to m) pos kw;
    from m v
  | _ ->
    let fv = ev f in
    let at = site ~here:false u e.loc 7 in
    match fv with
    | Of x when S.exists (function Meth _ -> true | _ -> false) x ->
      let ms, rest = S.partition (function Meth _ -> true | _ -> false) x in
      let pos = pos () and kw = kw () in
      let v = joins (List.map (function Meth (a, n) -> method_call ctx e a (if star || starred then "" else n) pos kw | _ -> none) (S.elements ms)) in
      if S.is_empty rest then v else join v (call_value ~at ~way (Of rest) pos kw ~star)
    | _ -> call_value ~at ~way fv (pos ()) (kw ()) ~star

(* What the methods of a standard module give that is written without hints, as its code says: they are objects of its classes, whose calls and
   attributes are its own (given_to) *)
and std_known (ctx : ctx) (e : A.expr) m c n : v option =
  let u = (fn_of ctx.f).u in
  let own x = match std_object m x with Top -> None | v -> Some v in
  if m <> "argparse" || c = "Namespace" then None
  else match n with
    | "parse_args" | "parse_intermixed_args" -> own "Namespace"
    | "parse_known_args" | "parse_known_intermixed_args" ->
      Option.map (fun ns ->
          let t = site u e.loc 0 and l = site u e.loc 1 in
          add (Elem l) (one Str); add (Item (t, 0)) ns; add (Item (t, 1)) (one (Lst l));
          one (Tup (t, 2))) (own "Namespace")
    | "add_argument" ->
      let kws = match e.desc with A.Call (_, _, kws) -> kws | _ -> [] in
      (match own_actions ctx kws with
       | Some cs -> Some (of_list (List.map (fun c -> Obj (c, 0)) cs))
       (* (one of argparse's own) *)
       | None ->
         let class_of = [ ("store", "_StoreAction"); ("store_const", "_StoreConstAction"); ("store_true", "_StoreTrueAction"); ("store_false", "_StoreFalseAction"); ("append", "_AppendAction");
                          ("append_const", "_AppendConstAction"); ("count", "_CountAction"); ("help", "_HelpAction"); ("version", "_VersionAction"); ("extend", "_ExtendAction") ] in
         let action = if List.exists (fun (k : A.keyword) -> k.arg = None) kws then None else
             match List.find_opt (fun (k : A.keyword) -> k.arg = Some "action") kws with
             | None -> Some "store"
             | Some { value = { desc = A.Constant (A.Str t); _ }; _ } -> Some t
             | Some _ -> None in
         match Option.bind action (fun a -> List.assoc_opt a class_of) with
         | Some c when std_class "argparse" c <> None -> Some (one (Std ("argparse", c)))
         | _ -> own "Action")
    | "add_argument_group" -> own "_ArgumentGroup"
    | "add_mutually_exclusive_group" -> own "_MutuallyExclusiveGroup"
    | "add_subparsers" -> own "_SubParsersAction"
    | "add_parser" -> own "ArgumentParser"
    | "set_defaults" | "print_help" | "print_usage" | "register" | "exit" | "error" -> Some (one None_)
    | "format_help" | "format_usage" -> Some (one Str)
    | _ -> None

(* A call of a standard module's class, or of a function of one whose hints say more than a built-in type (its result is anything to
   call_fn): an object of that class, or what the hints say *)
and library (ctx : ctx) (f : A.expr) (args : A.expr list) (kws : A.keyword list) : v option =
  let own (v : unit_in) x =
    let in_twins = match List.assoc_opt v.py Syntax.Twins.names with Some l -> List.mem x l | None -> false in
    if in_twins || List.mem v.py [ "typing"; "copy"; "dataclasses" ] then None
    else if std_class v.py x <> None then (match std_object v.py x with Top -> None | o -> Some o)
    else match std_gives v v.ast.body x with
      | None | Some Top -> None
      (* (open(): the kind of file that the mode says) *)
      | Some all when v.py = "io" && x = "open" ->
        let mode = match args, List.find_opt (fun (k : A.keyword) -> k.arg = Some "mode") kws with
          | _ :: m :: _, _ | _, Some { value = m; _ } -> (match m.desc with A.Constant (A.Str m) -> Some m | _ -> None)
          | _ -> Some "r" in
        let whole = List.compare_length_with args 2 > 0 || List.exists (fun (k : A.keyword) -> k.arg = Some "buffering") kws in
        (match mode with
         | Some m ->
           let binary = String.contains m 'b' in
           Some (match all with Of a -> Of (S.filter (function
               | Std (_, "TextIOWrapper") -> not binary
               | Std (_, "FileIO") -> binary && whole
               | _ -> binary) a) | Top -> Top)
         | None -> Some all)
      | Some (Of a) when S.for_all (function Std _ | None_ | Int | Float | Bool | Str | Bytes | Barr -> true | _ -> false) a && S.exists (function Std _ -> true | _ -> false) a -> Some (Of a)
      | _ -> None in
  match f.desc with
  | A.Name n -> (match resolve ctx n with
      | Place (Glob (m, x) as k) when not (Hashtbl.mem (s ()).replaced k) && empty (match get (Foreign (m, x)) with Top -> one Int | v -> v) ->
        (match Hashtbl.find_opt (s ()).by_cname m with Some v when v.std -> own v x | _ -> None)
      | _ -> None)
  | _ -> None

(* The function of the standard module struct that an expression names *)
and struct_name (ctx : ctx) (f : A.expr) =
  match f.desc with
  | A.Name n -> (match resolve ctx n with
      | Place (Glob (m, x) as k) when not (Hashtbl.mem (s ()).replaced k) && (match Hashtbl.find_opt (s ()).by_cname m with Some u -> u.std && u.py = "struct" | None -> false) -> Some x
      | _ -> None)
  | _ -> None

(* The value of the one statement that binds the name [n], a local of the function or a variable of its module: none where
   anything else may. The names in it are the same scope's *)
and only_value (ctx : ctx) n =
  let plain (body : A.stmt list) =
    let rec binds_it (x : A.stmt) = Hashtbl.mem (W.assigned_names [ x ]) n || (match x.s with A.Delete ts -> List.exists (fun t -> List.mem n (W.target_names t)) ts | _ -> false)
                                    || List.exists (List.exists binds_it) (W.blocks x) in
    match List.filter binds_it body with
    | [ { A.s = A.Assign ([ { desc = A.Name m; _ } ], x); _ } ] when m = n -> Some x
    | _ -> None in
  match resolve ctx n with
  | Place (Var (id, _)) when id = ctx.f && not (List.mem_assoc n ctx.comp || Hashtbl.mem (rebound (fn_of id).orig) n) -> (match (fn_of id).body with
      | Def d when not (List.exists (fun (x : A.arg) -> x.name = n) (all_params d.fargs)) -> plain d.body
      | _ -> None)
  | Place (Glob (m, x)) when x = n && (fn_of ctx.f).u.cname = m && empty (get (Foreign (m, n))) -> plain (fn_of ctx.f).u.ast.body
  | _ -> None

(* What the format given to struct may be, as Check_text.struct_texts has it: each text, and whether it is that very one or has a 2 for each count that
   is computed *)
and format_texts ?(depth = 0) (ctx : ctx) (e : A.expr) : (string * bool) list option =
  let texts = format_texts ~depth:(depth + 1) ctx in
  let both a b = match a, b with
    | Some xs, Some ys when List.length xs * List.length ys <= 16 -> Some (List.concat_map (fun (x, p) -> List.map (fun (y, q) -> (x ^ y, p && q)) ys) xs)
    | _ -> None in
  let count (x : A.expr) = match eval ctx x with
    | Of v when S.equal v (S.singleton Int) -> Some [ ("2", false) ]
    | _ -> texts x in
  if depth > 6 then None else
    match e.desc with
    | A.Constant (A.Str t | A.Bytes t) -> Some [ (t, true) ]
    | A.BinOp (a, A.Add, b) -> both (texts a) (texts b)
    | A.BinOp ({ desc = A.Constant (A.Str t); _ }, A.Mod, given) ->
      let rec go i (given : A.expr list) = match String.index_from_opt t i '%', given with
        | None, [] -> Some [ (String.sub t i (String.length t - i), true) ]
        | Some k, x :: rest when k + 1 < String.length t && (t.[k + 1] = 'd' || t.[k + 1] = 's') -> both (Some [ (String.sub t i (k - i), true) ]) (both (count x) (go (k + 2) rest))
        | _ -> None in
      go 0 (match given.desc with A.Tuple xs -> xs | _ -> [ given ])
    | A.JoinedStr parts ->
      List.fold_left (fun before (p : A.expr) -> match p.desc with
          | A.Constant (A.Str t) -> both before (Some [ (t, true) ])
          | A.FormattedValue (x, conversion, None) when conversion = -1 -> both before (count x)
          | _ -> None) (Some [ ("", true) ]) parts
    | A.IfExp (_, a, b) -> (match texts a, texts b with Some a, Some b -> Some (a @ b) | _ -> None)
    | A.Name n -> Option.bind (only_value ctx n) texts
    | _ -> None

(* struct.unpack("<hh", d), unpack_from(), iter_unpack(), and those of a struct.Struct whose format is known: a tuple of what the format says *)
and unpacked (ctx : ctx) (e : A.expr) (f : A.expr) (args : A.expr list) : v option =
  let names = [ "unpack"; "unpack_from"; "iter_unpack" ] in
  let rec format_of depth (o : A.expr) = match o.desc with
    | A.Call (g, [ x ], []) when struct_name ctx g = Some "Struct" -> format_texts ctx x
    | A.Name n when depth < 4 -> Option.bind (only_value ctx n) (format_of (depth + 1))
    | A.Attribute (_, x) -> Option.map (fun t -> [ (t, true) ]) (Hashtbl.find_opt Const_params.struct_fields x)
    | _ -> None in
  let called = match struct_name ctx f, args, f.desc with
    | Some n, x :: _, _ when List.mem n names -> Option.map (fun t -> (n, t)) (format_texts ctx x)
    | _, _, A.Attribute (o, n) when List.mem n names -> Option.map (fun t -> (n, t)) (format_of 0 o)
    | _ -> None in
  Option.bind called (fun (n, texts) ->
      let atoms_ (t, _) = match Struct_expand.layout t with
        | l -> List.map (fun (i : Struct_expand.item) -> match Struct_expand.item_ty i.code with
            | Hir.TBool -> Bool | Hir.TFloat -> Float | Hir.TBytes -> Bytes | _ -> Int) l.items
        | exception Struct_expand.Bad _ -> [] in
      let all = List.sort_uniq compare (List.map atoms_ texts) in
      if all = [] || List.mem [] all || List.length all > 8 then None
      else if not (List.for_all snd texts) then
        match List.sort_uniq compare (List.concat all), n with
        | [ a ], ("unpack" | "unpack_from") -> let g = site (fn_of ctx.f).u e.loc 40 in add (Elem g) (one a); Some (one (Tups g))
        | _ -> None
      else begin
        let u = (fn_of ctx.f).u in
        let v = of_list (List.mapi (fun k items ->
            let g = site u e.loc (40 + k) in
            List.iteri (fun i a -> add (Item (g, i)) (one a)) items;
            Tup (g, List.length items)) all) in
        Some (if n = "iter_unpack" then (let g = site u e.loc 0 in add (Elem g) v; one (Iter g)) else v)
      end)

(* Counter(xs), defaultdict(list), OrderedDict(), deque(xs, maxlen): a dict or a list of its own place *)
and made_collection (ctx : ctx) (e : A.expr) cls (args : A.expr list) pos kw =
  let u = (fn_of ctx.f).u in
  let g = site u e.loc 0 in
  Hashtbl.replace (s ()).made_as (whole_site g) cls;
  let arg i = List.nth_opt pos i in
  match cls with
  | "deque" ->
    List.iter (fun (n, x) -> if n = "iterable" then add (Elem g) (items x) else leave x) kw;
    Option.iter (fun x -> add (Elem g) (items x)) (arg 0); Option.iter leave (arg 1);
    one (Lst g)
  | _ ->
    let rest = if cls <> "defaultdict" then pos else begin
        (match args, pos with
         | a :: _, v :: _ ->
           let own k = site u a.A.loc k in
           let builtin n = match resolve ctx n with Builtin _ -> true | _ -> false in
           add (Elem g) (match a.desc with
               | A.Constant A.None_ -> none
               | A.Name "list" when builtin "list" -> one (Lst (own 1))
               | A.Name "dict" when builtin "dict" -> one (Dct (own 1))
               | A.Name "set" when builtin "set" -> one (St (own 1))
               | A.Name "int" when builtin "int" -> one Int
               | A.Name "float" when builtin "float" -> one Float
               | A.Name "str" when builtin "str" -> one Str
               | A.Name "bool" when builtin "bool" -> one Bool
               | _ -> (match v with
                   | Of x when S.for_all (function Fn _ | Bound _ | Bound_cls _ | Cls _ -> true | _ -> false) x -> call_value ~at:(site ~here:false u e.loc 7) v [] [] ~star:false
                   | _ -> leave v; Top))
         | _ -> ());
        match pos with _ :: r -> r | [] -> []
      end in
    put_into g ~counts:(cls = "Counter") rest kw;
    one (Dct g)

(* A mapping, an iterable (of pairs, or for a Counter of what it counts) and keywords put into the dict of the place [g] *)
and put_into g ~counts pos kw =
  if counts then add (Elem g) (one Int);
  List.iter (fun v -> match v with
      | Top -> leave v; add (Dkey g) Top; add (Elem g) Top
      | Of x -> S.iter (function
          | Dct h -> add (Dkey g) (get (Dkey h)); add (Elem g) (get (Elem h))
          | None_ -> ()
          | Obj _ | Cls _ as a -> leave_atom a; add (Dkey g) Top; add (Elem g) Top
          | a when counts -> add (Dkey g) (items (one a))
          | a -> (match items (one a) with
              | Of y when S.for_all (function Tup (_, 2) -> true | _ -> false) y ->
                S.iter (function Tup (t, _) -> add (Dkey g) (get (Item (t, 0))); add (Elem g) (get (Item (t, 1))) | _ -> ()) y
              | y -> leave y; add (Dkey g) Top; add (Elem g) Top)) x) pos;
  List.iter (fun (_, v) -> add (Dkey g) (one Str); add (Elem g) v) kw

and made_array ~star (args : A.expr list) pos kw =
  goes ~star (pos @ List.map snd kw);
  match args with
  | { A.desc = A.Constant (A.Str code); _ } :: _ when String.length code = 1 && not star ->
    if code = "f" || code = "d" then one (Arr true) else if String.contains "bBhHiIlLqQ" code.[0] then one (Arr false) else Top
  | _ -> Top

(* -- statements ---------------------------------------------------------------------------- *)

(* (a local bound with no value of its own beside it, where no hint can be written: Types.target_objects) *)
and note_target (ctx : ctx) (t : A.expr) =
  match t.desc with
  | A.Name n when convert -> (match resolve ctx n with
      | Place (Var (f, n)) -> Hashtbl.replace (s ()).targets ((fn_of ctx.f).u.cname, t.loc) (Var ((fn_of f).orig, n))
      | _ -> ())
  | _ -> ()

and is_rest g = Hashtbl.mem (s ()).rests (whole_site g)

(* A name that one statement alone binds, of a function whose inner functions leave it, or of a module's top *)
and bound_once (ctx : ctx) n =
  not (List.mem_assoc n ctx.comp) && ctx.in_cls = None
  && (let f = fn_of ctx.f in
      let body, own = match resolve ctx n, f.body with
        | Place (Var (g, m)), Def d -> d.body, g = ctx.f && m = n && not (List.exists (fun (x : A.arg) -> x.name = n) (all_params d.fargs))
        | Place (Glob (m, k)), Module b -> b, k = n && f.u.cname = m && empty (get (Foreign (m, n)))
        | _ -> [], false in
      own && not (Hashtbl.mem (rebound f.orig) n) && W.binding_sites body n = 1)

(* The list that `*args` of a target makes, where nothing sees it but calls that spread it, `f( *args)`: it is taken as the tuple
   of the items it was made of, each with its own type. (No hint and no proof is of it: only_spread's callers) *)
and only_spread (ctx : ctx) (y : A.expr) =
  match y.desc with
  | A.Name n when bound_once ctx n ->
    let f = fn_of ctx.f in
    let body = match f.body with Def d -> d.body | Module b -> b | Lam _ -> [] in
    let ok = ref true in
    let rec expr (e : A.expr) = match e.desc with
      | A.Name m when m = n && e.loc <> y.loc -> ok := false
      | A.Call (g, args, kws) ->
        expr g;
        List.iter (fun (x : A.expr) -> match x.desc with A.Starred { desc = A.Name m; _ } when m = n -> () | _ -> expr x) args;
        List.iter (fun (k : A.keyword) -> expr k.value) kws
      | A.Lambda (a, _) when own a -> List.iter expr (a.defaults @ List.filter_map Fun.id a.kw_defaults)
      | _ -> List.iter expr (W.children e)
    (* (a function's own name of the same text is another) *)
    and own a = List.exists (fun (x : A.arg) -> x.name = n) (all_params a) in
    let rec stmt (x : A.stmt) =
      List.iter expr (exprs_of x);
      match x.s with
      | A.FunctionDef d -> if not (own d.fargs || Hashtbl.mem (binds d.body) n && not (List.mem_assoc n (W.global_decls d.body))) then List.iter stmt d.body
      | A.ClassDef c -> List.iter stmt c.cbody
      | _ -> List.iter (List.iter stmt) (W.blocks x) in
    List.iter stmt body;
    !ok && (match f.body with
        | Module _ ->
          Hashtbl.fold (fun _ (u : unit_in) ok -> ok && (u.std || begin
              let ok = ref true in
              let rec expr (e : A.expr) = (match e.desc with A.Attribute (_, m) when m = n -> ok := false | _ -> ()); List.iter expr (W.children e) in
              every_stmt (fun (x : A.stmt) ->
                  List.iter expr (exprs_of x);
                  match x.s with A.ImportFrom (_, l, _) when u.cname <> f.u.cname && List.exists (fun (a : A.alias) -> a.aname = n || a.aname = "*") l -> ok := false | _ -> ()) u.ast.body;
              !ok end)) (s ()).by_cname true
        | _ -> true)
  | _ -> false

and assign (ctx : ctx) (t : A.expr) v =
  match t.desc with
  | A.Name n -> (match resolve ctx n with Place k -> add k v | Builtin _ -> goes ~star:false [ v ])
  | A.Attribute (o, n) -> store (eval ctx o) n v
  (* globals()["x"] = v *)
  | A.Subscript ({ desc = A.Call ({ desc = A.Name "globals"; _ }, [], []); _ }, i) when resolve ctx "globals" = Builtin "globals" ->
    (match i.desc with
     | A.Constant (A.Str n) -> (match global (fn_of ctx.f).u n 0 with Place k -> add k v | Builtin _ -> leave v)
     | _ -> raise (Unreached.Open (Printf.sprintf "%s:%d: a store into globals()" (Filename.basename (fn_of ctx.f).u.path) !at_line)))
  | A.Subscript (o, i) ->
    let iv = (match i.desc with A.Slice _ -> ignore (eval ctx i); none | _ -> eval ctx i) in
    let sliced = (match i.desc with A.Slice _ -> true | _ -> false) in
    (match eval ctx o with
     | Top -> any_indexed (); to_any v; to_any iv; goes ~star:false [ v; iv ]
     | Of os -> S.iter (function
         | Obj (c, x) when (cls_of c).below_list ->
           let g = own_items c x in
           add (Elem g) (if sliced then items v else v); if iv = Top && get slices = Top then add (Elem g) (items v)
         | Obj (c, x) as a when not (sliced || (cls_of c).outside) -> ignore (own_method c x "__setitem__" [ one a; iv; v ])
         | Obj _ as a -> leave_atom a; leave v; leave iv
         | Lst g ->
           (match i.desc with
            | A.Constant (A.Int k) when Hashtbl.mem (s ()).positioned (whole_site g) && (match int_of_string_opt k with Some k -> k < 64 | None -> false) -> put_at g (int_of_string k) v
            | _ -> if sliced || iv = Top && get slices = Top then moved_items (one (Lst g)); add (Elem g) (if sliced then items v else v));
           if iv = Top && get slices = Top then add (Elem g) (items v)
         | Dct g -> add (Dkey g) iv; add (Elem g) v
         | None_ | Int | Float | Bool | Str | Bytes | Tup _ | Tups _ -> ()   (* (a TypeError) *)
         | Std (m, _) -> given_to m v; given_to m iv; leave v; leave iv
         | _ -> leave v; leave iv) os)
  | A.Tuple ts | A.List ts ->
    let n = List.length ts in
    let star = List.find_index (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) ts in
    (* (the place among a tuple's [k] items that the target [i] takes; the starred one takes those from its own on) *)
    let at k i = match star with Some j when i > j -> k - n + i | _ -> i in
    let fits k = if star = None then k = n else k >= n - 1 in
    let v = as_tuples v in
    let part i = match v with
      | Top -> Top
      | Of s -> joins (List.map (function
          | Tup (g, k) when fits k -> get (Item (g, at k i))
          | Tup _ when star <> None -> none   (* (a ValueError) *)
          | Lst g when star = None -> at_place g i
          | a -> items (one a)) (S.elements s)) in
    List.iteri (fun i (x : A.expr) ->
        match x.desc with
        | A.Starred y ->
          let u = (fn_of ctx.f).u in
          let rests = (s ()).rests in
          let rest = match v with
            | Top -> Top
            | Of s when only_spread ctx y && S.for_all (function Tup _ -> true | _ -> false) s ->
              let beside = List.concat (List.mapi (fun j (x : A.expr) -> match x.desc with A.Name m when j <> i && bound_once ctx m -> [ (m, j) ] | _ -> []) ts) in
              joins (List.map (function
                  | Tup (g, k) when fits k ->
                    let r = site u y.loc (1000 + g) in
                    let m = k - n + 1 in
                    List.iter (fun r -> Hashtbl.replace rests r (g, List.map (fun (m, j) -> (m, at k j)) beside)) [ r; whole_site r ];
                    List.iter (fun j -> add (Item (r, j)) (get (Item (g, i + j)))) (List.init m Fun.id);
                    one (Tup (r, m))
                  | _ -> none) (S.elements s))
            | Of s ->
              let r = site u y.loc 14 in
              S.iter (function
                  | Tup (g, k) when fits k -> List.iter (fun j -> add (Elem r) (get (Item (g, i + j)))) (List.init (k - n + 1) Fun.id)
                  | Tup _ -> ()
                  | a -> add (Elem r) (items (one a))) s;
              one (Lst r) in
          assign ctx y rest
        | _ -> note_target ctx x; assign ctx x (part i)) ts
  | A.Starred y -> leave v; assign ctx y Top
  | _ -> goes ~star:false [ v ]

(* Whether a body may come to its end *)
and falls (body : A.stmt list) = Bare_hints.falls body

and decorator_kind (ds : A.expr list) =
  match List.filter (fun d -> not (transparent d || is_cpp d)) ds with
  | [] -> Some Plain
  | [ { desc = A.Name "staticmethod"; _ } ] -> Some Static
  | [ { desc = A.Name "classmethod"; _ } ] -> Some Class_method
  | [ { desc = A.Name "property"; _ } ] -> Some Getter
  | [ { desc = A.Attribute (_, "setter"); _ } ] -> Some Setter
  | _ -> None

(* Whether a body leaves the block it is in at its end: what follows an `if` of such a body is under the test's
   other side *)
and leaves (body : A.stmt list) =
  match List.rev body with
  | [] -> false
  | (s : A.stmt) :: _ -> (match s.s with
      | A.Return _ | A.Raise _ | A.Break | A.Continue -> true
      | A.If (_, a, b) -> leaves a && leaves b
      | _ -> false)

and stmts (ctx : ctx) (b : A.stmt list) =
  match b with
  | [] -> ()
  | st :: rest ->
      let after = stmt_then ctx st in
      (* (`if x.is_point(): return ...`, where every x is one: nothing comes past it) *)
      let on = match st.s with
        | A.If (c, a, b) when rest <> [] && leaves a <> leaves b ->
          (match settled ctx c with
           | Some answers -> side ctx (List.mem (leaves b) answers) rest
           | None -> side ctx true rest)
        | _ -> true in
      if on then stmts after rest

(* A statement; what is known past it *)
and stmt_then (ctx : ctx) (st : A.stmt) =
      (* (what a test said of a name holds up to the statement that assigns it: in a statement with bodies, the
         assignment may come before a use, in a round of a loop) *)
      let bound = lazy (binds [ st ]) in
      let without ctx =
        let kept (n, _) = not (Hashtbl.mem (Lazy.force bound) n) in
        if ctx.narrow = [] && ctx.last = [] then ctx else { ctx with narrow = List.filter kept ctx.narrow; last = List.filter kept ctx.last } in
      let compound = match st.s with A.If _ | A.While _ | A.For _ | A.Try _ | A.With _ | A.Match _ -> true | _ -> false in
      let ctx = if compound then without ctx else ctx in
      stmt ctx st;
      let before = ctx in
      let ctx = without ctx in
      let ctx = match st.s with A.Assign ([ { desc = A.Name n; _ } ], x) -> { ctx with last = (n, (ctx.in_cls = None && lone ctx.f n st.sloc, lazy (eval before x))) :: ctx.last } | _ -> ctx in
      match st.s with
      | A.If (c, a, b) when leaves a <> leaves b ->
        let yes, no = cond ctx c in
        let l = List.filter (fun (n, _) -> not (Hashtbl.mem (Lazy.force bound) n)) (if leaves a then no else yes) in
        under_ ctx l
      (* (`x.name` first of all in a statement: what follows is reached where x was no None, which has no such name) *)
      | A.Expr e | A.Assign (_, e) | A.AugAssign (_, _, e) ->
        let object_of (e : A.expr) = match e.desc with
          | A.Call ({ desc = A.Attribute ({ desc = A.Name n; _ }, a); _ }, _, _) | A.Attribute ({ desc = A.Name n; _ }, a)
            when not (special a) && narrowable ctx n && not (Hashtbl.mem (Lazy.force bound) n) -> [ (n, fun a -> a <> None_) ]
          | _ -> [] in
        under_ ctx (object_of e)
      | _ -> ctx

(* What a statement beside a class gives the variable that Dynamic has made of an attribute of the body (Dynamic.class_attrs and, for a
   method under a decorator in an Enum, Dynamic.enums): the class and its objects have it as the attribute *)
and class_attribute (u : unit_in) (t : A.expr) v =
  match t.desc with
  | A.Name n -> (match Syntax.Made.parts n with
      | Some (kind, [ c; attr ]) when kind = Syntax.Made.class_attr ->
        let s = s () in
        for i = 0 to s.ncls - 1 do
          let k = s.classes.(i) in
          if k.cdef.cname = c && k.cu.cname = u.cname then add (Cattr (i, attr)) v
        done
      | _ -> ())
  | _ -> ()

and stmt (ctx : ctx) (st : A.stmt) =
  let ev = eval ctx in
  let u = (fn_of ctx.f).u in
  if !why then at_line := st.sloc.line;
  if A.in_loop_copy st.sloc then ()   (* (a loop written twice: the loop itself is beside it) *)
  else match st.s with
    | A.Expr { desc = A.Call ({ desc = A.Name n; _ }, _, _); _ } when n = Names.copied -> ()   (* (the classes go nowhere by it) *)
    | A.Expr x -> (match x.desc with A.Call _ -> Hashtbl.replace (s ()).inert (u.cname, x.loc) () | _ -> ()); ignore (ev x)
    | A.Assign ([ { desc = A.Name n; _ } ], x) when ctx.in_cls = None && lone ctx.f n st.sloc ->
      let v = ev x in
      (match resolve ctx n with Place k -> Hashtbl.add (s ()).lone_given k v | Builtin _ -> ())
    | A.Assign (ts, x) ->
      let v = ev x in
      List.iter (fun t -> class_attribute u t v) ts;
      (match ctx.in_cls with
       | Some c when (cls_of c).enum && List.for_all (fun (t : A.expr) -> match t.desc with A.Name n -> not (special n) && n <> "_ignore_" | _ -> false) ts
                     && (match v with Of s -> not (S.exists (function Fn _ | Bound _ | Bound_cls _ | Cls _ -> true | _ -> false) s) | Top -> true) ->
         (* (an Enum's member: its value, or the items of a tuple, go to the class's __init__) *)
         leave v; made c;
         Option.iter (List.iter (fun m -> ignore (call_fn (inst m 0) [ one (Obj (c, 0)) ] [] ~star:true))) (static_binding c "__init__");
         List.iter (fun t -> assign ctx t (one (Obj (c, 0)))) ts
       | _ -> List.iter (fun t -> assign ctx t v) ts)
    | A.AnnAssign ({ desc = A.Name _; loc }, { desc = A.Name "Any"; _ }, Some { desc = A.Constant A.None_; loc = l }, _) when l = loc -> ()   (* (Dynamic's declaration) *)
    | A.AnnAssign (t, ann, x, _) ->
      Option.iter (fun x ->
          (* (a value of a class's body, which Class_consts has put beside the class, reads the body's functions) *)
          let of_body = match t.desc with
            | A.Name n -> (match Syntax.Made.parts n with
                | Some (kind, [ c; _ ]) when kind = Syntax.Made.class_const ->
                  let s = s () in
                  List.find_opt (fun i -> s.classes.(i).cdef.cname = c && s.classes.(i).cu.cname = u.cname) (List.init s.ncls Fun.id)
                | _ -> None)
            | _ -> None in
          let v = match of_body with Some _ when ctx.in_cls = None -> eval { ctx with in_cls = of_body } x | _ -> ev x in
          class_attribute u t (if annotation u (Some ann) = Unknown then Top else v);
          let a = annotation u (Some ann) in
          if lost a v then leave v;
          assign ctx t (under a v)) x
    | A.AugAssign (t, op, x) ->
      let l = ev t in
      let r = ev x in
      (* (a list, a set or a dict is changed where it is) *)
      let held = function Lst _ | St _ | Dct _ -> true | Obj (c, _) -> (cls_of c).below_list && (op = A.Add || op = A.Mult) | _ -> false in
      (match l with
       | Top -> asked_by_name (op_name op); to_any r; leave r; gives ctx st.sloc Top; assign ctx t Top
       | Of s ->
         S.iter (function
             | Obj (c, x) when (cls_of c).below_list && op = A.Add -> add (Elem (own_items c x)) (items r)
             | Lst g | St g as a -> if op <> A.Add then moved_items (one a); add (Elem g) (items r)
             | Dct g -> add (Dkey g) Top; add (Elem g) Top; leave r
             | _ -> ()) s;
         let rest = S.filter (fun a -> not (held a)) s in
         (* (an object's __radd__ is asked before the list's own +=) *)
         let reflected = (match r with
             | Top -> if S.exists held s then asked_by_name (op_name op); none
             | Of y -> let objects = S.filter (function Obj _ -> true | _ -> false) y in
               if S.is_empty objects || not (S.exists held s) then none
               else joins (List.map (function
                   | Obj (c, x) as b -> (match own_method c x ("__r" ^ op_name op ^ "__") [ one b; Of (S.filter held s) ] with
                       | Some (Of s) -> Of (S.remove Not_impl s) | Some Top -> Top | None -> none)
                   | _ -> none) (S.elements objects))) in
         (* (of an object it is __iadd__ and the like, else the operator's method) *)
         let own = joins (List.map (function
             | Obj (c, x) as a -> (match own_method c x ("__i" ^ op_name op ^ "__") [ one a; r ] with
                 | Some (Of s) -> Of (S.remove Not_impl s) | Some Top -> Top | None -> none)
             | _ -> none) (S.elements rest)) in
         let v = joins [ Of (S.filter held s); reflected; (if S.is_empty rest then none else match joined u st.sloc op (Of rest) r with Some v -> v | None -> binop op (Of rest) r); own ] in
         let v = power u st.sloc op (Of s) r v in
         gives ctx st.sloc v;
         assign ctx t v)
    | A.Return x -> add (Ret ctx.f) (match x with Some x -> ev x | None -> one None_)
    | A.If (c, a, b) ->
      ignore (ev c);
      let yes, no = cond ctx c in
      let on answer body = match settled ctx c with Some answers -> side ctx (List.mem answer answers) body | None -> side ctx true body in
      if on true a then stmts (under_ ctx yes) a;
      if on false b then stmts (under_ ctx no) b
    | A.While (c, a, b) -> ignore (ev c); let yes, no = cond ctx c in stmts (under_ ctx yes) a; stmts (under_ ctx no) b
    | A.For (t, it, a, b) ->
      let v = items (ev it) in
      note_target ctx t; assign ctx t v;
      let v = match t.desc with A.Tuple _ | A.List _ -> as_tuples v | _ -> v in
      (* (in the body its targets hold what this loop gives them, not what other loops of the function give the same names) *)
      let part = match t.desc, v with
        | A.Name _, _ -> [ (t, v) ]
        | (A.Tuple ts | A.List ts), Of x when not (List.exists (fun (t : A.expr) -> match t.desc with A.Starred _ -> true | _ -> false) ts) ->
          let n = List.length ts in
          List.mapi (fun i t -> (t, joins (List.map (function
              | Tup (g, m) -> if m = n then get (Item (g, i)) else none
              | Lst g -> at_place g i
              | x -> items (one x)) (S.elements x)))) ts
        | _ -> [] in
      let held = List.filter_map (fun ((t : A.expr), v) -> match t.desc, v with
          | A.Name n, Of x when narrowable ctx n && W.binding_sites a n = 0 -> Some (n, among x)
          | _ -> None) part in
      stmts (under_ { ctx with loops = (t, it, a) :: ctx.loops } held) a; stmts ctx b
    | A.With (its, b) ->
      List.iter (fun (w : A.withitem) -> let v = ev w.context_expr in
                  Option.iter (fun t ->
                      (* (what its __enter__ gives, which runs with the first object of the class: made) *)
                      assign ctx t (match v with
                          | Top -> Top
                          | Of x -> joins (List.map (function
                              | Std (m, c) -> std_member ~called:true m c "__enter__"
                              | Obj (c, x) as a -> Option.value (own_method c x "__enter__" [ one a ]) ~default:(if (cls_of c).outside then Top else none)
                              | None_ | Int | Float | Bool | Str | Bytes -> none   (* (a TypeError) *)
                              | a -> leave_atom a; Top) (S.elements x)))) w.optional_vars) its;
      stmts ctx b
    | A.Raise (x, y) -> List.iter (Option.iter (fun x -> let v = ev x in note_gone (s ()).raised v; leave v)) [ x; y ]
    | A.Try (b, hs, o, f) ->
      stmts ctx b;
      List.iter (fun (h : A.handler) ->
          Option.iter (fun x -> ignore (ev x)) h.htype;
          if h.hname <> None then (s ()).catches <- true;
          Option.iter (fun n -> match resolve ctx n with Place k -> add k (match h.htype with Some x -> caught ctx x | None -> Top) | Builtin _ -> ()) h.hname;
          stmts ctx h.hbody) hs;
      stmts ctx o; stmts ctx f
    | A.Assert (x, y) -> ignore (ev x); Option.iter (fun x -> ignore (ev x)) y
    | A.Delete ts ->
      List.iter (fun (t : A.expr) ->
          List.iter (fun x -> ignore (ev x)) (W.children t);
          match t.desc with
          | A.Subscript (o, i) -> moved_items (ev o); goes ~star:false [ ev i ]   (* (a __delitem__'s parameter) *)
          | A.Attribute (_, n) -> deletes n
          | _ -> ()) ts
    | A.Import als | A.ImportFrom (_, als, _) ->
      (* (a name that the module's imports bind is the other module's variable: resolve) *)
      List.iter (fun (a : A.alias) ->
          let n = match a.asname with Some n -> n | None -> List.hd (String.split_on_char '.' a.aname) in
          match resolve ctx n with
          | Place (Glob (m, x) as k) when m = u.cname && x = n ->
            add k (match List.assoc_opt n u.imports with
                | Some (m, x) -> (match Hashtbl.find_opt (s ()).units m with Some v -> (match global v x 0 with Place k -> get k | Builtin _ -> Top) | None -> Top)
                | None -> Top)
          | Place (Var _ as k) -> add k Top
          | _ -> ()) als
    | A.Global _ | A.Nonlocal _ | A.Pass | A.Break | A.Continue -> ()
    | A.Match (x, cases) ->
      leave (ev x);
      List.iter (fun (c : A.match_case) ->
          List.iter (fun x -> ignore (ev x)) (W.pattern_exprs c.pattern);
          List.iter (fun n -> match resolve ctx n with Place k -> add k Top | Builtin _ -> ()) (W.pattern_names c.pattern);
          Option.iter (fun x -> ignore (ev x)) c.guard;
          stmts ctx c.mbody) cases
    | A.FunctionDef d ->
      List.iter (fun x -> ignore (ev x)) d.decorators;
      let kind = decorator_kind d.decorators in
      let id = new_fn u st.sloc (Def d) d.fname ~parent:(match (fn_of ctx.f).body with Module _ -> None | _ -> Some ctx.f)
          ~cls:ctx.in_cls ~kind:(Option.value kind ~default:Plain) in
      defaults ctx id d.fargs;
      let s = s () in
      (match ctx.in_cls, kind with
       | Some c, Some k ->
         let k_ = cls_of c in
         let table = if k = Setter then k_.setters else k_.methods in
         if not (List.mem id (Hashtbl.find_all table d.fname)) then begin
           Hashtbl.add table d.fname id;
           Hashtbl.add s.methods_named d.fname id;
           !new_named ();
           (* (the enum module calls these of an Enum's) *)
           let of_enum = k_.enum && List.mem d.fname [ "_generate_next_value_"; "_missing_" ] in
           if Hashtbl.mem s.wild_read d.fname || k_.opaque || of_enum || (k = Setter && Hashtbl.mem s.wild_stored d.fname) then open_fn ~self:true id;
           (* (an object of the class is there already: an Enum's members, which its body makes before its methods) *)
           if k_.made then made ~again:true c;
           if Hashtbl.mem s.left c || Hashtbl.mem s.strange c then (lib_uses c; operated c) else if k_.action || Hashtbl.mem s.lib_of c then lib_uses c;
           if in_any c then read_computed c
         end
       | _, None ->
         (* (each decorator is called with what the one below it gives; the name holds anything all the same) *)
         ignore (List.fold_left (fun v (x : A.expr) -> match x.desc with
             | A.Name ("staticmethod" | "classmethod" | "property") | A.Attribute (_, ("setter" | "getter" | "deleter")) -> v
             | _ -> join Top (call_value (ev x) [ v ] [] ~star:false)) (one (Fn id)) (List.rev d.decorators));
         decorated ctx d.decorators (one (Fn id)); given_any (); open_fn ~self:true id; (match resolve ctx d.fname with Place k -> add k Top | Builtin _ -> ())
       | None, Some _ -> (match resolve ctx d.fname with Place k -> add ~def:true k (one (Fn id)) | Builtin _ -> ()))
    | A.ClassDef c -> class_def ctx st c

(* A function or a class goes to the decorators [ds]: to the standard modules that they are of, or to what may be anything *)
and decorated (ctx : ctx) (ds : A.expr list) v =
  List.iter (fun (d : A.expr) ->
      let f = match d.desc with A.Call (f, _, _) -> f | _ -> d in
      match f.desc with
      | A.Name n -> (match resolve ctx n with
          | Place (Glob (m, _)) -> (match Hashtbl.find_opt (s ()).by_cname m with Some u when u.std -> given_to u.py v; put_out u.py | _ -> to_any v)
          | Builtin _ -> ()
          | _ -> to_any v)
      | _ -> to_any v) ds

(* What a clause that names the exceptions [x] may catch: the built-in ones and the libraries', by the name alone, and the
   objects of the program's classes *)
and caught (ctx : ctx) (x : A.expr) =
  let s = s () in
  let of_program p =
    ignore (get (Shape (-1)));
    let ks = List.init s.ncls (fun i -> s.classes.(i)) in
    if List.exists (fun k -> k.raised_) ks then Top
    else of_list (List.filter_map (fun k -> if k.made && not k.opaque && p k then Some (Obj (k.cid, 0)) else None) ks) in
  match x.desc with
  | A.Tuple xs -> joins (List.map (caught ctx) xs)
  | A.Name n when Hashtbl.mem (Lazy.force exceptions) n && (match resolve ctx n with Builtin _ -> true | _ -> false) ->
    join (one (Exc n)) (of_program (fun k -> List.exists (fun m -> exc_below m n) k.excs))
  | _ ->
    (match eval ctx x with
     | Of cs when not (S.is_empty cs) && S.for_all (function Cls c -> not (cls_of c).opaque | _ -> false) cs ->
       of_program (fun k -> S.exists (function Cls c -> List.mem c k.mro | _ -> false) cs)
     | Of cs when S.is_empty cs -> none
     | _ -> Top)

(* Whether a NamedTuple's body, or that of a class below one, leaves its objects the tuples that they are: its methods are of names of its own *)
and named_body ~fs (c : A.classdef) =
  let fine n = (not (special n) || List.mem n named_special) && not (List.mem n named_own) in
  List.for_all (fun (x : A.stmt) -> match x.s with
      | A.FunctionDef d -> fine d.fname && not (List.mem d.fname fs)
      | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> List.mem n fs
      | A.Assign ([ { desc = A.Name n; _ } ], _) -> fine n && not (List.mem n fs)
      | A.Pass | A.Expr { desc = A.Constant _; _ } -> true
      | _ -> false) c.cbody

and class_def (ctx : ctx) (st : A.stmt) (c : A.classdef) =
  let s = s () in
  let maker_read () = s.replaces || List.exists (Hashtbl.mem s.wild_read) named_makers in
  let f = fn_of ctx.f in
  let u = f.u in
  let cid = match Hashtbl.find_opt s.cls_at (u.cname, st.sloc) with
    | Some cid -> cid
    | None ->
      let cid = s.ncls in
      let k = { cid; cu = u; cdef = c; cloc = st.sloc; top = (match f.body with Module _ -> ctx.in_cls = None | _ -> false);
                bases = []; outside = false; excs = []; raised_ = false; opaque = false; mro = [ cid ]; methods = Hashtbl.create 8; setters = Hashtbl.create 1;
                binds = binds c.cbody; made = false; any_makes = false; below_list = false; tuple_of = None; enum = false; action = false; above_std = []; split = Hashtbl.mem split_classes (u.cname, st.sloc) } in
      if cid >= Array.length s.classes then s.classes <- Array.append s.classes (Array.make (max 16 cid) k);
      s.classes.(cid) <- k; s.ncls <- cid + 1;
      Hashtbl.replace s.cls_at (u.cname, st.sloc) cid;
      cid in
  let k = cls_of cid in
  let was = (k.mro, k.outside, k.opaque, k.action) in
  List.iter (fun b -> ignore (get (Shape b))) k.bases;
  (* abc's ABC, which leaves a class's objects as they are; not in a program that registers classes *)
  let is_abc (e : A.expr) = (match e.desc with
      | A.Name n -> (match global u n 0 with
          | Place (Glob (m, x)) -> x = "ABC" && (match Hashtbl.find_opt s.by_cname m with Some v -> v.std && v.py = "abc" | None -> false)
          | _ -> false)
      | A.Attribute ({ desc = A.Name "abc"; _ }, x) ->
        x = "ABC" && W.binding_sites u.ast.body "abc" = 0
        && List.exists (fun (st : A.stmt) -> match st.s with A.Import als -> List.exists (fun (a : A.alias) -> a.aname = "abc" && a.asname = None) als | _ -> false) u.ast.body
      | _ -> false) && not (registers ()) in
  let opaque = ref (List.exists (fun d -> not (transparent d)) c.cdecorators || c.keywords <> []
                    || List.exists (fun n -> Hashtbl.mem k.binds n && not (n = "__slots__" && slots c <> None)) unfollowed) in
  List.iter (fun x -> ignore (eval ctx x)) c.cdecorators;
  if List.exists (fun d -> not (transparent d)) c.cdecorators then decorated ctx c.cdecorators (one (Cls cid));
  let above m = if not (List.mem m k.above_std) then (k.above_std <- m :: k.above_std; put_out m) in
  (* (a parser or an action of the program's own does what it does) *)
  let plain_action = not !opaque && List.length c.bases = 1 in
  let below_parser (b : A.expr) =
    if Hashtbl.mem s.uses "argparse" then match of_argparse ctx b with
      | Some n when String.ends_with ~suffix:"Formatter" n || String.ends_with ~suffix:"Error" n -> ()
      | Some "Action" when plain_action -> ()
      | Some _ -> unparsed ()
      | None -> if List.mem "*" k.above_std then unparsed () in
  List.iter below_parser c.bases;
  (* (an object of the class is no object of argparse's that is not followed) *)
  List.iter (fun (b : A.expr) -> if plain_action && Hashtbl.mem s.uses "argparse" && of_argparse ctx b = Some "Action" then Hashtbl.replace s.inert (u.cname, b.loc) ()) c.bases;
  List.iter (fun (b : A.expr) ->
      match b.desc, eval ctx b with
      | A.Name "object", _ -> ()
      | _ when is_abc b -> ()
      | _, Top when plain_action && of_argparse ctx b = Some "Action" ->
        k.action <- true;
        if not (List.mem "argparse" k.above_std) then k.above_std <- "argparse" :: k.above_std
      (* (a class below list that adds methods of its own names: what a list does is done with its items) *)
      | A.Name "list", _ when (match resolve ctx "list" with Builtin _ -> true | _ -> false)
                              && not (List.exists (fun (st : A.stmt) -> match st.s with A.FunctionDef d -> special d.fname || List.mem d.fname list_names | _ -> false) c.cbody)
                              && not (Hashtbl.fold (fun n () any -> any || special n && n <> "__slots__" && n <> "__doc__" || List.mem n list_names) k.binds false) ->
        k.below_list <- true
      | A.Name n, Top when Hashtbl.mem (Lazy.force exceptions) n && (match resolve ctx n with Builtin _ -> true | _ -> false) ->
        k.outside <- true;
        if not (List.mem n k.excs) then k.excs <- n :: k.excs
      (* (the enum module's classes: what they give an Enum beside its members is not followed) *)
      (* (typing.NamedTuple: the fields are the names that the body declares. What its body gives another meaning is not followed) *)
      | A.Name n, _ when List.length c.bases = 1 && c.keywords = [] && c.cdecorators = [] && (match global u n 0 with
          | Place (Glob (m, "NamedTuple")) -> (match Hashtbl.find_opt s.by_cname m with Some v -> v.std && v.py = "typing" | None -> false)
          | Builtin n -> n = "NamedTuple"
          | _ -> false) && not (registers ()) ->
        let fs = List.filter_map (fun (x : A.stmt) -> match x.s with A.AnnAssign ({ desc = A.Name f; _ }, _, _, _) -> Some f | _ -> None) c.cbody in
        let any (x : A.stmt) = match x.s with A.AnnAssign (_, h, _, _) -> h.desc = A.Name "Any" | _ -> true in
        if not (named_body ~fs c) || List.length (List.sort_uniq compare fs) <> List.length fs || not (List.for_all any c.cbody) then opaque := true
        else begin
          k.tuple_of <- Some fs;
          if not !opaque && maker_read () then named_open cid
        end
      | A.Name n, Top when (match global u n 0 with
          | Place (Glob (m, x)) -> List.mem x [ "Enum"; "IntEnum"; "StrEnum"; "Flag"; "IntFlag" ]
                                   && (match Hashtbl.find_opt s.by_cname m with Some v -> v.std && (v.py = "enum" || v.py = "_enum" || v.py = "_flags") | None -> false)
          | Builtin _ -> List.mem n [ "Enum"; "IntEnum"; "StrEnum" ]   (* (the compiler's own enum) *)
          | _ -> false) -> k.outside <- true; k.enum <- true
      | _, Of s when S.cardinal s = 1 && (match S.choose s with Cls _ -> true | _ -> false) ->
        let b = (match S.choose s with Cls b -> b | _ -> assert false) in
        if not (List.mem b k.bases) then k.bases <- k.bases @ [ b ];
        if (cls_of b).opaque then opaque := true;
        if (cls_of b).below_list then begin
          k.below_list <- true;
          if List.exists (fun (st : A.stmt) -> match st.s with A.FunctionDef d -> special d.fname || List.mem d.fname list_names | _ -> false) c.cbody then opaque := true
        end;
        Option.iter (fun fs ->
            k.tuple_of <- Some fs;
            if List.length c.bases > 1 || not (named_body ~fs:[] c) || List.exists (Hashtbl.mem k.binds) fs || List.exists (fun f -> Hashtbl.mem k.methods f) fs then opaque := true
            else if maker_read () then named_open cid) (cls_of b).tuple_of;
        if (cls_of b).outside then k.outside <- true;
        if (cls_of b).raised_ then k.raised_ <- true;
        List.iter (fun n -> if not (List.mem n k.excs) then k.excs <- n :: k.excs) (cls_of b).excs;
        if (cls_of b).action then begin
          if !opaque || List.length c.bases > 1 then (opaque := true; unparsed ());
          k.action <- true; k.above_std <- (cls_of b).above_std
        end
        else List.iter above (cls_of b).above_std;
        if (cls_of b).enum then k.enum <- true
      | _, Of s when S.is_empty s -> ()   (* (not known yet) *)
      | _, v ->
        (let b = match b.desc with A.Subscript (b, _) -> b | _ -> b in
         match (match b.desc with A.Name n -> resolve ctx n | _ -> Builtin "") with
         | Place (Glob (m, _)) when (match Hashtbl.find_opt s.by_cname m with Some v -> v.std | None -> false) -> above (Hashtbl.find s.by_cname m).py
         (* (a built-in, or a class of collections.abc, which are the compiler's) *)
         | Builtin n when n <> "" -> ()
         (* (a class of the program's that is not followed) *)
         | Place (Glob (m, n)) when (match get (Glob (m, n)) with Top -> true | Of x -> S.cardinal x = 1) ->
           let named = List.filter (fun (d : cls) -> d.top && d.cu.cname = m && d.cdef.cname = n) (List.init s.ncls (fun i -> s.classes.(i))) in
           let once = match Hashtbl.find_opt s.by_cname m with
             | Some v -> (match List.filter (fun x -> Hashtbl.mem (binds [ x ]) n) v.ast.body with [ { s = A.ClassDef _; _ } ] -> true | _ -> false)
             | None -> false in
           if named = [] || not once then above "*" else List.iter (fun (d : cls) -> List.iter above d.above_std) named
         | _ -> above "*");
        leave v; opaque := true; k.raised_ <- true) c.bases;
  (match linearise cid k.bases with Some m -> k.mro <- m | None -> opaque := true);
  (* (what @dataclass writes does nothing but with the objects' own fields, which hold what has gone; and it gives the class itself) *)
  let of_dataclass (d : A.expr) =
    let rec named (d : A.expr) = match d.desc with
      | A.Call (f, _, _) -> named f
      | A.Name n -> (match resolve ctx n with
          | Builtin x -> x = "dataclass"   (* (the compiler's own module) *)
          | Place (Glob (m, x)) -> (x = "dataclass" || String.ends_with ~suffix:".dataclass" x) && (match Hashtbl.find_opt s.by_cname m with Some v -> v.std && List.mem v.py [ "dataclasses"; "_dyn_dataclasses" ] | None -> false)
          | _ -> false)
      | A.Attribute ({ desc = A.Name "dataclasses"; _ }, "dataclass") -> resolve ctx "dataclasses" <> Builtin "dataclasses" || W.binding_sites u.ast.body "dataclasses" = 0
      | _ -> false in
    transparent d || named d in
  let data = (c.keywords = [] && c.cdecorators <> [] && List.for_all of_dataclass c.cdecorators && k.bases = [] && not k.outside
             && List.for_all (fun (b : A.expr) -> b.desc = A.Name "object") c.bases
             && not (List.exists (fun n -> Hashtbl.mem k.binds n && not (n = "__slots__" && slots c <> None)) unfollowed)) in
  if !opaque && not k.opaque then begin
    if not data then given_any ();   (* (its base's or its decorator's code has its objects) *)
    if k.excs <> [] then k.raised_ <- true;
    k.opaque <- true;
    k.mro <- [ cid ];
    Hashtbl.iter (fun _ m -> open_fn ~self:true m) k.methods;
    Hashtbl.iter (fun _ m -> open_fn ~self:true m) k.setters;
    (* (a special method that the class body gives as a value: `__setattr__ = refuse`) *)
    Hashtbl.iter (fun n () -> if special n then dict_shows cid n) k.binds;
    read_computed cid
  end;
  (* (the objects of a class that is not followed run the methods of the classes above it) *)
  if k.opaque then List.iter open_cls k.bases;
  (* (what looked a name up in the class as it was is looked at again) *)
  if was <> (k.mro, k.outside, k.opaque, k.action) then begin
    touch (Shape cid); touch (Shape (-1));
    if k.made then made ~again:true cid;
    if Hashtbl.mem s.left cid || Hashtbl.mem s.strange cid then (lib_uses cid; operated cid) else if Hashtbl.mem s.lib_of cid then lib_uses cid;
    if k.any_makes then open_cls cid;
    if in_any cid then read_computed cid
  end;
  let inner = { ctx with in_cls = Some cid } in
  stmts inner c.cbody;
  List.iter (fun n -> if Hashtbl.mem k.binds n && (Hashtbl.find_all k.methods n = [] || not (empty (get1 (Cattr (cid, n))))) then add (compared n) Top) comparisons;
  (match resolve ctx c.cname with Place p -> add p (if k.opaque && not data then Top else one (Cls cid)) | Builtin _ -> ())

(* The top of a standard module: its functions by their hints, its classes and variables unknown *)
let rec std_top (ctx : ctx) (b : A.stmt list) =
  let u = (fn_of ctx.f).u in
  let bind n v = match resolve ctx n with Place k -> add ~def:true k v | Builtin _ -> () in
  List.iter (fun (st : A.stmt) -> match st.s with
      | A.FunctionDef d ->
        let id = new_fn u st.sloc (Def d) d.fname ~parent:None ~cls:None ~kind:Plain in
        bind d.fname (if List.for_all (fun x -> transparent x || is_cpp x) d.decorators then one (Fn id) else Top)
      | A.ClassDef c -> bind c.cname Top
      (* (`pi: Final = 3.14...`, `inf: Final = float("inf")`: the hint leaves the type to the value) *)
      | A.AnnAssign ({ desc = A.Name n; _ }, { desc = A.Name "Final"; _ }, Some ({ desc = A.Constant (A.Int _ | A.Float _ | A.Str _ | A.Bool _); _ } as x), _) -> bind n (eval ctx x)
      | A.AnnAssign ({ desc = A.Name n; _ }, { desc = A.Name "Final"; _ }, Some { desc = A.Call ({ desc = A.Name "float"; _ }, [ { desc = A.Constant _; _ } ], []); _ }, _) -> bind n (one Float)
      | A.AnnAssign (t, ann, Some _, _) -> List.iter (fun n -> bind n (match annotation ~ext:true u (Some ann) with Prims p -> p | _ -> Top)) (W.target_names t)
      | A.Assign ([ { desc = A.Name n; _ } ], ({ desc = A.Constant (A.Int _ | A.Float _ | A.Str _ | A.Bool _); _ } as x)) -> bind n (eval ctx x)
      | A.Assign (ts, _) -> List.iter (fun t -> List.iter (fun n -> bind n Top) (W.target_names t)) ts
      | A.Import _ | A.ImportFrom _ -> stmt ctx st
      | _ -> List.iter (std_top ctx) (W.blocks st)) b

(* -- the fixed point ----------------------------------------------------------------------- *)

exception Too_much

(* Solving for Hint_conflicts alone (doubted, below): a name that a test speaks of which the solver does not read may be
   anything, wherever it goes. `if type(v) is int: h(v)` keeps the call from running for the values that do not fit; so do
   the flag `ok = type(v) is int` and a try whose handler leaves the function or the round. *)

(* The names of a body, those of the tests in it and those that are assigned together with one, that are not a class *)
let doubt_names (ctx : ctx) (body : A.stmt list) =
  let doubted : (string, unit) Hashtbl.t = Hashtbl.create 16 and together = ref [] in
  let names ?(called = true) e =
    let acc = Hashtbl.create 8 in
    let rec go (e : A.expr) = match e.desc with
      | A.Name n -> Hashtbl.replace acc n ()
      | A.Call ({ desc = A.Name _; _ }, xs, kws) when not called -> List.iter go xs; List.iter (fun (k : A.keyword) -> go k.value) kws
      | _ -> List.iter go (W.children e) in
    go e;
    Hashtbl.fold (fun n () l -> n :: l) acc [] in
  let mark e = List.iter (fun n -> Hashtbl.replace doubted n ()) (names e) in
  let rec test (c : A.expr) = match c.desc with
    | A.UnaryOp (A.Not, x) -> test x
    | A.BoolOp (_, xs) -> List.iter test xs
    | (A.Compare (_, [ (A.Is | A.IsNot) ], [ { desc = A.Constant A.None_; _ } ]) | A.Call ({ desc = A.Name "isinstance"; _ }, _, _)) when (match cond ctx c with [], [] -> false | _ -> true) -> ()
    | _ -> mark c in
  let rec expr (e : A.expr) =
    (match e.desc with
     | A.IfExp (c, _, _) -> test c
     | A.BoolOp (_, xs) -> List.iter test (List.filteri (fun i _ -> i < List.length xs - 1) xs)
     | A.ListComp (_, cs) | A.SetComp (_, cs) | A.GeneratorExp (_, cs) | A.DictComp (_, _, cs) ->
       List.iter (fun (c : A.comprehension) -> List.iter test c.ifs; together := (names ~called:false c.target @ names ~called:false c.iter) :: !together) cs
     | A.NamedExpr (t, v) -> together := (names t @ names ~called:false v) :: !together
     | _ -> ());
    List.iter expr (W.children e) in
  let rec stmt (st : A.stmt) =
    List.iter expr (W.own_exprs st);
    let joined es = together := List.concat_map (names ~called:false) es :: !together in
    (match st.s with
     | A.If (c, _, _) | A.While (c, _, _) | A.Assert (c, _) -> test c
     | A.Match (x, cases) -> mark x; List.iter (fun (c : A.match_case) -> Option.iter mark c.guard; together := (names ~called:false x @ W.pattern_names c.pattern) :: !together) cases
     | A.Try (b, hs, _, _) when List.exists (fun (h : A.handler) -> leaves h.hbody) hs -> List.iter (fun s -> List.iter mark (W.stmt_exprs s)) b
     | A.Assign _ | A.AugAssign _ | A.AnnAssign _ | A.For _ | A.With _ -> joined (W.own_exprs st)
     | _ -> ());
    match st.s with A.FunctionDef _ | A.ClassDef _ -> () | _ -> List.iter (List.iter stmt) (W.blocks st) in
  List.iter stmt body;
  let rec spread () =
    let more = List.concat_map (fun ns -> if List.exists (Hashtbl.mem doubted) ns then List.filter (fun n -> not (Hashtbl.mem doubted n)) ns else []) !together in
    if more <> [] then (List.iter (fun n -> Hashtbl.replace doubted n ()) more; spread ()) in
  spread ();
  Hashtbl.iter (fun n () -> match resolve ctx n with
      | Place k -> (match get1 k with Of x when not (S.is_empty x) && S.for_all (function Cls _ -> true | _ -> false) x -> () | _ -> add k Top)
      | Builtin _ -> ()) doubted

let run_fn id =
  let s = s () in
  let f = s.fns.(id) in
  f.queued <- false;
  s.cur <- id;
  s.steps <- s.steps + 1;
  if s.steps > s.limit then raise Too_much;
  let ctx = { f = id; in_cls = None; comp = []; narrow = []; last = []; loops = []; spreading = false; beside = None } in
  if !doubt && not f.u.std then
    (match f.body with Def { body = b; _ } | Module b -> doubt_names ctx b | Lam (_, e) -> doubt_names ctx [ { A.s = A.Expr e; sloc = e.loc } ]);
  (match f.body with
   | Module b when f.u.std -> std_top ctx b
   | Module b -> stmts ctx b
   | Lam (_, e) -> add (Ret id) (eval ctx e)
   | Def d ->
     if f.gen then begin
       stmts ctx d.body; leave (get (Ret id));
       if f.ret_ann = Unknown || f.opened || f.result_leaves then leave_atom (Iter (given_by f))
     end
     else begin
       stmts ctx d.body;
       if falls d.body then add (Ret id) (one None_);
       if lost f.ret_ann (get (Ret id)) || f.opened then leave (get (Ret id))
     end);
  if f.opened || f.result_leaves then leave (get (Ret id));
  if f.cls <> None && List.mem f.name comparisons then
    add (compared f.name) (match ret id with Top -> Top | Of x -> Of (S.remove Not_impl x));
  s.cur <- -1

let seconds = ref 0.

(* The statements of a module's top that the program reaches *)
let reached_top (u : unit_in) = List.filter (fun (x : A.stmt) -> match x.s with
    | A.FunctionDef { fname = n; _ } | A.ClassDef { cname = n; _ } -> List.mem n u.reachable | _ -> true) u.ast.body

(* Whether the program gives argparse an object to write the values to, or may: a second argument of parse_args, an action
   that it calls itself. What is not one of the plain uses counts as that *)
let gives_namespace (ast : A.module_) =
  let parses n = String.starts_with ~prefix:"parse_" n && String.ends_with ~suffix:"_args" n in
  let calls = Hashtbl.create 8 and found = ref false in
  every_stmt (fun x -> match x.s with
      | A.Expr { desc = A.Call ({ desc = A.Attribute (_, "add_argument"); loc }, _, _); _ } -> Hashtbl.replace calls loc ()
      | A.Assign (ts, _) -> List.iter (fun (t : A.expr) -> match t.desc with A.Attribute (_, "__call__") -> Hashtbl.replace calls t.loc () | _ -> ()) ts
      | _ -> ()) ast.body;
  exprs_in (fun e -> match e.desc with
      | A.Call ({ desc = A.Attribute (_, n); loc }, args, kws) when parses n ->
        if List.length args < 2 && not (List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args)
           && List.for_all (fun (k : A.keyword) -> k.arg = Some "args") kws then Hashtbl.replace calls loc ()
      (* (not `C.__call__ = f`, which calls nothing) *)
      | A.Attribute (_, "__call__") when not (Hashtbl.mem calls e.loc) -> found := true
      (* (by its name as a str: getattr(p, "parse_args")) *)
      | A.Constant (A.Str n) when parses n || n = "add_argument" || n = "__call__" -> found := true
      | _ -> ()) ast.body;
  exprs_in (fun e -> match e.desc with
      | A.Attribute (_, n) when (parses n || n = "add_argument") && not (Hashtbl.mem calls e.loc) -> found := true
      | _ -> ()) ast.body;
  !found

(* Whether the program may name an attribute, a function or a class in a way that is not seen: a name that is
   computed, the names of an object listed (Unreached). Nothing is known of such a program. A computed name of an attribute of an object
   (setattr(o, n, v), vars(o)) is followed: it is of the object's class (store_named, dict_of), or, where only solving tells that the object
   may be a class, Unreached.Open is raised then. *)
let why_open : string option ref = ref None   (* (of the last program asked about) *)
let names_computed (units : unit_in list) =
  Hashtbl.reset by_value;
  let source = !Syntax.Diag.file in
  Fun.protect ~finally:(fun () -> Syntax.Diag.file := source) @@ fun () ->
  try
    why_open := None;
    List.iter (fun (u : unit_in) ->
        Syntax.Diag.file := u.display;
        if u.std && List.mem u.py Types.own_names then ()
        else begin
          (* (snakehead.reflect finds methods and fields by names that may be computed) *)
          let use n = if not u.std && (n = "reflect" || String.starts_with ~prefix:"reflect." n || String.ends_with ~suffix:".reflect" n) then raise (Unreached.Open (Filename.basename u.display ^ ": snakehead.reflect")) in
          (* (getattr(o, n), hasattr(o, n) and setattr(o, n, v) are followed: read_named, store_named. What a standard module does so, it does
             to the objects that it is given: uses_of) *)
          let computed n (_ : A.expr list) l = if not (u.std || List.mem n [ "getattr"; "hasattr"; "setattr"; "delattr" ]) then
              Unreached.open_at (n ^ "() of a name that is computed") l in
          let dicts = Hashtbl.create 8 in
          if not u.std then exprs_in (fun e -> match e.desc with
              | A.Call ({ desc = A.Name "vars"; loc }, [ { desc = (A.Starred _); _ } ], _) -> ignore loc
              | A.Call ({ desc = A.Name ("vars" | "_dyn_vars_of" | "_dyn_vars_to_sort"); loc }, [ _ ], []) -> Hashtbl.replace dicts loc ()
              (* (dir() gives names alone: what is read by one is read by a getattr()) *)
              | A.Call ({ desc = A.Name "dir"; loc }, ([] | [ _ ]), []) | A.Call ({ desc = A.Name "locals"; loc }, [], []) | A.Call ({ desc = A.Name "globals"; loc }, [], []) -> Hashtbl.replace dicts loc ()
              | _ -> ()) u.ast.body;
          let listed n l = if n = "__dict__" || Hashtbl.mem dicts l then () else if not u.std || List.mem n [ "globals"; "locals"; "eval"; "exec"; "find_type" ] then Unreached.open_at (n ^ ", which names what an object or a module has") l in
          Unreached.with_rules ~computed ~listed (fun () ->
              List.iter (Unreached.stmt use (fun _ _ _ -> false) None) (reached_top u));
          (* (setattr as a value is called with who knows what) *)
          if not u.std then begin
            let called = Hashtbl.create 8 in
            exprs_in (fun e -> match e.desc with
                | A.Call ({ desc = A.Name _; loc }, _, _) -> Hashtbl.replace called loc ()
                | A.Call (f, args, kws) when as_built_in f args kws <> None -> Hashtbl.replace called f.loc ()
                | A.Call (f, [ _; n; _ ], []) when stores_by_object f && (match n.desc with A.Starred _ -> false | _ -> true) -> Hashtbl.replace called f.loc ()
                | _ -> ()) u.ast.body;
            exprs_in (fun e -> match e.desc with
                | A.Name ("getattr" | "setattr" | "hasattr") when not (Hashtbl.mem called e.loc) -> Hashtbl.replace by_value (u.cname, e.loc) ()
                | A.Name ("delattr" as n) when not (Hashtbl.mem called e.loc) -> Unreached.open_at (n ^ " as a value") e.loc
                | A.Attribute (_, ("__setattr__" | "__getattribute__" | "__delattr__")) when not (Hashtbl.mem called e.loc) -> Hashtbl.replace by_value (u.cname, e.loc) ()
                | _ -> ()) u.ast.body
          end
        end) units;
    false
  with Unreached.Open what -> why_open := Some what; true

(* The attributes that the code of the standard modules names of what may be an object given to them: not those of a module,
   of `self`, or of a parameter whose hint is a built-in type or a class of the module's own (one that is no Protocol) *)
let uses_of (u : unit_in) : uses =
  let reads = Hashtbl.create 64 and stores = Hashtbl.create 16 and reads_any = ref false and stores_any = ref false and holds = ref false in
      let known = Hashtbl.create 16 in
      let protocol (c : A.classdef) = List.exists (fun (b : A.expr) -> W.exists_expr (fun (e : A.expr) -> match e.desc with
          | A.Name "Protocol" | A.Attribute (_, "Protocol") -> true | _ -> false) b) c.bases in
      let classes = Hashtbl.create 16 in
      every_stmt (fun x -> match x.s with
          | A.Import als -> List.iter (fun (a : A.alias) -> Hashtbl.replace known (match a.asname with Some n -> n | None -> List.hd (String.split_on_char '.' a.aname)) ()) als
          | A.ClassDef c when not (protocol c) -> Hashtbl.replace classes c.cname ()
          | _ -> ()) u.ast.body;
      let rec certain (h : A.expr) = match h.desc with
        | A.Constant A.None_ -> true
        | A.Name n -> Hashtbl.mem classes n || List.mem n [ "int"; "float"; "bool"; "str"; "bytes"; "bytearray"; "list"; "dict"; "set"; "tuple"; "complex" ]
        | A.Subscript ({ desc = A.Name ("list" | "dict" | "set" | "tuple" | "frozenset"); _ }, _) -> true
        | A.BinOp (a, A.BitOr, b) -> certain a && certain b
        | A.Constant (A.Str text) -> (match W.parse_string_annotation h.loc text with
            | { desc = A.Constant (A.Str _); _ } -> false | x -> certain x | exception _ -> false)
        | _ -> false in
      let expr env e = every_expr (fun e -> match e.desc with
          | A.Attribute ({ desc = A.Name n; _ }, _) when Hashtbl.mem known n || List.mem n env -> ()
          | A.Attribute (_, n) -> Hashtbl.replace reads n ()
          | A.Call ({ desc = A.Name ("getattr" | "hasattr" | "delattr"); _ }, _ :: { desc = A.Constant (A.Str n); _ } :: _, _) -> Hashtbl.replace reads n ()
          | A.Call ({ desc = A.Name "setattr"; _ }, _ :: { desc = A.Constant (A.Str n); _ } :: _, _) -> Hashtbl.replace stores n ()
          | _ -> ()) e in
      (* (a store is into the module's own objects, but for a parameter that may be anything) *)
      let target open_ (t : A.expr) = every_expr (fun e -> match e.desc with
          | A.Attribute ({ desc = A.Name n; _ }, x) when List.mem n open_ -> Hashtbl.replace stores x ()
          | _ -> ()) t in
      let rec go ?(open_ = []) env in_cls (b : A.stmt list) = List.iter (fun (x : A.stmt) ->
          List.iter (expr env) (exprs_of x);
          match x.s with
          | A.Assign (ts, _) -> List.iter (target open_) ts
          | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> target open_ t; List.iter (go ~open_ env in_cls) (W.blocks x)
          | A.FunctionDef d ->
            let ps = all_params d.fargs in
            let first = match ps with p :: _ when in_cls && not (List.exists (fun (e : A.expr) -> e.desc = A.Name "staticmethod") d.decorators) -> [ p.name ] | _ -> [] in
            let sure = first @ List.filter_map (fun (p : A.arg) -> match p.annotation with Some h when certain h -> Some p.name | _ -> None) ps in
            (* (a name that the body binds again is not the parameter's any more) *)
            let again = W.assigned_names d.body in
            let own = List.filter (fun n -> List.mem n first || not (Hashtbl.mem again n)) sure in
            let open_ = List.filter_map (fun (p : A.arg) -> if List.mem p.name sure then None else Some p.name) ps @ open_ in
            go ~open_ (own @ List.filter (fun n -> not (List.exists (fun (p : A.arg) -> p.name = n) ps) && not (Hashtbl.mem again n)) env) false d.body
          | A.ClassDef c -> go env true c.cbody
          | _ -> List.iter (go ~open_ env in_cls) (W.blocks x)) b in
      go [] false (reached_top u);
  (* (the special methods run once an object is made: made; an __init__ where a class is called) *)
  Hashtbl.filter_map_inplace (fun n () -> if special n then None else Some ()) reads;
  (* (names that it computes, but for the modules that do so to their own objects) *)
  if not (List.mem u.py Types.own_names) then begin
    let computed n _ _ = if n = "getattr" || n = "hasattr" || n = "attrgetter" || n = "methodcaller" then reads_any := true else (reads_any := true; stores_any := true) in
    Unreached.with_rules ~computed ~listed:(fun _ _ -> reads_any := true; stores_any := true) (fun () ->
        List.iter (Unreached.stmt ignore (fun _ _ _ -> false) None) (reached_top u))
  end;
  (* (whether what it is given may stay with it: a store into a variable of the module, or into a container or an object that one holds) *)
  let tops = binds u.ast.body in
  let rec root (e : A.expr) = match e.desc with A.Name n -> Some n | A.Attribute (x, _) | A.Subscript (x, _) -> root x | _ -> None in
  let of_top own e = match root e with Some n -> Hashtbl.mem tops n && not (Hashtbl.mem own n) | None -> false in
  let rec body own (b : A.stmt list) = List.iter (fun (x : A.stmt) ->
      let target (t : A.expr) = match t.desc with A.Attribute _ | A.Subscript _ -> if of_top own t then holds := true | _ -> () in
      (match x.s with
       | A.Assign (ts, _) -> List.iter target ts
       | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) -> target t
       | _ -> ());
      List.iter (every_expr (fun (e : A.expr) -> match e.desc with
          | A.Call ({ desc = A.Attribute (o, ("append" | "add" | "insert" | "extend" | "update" | "setdefault" | "appendleft" | "register" | "put")); _ }, _ :: _, _) when of_top own o -> holds := true
          | _ -> ())) (exprs_of x);
      match x.s with
      | A.FunctionDef d -> func d
      | A.ClassDef c -> classes c.cbody
      | _ -> List.iter (body own) (W.blocks x)) b
  and func (d : A.funcdef) =
    if W.global_decls d.body <> [] then holds := true;
    let own = binds ~imports:false d.body in
    List.iter (fun (a : A.arg) -> Hashtbl.replace own a.name ()) (all_params d.fargs);
    body own d.body
  and classes (b : A.stmt list) = List.iter (fun (x : A.stmt) -> match x.s with A.FunctionDef d -> func d | A.ClassDef c -> classes c.cbody | _ -> List.iter classes (W.blocks x)) b in
  List.iter (fun (x : A.stmt) -> match x.s with A.FunctionDef d -> func d | A.ClassDef c -> classes c.cbody | _ -> ()) (reached_top u);
  { reads; stores; reads_any = !reads_any; stores_any = !stores_any; holds = !holds }

(* What a class may have to say how it is copied *)
let copy_names = [ "__copy__"; "__deepcopy__"; "__reduce__"; "__reduce_ex__"; "__getstate__"; "__setstate__"; "__getnewargs__"; "__getnewargs_ex__"; "__getinitargs__" ]
let says_copies (u : unit_in) =
  let found = ref false in
  every_stmt (fun x -> match x.s with
      | A.FunctionDef d -> if List.mem d.fname copy_names then found := true
      | A.Import _ | A.ImportFrom _ -> ()
      | _ -> if List.exists (fun n -> List.mem n copy_names) (List.concat_map W.target_names (match x.s with A.Assign (ts, _) -> ts | A.AnnAssign (t, _, _, _) -> [ t ] | _ -> [])) then found := true) u.ast.body;
  exprs_in (fun e -> match e.desc with A.Attribute (_, n) when List.mem n copy_names -> found := true | _ -> ()) u.ast.body;
  !found

let uses_known : (string * int, A.module_ * uses) Hashtbl.t = Hashtbl.create 16
let uses_once (u : unit_in) = match Hashtbl.find_opt uses_known (u.path, List.length u.reachable) with
  | Some (ast, x) when ast == u.ast -> x
  | _ -> let x = uses_of u in Hashtbl.replace uses_known (u.path, List.length u.reachable) (u.ast, x); x

(* The standard modules whose objects may come to each of them: its own; those that import it, which may hand them on; those that it
   imports, and the ones these import, where they keep what they are given (contextlib puts a file into sys.stdout) *)
let feeders (units : unit_in list) uses =
  let std = List.filter (fun u -> u.std) units in
  let out = Hashtbl.create 16 in
  let importers n = List.filter_map (fun u -> if List.mem n u.deps then Some u.py else None) std in
  let imports n = match List.find_opt (fun u -> u.py = n) std with Some u -> List.filter (fun n -> Hashtbl.mem uses n) u.deps | None -> [] in
  let rec closure step seen = function
    | [] -> seen
    | n :: rest -> if List.mem n seen then closure step seen rest else closure step (n :: seen) (step n @ rest) in
  List.iter (fun u ->
      let below = List.filter (fun n -> n = u.py || (Hashtbl.find uses n).holds) (closure imports [] [ u.py ]) in
      Hashtbl.replace out u.py (closure importers [] below)) std;
  out

(* The modules that the compiler itself has the program's code call (_dyn_builtins): which calls do is not seen here *)
let unseen_calls (u : unit_in) = String.starts_with ~prefix:"_" u.py
let imported_by_program py = Hashtbl.fold (fun _ (v : unit_in) any -> any || (not v.std && List.mem py v.deps)) (s ()).units false

(* Whether an object of the standard module [m] may do something with what a method [n] of it is given, or what is stored into it under that
   name: a class of the module, or of one that it imports, has such a method, or its code says the name *)
let taking : (A.module_ * string * (string, unit) Hashtbl.t) list ref = ref []
let takes m n =
  let s = s () in
  special n || match Hashtbl.find_opt s.units m with
  | None -> true
  | Some u ->
    let names = match List.find_opt (fun (ast, p, _) -> ast == u.ast && p = u.path) !taking with
      | Some (_, _, t) -> t
      | None ->
        let t = Hashtbl.create 64 and seen = Hashtbl.create 8 in
        let rec of_module m = if not (Hashtbl.mem seen m) then begin
            Hashtbl.replace seen m ();
            match Hashtbl.find_opt s.units m with
            | None -> ()
            | Some u ->
              every_stmt (fun x -> match x.s with
                  | A.ClassDef c ->
                    List.iter (fun (x : A.stmt) -> match x.s with A.FunctionDef d -> Hashtbl.replace t d.fname () | _ -> ()) c.cbody;
                    Hashtbl.iter (fun n () -> Hashtbl.replace t n ()) (binds c.cbody)
                  | _ -> ()) u.ast.body;
              List.iter of_module u.deps
          end in
        of_module m;
        taking := (u.ast, u.path, t) :: !taking; t in
    let x = Hashtbl.find_opt s.uses m in
    Hashtbl.mem names n || (match x with Some x -> x.reads_any || Hashtbl.mem x.reads n | None -> true)

(* The classes of the program of which an object may come to the code of the standard module [py]: by what the program gives it and the
   modules that share with it, through what the objects and containers among that hold, and what the functions give back. None: any that is in a place that holds anything *)
let reach_of ?(through = false) py : (int, unit) Hashtbl.t option =
  let s = s () in
  let feeders = Option.value (Hashtbl.find_opt s.feeders py) ~default:[ py ] in
  let found = Hashtbl.create 8 and seen = Hashtbl.create 32 and modules = Hashtbl.create 4 in
  let exception Any in
  let anything () = if not through then raise Any in
  let whole a = match whole_atom a with Fn f -> Fn (fn_of f).orig | Bound (c, _, f) -> Bound (c, 0, (fn_of f).orig) | Bound_cls (c, f) -> Bound_cls (c, (fn_of f).orig) | a -> a in
  let all k = match Hashtbl.find_opt s.places k with Some p -> p.v | None -> none in
  let rec value = function Top -> anything () | Of x -> S.iter atom x
  and gone (g : gone) = if g.any then anything (); S.iter atom g.what
  (* (beside what the program's statements put into it: what may come there by another name of it, and from a module that has it too) *)
  and container g ks =
    let g = whole_site g in
    List.iter (fun k -> Option.iter gone (Hashtbl.find_opt s.put k)) ks;
    if Hashtbl.mem s.aliased g then (gone s.to_any; Hashtbl.iter (fun _ x -> gone x) s.to_named);
    Hashtbl.iter (fun m (x : gone) -> if m <> deep_copied && S.exists (function Lst h | St h | Dct h | Tup (h, _) | Tups h -> h = g | _ -> false) x.what then gone x) s.given
  and gives f =
    let f = fn_of f in
    if not f.ext then begin
      List.iter (fun id ->
          value (all (Ret id));
          if (fn_of id).gen then atom (Iter (given_by (fn_of id)))) (f.orig :: Hashtbl.fold (fun (m, _) i l -> if m = f.orig then i :: l else l) s.insts []);
      if s.raised.any then anything ();
      S.iter atom s.raised.what
    end
  and atom a =
    let a = whole a in
    if not (Hashtbl.mem seen a) then begin
      Hashtbl.replace seen a ();
      match a with
      | Obj (c, _) | Cls c ->
        let k = cls_of c in
        Hashtbl.replace found c ();
        if k.opaque then anything ();
        Hashtbl.iter (fun k (p : place) -> match k with Cattr (d, _) when List.mem d (cls_of c).mro -> value p.v | _ -> ()) (Hashtbl.copy s.places);
        (* (what the program's statements put into its fields; what a standard module that it came to did is among what that one is given) *)
        Hashtbl.iter (fun k g -> match k with Field (d, _, _) when d = c -> gone g | _ -> ()) (Hashtbl.copy s.put);
        if any_lib c && (s.lib_store_any || Hashtbl.length s.lib_stores > 0) then anything ();
        List.iter (fun m -> match Hashtbl.find_opt s.uses m with
            | Some x when (x.stores_any || Hashtbl.length x.stores > 0) && not (Hashtbl.mem modules m) -> module_ m
            | _ -> ()) (Option.value (Hashtbl.find_opt s.lib_of c) ~default:[]);
        if k.below_list then atom (Lst (own_items c 0)) else if is_named (Obj (c, 0)) then atom (as_list (Obj (c, 0)));
        List.iter (fun b -> Hashtbl.iter (fun _ m -> gives m) (cls_of b).methods) k.mro
      | Fn f | Bound (_, _, f) | Bound_cls (_, f) -> gives f
      | Lst g | St g | Iter g | Tups g -> container g [ Elem (whole_site g) ]
      | Dct g -> container g [ Dkey (whole_site g); Elem (whole_site g) ]
      | Tup (g, n) -> container g (List.init n (fun i -> Item (whole_site g, i)))
      | Meth (a, _) -> atom a
      | Int | Float | Bool | Str | Bytes | Barr | Arr _ | None_ | Range | Exc _ | Not_impl | Std _ -> ()
    end
  and module_ m =
    Hashtbl.replace modules m ();
    List.iter (fun m ->
        Option.iter gone (Hashtbl.find_opt s.given m);
        if Hashtbl.mem s.outs m then (gone s.to_any; Hashtbl.iter (fun n x -> if takes m n then gone x) s.to_named)) (Option.value (Hashtbl.find_opt s.feeders m) ~default:[ m ]) in
  try
    if List.exists (fun m -> match Hashtbl.find_opt s.units m with Some u -> unseen_calls u && imported_by_program m | None -> false) feeders then anything ();
    module_ py;
    for c = 0 to s.ncls - 1 do
      if List.exists (fun m -> m = "*" || List.mem m feeders) (cls_of c).above_std then begin
        Hashtbl.replace found c ();
        let k = cls_of c in
        if k.action then begin
          Hashtbl.iter (fun key (p : place) -> match key with
              | Field (d, _, n) when d = c && read_of_action n -> value p.v
              | Cattr (d, n) when List.mem d k.mro && read_of_action n -> value p.v
              | _ -> ()) (Hashtbl.copy s.places);
          List.iter (fun b -> Hashtbl.iter (fun n m -> if read_of_action n then gives m) (cls_of b).methods) k.mro
        end
      end
    done;
    Some found
  with Any -> None

(* The standard modules that some object of the program has come to, now: what their code names is asked of such from here on. Whether any is new *)
let note_only_read (units : unit_in list) =
  Hashtbl.reset only_read;
  List.iter (fun (u : unit_in) -> if not u.std then begin
      let reads (e : A.expr) = match e.desc with
        | A.Call ({ desc = A.Name ("vars" | "_dyn_vars_of" | "_dyn_vars_to_sort"); _ }, [ _ ], []) | A.Attribute (_, "__dict__") -> Hashtbl.replace only_read (u.cname, e.loc) ()
        | _ -> () in
      let bound = binds u.ast.body in
      exprs_in (fun e -> match e.desc with
          | A.Call (f, args, kws) ->
            List.iter (fun (k : A.keyword) -> if k.arg = None then reads k.value) kws;
            (match f.desc with
             | A.Name ("sorted" | "len" | "dict" | "print" | "list" | "tuple" | "set" | "str" | "repr" as n) when not (Hashtbl.mem bound n) -> List.iter reads args
             | A.Name ("json.dumps" | "json.dump" | "pprint.pprint") | A.Attribute ({ desc = A.Name ("json" | "pprint"); _ }, _) -> List.iter reads args
             | A.Attribute (d, ("items" | "keys" | "values" | "get" | "copy")) -> reads d
             | _ -> ())
          | A.Compare (_, [ (A.In | A.NotIn) ], [ d ]) -> reads d
          | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) -> List.iter (fun (g : A.comprehension) -> reads g.iter) gs
          | _ -> ()) u.ast.body;
      every_stmt (fun x -> match x.s with A.For (_, i, _, _) -> reads i | _ -> ()) u.ast.body
    end) units

(* Whether the program's text does nothing to argparse that the solver does not follow (adds_argument): `ArgumentParser(argument_default=x)`, a
   method of a parser as a value, one that is replaced or named in a text, a sys.exit() of the program's own, after which a wrong command line goes on *)
let plain_parsers (units : unit_in list) =
  let last n = match String.rindex_opt n '.' with Some i -> String.sub n (i + 1) (String.length n - i - 1) | None -> n in
  List.for_all (fun (u : unit_in) -> u.std || begin
      let ok = ref true and called = Hashtbl.create 8 in
      exprs_in (fun e -> match e.desc with
          | A.Call (f, args, kws) ->
            Hashtbl.replace called f.loc ();
            if List.exists (fun (k : A.keyword) -> k.arg = Some "argument_default" || k.arg = Some "prefix_chars") kws then ok := false;
            let name = match f.desc with A.Name n -> last n | A.Attribute (_, n) -> n | _ -> "" in
            (match args with _ :: { desc = A.Constant (A.Str "exit"); _ } :: _ when name <> "print" -> ok := false | _ -> ());
            if List.mem name [ "ArgumentParser"; "add_parser" ]
               && (List.compare_length_with args 6 > 0 || List.exists (fun (k : A.keyword) -> k.arg = None) kws
                   || List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args) then ok := false
          | A.Constant (A.Str t) ->
            if List.mem t [ "argument_default"; "prefix_chars"; "set_defaults"; "sys.exit" ] || String.starts_with ~prefix:"argparse." t then ok := false
          | _ -> ()) u.ast.body;
      exprs_in (fun e -> match e.desc with A.Attribute (_, "set_defaults") when not (Hashtbl.mem called e.loc) -> ok := false | _ -> ()) u.ast.body;
      every_stmt (fun x -> match x.s with
          | A.Assign (ts, _) -> List.iter (fun (t : A.expr) -> match t.desc with A.Attribute (_, "exit") -> ok := false | A.Name n when n = "sys.exit" -> ok := false | _ -> ()) ts
          | _ -> ()) u.ast.body;
      !ok end) units
let parsers_astray () =
  let s = s () in
  if Hashtbl.mem s.uses "argparse" then begin
    (* (argparse's own code is no function that is followed here: what it fills then is an object that is in a place that holds anything) *)
    let named p = List.exists (fun n -> p n) [ "parse_args"; "parse_known_args"; "parse_intermixed_args"; "parse_known_intermixed_args" ] in
    if s.parse_out || s.parser_out && (named (Hashtbl.mem s.wild_read) || named (fun n -> begins_so n s.any_reads || List.exists (fun (_, p) -> begins_with p n) s.only_reads)
                                       || Hashtbl.fold (fun m (x : uses) any -> any || m <> "argparse" && named (Hashtbl.mem x.reads)) s.uses false) then fills Top;
  end;
  if Hashtbl.mem s.uses "argparse" && empty (place (Parsed "*")).v then begin
    let holds n = match Hashtbl.find_opt s.places (Wild n) with Some p -> not (empty p.v) | None -> false in
    (* what stores into a parser or an action that may be anything, or takes a part of one *)
    if s.parser_out && (Hashtbl.mem s.stars (-1)
                        || List.exists holds [ "default"; "dest"; "type"; "nargs"; "const"; "required"; "option_strings"; "argument_default"; "prefix_chars"; "error"; "exit"; "parse_args"; "parse_known_args"; "_defaults"; "_registries" ]
                        || List.exists (Hashtbl.mem s.wild_read) [ "_defaults"; "_registries"; "_registry_set"; "_get_value"; "_get_values"; "_actions"; "_option_string_actions" ]) then unparsed ();
    if holds "exit" then unparsed ();
    (* a standard module that has a result, and stores into what it is given; one that adds arguments to a parser of the program's *)
    Hashtbl.iter (fun m (x : uses) ->
        if m <> "argparse" then begin
          (* (argparse gives none to another) *)
          let feeders = List.filter (fun f -> f <> "argparse") (Option.value (Hashtbl.find_opt s.feeders m) ~default:[ m ]) in
          let any f = match Hashtbl.find_opt s.given f with Some g -> g.any | None -> false in
          let has = List.exists (fun f -> Hashtbl.mem s.parsed_to f || s.parsed_out && any f || Hashtbl.mem s.outs f && (Hashtbl.mem s.parsed_to "" || s.parsed_out && (s.to_any.any || Hashtbl.fold (fun n (x : gone) any -> any || x.any && takes f n) s.to_named false))) feeders in
          if has then (if x.stores_any then unparsed () else Hashtbl.iter (fun n () -> add (Parsed n) Top) x.stores);
          if s.parser_out && Hashtbl.mem x.reads "add_argument" && List.exists any feeders then unparsed ()
        end) s.uses;
    (* a name that no statement seen gives a value *)
    let none_ = Hashtbl.fold (fun k (p : place) l -> match k with Parsed n when n <> "*" && not (String.starts_with ~prefix:"=" n || String.starts_with ~prefix:"+" n) && empty p.v -> k :: l | _ -> l) s.places [] in
    List.iter (fun k -> add k Top) none_
  end
let wake () =
  let s = s () in
  let classes = ref [] in
  let fresh = Hashtbl.fold (fun m _ l -> if Hashtbl.mem s.active m then l else
                               match reach_of m with
                               | None -> m :: l
                               | Some found ->
                                 (* (what argparse does with its actions is followed by itself: acts, lib_uses) *)
                                 Hashtbl.iter (fun c () ->
                                     let known = Option.value (Hashtbl.find_opt s.lib_of c) ~default:[] in
                                     if not (List.mem m known || m = "argparse" && (cls_of c).action) then begin
                                       if !why then prerr_endline (Printf.sprintf "flow: an object of %s may come to %s" (cls_of c).cdef.cname m);
                                       Hashtbl.replace s.lib_of c (m :: known);
                                       if not (List.mem c !classes) then classes := c :: !classes
                                     end) found;
                                 l) s.uses [] in
  List.iter (fun m ->
      Hashtbl.replace s.active m ();
      let x = Hashtbl.find s.uses m in
      if !why then begin
        let feeders = Option.value (Hashtbl.find_opt s.feeders m) ~default:[ m ] in
        let text (g : gone) = (if g.any then "anything " else "") ^ String.concat "," (List.map (fun a -> !shown_atom a) (S.elements g.what)) in
        prerr_endline (Printf.sprintf "flow: an object of the program may come to %s:%s%s" m
                         (String.concat "" (List.filter_map (fun f -> Option.map (fun g -> if g.any || not (S.is_empty g.what) then Printf.sprintf " %s is given %s;" f (text g) else "") (Hashtbl.find_opt s.given f)) feeders))
                         (match List.filter (Hashtbl.mem s.outs) feeders with [] -> "" | fs -> Printf.sprintf " what may be an object of %s is given %s" (String.concat ", " fs)
                             (text s.to_any ^ String.concat "" (Hashtbl.fold (fun n x l -> if List.exists (fun f -> takes f n) fs then Printf.sprintf " .%s(%s)" n (text x) :: l else l) s.to_named []))))
      end;
      Hashtbl.iter (fun n () -> Hashtbl.replace s.lib_reads n ()) x.reads;
      Hashtbl.iter (fun n () -> Hashtbl.replace s.lib_stores n ()) x.stores;
      if x.reads_any then s.lib_read_any <- true;
      if x.stores_any then s.lib_store_any <- true) fresh;
  if fresh <> [] then
    for c = 0 to s.ncls - 1 do if Hashtbl.mem s.left c || Hashtbl.mem s.strange c || (cls_of c).action then lib_uses c done;
  List.iter lib_uses !classes;
  fresh <> [] || !classes <> []

(* The program's sets: every module's top is run, then what it reaches until nothing changes *)
let solve1 ?(limit = max_int) (units : unit_in list) =
  why := Sys.getenv_opt "SNAKEHEAD_FLOW_WHY" <> None;
  Hashtbl.reset rebound_of; Hashtbl.reset fixed_params; Hashtbl.reset lone_of; find_derived units;
  let uses = Hashtbl.create 16 in
  List.iter (fun (u : unit_in) -> if u.std then Hashtbl.replace uses u.py (uses_once u)) units;
  let lib_reads = Hashtbl.create 64 and lib_stores = Hashtbl.create 16 in
  let s = { uses; feeders = feeders units uses; given = Hashtbl.create 8; outs = Hashtbl.create 8; parsed_out = false; parser_out = false; parsed_to = Hashtbl.create 4; dests = Hashtbl.create 8; parse_out = false; filled = Hashtbl.create 2; act_dests = Hashtbl.create 2; class_stars = Hashtbl.create 2; made_bare = lazy (List.exists (fun (u : unit_in) -> not u.std && begin let found = ref false in exprs_in (fun e -> match e.desc with A.Attribute (_, "__new__") | A.Constant (A.Str "__new__") -> found := true | _ -> ()) u.ast.body; !found end) units); to_any = { what = S.empty; any = false }; to_named = Hashtbl.create 32; raised = { what = S.empty; any = false }; put = Hashtbl.create 64; aliased = Hashtbl.create 16;
            active = Hashtbl.create 8; lib_of = Hashtbl.create 8; lib_read_any = false; lib_store_any = false; inert = Hashtbl.create 32; stars = Hashtbl.create 4; named_reads = Hashtbl.create 4; computed_at = Hashtbl.create 4; any_reads = []; any_dict = Hashtbl.create 4; only_reads = []; only_stores = []; only_dicts = []; globals_out = Hashtbl.create 2; catches = false;
            deep_copies = false; replaces = false; copied = false; lib_reads; lib_stores; copies_plainly = not (List.exists (fun (u : unit_in) -> not u.std && says_copies u) units); units = Hashtbl.create 16; by_cname = Hashtbl.create 16; tops = Hashtbl.create 16; places = Hashtbl.create 1024;
            fns = [||]; nfns = 0; fn_at = Hashtbl.create 256; classes = [||]; ncls = 0; cls_at = Hashtbl.create 64;
            sites = Hashtbl.create 256; nsites = 0; todo = Queue.create (); wild_read = Hashtbl.create 16; wild_stored = Hashtbl.create 16;
            made_as = Hashtbl.create 8; site_orig = Hashtbl.create 64; site_insts = Hashtbl.create 64; ctxs = Hashtbl.create 64; ctx_site = Hashtbl.create 64;
            cls_ctxs = Hashtbl.create 64; per_cls = Hashtbl.create 16; insts = Hashtbl.create 64; makes = Hashtbl.create 64; limit; values = Hashtbl.create 256; targets = Hashtbl.create 16; receivers = Hashtbl.create 256;
            leaky = Hashtbl.create 16; first_bound = Hashtbl.create 64; left = Hashtbl.create 16; any_called = false; all_index = false; any_index = false; gone_through = Hashtbl.create 4; mixed = Hashtbl.create 16; strangers = false; any_given = false; any_types = false; strange = Hashtbl.create 4; spread = Hashtbl.create 8; replaced = Hashtbl.create 4; deleted = Hashtbl.create 4; by_name = Hashtbl.create 4; class_names = Hashtbl.create 64;
            named = Hashtbl.create 64; methods_named = Hashtbl.create 64; sides = Hashtbl.create 16; positioned = Hashtbl.create 16; tags = Hashtbl.create 16; rests = Hashtbl.create 4; lone_given = Hashtbl.create 4; cur = -1; steps = 0 } in
  st := Some s;
  List.iter (fun (u : unit_in) ->
      Hashtbl.replace s.units u.py u; Hashtbl.replace s.by_cname u.cname u;
      let names = binds ~imports:false u.ast.body in
      let rec globals (b : A.stmt list) = List.iter (fun (x : A.stmt) -> match x.s with
          | A.FunctionDef d -> List.iter (fun (n, _) -> Hashtbl.replace names n ()) (W.global_decls d.body); globals d.body
          | A.ClassDef c -> globals c.cbody
          | _ -> List.iter globals (W.blocks x)) b in
      globals u.ast.body;
      List.iter (fun (x : A.stmt) -> match x.s with A.ClassDef c -> Hashtbl.replace s.class_names (u.cname, c.cname) () | _ -> ()) u.ast.body;
      List.iter (fun (x : A.stmt) ->
          let bound n = if not (Hashtbl.mem s.first_bound (u.cname, n)) then Hashtbl.replace s.first_bound (u.cname, n) x.sloc.line in
          match x.s with
          | A.FunctionDef d -> bound d.fname
          | A.ClassDef c -> bound c.cname
          | A.Assign (ts, _) -> List.iter (fun t -> List.iter bound (W.target_names t)) ts
          | A.AnnAssign (t, _, Some _, _) -> List.iter bound (W.target_names t)
          | _ -> ()) u.ast.body;
      Hashtbl.replace s.tops u.cname names) units;
  List.iter (fun (u : unit_in) ->
      let id = new_fn u { A.no_loc with line = -2 } (Module u.ast.body) "<module>" ~parent:None ~cls:None ~kind:Plain in
      reach id) units;
  if Hashtbl.mem uses "argparse" then note_only_read units;
  if Hashtbl.mem uses "argparse" && not (plain_parsers units) then unparsed ();
  let rec go () =
    while not (Queue.is_empty s.todo) do
      run_fn (Queue.pop s.todo)
    done;
    if wake () then go () else (parsers_astray (); if not (Queue.is_empty s.todo) then go ()) in
  go ();
  (* (what is stored into a class by a computed name, the objects of it and of those below have) *)
  if Hashtbl.length s.class_stars > 0 then begin
    for c = 0 to s.ncls - 1 do
      List.iter (fun b -> List.iter (fun p -> star c p (place (Cattr (b, "*" ^ p))).v) (Option.value (Hashtbl.find_opt s.class_stars b) ~default:[])) (cls_of c).mro
    done;
    Queue.clear s.todo;
    Array.iter (fun (f : fn) -> f.queued <- false) (Array.sub s.fns 0 s.nfns);
    Hashtbl.iter (fun k (p : place) -> match k with
        | Cattr (c, n) when n <> "" && n.[0] <> '*' -> (match class_later c n with Of x when S.is_empty x -> () | v -> p.v <- union p.v v)
        | _ -> ()) (Hashtbl.copy s.places)
  end;
  (* (what a store by a computed name may have put into the fields that have a name) *)
  let named = Hashtbl.fold (fun k _ l -> match k with Field (c, _, n) when n <> "" && n.[0] <> '*' -> (k, c, n) :: l | _ -> l) s.places [] in
  List.iter (fun (k, c, n) -> match named_later c n with
      | Of x when S.is_empty x -> ()
      | v -> let p = place k in p.v <- union p.v v) named;
  Hashtbl.iter (fun k _ -> match k with
      | Field (c, _, n) when n <> "" && n.[0] <> '*' && (Hashtbl.mem s.stars c || Hashtbl.mem s.stars (-1) && in_any c || Hashtbl.mem s.named_reads c || asked_by_any () && read_so c n && in_any c) -> Hashtbl.replace s.by_name n ()
      | _ -> ()) s.places;
  Hashtbl.iter (fun k v -> let p = place k in p.v <- union p.v v) s.lone_given

(* -- which objects are kept apart ------------------------------------------------------------ *)

let short n = match String.rindex_opt n '.' with Some i -> String.sub n (i + 1) (String.length n - i - 1) | None -> n
(* (an object of functools.partial is no function: Dynamic.function_makers) *)
let of_partial f = match (fn_of f).body with Lam ({ vararg = Some a; _ }, _) -> a.name = Dynamic.partial_args | _ -> false
let type_name = function
  | Int -> "int" | Float -> "float" | Bool -> "bool" | Str -> "str" | Bytes -> "bytes" | Barr -> "bytearray" | Arr _ -> "array" | None_ -> "NoneType" | Range -> "range"
  | Meth _ -> "builtin_function_or_method"
  | Exc n -> "!" ^ n | Not_impl -> "NotImplementedType" | Std (_, c) -> "~" ^ c   (* (as tests/flow/record.py names it) *)
  | Obj (c, _) -> short (cls_of c).cdef.cname
  | Cls _ -> "type"
  | Fn f when of_partial f -> "~partial"
  | Fn _ -> "function" | Bound _ | Bound_cls _ -> "method"
  | (Lst g | Dct g) when made_as g <> None -> Option.get (made_as g)
  | Lst _ -> "list" | Tup (g, _) when is_rest g -> "list" | Dct _ -> "dict" | St _ -> "set" | Tup _ | Tups _ -> "tuple" | Iter _ -> "<iterator>"

let () = shown_atom := type_name

(* After a solving without contexts: the classes a field of which holds values of several types, itself or in
   the list, dict, set or tuple that it holds (a class used as a container, for one), the classes whose methods
   make objects of those, and the functions that make and give back such an object. A class is kept apart only
   where that can tell: contexts are the costly part. *)
let choose () =
  let s = s () in
  Hashtbl.reset split_classes; Hashtbl.reset split_fns; Hashtbl.reset split_passes; Hashtbl.reset passed;
  let rec wide depth v = match v with
    | Top -> true
    | Of x ->
      let x = S.remove None_ x in
      List.length (List.sort_uniq compare (List.map type_name (S.elements x))) > 1
      || (depth < 3 && S.exists (function
          | Lst g | St g | Iter g | Tups g -> wide (depth + 1) (place (Elem g)).v
          | Dct g -> wide (depth + 1) (place (Dkey g)).v || wide (depth + 1) (place (Elem g)).v
          | Tup (g, n) -> List.exists (fun i -> wide (depth + 1) (place (Item (g, i))).v) (List.init n Fun.id)
          | _ -> false) x) in
  let rec has_class (b : A.stmt list) = List.exists (fun (x : A.stmt) -> match x.s with
      | A.ClassDef _ -> true
      | A.FunctionDef d -> has_class d.body
      | _ -> List.exists has_class (W.blocks x)) b in
  let ok c = let k = cls_of c in not (Hashtbl.mem s.any_dict c || k.opaque || k.enum || (k.outside || k.action) || k.cu.std || has_class k.cdef.cbody) in
  let chosen = Hashtbl.create 16 in
  Hashtbl.iter (fun k (p : place) -> match k with Field (c, _, _) when ok c && wide 0 p.v -> Hashtbl.replace chosen c () | _ -> ()) s.places;
  for c = 0 to s.ncls - 1 do
    if ok c && (cls_of c).below_list && wide 0 (place (Elem (own_items c 0))).v then Hashtbl.replace chosen c ()
  done;
  let rec outer id = match (fn_of id).parent with Some p -> outer p | None -> id in
  let first = Hashtbl.copy chosen in
  Hashtbl.iter (fun (f, c) () ->
      if Hashtbl.mem first c then match (fn_of (outer f)).cls with Some d when ok d -> Hashtbl.replace chosen d () | _ -> ()) s.makes;
  (* (a class below one has its methods, which make the same) *)
  let below = List.filter (fun c -> ok c && List.exists (Hashtbl.mem chosen) (cls_of c).mro) (List.init s.ncls Fun.id) in
  List.iter (fun c -> Hashtbl.replace chosen c ()) below;
  Hashtbl.iter (fun c () -> let k = cls_of c in Hashtbl.replace split_classes (k.cu.cname, k.cloc) ()) chosen;
  Hashtbl.iter (fun (f, c) () ->
      let g = fn_of (outer f) in
      if Hashtbl.mem chosen c && g.id = f && (g.cls = None || g.kind = Static || g.kind = Class_method) && not (g.gen || g.ext || g.u.std)
         && (match g.body with Def d -> not (has_class d.body) | _ -> false)
         && (match (place (Ret f)).v with Of x -> S.mem (Obj (c, 0)) x | Top -> false) then
        Hashtbl.replace split_fns (g.u.cname, g.loc) ()) s.makes;
  (* (a function outside a class that is given such an object, or a part of one, and gives one back: `minimum(node)` of a tree's nodes) *)
  for id = 0 to s.nfns - 1 do
    let g = fn_of id in
    let of_chosen v = match v with Of x -> S.exists (function Obj (c, _) -> Hashtbl.mem chosen c | _ -> false) x | Top -> false in
    if g.orig = id && g.reached && g.cls = None && g.parent = None && not (g.gen || g.ext || g.u.std || g.as_value)
       && (match g.body with Def d -> not (has_class d.body) | _ -> false) && of_chosen (place (Ret id)).v
       && List.exists (fun (x : A.arg) -> of_chosen (place (Var (id, x.name))).v) (all_params (args_of g)) && not (Hashtbl.mem split_fns (g.u.cname, g.loc)) then begin
      Hashtbl.replace split_fns (g.u.cname, g.loc) ();
      Hashtbl.replace split_passes (g.u.cname, g.loc) ()
    end
  done

(* The sets of a solving with contexts, by the names of the program: a function's over its copies, a field's over
   the contexts of its class, a list's items over the copies of its place *)
let project () =
  let s = s () in
  let o g = match Hashtbl.find_opt s.site_orig g with Some o -> o | None -> g in
  let fo f = (fn_of f).orig in
  let rec atom = function
    | Meth (a, n) -> Meth (atom a, n)
    | Obj (c, _) -> Obj (c, 0) | Bound (c, _, f) -> Bound (c, 0, fo f) | Fn f -> Fn (fo f) | Bound_cls (c, f) -> Bound_cls (c, fo f)
    | Lst g -> Lst (o g) | Dct g -> Dct (o g) | St g -> St (o g) | Tup (g, n) -> Tup (o g, n) | Tups g -> Tups (o g) | Iter g -> Iter (o g)
    | a -> a in
  let key = function
    | Var (f, n) -> Var (fo f, n) | Ret f -> Ret (fo f) | Default (f, n) -> Default (fo f, n)
    | Field (c, _, n) -> Field (c, 0, n) | Elem g -> Elem (o g) | Dkey g -> Dkey (o g) | Item (g, i) -> Item (o g, i)
    | k -> k in
  let all = Hashtbl.fold (fun k (p : place) acc -> (k, p.v) :: acc) s.places [] in
  Hashtbl.reset s.places; Hashtbl.reset s.named;
  (* (from here on no set is of a context) *)
  Hashtbl.reset s.ctxs;
  List.iter (fun (k, v) -> let p = place (key k) in p.v <- union p.v (match v with Top -> Top | Of x -> Of (S.map atom x))) all;
  for id = 0 to s.nfns - 1 do
    let f = s.fns.(id) in
    if f.orig <> id then begin
      let g = s.fns.(f.orig) in
      g.reached <- g.reached || f.reached; g.opened <- g.opened || f.opened;
      g.as_value <- g.as_value || f.as_value; g.result_leaves <- g.result_leaves || f.result_leaves
    end
  done

let contexts () = Sys.getenv_opt "SNAKEHEAD_FLOW_CONTEXTS" <> Some "off"
let copies = ref 0
(* The sets without contexts, which the hints are of, and those with, which say what an object is where it is used *)
let plain_state : state option ref = ref None
let full_state : state option ref = ref None

(* What asks the sets while they are still apart (Class_copies) *)
let kept_apart : (unit_in list -> unit) ref = ref ignore

let solve (units : unit_in list) =
  let t0 = Sys.time () in
  Hashtbl.reset split_classes; Hashtbl.reset split_fns; Hashtbl.reset split_passes; Hashtbl.reset passed; copies := 0;
  solve1 units;
  plain_state := !st;
  if contexts () then begin
    choose ();
    if Hashtbl.length split_classes > 0 then begin
      let steps = (s ()).steps in
      try
        solve1 ~limit:(steps * 12 + 2000) units;
        copies := Hashtbl.length (s ()).insts;
        !kept_apart units;
        project ()
      with Too_much -> Hashtbl.reset split_classes; Hashtbl.reset split_fns; Hashtbl.reset split_passes; Hashtbl.reset passed; copies := -1; st := !plain_state
    end
  end;
  full_state := !st;
  (* (what is bound there is one of all that the local holds) *)
  Hashtbl.iter (fun at k -> Hashtbl.replace (s ()).values at (place k).v) (s ()).targets;
  seconds := Sys.time () -. t0

(* -- what was found, told ------------------------------------------------------------------- *)

(* The name CPython's type() has for a value *)
let set_text = function
  | Top -> "*"
  | Of s ->
    (* (a function of our library, which may be a class, a built-in or a kept object's method in CPython's: itertools.islice, random.choice) *)
    let shown = function Fn f when (fn_of f).u.std -> "library_function" | a -> type_name a in
    String.concat "," (List.sort_uniq compare (List.map shown (S.elements s)))

(* SNAKEHEAD_FLOW_SHOW=1: every name of the reached functions with its set, a line each, for the tests that
   compare them with what CPython holds there (tests/flow_test.py):
     v FILE LINE FUNCTION NAME <tab> types     a parameter or a local, by the def's file and first line
     r FILE LINE FUNCTION <tab> types          a result
     f CLASS NAME <tab> types                  a field, by the object's class
     g FILE NAME <tab> types                   a module's variable
     u FILE LINE FUNCTION                      a function that nothing reaches
     o CLASS <tab> *                           a class that is not followed
     f CLASS *TEXT <tab> types                 what a field holds whose name is computed and begins with the text
     w NAME <tab> types                        what a field of the name holds too, in whatever class *)
let show () =
  let s = s () in
  let lines = ref [] in
  let out fmt = Printf.ksprintf (fun l -> lines := l :: !lines) fmt in
  let file (u : unit_in) = Filename.basename u.path in
  (* (a copy of a function for a constant that a call gives it, Const_params, by the function's own name; the generator that has
     the body of an `async def` of a module, Coroutines, by the def's: an await may enter it with nothing calling the def) *)
  let own (f : fn) =
    let hidden = Syntax.Coroutines.hidden None "" in
    let n = if f.cls = None && String.starts_with ~prefix:hidden f.name
      then String.sub f.name (String.length hidden) (String.length f.name - String.length hidden) else f.name in
    if String.length n > 3 && String.sub n 0 3 = "$ov" then (match String.index_opt n '_' with Some i -> String.sub n (i + 1) (String.length n - i - 1) | None -> n) else n in
  (* (the line CPython has for a function: its first decorator's) *)
  let line (f : fn) = match f.body with
    | Def d -> List.fold_left (fun l (x : A.expr) -> min l x.loc.line) f.loc.line d.decorators
    | _ -> f.loc.line in
  for id = 0 to s.nfns - 1 do
    let f = s.fns.(id) in
    if f.orig <> id then ()
    else if f.reached && (match f.body with Module _ -> false | _ -> true) then
      Hashtbl.iter (fun n () -> ignore (place (Var (id, n)))) f.locals
    else if not f.reached && not f.ext && f.orig = id then out "u %s %d %s" (file f.u) (line f) f.name
  done;
  Hashtbl.iter (fun k (p : place) ->
      match k with
      | Var (id, n) when not (String.contains n '@') ->
        let f = s.fns.(id) in
        if f.reached && (match f.body with Module _ -> false | _ -> true) then out "v %s %d %s %s\t%s" (file f.u) (line f) (own f) n (set_text p.v)
      | Ret id ->
        let f = s.fns.(id) in
        if f.reached && (match f.body with Module _ -> false | _ -> true) then out "r %s %d %s\t%s" (file f.u) (line f) (own f) (if f.gen then "*" else set_text p.v)
      | Field (c, _, n) when not (empty p.v) -> out "f %s %s\t%s" (short (cls_of c).cdef.cname) n (set_text p.v)
      | Wild n when n.[0] = '*' -> if String.length n > 0 && not (empty p.v) then
          for c = 0 to s.ncls - 1 do if in_any c then out "f %s %s\t%s" (short (cls_of c).cdef.cname) n (set_text p.v) done
      | Wild n when n.[0] <> '<' && not (empty p.v) -> out "w %s\t%s" n (set_text p.v)
      | Glob (m, n) ->
        (match Hashtbl.fold (fun _ (u : unit_in) acc -> if u.cname = m then Some u else acc) s.units None with
         | Some u -> out "g %s %s\t%s" (file u) n (set_text p.v)
         | None -> ())
      | _ -> ()) (Hashtbl.copy s.places);
  for c = 0 to s.ncls - 1 do if s.classes.(c).opaque then out "o %s\t*" (short s.classes.(c).cdef.cname) done;
  (* (`A$2`, the second class A of a module: A) *)
  List.iter print_endline (List.sort compare (List.map Syntax.Redefined.written_name !lines));
  (* (the objects of the attributes and method calls, by what they can be: one class, one or None, up to four, more, anything) *)
  let n = Array.make 5 0 in
  Hashtbl.iter (fun _ v -> match v with
      | Top -> n.(4) <- n.(4) + 1
      | Of x ->
        let names = List.sort_uniq compare (List.map type_name (S.elements (S.remove None_ x))) in
        let i = match List.length names with 0 -> -1 | 1 -> if S.mem None_ x then 1 else 0 | 2 | 3 | 4 -> 2 | _ -> 3 in
        if i >= 0 then n.(i) <- n.(i) + 1) s.receivers;
  prerr_endline (Printf.sprintf "flow: objects of attributes and calls: %d of one type, %d of one or None, %d of two to four, %d of more, %d anything" n.(0) n.(1) n.(2) n.(3) n.(4));
  prerr_endline (Printf.sprintf "flow: %d classes kept apart, %d functions, %d copies of functions" (Hashtbl.length split_classes) (Hashtbl.length split_fns) !copies);
  prerr_endline (Printf.sprintf "flow: %d functions, %d reached, %d classes, %d places, %d runs of a body, %.3f s"
                   s.nfns (Array.fold_left (fun n (f : fn) -> if f.reached then n + 1 else n) 0 (Array.sub s.fns 0 s.nfns)) s.ncls (Hashtbl.length s.places) s.steps !seconds)


(* -- the hints (docs/design/flow-types.md, 4) ------------------------------------------------ *)

(* The present inference runs as it did. When it is done, each name that it left an Any and for which the sets
   give one type is tried with that type as its hint, in one more load of the program: the names that the checker
   takes so stay, the others are Anys again (Front.load_program). The sets are of the program as it is written, so
   they are found once, on the trees of the first load, and hold for every load after it. *)

type fn_hint = { fu : string; floc : A.loc; params : (A.loc * string) list; ret : string option }
type var_hint = { vu : string; vloc : A.loc; target : string; hint : string }

(* Whether the program's sets are there: found in its first load, where it is seen whole and computes no name *)
let solved = ref false
(* (or found to be none that can be followed: Unreached.Open) *)
let open_ = ref false
(* A program whose first load ends before the solver has its turn (a name that only dynamic code has, a decorator without hints) is loaded once
   more for the solver alone: its modules are dynamic code's, which have those names, and their trees are as the program is written, without what
   Dynamic.module_ makes of them for the checker. The load ends when the solver is done or where it cannot go on (Front.load_program).
   [own_load]: this is that load; [had_turn]: it was made, or a load came so far and the program is not seen whole. Lifetime: a program *)
let own_load = ref false
let had_turn = ref false
(* SNAKEHEAD_FLOW_LATE=1, for the tests: so for every program, whose sets may then hold no less than what its runs show *)
let always_late = Sys.getenv_opt "SNAKEHEAD_FLOW_LATE" = Some "1"
(* The names tried without their Any in this load *)
let live : (Anys.key, unit) Hashtbl.t = Hashtbl.create 64
(* The names whose hint the checker did not take: Anys, as they were *)
let rejected : (Anys.key, unit) Hashtbl.t = Hashtbl.create 16
(* The names that keep their hint, the loads it took to try them, and the solver's time: SNAKEHEAD_FLOW_STATS=1 *)
let loads = ref 0
(* The solver comes first (docs/design/flow-types.md, 9; SNAKEHEAD_FLOW_FIRST=0: after the inference). Its types are the hints of the first
   load, for every name that it has one type for, and the inference finds what is left; a name whose hint the
   checker does not take loses it in the next load. [all_names]: while the loads of that order go on, [live] is
   every name that has its hint in the load *)
(* ([gave_up]: the program is loaded in the present order after all, as the turned one ended with every name of a
   module an Any) *)
let gave_up = ref false
(* SNAKEHEAD_FLOW_WAVES: how many loads may take hints away before the present order is taken after all *)
let waves = match Option.bind (Sys.getenv_opt "SNAKEHEAD_FLOW_WAVES") int_of_string_opt with Some n -> n | None -> 1000
let first () = Sys.getenv_opt "SNAKEHEAD_FLOW_FIRST" <> Some "0" && not !gave_up
let all_names = ref false
(* (every load of the program, whichever asked for it: SNAKEHEAD_FLOW_STATS=1) *)
let every_load = ref 0
(* (names that lost their hint because an Any reached them, not for an error about it: tried again at the end) *)
let postponed : (Anys.key, unit) Hashtbl.t = Hashtbl.create 16

(* What the object of the attribute or method call at [loc] of the module [cname] can be, as CPython names the
   types ("int", "NoneType", a class by its name): for the passes that test an Any's class where it is used. None:
   anything, or the place is not reached, or the program is not solved. *)
let receiver cname (loc : A.loc) : string list option =
  match !full_state with
  | None -> None
  | Some s -> (match Hashtbl.find_opt s.receivers (cname, loc) with
      | Some (Of x) when not (S.is_empty x) ->
        let hints = !st in
        st := !full_state;
        let names = List.sort_uniq compare (List.map type_name (S.elements x)) in
        st := hints;
        Some names
      | _ -> None)

(* ... the classes of the program among them, each by its module and its name: None where the object may be
   anything, or an object of a class that has no such name (one inside a function, one that is not followed) *)
let receiver_classes cname (loc : A.loc) : (string * string) list option =
  match !full_state with
  | None -> None
  | Some s -> (match Hashtbl.find_opt s.receivers (cname, loc) with
      | Some (Of x) ->
        let cs = List.sort_uniq compare (List.filter_map (function Obj (c, _) -> Some c | _ -> None) (S.elements x)) in
        let ks = List.map (fun c -> s.classes.(c)) cs in
        if ks = [] || List.exists (fun (k : cls) -> k.opaque || not k.top || String.contains k.cdef.cname '.') ks then None
        else Some (List.map (fun (k : cls) -> (k.cu.cname, k.cdef.cname)) ks)
      | _ -> None)

(* The classes that the hints of a module name and that it does not import, by its path: imported for the types alone (Anys.ask_import)
   when such a hint is written ([hints]) *)
let foreign : (string, string * string) Hashtbl.t = Hashtbl.create 8

let reset_hook : (unit -> unit) ref = ref ignore
let reset () = solved := false; open_ := false; why_open := None; Hashtbl.reset foreign; Hashtbl.reset array_imports; Hashtbl.reset collection_imports; st := None; plain_state := None; full_state := None; Hashtbl.reset live; Hashtbl.reset rejected; Hashtbl.reset postponed; loads := 0; !reset_hook ()

(* The rounds of tries at the end of the loads (Front.typed_more: the names that are Anys and have a type here are checked without their Any)
   after the first, SNAKEHEAD_FLOW_ROUNDS; -1: not the first either. They are what types a function called by name out of a table (tests/table_calls_test.py), and
   what the rounds past the second typed ran no faster (docs/design/flow-types.md, 4) *)
let rounds = match Option.bind (Sys.getenv_opt "SNAKEHEAD_FLOW_ROUNDS") int_of_string_opt with Some n -> n | None -> 1

(* SNAKEHEAD_FLOW=off: without the pass *)
let off () = Sys.getenv_opt "SNAKEHEAD_FLOW" = Some "off"

let plain_hint : (Anys.key -> bool) ref = ref (fun _ -> false)
let () =
  Anys.flow_plain := (fun k -> !plain_hint k);
  Anys.flow_live := (fun k -> Hashtbl.mem live k);
  (* (the names tried that are among those an error is about, or whose value goes to one of them as it is) *)
  Anys.flow_blame := (fun steps ->
      if Hashtbl.length live = 0 then []
      else
        (* (of the first step that is about any of them) *)
        List.fold_left (fun found about ->
            if found <> [] || about = [] then found
            else begin
              let hit = Hashtbl.create 16 in
              List.iter (fun k -> Hashtbl.replace hit k ()) about;
              Hashtbl.fold (fun h () acc ->
                  let seen = Hashtbl.create 8 in
                  let rec reaches k = Hashtbl.mem hit k || (not (Hashtbl.mem seen k) && (Hashtbl.replace seen k (); List.exists reaches (!Anys.goes_to k))) in
                  if reaches h then h :: acc else acc) live []
            end) [] steps)

(* The name in the module [u] of a class of a module's top: its own, or the one an import gives it *)
let class_name (u : unit_in) c =
  let k = cls_of c in
  if not k.top || k.opaque || String.contains k.cdef.cname '.' then None
  else if k.cu.cname = u.cname then Some k.cdef.cname
  else match List.find_map (fun (n, (m, x)) -> if m = k.cu.py && x = k.cdef.cname && not (String.contains n '.') then Some n else None) u.imports with
    | None when not k.cu.std && not u.std && not k.cu.root && (Hashtbl.mem Types.marked_mods u.cname || Hashtbl.mem Types.mixed_mods u.cname) ->
      let from = (k.cu.py, k.cdef.cname) in
      if not (List.mem from (Hashtbl.find_all foreign u.path)) then Hashtbl.add foreign u.path from;
      Some (Anys.type_name from)
    | n -> n

(* The functions that meet in one place are a group, with one signature *)
let groups : (int, int) Hashtbl.t = Hashtbl.create 64
let rec group id = match Hashtbl.find_opt groups id with Some p when p <> id -> let r = group p in Hashtbl.replace groups id r; r | _ -> id
let members : (int, int list) Hashtbl.t = Hashtbl.create 64
let tabled : (int, unit) Hashtbl.t = Hashtbl.create 16   (* the groups of which a function is in a tuple, beside what it is called with *)
let held_in : (int, unit_in) Hashtbl.t = Hashtbl.create 16   (* the modules whose names hold a function of the group *)
let fn_of_atom = function Fn f | Bound (_, _, f) | Bound_cls (_, f) -> Some f | _ -> None

let forget_signatures : (unit -> unit) ref = ref ignore
let find_groups () =
  let s = s () in
  Hashtbl.reset groups; Hashtbl.reset members; !forget_signatures ();
  Hashtbl.iter (fun _ (p : place) ->
      match List.filter_map fn_of_atom (atoms p.v) with
      | f :: rest -> List.iter (fun g -> let a = group f and b = group g in if a <> b then Hashtbl.replace groups a b) rest
      | [] -> ()) s.places;
  Hashtbl.reset tabled; Hashtbl.reset held_in;
  Hashtbl.iter (fun k (p : place) ->
      let u = match k with
        | Var (id, _) | Ret id -> Some (fn_of id).u
        | Field (c, _, _) | Cattr (c, _) -> Some (cls_of c).cu
        | Glob (m, _) -> Hashtbl.find_opt s.by_cname m
        | _ -> None in
      Option.iter (fun (u : unit_in) -> List.iter (fun f ->
          let g = group f in
          if not u.std && not (List.memq u (Hashtbl.find_all held_in g)) then Hashtbl.add held_in g u) (List.filter_map fn_of_atom (atoms p.v))) u) s.places;
  Hashtbl.iter (fun k (p : place) -> match k with
      | Item _ -> List.iter (fun f -> Hashtbl.replace tabled (group f) ()) (List.filter_map fn_of_atom (atoms p.v))
      | _ -> ()) s.places;
  for id = 0 to s.nfns - 1 do
    if s.fns.(id).as_value && s.fns.(id).orig = id then Hashtbl.replace members (group id) (id :: Option.value (Hashtbl.find_opt members (group id)) ~default:[])
  done

(* A function's parameters as a caller of its value gives them: not the object of a method *)
let own_params id =
  let f = fn_of id in
  let ps = params (args_of f) in
  if f.cls <> None && f.kind <> Static then (match ps with _ :: r -> r | [] -> []) else ps

(* Whether the functions of a group can have one signature: as many parameters, all by place and without a default. (A lambda, which
   has no hints of its own, takes the types that are expected where it is given) *)
let plain_group g =
  let ms = Option.value (Hashtbl.find_opt members g) ~default:[] in
  let shape id =
    let f = fn_of id and a = args_of (fn_of id) in
    if a.vararg <> None || a.kwarg <> None || a.kwonlyargs <> [] || a.defaults <> [] || f.gen || f.ext || f.opened || f.u.std
       || (match f.body with Module _ -> true | Def _ | Lam _ -> false) || (match f.cls with Some c -> (cls_of c).opaque | None -> false) then None
    else Some (List.length (own_params id)) in
  match List.map shape ms with
  | Some n :: rest when List.for_all (fun x -> x = Some n) rest -> Some (n, ms)
  | _ -> None

(* Whether the functions of a group have a signature that a hint can say (below) *)
let signed : (int -> bool) ref = ref (fun _ -> true)

(* The set of the [i]-th parameter of the function, or of its result ([i] < 0): over its group, if it is used as a value *)
let slot_set id i =
  let one_ id = if i < 0 then (place (Ret id)).v else match List.nth_opt (own_params id) i with Some (x : A.arg) -> (place (Var (id, x.name))).v | None -> Top in
  if not (fn_of id).as_value then one_ id
  else begin
    let g = group id in
    match plain_group g with
    (* (where a module that holds them cannot write the type, a class of the main module in it, what is called there is an Any) *)
    | Some _ when not (Hashtbl.mem tabled g) && not (!signed g)
           && List.exists (fun m -> match (fn_of m).body with Lam _ -> true | _ -> false) (Option.value (Hashtbl.find_opt members g) ~default:[]) -> Top
    | Some (_, ms) when !signed g || not (Hashtbl.mem tabled g) -> List.fold_left (fun acc m -> union acc (one_ m)) none ms
    (* (no Callable holds the functions of a table: each is an Any there, and converts what it is called with to its own types. All that
       calls it was seen, or it was opened) *)
    | _ when Hashtbl.mem tabled g -> one_ id
    | _ -> Top
  end

(* Whether the default of the parameter is of a type that the parameter's set has not: then no call takes it *)
let unfit_default id n =
  let f = fn_of id in
  match Hashtbl.find_opt (s ()).places (Default (f.orig, n)) with
  | Some { v = Of d; _ } -> (match (place (Var (id, n))).v with Of x -> not (S.subset d x) | Top -> false)
  | _ -> false

(* ... and whether the parameter can be written without it: those before it have none by then *)
let can_go id n =
  let a = args_of (fn_of id) in
  let ps = params a in
  let first = List.length ps - List.length a.defaults in
  let rec go i = function
    | (p : A.arg) :: rest when i < first -> p.name <> n && go (i + 1) rest
    | p :: rest -> unfit_default id p.name && (p.name = n || go (i + 1) rest)
    | [] -> false in
  unfit_default id n && (go 0 ps || List.exists (fun (p : A.arg) -> p.name = n) a.kwonlyargs)

(* Classes with no class above them all: the union of the topmost of them, up to four, each the nearest to its own *)
let classes_text (u : unit_in) cs =
  let tops = List.filter (fun c -> not (List.exists (fun d -> d <> c && List.mem d (cls_of c).mro) cs)) (List.sort_uniq compare cs) in
  let names = List.map (fun c -> let k = cls_of c in if k.cdef.ctype_params <> [] || k.excs <> [] || k.enum || k.opaque then None else class_name u c) tops in
  if List.length tops <= 4 && List.for_all (fun n -> n <> None) names then Some (String.concat " | " (List.filter_map Fun.id names)) else None

(* (the groups are those of the sets without contexts) *)
let with_contexts = ref false

(* SNAKEHEAD_UNIONS=0: a name that holds an int or a str is an Any, as before *)
let unions_kept = Types.numbers_kept && Sys.getenv_opt "SNAKEHEAD_UNIONS" <> Some "0"

(* (typed code beside dynamic code writes its unions itself: a name of an int and a str is an error there) *)
let of_dynamic_code (u : unit_in) = Hashtbl.mem Types.marked_mods u.cname || Hashtbl.mem Types.mixed_mods u.cname || Hashtbl.mem Types.dynamic_mods u.cname

(* The hint for a set in the module [u]; none where no one type says it *)
let rec text ?(bare_none = false) (u : unit_in) depth (v : v) : string option =
  match v with
  | Top -> None
  | Of s when S.is_empty s || S.exists (function Tup (g, _) -> is_rest g | _ -> false) s -> None
  | Of s ->
    let rest = S.remove None_ s in
    if S.is_empty rest then (if bare_none then Some "None" else None)
    else Option.map (fun t -> if S.mem None_ s then t ^ " | None" else t) (members_text u depth (S.elements rest))

and members_text (u : unit_in) depth (l : atom list) =
  let all f = List.for_all (fun a -> f a <> None) l in
  let same (ts : string option list) = match ts with Some t :: rest when List.for_all (fun x -> x = Some t) rest -> Some t | _ -> None in
  match l with
  | [ Int ] -> Some "int" | [ Float ] -> Some "float" | [ Bool ] -> Some "bool" | [ Str ] -> Some "str" | [ Bytes ] -> Some "bytes" | [ Barr ] -> Some "bytearray"
  | [ Int; Float ] | [ Float; Int ] when Types.numbers_kept && of_dynamic_code u -> Some "int | float"
  | [ Arr floats ] -> Some (if floats then "array[float]" else "array[int]")
  | [ Exc n ] -> if (match global u n 0 with Builtin _ -> true | Place _ -> false) then Some n else None
  | _ when depth > 3 -> None
  | _ when all (function Obj (c, _) -> Some c | _ -> None) ->
    let cs = List.filter_map (function Obj (c, _) -> Some c | _ -> None) l in
    (* (the nearest class that all of them are, or are below) *)
    (* (a generic one needs its type arguments, which the sets do not tell) *)
    (match List.find_opt (fun b -> List.for_all (fun c -> List.mem b (cls_of c).mro) cs) (cls_of (List.hd cs)).mro with
     | Some b -> if (cls_of b).cdef.ctype_params <> [] then None else class_name u b
     (* (of what comes out of a container, a union of classes costs more to read than the Any that it is there) *)
     | None when Types.numbers_kept && of_dynamic_code u && not !with_contexts -> classes_text u cs
     | None -> None)
  (* (a few built-in types, or some and objects: an int | str) *)
  (* (a bool is an int to isinstance(): no union of the two) *)
  | _ when unions_kept && of_dynamic_code u && not !with_contexts && not (List.mem Bool l && List.mem Int l)
           && List.length (List.filter (function Lst _ -> false | _ -> true) l) <= (if List.exists (function Lst _ -> true | _ -> false) l then 3 else 4)
           && List.exists (function Lst _ -> false | _ -> true) l
           && List.for_all (function
      | Int | Float | Bool | Str | Bytes | Obj _ -> true
      (* (a list that everything put into is seen of: an Any made of the union holds that one, Types.held_as_it_is) *)
      | Lst g -> depth = 0 && made_as g = None && not (Hashtbl.mem (s ()).leaky (Sites (whole_site g)))
      | _ -> false) l ->
    let lists, rest = List.partition (function Lst _ -> true | _ -> false) l in
    let objects, plain = List.partition (function Obj _ -> true | _ -> false) rest in
    (* (of values that are no containers, or of tuples of such) *)
    let flat = function
      | Some t ->
        let from = if String.starts_with ~prefix:"list[tuple[" t then 11 else 5 in
        String.starts_with ~prefix:"list[" t && not (String.contains_from t from '[') && not (String.contains t '|')
      | None -> false in
    let texts = List.map (fun a -> members_text u depth [ a ]) plain @ (if objects = [] then [] else [ members_text u depth objects ])
                @ (if lists = [] then [] else let t = members_text u depth lists in [ (if flat t then t else None) ]) in
    if List.for_all (fun t -> t <> None) texts then Some (String.concat " | " (List.filter_map Fun.id texts)) else None
  | _ when all fn_of_atom ->
    let fs = List.filter_map fn_of_atom l in
    if !with_contexts || List.exists of_partial fs then None else
    (match plain_group (group (List.hd fs)) with
     | Some (n, ms) when List.for_all (fun m -> List.for_all (fun (x : A.arg) -> x.annotation = None) (own_params m)
                                                 && (match (fn_of m).body with Def d -> d.returns = None | Lam _ -> true | Module _ -> false)) ms ->
       let ps = List.init n (fun i -> text u (depth + 1) (slot_set (List.hd fs) i)) in
       let r = text ~bare_none:true u (depth + 1) (slot_set (List.hd fs) (-1)) in
       if List.for_all (fun x -> x <> None) ps && r <> None then
         Some (Printf.sprintf "Callable[[%s], %s]" (String.concat ", " (List.filter_map Fun.id ps)) (Option.get r))
       else None
     | _ -> None)
  | _ when List.exists (function Lst g | Dct g -> made_as g <> None | _ -> false) l -> None   (* (no hint says its class) *)
  | _ when all (function Lst g -> Some g | _ -> None) ->
    let items = List.map (function Lst g -> (place (Elem g)).v | _ -> none) l in
    (match same (List.map (text u (depth + 1)) items) with
     (* (lists of ints and of floats that one name has, `u = [1] * n` and then what a function makes of it: each is made as one of both) *)
     | None when Types.numbers_kept && of_dynamic_code u && List.for_all (function Of x -> not (S.is_empty x) && S.for_all (fun a -> a = Int || a = Float) x | Top -> false) items ->
       Some "list[int | float]"
     | t -> Option.map (fun t -> "list[" ^ t ^ "]") t)
  | _ when all (function St g -> Some g | _ -> None) ->
    Option.map (fun t -> "set[" ^ t ^ "]") (same (List.map (function St g -> text u (depth + 1) (place (Elem g)).v | _ -> None) l))
  | _ when all (function Dct g -> Some g | _ -> None) ->
    (match same (List.map (function Dct g -> text u (depth + 1) (place (Dkey g)).v | _ -> None) l),
           same (List.map (function Dct g -> text u (depth + 1) (place (Elem g)).v | _ -> None) l) with
     | Some k, Some x -> Some (Printf.sprintf "dict[%s, %s]" k x)
     | _ -> None)
  | _ when List.exists (function Tups _ -> true | _ -> false) l && all (function Tups g -> Some g | Tup (g, _) -> Some g | _ -> None) ->
    let item = List.fold_left (fun v a -> match a with
        | Tups g -> union v (place (Elem g)).v
        | Tup (g, n) -> List.fold_left (fun v i -> union v (place (Item (g, i))).v) v (List.init n Fun.id)
        | _ -> v) none l in
    Option.map (fun t -> "tuple[" ^ t ^ ", ...]") (text u (depth + 1) item)
  | Tup (_, n) :: _ when n > 0 && List.for_all (function Tup (_, m) -> m = n | _ -> false) l ->
    (* (the items of each place together: (0, 0) and (0.5, 1.5) are tuple[int | float, int | float]) *)
    let joined i = text u (depth + 1) (List.fold_left (fun v a -> match a with Tup (g, _) -> union v (place (Item (g, i))).v | _ -> v) none l) in
    let parts = List.init n (fun i -> match same (List.map (function Tup (g, _) -> text u (depth + 1) (place (Item (g, i))).v | _ -> None) l) with
        | None when Types.numbers_kept -> joined i
        | t -> t) in
    if List.for_all (fun x -> x <> None) parts then Some ("tuple[" ^ String.concat ", " (List.filter_map Fun.id parts) ^ "]") else None
  | _ -> None

let signatures : (int, bool) Hashtbl.t = Hashtbl.create 16
let () = signed := (fun g ->
    match Hashtbl.find_opt signatures g with
    | Some known -> known
    | None ->
      (* (while it is asked: a function that is given functions of its own group) *)
      Hashtbl.replace signatures g true;
      let known = match Hashtbl.find_opt members g with
        | Some (id :: _) -> members_text (fn_of id).u 0 [ Fn id ] <> None && List.for_all (fun u -> members_text u 0 [ Fn id ] <> None) (Hashtbl.find_all held_in g)
        | _ -> false in
      Hashtbl.replace signatures g known;
      known)
let () = forget_signatures := (fun () -> Hashtbl.reset signatures)

(* The first statement of an __init__ that sets each field of self, where the hint of a field goes *)
let field_sites (k : cls) : (string * A.stmt) list =
  if k.tuple_of <> None then (if k.opaque then [] else List.filter_map (fun (x : A.stmt) -> match x.s with A.AnnAssign ({ desc = A.Name f; _ }, _, _, _) -> Some (f, x) | _ -> None) k.cdef.cbody) else
  let found = ref [] in
  List.iter (fun m ->
      let f = fn_of m in
      match f.body with
      | Def d when f.kind = Plain ->
        let self = self_name f in
        let rec go (b : A.stmt list) = List.iter (fun (x : A.stmt) -> match x.s with
            | A.Assign ([ { desc = A.Attribute ({ desc = A.Name n; _ }, a); _ } ], _) when n = self && not (List.mem_assoc a !found) -> found := (a, x) :: !found
            | A.FunctionDef _ | A.ClassDef _ -> ()
            | _ -> List.iter go (W.blocks x)) b in
        go d.body
      | _ -> ()) (Hashtbl.find_all k.methods "__init__");
  List.rev !found


(* The function at a def's place in a module, by the module's path *)
let fn_at_place : (string * (int * int), int) Hashtbl.t = Hashtbl.create 64
let full_at_place : (string * (int * int), int) Hashtbl.t = Hashtbl.create 64   (* ... in the sets with contexts *)

(* The sets of the program [units], for the loads that follow *)
let solved_units : unit_in list ref = ref []

let solve_once (units : unit_in list) =
  let stop what = open_ := true; why_open := Some what; plain_state := None; full_state := None; st := None; false in
  if not !solved && not !open_ && not (off ()) && units <> [] && not (names_computed units)
     && (match solve units with () -> true | exception Unreached.Open what -> stop what) then begin
    solved_units := units;
    st := !plain_state;
    find_groups ();
    let fill table s =
      Hashtbl.reset table;
      for id = 0 to s.nfns - 1 do
        let f = s.fns.(id) in
        if f.orig = id then Hashtbl.replace table (f.u.path, Anys.at f.loc) id
      done in
    fill fn_at_place (s ());
    Option.iter (fill full_at_place) !full_state;
    solved := true
  end

(* Whether nothing reached the function at [loc] of the module at [path] *)
let never_reached path loc =
  !solved && List.for_all (fun (st, table) -> match st with
      | Some s -> (match Hashtbl.find_opt table (path, Anys.at loc) with
          | Some id -> let f = s.fns.(id) in not (f.reached || f.opened || f.as_value)
          | None -> false)
      | None -> false) [ (!plain_state, fn_at_place); (!full_state, full_at_place) ]

(* Of a program that is not solved: the standard modules that an object of the program may come to, by what the program's text says. One that no
   module of the program imports, nor one that shares with it, is given none; so is argparse where all that the program gives it is constants,
   built-ins and classes of its own *)
let loaded : unit_in list Lazy.t ref = ref (lazy [])
let come_to : (unit_in list * (string, unit) Hashtbl.t) option ref = ref None
let plain_parser (units : unit_in list) =
  match List.find_opt (fun u -> u.std && u.py = "argparse") units with
  | None -> true
  | Some parser_ ->
    let methods = Hashtbl.create 64 and classes = Hashtbl.create 32 in
    List.iter (fun (x : A.stmt) -> match x.s with
        | A.ClassDef c -> Hashtbl.replace classes c.cname (); List.iter (fun (x : A.stmt) -> match x.s with A.FunctionDef d when not (String.starts_with ~prefix:"_" d.fname) -> Hashtbl.replace methods d.fname () | _ -> ()) c.cbody
        | _ -> ()) parser_.ast.body;
    let last n = match String.rindex_opt n '.' with Some i -> String.sub n (i + 1) (String.length n - i - 1) | None -> n in
    List.for_all (fun u -> u.std || not (gives_namespace u.ast) && begin
        let named (e : A.expr) = match e.desc with
          | A.Name n -> (match List.assoc_opt n u.imports with Some ("argparse", x) -> Some x | _ -> if String.starts_with ~prefix:"argparse." n then Some (last n) else None)
          | A.Attribute ({ desc = A.Name "argparse"; _ }, x) -> Some x
          | _ -> None in
        let tops = binds u.ast.body in
        let rec plain (e : A.expr) = match e.desc with
          | A.Constant _ -> true
          | A.Name n -> n = "__doc__" || n = "__name__" || (Hashtbl.mem (Lazy.force builtin_names) n && not (Hashtbl.mem tops n)) || named e <> None
          | A.JoinedStr _ | A.FormattedValue _ -> true
          | A.Tuple _ | A.List _ | A.Set _ | A.Dict _ | A.BinOp _ | A.UnaryOp _ -> List.for_all plain (W.children e)
          | _ -> named e <> None in
        let ok = ref true in
        exprs_in (fun e -> match e.desc with
            | A.Call (f, args, kws) when (match f.desc with A.Attribute (_, n) -> Hashtbl.mem methods n && not (Hashtbl.mem str_methods n) | _ -> named f <> None) ->
              if not (List.for_all plain args && List.for_all (fun (k : A.keyword) -> k.arg <> None && plain k.value) kws) then begin
                  if Sys.getenv_opt "SNAKEHEAD_FLOW_WHY" <> None then prerr_endline (Printf.sprintf "flow: argparse may be given an object: %s:%d" (Filename.basename u.path) e.loc.line);
                  ok := false end
            | _ -> ()) u.ast.body;
        every_stmt (fun x -> match x.s with A.ClassDef c when List.exists (fun b -> named b <> None) c.bases -> ok := false | _ -> ()) u.ast.body;
        !ok end) units
let may_come m =
  let units = Lazy.force !loaded in
  let table = match !come_to with
    | Some (us, t) when us == units -> t
    | _ ->
      let t = Hashtbl.create 16 in
      let uses = Hashtbl.create 16 in
      List.iter (fun u -> if u.std then Hashtbl.replace uses u.py (uses_once u)) units;
      let feeders = feeders units uses in
      let by_program n = List.exists (fun u -> not u.std && List.mem n u.deps) units in
      let plain = lazy (plain_parser units) in
      let given n = by_program n && not (n = "argparse" && Lazy.force plain) in
      List.iter (fun u -> if u.std && List.exists given (Option.value (Hashtbl.find_opt feeders u.py) ~default:[ u.py ]) then Hashtbl.replace t u.cname ()) units;
      come_to := Some (units, t); t in
  units = [] || Hashtbl.mem table m

(* Whether a dynamic operation of the module [origin] (its C++ name; "" of the program) may be given an object of the class [name] of the module at
   [path] (Anys.reaches). [computed]: getattr() or setattr() of a name that is computed *)
let reach_known : (state * (string, (int, unit) Hashtbl.t option) Hashtbl.t) option ref = ref None
let may_reach ~origin ~(computed : [ `Reads | `Stores ] option) path name =
  match !full_state with
  | Some s when !solved ->
    let was = !st in
    st := Some s;
    Fun.protect ~finally:(fun () -> st := was) @@ fun () ->
    let all = List.init s.ncls (fun i -> s.classes.(i)) in
    let named = List.filter (fun k -> k.cu.path = path && k.cdef.cname = name) all in
    let rec below seen (k : cls) = List.exists (fun (n : cls) -> n.cid = k.cid || List.mem n.cid k.mro) named
                                   || List.exists (fun b -> not (List.mem b seen) && below (b :: seen) (cls_of b)) k.bases in
    (* (a class that the compiler has made a copy of, by another name: whichever of the program's) *)
    let some p = if named = [] then List.exists p all else List.exists (fun k -> p k && below [ k.cid ] k) all in
    let anywhere (k : cls) = k.opaque || (k.outside || k.action) || k.enum || in_any k.cid in
    if origin = "" || computed <> None && origin = "_dyn_builtins" then
      (* (a dict of the attributes reads and stores each) *)
      some (fun k -> Hashtbl.mem s.any_dict k.cid || match computed with
          | Some `Stores -> Hashtbl.mem s.stars k.cid || Hashtbl.mem s.stars (-1) && anywhere k
          | _ -> Hashtbl.mem s.named_reads k.cid || (s.any_reads <> [] || List.exists (fun (only, _) -> is_only k.cid only) s.only_reads) && anywhere k)
    else begin
      let table = match !reach_known with Some (t, table) when t == s -> table | _ -> let t = Hashtbl.create 8 in reach_known := Some (s, t); t in
      let py = match Hashtbl.find_opt s.by_cname origin with Some u -> u.py | None -> origin in
      let found = match Hashtbl.find_opt table py with Some f -> f | None -> let f = reach_of py in Hashtbl.replace table py f; f in
      (* (what it reads so of an object that it fills, it compares and copies: no method of it is called) *)
      if computed <> None && py = "argparse" then
        some (fun k -> List.exists (fun m -> m = "argparse" || m = "*") k.above_std
                       || computed = Some `Stores && (Hashtbl.mem s.filled k.cid || Hashtbl.mem s.filled (-1) && anywhere k))
      else match found with
        (* (what is copied has not left by that) *)
        | None when origin = deep_copied ->
          let found = Option.get (reach_of ~through:true py) in
          some (fun k -> anywhere k || Hashtbl.mem found k.cid)
        | None -> some anywhere
        | Some found -> some (fun k -> Hashtbl.mem found k.cid)
    end
  | _ -> origin = "" || may_come (if origin = deep_copied then "copy" else origin)
(* Whether the names by which the code of [origin] stores into the objects of that class are known as those that the program computes are
   (Dynamic.stores_so, holds_only): the program's own, and argparse's into an object that it fills *)
let names_known ~origin path name = origin = "" || match !full_state with
  | Some s when !solved ->
    (match Hashtbl.find_opt s.by_cname origin with Some u -> u.py = "argparse" | None -> false)
    && not (List.exists (fun (k : cls) -> k.cu.path = path && k.cdef.cname = name && k.above_std <> []) (List.init s.ncls (fun i -> s.classes.(i))))
  | _ -> false
let () = Anys.held_as_any := (fun path name -> match !full_state with
    (* (only what is called makes an object, and `type(x).__name__` asks for no class) *)
    | Some s when !solved && not (s.any_types && s.any_called) -> false
    | Some s when !solved ->
      let was = !st in
      st := Some s;
      Fun.protect ~finally:(fun () -> st := was) (fun () ->
          let all = List.init s.ncls (fun i -> s.classes.(i)) in
          let held = List.filter (fun (k : cls) -> k.opaque || (k.outside || k.action) || k.enum || in_any k.cid) all in
          let is_it (k : cls) = k.cu.path = path && k.cdef.cname = name in
          (* (the __init__ of a class above runs for one of its below) *)
          if not (List.exists is_it all) then held <> []
          else List.exists (fun (k : cls) -> is_it k || List.exists (fun b -> is_it s.classes.(b)) (k.mro @ k.bases)) held)
    | _ -> true)
let () = Anys.reaches := may_reach

(* (Anys.stored_so, Dynamic.stores_so) *)
let starred_so (s : state) c n = match Hashtbl.find_opt s.stars c with Some ps -> begins_so n ps | None -> false
(* ... to an object of a class for which [p] is true; what may be anything is an object of those that are in such a place *)
let star_reaches (s : state) n p =
  let free c = let k = s.classes.(c) in k.opaque || (k.outside || k.action) || k.enum || k.any_makes || Hashtbl.mem s.left c || Hashtbl.mem s.mixed c || Hashtbl.mem s.strange c in
  Hashtbl.fold (fun c _ any -> any || starred_so s c n && (if c >= 0 then p c else List.exists (fun d -> free d && p d) (List.init s.ncls Fun.id))) s.stars false
let () =
  (* (io's objects come from open() too, and those of a module of the compiler's own from what it makes of the program's code) *)
  Anys.std_objects := (fun m -> match !full_state with
      | Some s when !solved ->
        (match Hashtbl.find_opt s.by_cname m with
         | Some u -> u.py = "io" || unseen_calls u || List.exists (Hashtbl.mem s.outs) (Option.value (Hashtbl.find_opt s.feeders u.py) ~default:[ u.py ])
         | None -> true)
      | _ -> true);
  Anys.std_raised := (fun () -> match !full_state with Some s when !solved -> s.catches | _ -> true);
  Anys.stored_so := (fun ~origin n -> match !full_state with
      | Some s when !solved ->
        if origin = "" || origin = "_dyn_vars" then Hashtbl.fold (fun c _ any -> any || starred_so s c n) s.stars false
        else begin
          (* (an object of the module's own, that the program has where it may be anything; or one of the program's that came to the module) *)
          let py = match Hashtbl.find_opt s.by_cname origin with Some u -> u.py | None -> origin in
          let was = !st in
          st := Some s;
          Fun.protect ~finally:(fun () -> st := was) (fun () ->
              (* (a result of argparse holds the names of the arguments) *)
              let holds n = match Hashtbl.find_opt s.places (Parsed n) with Some p -> not (empty p.v) | None -> false in
              py = "argparse" && (holds "*" || holds n)
              || List.exists (Hashtbl.mem s.outs) (Option.value (Hashtbl.find_opt s.feeders py) ~default:[ py ])
              || (match reach_of py with Some found -> Hashtbl.length found > 0 | None -> true))
        end
      | _ -> true);
  Dynamic.stores_so := (fun ?cname n -> match !full_state with
      | Some s when !solved ->
        (match cname with
         | None -> Hashtbl.fold (fun c _ any -> any || starred_so s c n) s.stars false
         | Some name ->
           (* (an object of the class, of one below it or above) *)
           let named (k : cls) = Syntax.Nested.own_name k.cdef.cname = name || short k.cdef.cname = name in
           (* (a class that the solver has not seen: a standard module's; not stdlib/_dyn_vars.py's, whose objects are dicts, which take no attribute) *)
           if name <> "ObjectDict" && starred_so s (-1) n && not (Array.exists named (Array.sub s.classes 0 s.ncls)) then true
           else star_reaches s n (fun c ->
               let k = s.classes.(c) in
               let own = Syntax.Nested.own_name k.cdef.cname in
               Dynamic.derives own name || Dynamic.derives name own || List.exists (fun b -> named s.classes.(b)) k.mro
               || Array.exists (fun (d : cls) -> named d && List.mem c d.mro) (Array.sub s.classes 0 s.ncls)))
      | _ -> true)

(* The places of the expressions of the functions that nothing reaches: what an expression there gives is read as whatever
   type is wanted, with the test that such a read has *)
let idle : (state * (string * A.loc, bool) Hashtbl.t) option ref = ref None
let never_runs s cname loc =
  let table = match !idle with
    | Some (t, table) when t == s -> table
    | _ ->
      let table = Hashtbl.create 256 in
      for id = 0 to s.nfns - 1 do
        let f = s.fns.(id) in
        match f.body with
        | Def d when not f.u.std ->
          exprs_in (fun (e : A.expr) ->
              let k = (f.u.cname, e.loc) in
              Hashtbl.replace table k ((not f.reached) && Option.value (Hashtbl.find_opt table k) ~default:true)) d.body
        | _ -> ()
      done;
      (* (and the sides of an `if` that no object comes to) *)
      if Hashtbl.fold (fun _ live any -> any || not live) s.sides false then
        for id = 0 to s.nfns - 1 do
          let f = s.fns.(id) in
          let rec block (b : A.stmt list) = match b with
            | [] -> ()
            | st :: rest when Hashtbl.find_opt s.sides (f.u.cname, st.sloc) = Some false ->
              ignore rest; exprs_in (fun (e : A.expr) -> Hashtbl.replace table (f.u.cname, e.loc) true) b
            | st :: rest -> (match st.s with A.FunctionDef _ | A.ClassDef _ -> () | _ -> List.iter block (W.blocks st)); block rest in
          match f.body with Def d when f.reached && not f.u.std -> block d.body | _ -> ()
        done;
      idle := Some (s, table);
      table in
  Option.value (Hashtbl.find_opt table (cname, loc)) ~default:false

(* Whether the field [x] of the class, as the program is solved, holds values of the type alone, what computed names store too: a number, a text and the
   like, an object of a class *)
let holds_only path name x (t : Hir.ty) =
  match !full_state with
  | Some s when !solved ->
    let rec ok (t : Hir.ty) a = match t, a with
      | TInt, Int | TFloat, Float | TBool, Bool | TStr, Str | TBytes, Bytes | TNone, None_ -> true
      | TOptional t, a -> a = None_ || ok t a
      | TUnion ts, a -> List.exists (fun t -> ok t a) ts
      | TClass c, Obj (k, _) -> List.exists (fun b -> let b = s.classes.(b) in b.top && b.cu.cname = c.cmod && b.cdef.cname = c.cname) s.classes.(k).mro
      | _ -> false in
    let ks = List.filter (fun (k : cls) -> k.cu.path = path && k.cdef.cname = name) (List.init s.ncls (fun i -> s.classes.(i))) in
    let fits v = match v with Of a -> S.for_all (ok t) a | Top -> false in
    ks <> [] && List.for_all (fun (k : cls) -> not k.opaque && k.top) ks
    && Hashtbl.fold (fun key (p : place) all -> all && match key with
        | Field (c, _, n) when n = x || (n <> "" && n.[0] = '*' && begins_so x [ String.sub n 1 (String.length n - 1) ]) ->
          let d = s.classes.(c) in
          not (List.exists (fun (k : cls) -> List.mem k.cid d.mro || List.mem c k.mro) ks) || fits p.v
        | Wild n when n = x || (n <> "" && n.[0] = '*' && begins_so x [ String.sub n 1 (String.length n - 1) ]) -> fits p.v
        | _ -> true) s.places true
  | _ -> false

(* Whether the expression at [loc] of the module [cname] gives values of the type [t] alone (Types.proved). [contents]: a list too,
   where all that any list there ever holds is of its items' type, and none has gone where that is not followed (Types.contents_proved) *)
let proves ~contents = (fun cname loc t ->
    !solved && (match !full_state with
        | None -> false
        | Some s ->
          match Hashtbl.find_opt s.values (cname, loc) with
          | None -> never_runs s cname loc
          | Some Top -> false
          | Some (Of x) ->
            let is_a (c : Hir.cls) = function
              | Obj (k, _) -> List.exists (fun b -> let b = s.classes.(b) in b.top && b.cu.cname = c.cmod && b.cdef.cname = c.cname) s.classes.(k).mro
              | _ -> false in
            let rec of_type t a = match t with
              | Hir.TInt -> a = Int | TFloat -> a = Float | TBool -> a = Bool | TStr -> a = Str | TBytes -> a = Bytes | TByteArray -> a = Barr
              | TArray TFloat -> a = Arr true | TArray TInt -> a = Arr false
              | TNone -> a = None_
              | TTuple ts when List.for_all Types.num_union ts -> (match a with
                  | Tup (g, n) -> n = List.length ts && List.for_all (fun i -> match Hashtbl.find_opt s.places (Item (g, i)) with
                      | Some { v = Of x; _ } -> S.for_all (fun a -> a = Int || a = Float) x | _ -> false) (List.init n Fun.id)
                  | _ -> false)
              | TUnion ts -> List.exists (fun t -> of_type t a) ts
              | TClass c -> is_a c a | TOptional (TClass c) -> a = None_ || is_a c a
              | TTuple ts when Types.plain_tuple t && not !Types.identity_asked ->
                (* (a tuple in a list that an Any holds: each read of it there makes one anew, which nothing asks of) *)
                (match a with
                  | Tup (g, n) -> n = List.length ts && List.for_all Fun.id (List.mapi (fun i t -> match Hashtbl.find_opt s.places (Item (g, i)) with
                      | Some { v = Of x; _ } -> S.for_all (of_type t) x | _ -> false) ts) && (Types.tuples_made := true; true)
                  | _ -> false)
              | TOptional t when contents || Types.plain_tuple t -> a = None_ || of_type t a
              | TList e when contents -> (match a with
                  | Lst g ->
                    (* (the sets are merged by the places of the source: project; a value may still name a copy's) *)
                    let g = Option.value (Hashtbl.find_opt s.site_orig g) ~default:g in
                    not (Hashtbl.mem s.leaky (Sites g))
                    && (match Hashtbl.find_opt s.places (Elem g) with
                        | None -> true
                        | Some { v = Top; _ } -> false
                        | Some { v = Of x; _ } -> S.for_all (of_type e) x)
                  | _ -> false)
              | (TDict _ | TSet _ | TFrozenSet _) when contents ->
                let holds place t = match Hashtbl.find_opt s.places place with
                  | None -> true
                  | Some { v = Top; _ } -> false
                  | Some { v = Of x; _ } -> S.for_all (of_type t) x in
                let whole g = Option.value (Hashtbl.find_opt s.site_orig g) ~default:g in
                let seen g = made_as g = None && not (Hashtbl.mem s.leaky (Sites g)) && not (Hashtbl.mem s.spread g) in
                (match a with
                  | Dct g -> let g = whole g in seen g && (match t with TDict (k, v) -> holds (Dkey g) k && holds (Elem g) v | _ -> false)
                  | St g -> let g = whole g in seen g && (match t with TSet e | TFrozenSet e -> holds (Elem g) e | _ -> false)
                  | _ -> false)
              | _ -> false in
            not (S.is_empty x) && S.for_all (of_type t) x))

(* (an object of a class that is in no place that holds anything, and has gone nowhere, is not what may be anything) *)
let () = Types.stored_to_by_names := (fun cname loc attr ->
    match if !solved then !full_state else None with
    | None -> true
    | Some s ->
      Hashtbl.fold (fun c _ any -> any || starred_so s c attr) s.stars false
      && (match Hashtbl.find_opt s.values (cname, loc) with
          | Some (Of x) -> S.exists (function Cls _ -> true | _ -> false) x || star_reaches s attr (fun c -> S.exists (function Obj (d, _) -> c = d | _ -> false) x)
          | Some Top ->
            star_reaches s attr (fun c -> Hashtbl.mem s.left c || Hashtbl.mem s.mixed c || Hashtbl.mem s.strange c || s.classes.(c).any_makes || s.classes.(c).opaque)
          | None -> true))

let () = Types.other_keys := (fun cname loc ->
    match if !solved then !full_state else None with
    | None -> false
    | Some s -> match Hashtbl.find_opt s.values (cname, loc) with
      | Some (Of x) -> S.exists (function
          | Dct g -> (match Hashtbl.find_opt s.places (Dkey (Option.value (Hashtbl.find_opt s.site_orig g) ~default:g)) with
              | Some { v = Of k; _ } -> S.exists (fun a -> a <> Str) k
              | _ -> false)
          | _ -> false) x
      | _ -> false)

let () = Types.holds_tuple := (fun cname loc ->
    match if !solved then !full_state else None with
    | None -> true
    | Some s -> match Hashtbl.find_opt s.values (cname, loc) with
      | Some (Of x) -> S.exists (function Tup _ | Tups _ -> true | _ -> false) x
      | Some Top | None -> true)

let () = if convert then begin
    Types.proved := proves ~contents:false;
    Types.contents_proved := proves ~contents:true
  end

let () = if convert then
    Types.only_none := (fun m n -> !solved && (match !st with
        | Some s ->
          (match Hashtbl.find_opt s.places (Glob (m, n)) with Some { v = Of x; _ } -> S.equal x (S.singleton None_) | _ -> false)
          && (match Hashtbl.find_opt s.places (Foreign (m, n)) with Some p -> empty p.v | None -> true)
        | None -> false))

let () = if convert then begin
    Types.target_objects := (fun cname loc -> match if !solved then !full_state else None with
      | None -> None
      | Some s -> (match if Hashtbl.mem s.targets (cname, loc) then Hashtbl.find_opt s.values (cname, loc) else None with
          | Some (Of x) ->
            let named = List.filter_map (function
                | Obj (c, _) -> let k = s.classes.(c) in if k.top && not (k.opaque || k.enum || (k.outside || k.action)) then Some (k.cu.cname, k.cdef.cname) else None
                | _ -> None) (S.elements (S.remove None_ x)) in
            if named = [] || List.length named < S.cardinal (S.remove None_ x) then None else Some (List.sort_uniq compare named, S.mem None_ x)
          | _ -> None))
  end

let () = if convert then Types.never_comes := (fun cname loc -> !solved && (match !full_state with
    | Some s -> not (Hashtbl.mem s.values (cname, loc)) && never_runs s cname loc
    | None -> false))
let () = if convert then Types.proved_why := (fun cname loc -> match !full_state with
    | None -> "not solved"
    | Some s -> match Hashtbl.find_opt s.values (cname, loc) with
      | None -> "nothing at that place" | Some Top -> "anything"
      | Some (Of x) -> String.concat ", " (List.sort_uniq compare (List.map (function Obj (c, _) -> s.classes.(c).cdef.cname | a -> (match a with Int -> "int" | Float -> "float" | Str -> "str" | None_ -> "None" | Bool -> "bool" | Bytes -> "bytes" | Lst _ -> "list" | Dct _ -> "dict" | Tup _ | Tups _ -> "tuple" | _ -> "another")) (S.elements x))))

(* What the expression at [loc] of the module [cname] gives, as the names of its types, where none of it can be a value
   of the type [t]: such an expression raises where a [t] is needed, whenever it is evaluated (Hint_conflicts). None where
   something of it may fit, or is not known to be no [t]: a class that is not followed, an Enum's member (of an int, a str),
   a target that is not looked at here (a union by each member, a fixed width and a Protocol not at all). *)
let misfits cname (loc : A.loc) (t : Hir.ty) : string list option =
  match if !solved then !full_state else None with
  | None -> None
  | Some s ->
    let plain = function Int | Float | Bool | Str | Bytes | None_ -> true | _ -> false in
    let no_value k = let k = s.classes.(k) in List.for_all (fun b -> let b = s.classes.(b) in not (b.opaque || b.outside || b.action || b.enum)) (if k.mro = [] then [ k.cid ] else k.mro) in
    (* whether an [a] is surely no [t] *)
    let rec never (t : Hir.ty) a =
      let but fits = not (fits a) && (match a with Obj (k, _) -> no_value k | Std _ -> false | _ -> true) in
      match t with
      | TInt -> but (fun a -> a = Int || a = Bool)
      | TFloat -> but (fun a -> a = Int || a = Float || a = Bool)
      | TStr -> but (fun a -> a = Str)
      | TBool -> but (fun a -> a = Bool)
      | TBytes -> but (fun a -> a = Bytes)
      | TNone -> but (fun a -> a = None_)
      | TOptional t -> a <> None_ && never t a
      | TUnion ts -> List.for_all (fun t -> never t a) ts
      | TList _ | TDict _ | TSet _ | TTuple _ | TTupleOf _ -> plain a
      | TClass c when c.ckind = CKPlain && c.chost = None && c.tparams = [] && c.targs = [] && not c.cbuiltin ->
        let is_c (k : cls) = k.top && k.cu.cname = c.cmod && k.cdef.cname = c.cname in
        let known = ref false in
        for i = 0 to s.ncls - 1 do if is_c s.classes.(i) then known := not s.classes.(i).enum done;
        !known && (plain a || (match a with Obj (k, _) -> no_value k && not (List.exists (fun b -> is_c s.classes.(b)) s.classes.(k).mro) | _ -> false))
      | _ -> false in
    match Hashtbl.find_opt s.values (cname, loc) with
    | Some (Of x) when not (S.is_empty x) && S.for_all (never t) x ->
      let hints = !st in
      st := !full_state;
      let names = List.sort_uniq compare (List.map type_name (S.elements (if S.cardinal x > 1 then S.remove None_ x else x))) in   (* (None is let through: Wider_hints) *)
      st := hints;
      Some names
    | _ -> None

(* The classes that the objects of the expression at [loc] of the module [cname] are of, each by its module and its name:
   none where it may be anything else, or of a class that is not followed. *)
let objects cname (loc : A.loc) : (string * string) list =
  match if !solved then !full_state else None with
  | None -> []
  | Some s -> (match Hashtbl.find_opt s.values (cname, loc) with
      | Some (Of x) when S.for_all (function Obj (c, _) -> let k = s.classes.(c) in k.top && not (k.opaque || k.enum) | _ -> false) x ->
        List.sort_uniq compare (List.filter_map (function Obj (c, _) -> let k = s.classes.(c) in Some (k.cu.cname, k.cdef.cname) | _ -> None) (S.elements x))
      | _ -> [])

(* [f ()] with the sets that are found when each name in doubt (doubt_names) may be anything *)
let doubted f =
  let states = (!st, !plain_state, !full_state) and classes = Hashtbl.copy split_classes and fns = Hashtbl.copy split_fns in
  let put t was = Hashtbl.reset t; Hashtbl.iter (Hashtbl.replace t) was in
  Fun.protect ~finally:(fun () ->
      doubt := false;
      let a, b, c = states in
      st := a; plain_state := b; full_state := c;
      put split_classes classes; put split_fns fns) (fun () ->
      Hashtbl.reset split_classes; Hashtbl.reset split_fns; Hashtbl.reset split_passes; Hashtbl.reset passed;
      doubt := true;
      solve1 !solved_units;
      full_state := !st;
      f ())

(* Whether something may be stored under the name [n] over a method of the class at the top of the module [cname]: in an object of
   it, of a class above or below it, in one of those classes, or in what may be any object (`o.m = f`, `m = str` in a class body) *)
let stored_over (cname, name) n =
  match if !solved then !full_state else None with
  | None -> true
  | Some s ->
    let holds k = match Hashtbl.find_opt s.places k with Some p -> not (empty p.v) | None -> false in
    let is_c c = let k = s.classes.(c) in k.top && k.cu.cname = cname && k.cdef.cname = name in
    let related c = List.exists is_c (c :: s.classes.(c).mro)
                    || (let found = ref false in
                        for i = 0 to s.ncls - 1 do if is_c i && List.mem c s.classes.(i).mro then found := true done;
                        !found) in
    holds (Wild n) || star_reaches s n related || List.exists (function (Field (c, _, _) | Cattr (c, _)) as k -> holds k && related c | _ -> false) (Hashtbl.find_all s.named n)

let () = if convert then
    Types.lists_own := (fun cname c n -> !solved && (match !full_state with
        | None -> false
        | Some s ->
          let is_it (k : cls) = k.top && k.cu.cname = cname && k.cdef.cname = c in
          let ks = List.init s.ncls (fun i -> s.classes.(i)) in
          (* (one that is not followed has none above it in its mro) *)
          let rec line (k : cls) = k :: List.concat_map (fun b -> line s.classes.(b)) k.bases in
          List.exists (fun k -> is_it k && k.below_list) ks
          && not (Hashtbl.mem s.by_name n) && not (stored_over (cname, c) n)
          && List.for_all (fun (k : cls) -> let ks = line k in
                            not (List.exists is_it ks) || k.below_list && not k.opaque && not (List.exists (fun (b : cls) -> Hashtbl.mem b.binds n) ks)) ks))

(* The hint for a function's parameter, local or result, and for a module's variable; none where the sets do not
   give one type, or the function is one that the solver does not follow *)
let fn_ok (f : fn) =
  f.reached && not f.ext && not f.u.std && not f.is_async && not f.opened && (match f.cls with Some c -> not (cls_of c).opaque | None -> true)

(* The methods that stand for one that nothing reaches: those of its name in the classes below. It is typed as they are,
   or the inference makes anything of it, and then of them (an override agrees with what it overrides). While no name of
   the program is an Any it is not looked at, and needs no type, but where they give several *)
let overrides id =
  let s = s () in
  let f = s.fns.(id) in
  match f.cls with
  | Some c when not f.reached && f.kind = Plain && not f.is_async && not (cls_of c).opaque && not f.u.std && f.name <> "__init__" ->
    let below = List.filter (fun d -> d <> c && List.mem c (cls_of d).mro) (List.init s.ncls Fun.id) in
    let ms = List.concat_map (fun d -> Hashtbl.find_all (cls_of d).methods f.name) below in
    let ms = List.sort_uniq compare (List.filter (fun m -> s.fns.(m).reached) ms) in
    if ms <> [] && List.for_all (fun m -> fn_ok s.fns.(m) && s.fns.(m).kind = Plain && not s.fns.(m).gen) ms
       && (Hashtbl.length Anys.names > 0 || List.exists (fun m -> not (same (slot_set m (-1)) (slot_set (List.hd ms) (-1)))) ms) then ms else []
  | _ -> []

(* What the result of a function is typed by: its set, or for a method that classes below or above have too, with the same parameters'
   sets and results of several types, those of all of them, as an override has the signature of what it overrides. (Objects of the
   program's classes alone: each its own, a narrower result is an override's to have. With other parameters each is a method of its
   own: Decl.loosely.) Of objects, what the methods of the classes below give is among it *)
let result_set id =
  let s = s () in
  let v = slot_set id (-1) in
  let f = s.fns.(id) in
  match f.cls with
  | Some c when f.kind = Plain && not f.gen && not (String.starts_with ~prefix:"__" f.name) ->
    let has d = Hashtbl.mem (cls_of d).methods f.name in
    (match List.rev (List.filter has (cls_of c).mro) with
     | [] -> v
     | top :: _ ->
       let family = List.filter (fun d -> has d && List.mem top (cls_of d).mro) (List.init s.ncls Fun.id) in
       let ms = List.filter (fun m -> s.fns.(m).reached) (List.concat_map (fun d -> Hashtbl.find_all (cls_of d).methods f.name) family) in
       let alike m = let g = s.fns.(m) in fn_ok g && g.kind = Plain && not g.gen && List.length (own_params m) = List.length (own_params id) in
       let given m i = same (slot_set m i) (slot_set id i) in
       if List.length ms < 2 || not (List.for_all alike ms)
          || not (List.for_all (fun m -> List.for_all (given m) (List.init (List.length (own_params id)) Fun.id)) ms) then v
       else
         let all = List.fold_left (fun acc m -> union acc (slot_set m (-1))) none ms in
         if same all v then v
         else if List.for_all (function Obj _ | None_ -> true | _ -> false) (atoms all) then
           (* (what those below give, a call through this one may: `return None` here, an object there) *)
           List.fold_left (fun v m -> match s.fns.(m).cls with Some d when d <> c && List.mem c (cls_of d).mro -> union v (slot_set m (-1)) | _ -> v) v ms
         else all)
  | _ -> v

(* A function that dynamic code calls unseen, or a field that it sets: the hints of its parameters, or the field's, that None comes to and that
   say nothing of it (Wider_hints) *)
let () =
  Anys.given_unseen := (fun path loc (f : A.funcdef) ->
      let id = if !solved && !st <> None then Hashtbl.find_opt fn_at_place (path, Anys.at loc) else None in
      let widen md i (x : A.arg) = match x.annotation with
        | Some h when not (Wider_hints.says_none h) && (match id with Some id -> may_hold_none (slot_set id i) | None -> !Wider_hints.level = All) ->
          Option.iter (fun h -> ignore (Wider_hints.add h)) (Wider_hints.of_hint md h)
        | _ -> () in
      match id, Hashtbl.find_opt Wider_hints.modules path with
      | Some id, _ -> List.iteri (widen (fn_of id).u.cname) (own_params id)
      | None, Some md -> List.iteri (widen md) (f.fargs.posonlyargs @ f.fargs.args @ f.fargs.kwonlyargs)
      | None, None -> ());
  Anys.set_unseen := (fun x ->
      let none md = match if !solved then !st else None with
        | None -> !Wider_hints.level = All
        | Some s ->
          let any = ref (may_hold_none (place (Wild x)).v) in
          for c = 0 to s.ncls - 1 do
            if s.classes.(c).cu.cname = md && List.mem_assoc x (field_sites s.classes.(c)) && may_hold_none (place (Field (c, 0, x))).v then any := true
          done;
          !any in
      Hashtbl.iter (fun (md, _, y) (h : Wider_hints.hint) ->
          if x = y && (Hashtbl.mem Types.dynamic_mods md || Hashtbl.mem Types.marked_mods md) && not (Wider_hints.says_none h.part) && none md then ignore (Wider_hints.add h))
        Types.field_hints)

let plain_hint_of (k : Anys.key) : string option =
  let s = s () in
  let gathers id n =   (* `*args`, `**kwargs`: a hint there is of one item *)
    let a = args_of s.fns.(id) in
    List.exists (fun (x : A.arg) -> x.name = n) (Option.to_list a.vararg @ Option.to_list a.kwarg) in
  match k with
  | Anys.Local (path, at, n) when (match Hashtbl.find_opt fn_at_place (path, at) with Some id -> gathers id n | None -> false) -> None
  | Anys.Local (path, at, n) -> (
    match Hashtbl.find_opt fn_at_place (path, at) with
    | Some id when fn_ok s.fns.(id) ->
      let f = s.fns.(id) in
      (match List.find_index (fun (x : A.arg) -> x.name = n) (own_params id) with
       | Some i ->
         let v = slot_set id i in
         text f.u 0 (if unfit_default id n && not (can_go id n) then union v (place (Default (f.orig, n))).v else v)
       | None -> if Hashtbl.mem f.locals n then text f.u 0 (place (Var (id, n))).v else None)
    | Some id when overrides id <> [] ->
      (match List.find_index (fun (x : A.arg) -> x.name = n) (own_params id) with
       | Some i -> text s.fns.(id).u 0 (List.fold_left (fun v m -> union v (slot_set m i)) none (overrides id))
       | None -> None)
    | _ -> None)
  | Anys.Result (path, at) -> (
    match Hashtbl.find_opt fn_at_place (path, at) with
    | Some id when fn_ok s.fns.(id) && not s.fns.(id).gen -> text ~bare_none:true s.fns.(id).u 0 (result_set id)
    | Some id when overrides id <> [] ->
      let f = s.fns.(id) in
      let abstract = match f.body with
        | Def d -> not (falls d.body) || List.exists (fun (d : A.expr) -> match d.desc with A.Name "abstractmethod" | A.Attribute (_, "abstractmethod") -> true | _ -> false) d.decorators
        | _ -> true in
      text ~bare_none:true f.u 0 (List.fold_left (fun v m -> union v (slot_set m (-1))) (if abstract then none else one None_) (overrides id))
    | _ -> None)
  | Anys.Global (path, n) -> (
    match Hashtbl.fold (fun _ (u : unit_in) acc -> if u.path = path then Some u else acc) s.units None with
    (* (one that is None and nothing else: in the turned order no other name is left to tell its type) *)
    | Some u when not u.std -> text ~bare_none:(!all_names && convert) u 0 (place (Glob (u.cname, n))).v
    | _ -> None)
  | Anys.Field _ | Anys.Display _ | Anys.Ends _ -> None

(* Anys.holders: what holds the containers that the expression at [l] of [file] may give, and those that hold these in turn (a list
   of lists is one of Anys where an inner one is) *)
let () = Anys.holders := (fun file (l : A.loc) ->
    match !st, Hashtbl.fold (fun _ (u : unit_in) acc -> if u.display = file then Some u else acc) (match !st with Some s -> s.units | None -> Hashtbl.create 1) None with
    | Some s, Some u when !solved ->
      let inside = Hashtbl.create 8 in
      let todo = Queue.create () in
      let note g = let g = whole_site g in if not (Hashtbl.mem inside g) then (Hashtbl.replace inside g (); Queue.add g todo) in
      let containers = function Top -> [] | Of x -> List.filter_map (function (Lst g | St g | Dct g | Tup (g, _) | Tups g | Meth ((Lst g | St g | Dct g), _)) -> Some (whole_site g) | _ -> None) (S.elements x) in
      Hashtbl.iter (fun (c, (at : A.loc)) v -> if c = u.cname && Anys.at at = Anys.at l then List.iter note (containers v)) s.values;
      (* (the places by what they hold) *)
      let held = Hashtbl.create 64 in
      if not (Queue.is_empty todo) then Hashtbl.iter (fun k p -> List.iter (fun g -> Hashtbl.add held g k) (containers p.v)) s.places;
      let found = ref [] in
      let path_of m = Hashtbl.fold (fun _ (u : unit_in) acc -> if u.cname = m && not u.std then Some u.path else acc) s.units None in
      while not (Queue.is_empty todo) do
        let g = Queue.pop todo in
        List.iter (function
            | Elem h | Dkey h | Item (h, _) -> note h
            | Var (id, n) | Default (id, n) -> let f = s.fns.(id) in if not f.u.std then found := Anys.Local (f.u.path, Anys.at f.loc, n) :: !found
            | Ret id -> let f = s.fns.(id) in if not f.u.std then found := Anys.Result (f.u.path, Anys.at f.loc) :: !found
            | Glob (m, n) -> Option.iter (fun p -> found := Anys.Global (p, n) :: !found) (path_of m)
            | Field (_, _, n) -> found := Anys.Field n :: !found
            | _ -> ()) (Hashtbl.find_all held g)
      done;
      Hashtbl.iter (fun (c, at, _, _) g -> if Hashtbl.mem inside (whole_site g) then
                       Hashtbl.iter (fun _ (u : unit_in) -> if u.cname = c && not u.std then found := Anys.Display (u.display, Anys.at (A.written_there at)) :: !found) s.units) s.sites;
      if !Dynamic.why && !found <> [] then
        prerr_endline (Printf.sprintf "flow: the container at %s:%d:%d is held by: %s" file l.line (l.col + 1) (String.concat ", " (List.map Anys.text (List.sort_uniq compare !found))));
      List.sort_uniq compare !found
    | _ -> [])

(* The hint of a name whose set is of one type only where the objects are kept apart (section 7): what comes out of one of
   the program's containers. None for a function used as a value, whose group has one signature *)
let apart_hint_of (k : Anys.key) : string option =
  match !full_state, !st with
  | Some s, Some plain when s != plain && !all_names && convert ->
    st := Some s; with_contexts := true;
    Fun.protect ~finally:(fun () -> st := Some plain; with_contexts := false) (fun () ->
        let found path at = match Hashtbl.find_opt full_at_place (path, at) with
          | Some id when (let f = s.fns.(id) in fn_ok f && f.reached && not f.as_value) -> Some id
          | _ -> None in
        match k with
        | Anys.Local (path, at, n) ->
          Option.bind (found path at) (fun id ->
              let f = s.fns.(id) in
              let a = args_of f in
              if List.exists (fun (x : A.arg) -> x.name = n) (Option.to_list a.vararg @ Option.to_list a.kwarg) || Hashtbl.mem s.places (Default (id, n))
                 || not (Hashtbl.mem f.locals n || List.exists (fun (x : A.arg) -> x.name = n) (own_params id)) then None
              else text f.u 0 (place (Var (id, n))).v)
        | Anys.Result (path, at) ->
          Option.bind (found path at) (fun id -> if s.fns.(id).gen then None else text ~bare_none:true s.fns.(id).u 0 (place (Ret id)).v)
        | _ -> None)
  | _ -> None

let hint_of k = match plain_hint_of k with None -> apart_hint_of k | t -> t

(* The hint of the field [x] of the class [c], where the class's __init__ sets it first: over the class and
   those below it. None where a class above sets it (the hint is there), or the name is a method's too *)
let field_hint c x : string option =
  let s = s () in
  let k = s.classes.(c) in
  let tuple = k.tuple_of <> None in
  let named b = not tuple && Hashtbl.mem (cls_of b).binds x in
  (* (`self.x = x` of an `x: T`: the field is a T, whatever this program's T's are) *)
  let of_parameter () = match List.assoc_opt x (field_sites k) with
    | Some { s = A.Assign (_, { desc = A.Name n; _ }); _ } ->
      List.exists (fun m -> List.exists (fun (p : A.arg) ->
          p.name = n && (match p.annotation with Some h -> W.exists_expr (fun e -> match e.desc with A.Name t -> type_parameter k.cu t | _ -> false) h | None -> false))
          (own_params m)) (Hashtbl.find_all k.methods "__init__")
    | _ -> false in
  if k.opaque || k.cu.std || not k.top || List.exists named k.mro || of_parameter ()
     || List.exists (fun b -> b <> c && List.mem_assoc x (field_sites (cls_of b))) k.mro then None
  else begin
    let v = ref (if tuple then none else (place (Wild x)).v) and lost = ref false in
    for d = 0 to s.ncls - 1 do
      if List.mem c s.classes.(d).mro then begin
        v := union !v (place (match field_at d x with Some k -> k | None -> Field (d, 0, x))).v;
        if s.classes.(d).opaque || named d then lost := true
      end
    done;
    (* (copy.deepcopy puts a dict of its own making into the field, which the VM does not turn into a typed one, and a list, of which a typed
       one is a copy that refuses a change) *)
    let copied () = !Anys.reaches ~origin:deep_copied ~computed:None k.cu.path k.cdef.cname in
    let rec put depth v = match v with
      | Top -> true
      | Of x -> depth > 3 || S.for_all (function
          | Dct _ | Lst _ -> false
          | St g | Tups g -> put (depth + 1) (place (Elem g)).v
          | Tup (g, n) -> List.for_all (fun i -> put (depth + 1) (place (Item (g, i))).v) (List.init n Fun.id)
          | _ -> true) x in
    if !lost || (s.deep_copies && not (put 0 !v) && copied ()) then None else text k.cu 0 !v
  end

let () = plain_hint := (fun k -> match hint_of k with Some t -> not (String.contains t '[') | None -> false)

(* Where an error of a try is about no name tried, the names of one kind go back together, these first: a function
   used as a value gives its type to what takes it, which no name tells *)
let rank (k : Anys.key) =
  match k with
  | Anys.Local (path, at, _) | Anys.Result (path, at) ->
    (match Hashtbl.find_opt fn_at_place (path, at) with
     | Some id when (fn_of id).as_value -> 0
     | _ -> (match k with Anys.Result _ -> 2 | _ -> 3))
  | Anys.Field _ -> 1
  | _ -> 3

(* (a field: of every class that has it) *)
let () = Bare_hints.no_type := (fun k -> !solved && (match k with
    | Anys.Field x ->
      let s = s () in
      let any = ref false in
      for c = 0 to s.ncls - 1 do if List.mem_assoc x (field_sites s.classes.(c)) && field_hint c x <> None then any := true done;
      not !any
    | k -> hint_of k = None))

(* Whether the name has a hint to try: an Any of the present inference for which the sets give one type *)
let candidate (k : Anys.key) =
  not (Hashtbl.mem rejected k)
  (* (the source has a hint for it, `list`, whose arguments alone are to be found: Bare_hints) *)
  && (match Hashtbl.find_opt Bare_hints.left_out k, k with
      | None, _ -> true
      | Some _, Anys.Field _ -> false
      | Some { kind = Anything; _ }, _ -> true
      | Some b, _ -> (match hint_of k with
          | Some t ->
            let kind, _ = List.find (fun (_, x) -> x = b.kind) Bare_hints.kinds in
            String.starts_with ~prefix:(kind ^ if b.str_keys then "[str," else "[") t && (b.optional || not (String.ends_with ~suffix:"| None" t))
          | None -> false))
  (* (not of a module whose every name is an Any, whatever its tree says) *)
  && (match k with
      | Anys.Local (path, _, _) | Anys.Result (path, _) | Anys.Global (path, _) -> not (Hashtbl.mem Anys.whole path)
      | Anys.Field _ | Anys.Display _ | Anys.Ends _ -> Hashtbl.fold (fun path () ok -> ok && Stdmods.in_dir path) Anys.whole true)
  && match k with
  (* (a field that the program reads or sets by its name as a str is the runtime's to find, as an Any) *)
  | Anys.Field x when Hashtbl.mem (s ()).by_name x || Hashtbl.mem (s ()).deleted x -> false
  | Anys.Field x ->
    let s = s () in
    let any = ref false in
    for c = 0 to s.ncls - 1 do if List.mem_assoc x (field_sites s.classes.(c)) && field_hint c x <> None then any := true done;
    !any
  | k -> hint_of k <> None

(* The hints that the name is given in the turned order, as the sets are now: a field's in each class that sets it *)
let texts_of (k : Anys.key) =
  let was = !all_names in
  all_names := true;
  Fun.protect ~finally:(fun () -> all_names := was) (fun () ->
      match k with
      | Anys.Field x ->
        let s = s () in
        List.filter_map (fun c -> if List.mem_assoc x (field_sites s.classes.(c)) then field_hint c x else None) (List.init s.ncls Fun.id)
      | k -> Option.to_list (hint_of k))

(* The parameters of the operators' methods, and of the __init__ of the program's classes that are no Anys and have no hint: tried with the
   others, so that the checker knows a class's fields where it meets an object of it before a call that makes one
   ("the type of C.x is not known yet here"). One that is not taken loses its hint, and is what it was. *)
let support : (Anys.key, unit) Hashtbl.t = Hashtbl.create 16
let () = reset_hook := (fun () -> Hashtbl.reset support)
let followed_operand fname = fname = "__call__" || List.mem fname (Lazy.force operator_methods) || List.mem fname item_methods || List.mem fname order_methods
let supporting () =
  let s = s () in
  let out = ref [] in
  for id = 0 to s.nfns - 1 do
    let f = s.fns.(id) in
    if (f.name = "__init__" || followed_operand f.name) && f.cls <> None && f.orig = id && fn_ok f then
      List.iter (fun (x : A.arg) ->
          let k = Anys.Local (f.u.path, Anys.at f.loc, x.name) in
          if x.annotation = None && not (Hashtbl.mem Anys.names k) && not (Hashtbl.mem rejected k) && not (Hashtbl.mem Anys.whole f.u.path) && hint_of k <> None then
            out := k :: !out) (own_params id)
  done;
  !out

(* The fields of the namedtuples that have a type: they are Anys by their class statement and not by an error, so they are tried with the others *)
let tuple_fields () =
  let s = s () in
  List.concat_map (fun c -> let k = s.classes.(c) in
                    if k.tuple_of = None || k.cu.std then []
                    else List.filter (fun k -> not (Hashtbl.mem Anys.names k) && candidate k) (List.map (fun (x, _) -> Anys.Field x) (field_sites k))) (List.init s.ncls Fun.id)
  |> List.sort_uniq compare

(* The hints of the names that are tried in this load, for the trees [units] as they are in it *)
let hints (units : unit_in list) : fn_hint list * var_hint list =
  if not !solved || (Hashtbl.length live = 0 && not !all_names) then ([], [])
  else begin
    let s = s () in
    let fns = ref [] and vars = ref [] in
    Hashtbl.reset Anys.unused_defaults;
    if !all_names then Hashtbl.reset live;
    let is_live k =
      if not !all_names then Hashtbl.mem live k
      else if Hashtbl.mem Anys.names k || Hashtbl.mem postponed k || not (candidate k) then false
      else (Hashtbl.replace live k (); true) in
    (* the first plain assignment of each name in a body, its nested functions and classes left out *)
    let firsts (body : A.stmt list) =
      let found = Hashtbl.create 8 in
      let rec go (b : A.stmt list) = List.iter (fun (x : A.stmt) -> match x.s with
          | A.Assign ([ { desc = A.Name n; _ } ], _) -> if not (Hashtbl.mem found n) then Hashtbl.replace found n x
          | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> if not (Hashtbl.mem found n) then Hashtbl.replace found n { x with s = A.Pass }   (* (it has a hint) *)
          | A.FunctionDef _ | A.ClassDef _ -> ()
          | _ -> List.iter go (W.blocks x)) b in
      go body;
      Hashtbl.fold (fun n (x : A.stmt) acc -> match x.s with A.Assign _ -> (n, x) :: acc | _ -> acc) found [] in
    List.iter (fun (u : unit_in) ->
        if not u.std then begin
          let var key n (x : A.stmt) = if is_live key then Option.iter (fun t -> vars := { vu = u.cname; vloc = x.sloc; target = n; hint = t } :: !vars) (hint_of key) in
          let rec walk (b : A.stmt list) = List.iter (fun (x : A.stmt) -> match x.s with
              | A.FunctionDef d ->
                let at = Anys.at x.sloc in
                let params = List.filter_map (fun (a : A.arg) ->
                    let key = Anys.Local (u.path, at, a.name) in
                    if a.annotation = None && is_live key then begin
                      (match Hashtbl.find_opt fn_at_place (u.path, at) with
                       | Some id when can_go id a.name -> Hashtbl.replace Anys.unused_defaults (u.cname, a.aloc) ()
                       | _ -> ());
                      Option.map (fun t -> (a.aloc, t)) (hint_of key)
                    end else None) (all_params d.fargs) in
                let ret = let key = Anys.Result (u.path, at) in
                  if d.returns = None && d.fname <> "__init__" && is_live key then hint_of key else None in
                if params <> [] || ret <> None then fns := { fu = u.cname; floc = x.sloc; params; ret } :: !fns;
                List.iter (fun (n, st) -> if not (List.exists (fun (a : A.arg) -> a.name = n) (all_params d.fargs)) then var (Anys.Local (u.path, at, n)) n st) (firsts d.body);
                walk d.body
              | A.ClassDef c -> walk c.cbody
              | _ -> List.iter walk (W.blocks x)) b in
          walk u.ast.body;
          List.iter (fun (n, st) -> var (Anys.Global (u.path, n)) n st) (firsts u.ast.body)
        end) units;
    (* the fields *)
    for c = 0 to s.ncls - 1 do
      let k = s.classes.(c) in
      List.iter (fun (x, (st : A.stmt)) ->
          (* (a namedtuple's is in its class statement: tuple_type) *)
          if is_live (Anys.Field x) && k.tuple_of = None then
            Option.iter (fun t -> vars := { vu = k.cu.cname; vloc = st.sloc; target = "self." ^ x; hint = t } :: !vars) (field_hint c x))
        (if k.opaque || k.cu.std then [] else field_sites k)
    done;
    List.iter (fun (u : unit_in) ->
        List.iter (fun from ->
            let name = Anys.type_name from in
            let names t = Anys.names_word name t in
            if List.exists (fun (h : fn_hint) -> h.fu = u.cname && (List.exists (fun (_, t) -> names t) h.params || Option.fold ~none:false ~some:names h.ret)) !fns
            || List.exists (fun (h : var_hint) -> h.vu = u.cname && names h.hint) !vars then Anys.ask_import u.path from)
          (List.sort_uniq compare (Hashtbl.find_all foreign u.path))) units;
    (!fns, !vars)
  end

(* The type of the field [x] of the namedtuple whose statement is at [loc] of the module at [path], for the class that stands for it (Dynamic.named_tuples) *)
let () = Dynamic.field_type := (fun path loc x ->
    if not !solved || Hashtbl.mem Anys.whole path then None
    else begin
      let s = s () in
      let k = Anys.Field x in
      let live = if !all_names then not (Hashtbl.mem Anys.names k || Hashtbl.mem postponed k) && candidate k else Hashtbl.mem live k in
      if not live then None
      else match List.find_opt (fun c -> let k = s.classes.(c) in k.tuple_of <> None && k.cu.path = path && k.cloc = loc) (List.init s.ncls Fun.id) with
        (* (a class of another module has no name there) *)
        | Some c -> (match field_hint c x with Some t when not (Hashtbl.fold (fun _ from any -> any || Anys.names_word (Anys.type_name from) t) foreign false) -> Some t | _ -> None)
        | None -> None
    end)

(* Whether the solver has hints enough for the turned order: with few of them it ends as the present one, whose loads come on top
   (Front.load_program; docs/design/flow-types.md, 11) *)
let worth () =
  let s = s () in
  let all = ref 0 and hinted = ref 0 in
  let count k = incr all; if hint_of k <> None then incr hinted in
  for id = 0 to s.nfns - 1 do
    let f = s.fns.(id) in
    match f.body with
    | Def d when f.reached && not f.u.std && f.orig = id && Hashtbl.mem fn_at_place (f.u.path, Anys.at f.loc) ->
      let at = Anys.at f.loc in
      let own = own_params id in
      let written n = List.exists (fun (x : A.arg) -> x.name = n && (x.annotation <> None || not (List.memq x own))) (all_params d.fargs) in
      Hashtbl.iter (fun n () -> if not (written n) then count (Anys.Local (f.u.path, at, n))) f.locals;
      if d.returns = None && f.name <> "__init__" then count (Anys.Result (f.u.path, at))
    | _ -> ()
  done;
  Hashtbl.iter (fun k _ -> match k with
      | Glob (m, n) -> (match Hashtbl.find_opt s.by_cname m with
          | Some u when not u.std && (match (place k).v with
              | Of x -> not (S.exists (function Fn _ | Cls _ -> true | _ -> false) x
                             || not (S.is_empty x) && S.for_all (function Std _ -> true | _ -> false) x)   (* (a library's object, which the solver knows all the same) *)
              | Top -> true) -> count (Anys.Global (u.path, n))
          | _ -> ())
      | _ -> ()) (Hashtbl.copy s.places);
  let share = if !all = 0 then 100 else 100 * !hinted / !all in
  share >= 30 && (share >= 50 || !hinted >= 10)

let () = Anys.flow_untyped := (fun k -> !solved && hint_of k = None)
let () = Anys.flow_operand := (fun k fname ->
    !solved && followed_operand fname
    && (if !all_names then not (Hashtbl.mem Anys.names k || Hashtbl.mem postponed k) && candidate k else Hashtbl.mem live k))

(* The names among [tried] that the checked program [p] only ever makes Anys of: a parameter or a local, a field,
   the result of a function, each use of which is boxed. That costs more than the Any it was, so they are Anys
   again (Front.load_program). *)
let only_boxed (p : Hir.program) (tried : Anys.key list) : Anys.key list =
  let s = s () in
  let out = ref [] in
  let uses = Hashtbl.create 64 and boxed = Hashtbl.create 64 in
  let count t k = Hashtbl.replace t k (1 + Option.value (Hashtbl.find_opt t k) ~default:0) in
  let path md = Option.map (fun (u : unit_in) -> u.path) (Hashtbl.find_opt s.by_cname md) in
  let body md (loc : A.loc) (stmts : Hir.stmt list) =
    match path md with
    | None -> ()
    | Some here ->
      (* (what an expression is a use of: a local of this function, a field by its name, a function's result) *)
      let key (x : Hir.expr) = match x.e with
        | Hir.Local v -> Some (Anys.Local (here, Anys.at loc, v.vname))
        | Hir.Field (_, _, f) -> Some (Anys.Field f.fname)
        | Hir.Call ((Hir.Func f | Hir.Generic (f, _)), _, _) -> Option.map (fun p -> Anys.Result (p, Anys.at f.floc_)) (path f.fmod)
        | Hir.Call ((Hir.Method m | Hir.GenericMethod (m, _) | Hir.Super m), _, _) -> Option.map (fun p -> Anys.Result (p, Anys.at m.mloc)) (path m.mcls.cmod)
        | _ -> None in
      let rec expr (x : Hir.expr) =
        (match x.e with
         (* (an operand of its arithmetic is boxed in the tree alone: Lexpr.number_operation) *)
         | Hir.Call (Hir.Builtin { bk = Hir.AnyBox; _ }, [ y ], _) when y.ty = Hir.TInt || y.ty = Hir.TFloat || not (Types.number_or_none y.ty) -> Option.iter (count boxed) (key y)
         | _ -> ());
        Option.iter (count uses) (key x);
        List.iter expr (Hir.children x) in
      List.iter (Hir.iter_stmt (fun st -> List.iter expr (Hir.stmt_exprs st))) stmts in
  List.iter (fun (f : Hir.func) -> body f.fmod f.floc_ f.body) (Hir.program_funcs p);
  List.iter (fun (c : Hir.cls) -> List.iter (fun (m : Hir.meth) -> body c.cmod m.mloc m.mbody) c.methods) (Hir.program_classes p);
  Hashtbl.iter (fun k n -> if n = Hashtbl.find uses k && List.mem k tried && not (Hashtbl.mem support k) then out := k :: !out) boxed;
  List.sort_uniq compare !out

(* (where something else comes too and no type of it fits the hint, the program is refused: Hint_conflicts) *)
let () = if convert then Types.none_comes := (fun cname loc target ->
    if not !solved then !Wider_hints.level = All else (match !full_state with
        | Some s -> (match Hashtbl.find_opt s.values (cname, loc) with
            | Some (Of v) when S.equal v (S.singleton None_) -> true
            | _ when misfits cname loc target <> None -> false
            | Some v -> may_hold_none v | None -> !Wider_hints.level = All)
        | None -> false))

(* For `check --report=types`: where the program computes a name of an attribute, and the classes whose objects that reaches, whose types it
   loses; or why the program is not followed at all *)
let reach_lines () : string list =
  match !full_state with
  | Some s when !solved ->
    let name c = Syntax.Redefined.written_name (short s.classes.(c).cdef.cname) in
    let was = !st in
    st := Some s;
    Fun.protect ~finally:(fun () -> st := was) @@ fun () ->
    Hashtbl.fold (fun (file, line, n) (prefixes, classes, any) out ->
        let held = List.filter (fun c -> in_any c && List.exists (is_only c) !any) (List.init s.ncls Fun.id) in
        let reached = List.sort_uniq compare (List.map name (Hashtbl.fold (fun c () l -> c :: l) classes [] @ held)) in
        let which = match List.filter (fun p -> p <> "") prefixes with
          | ps when List.compare_lengths ps prefixes = 0 && ps <> [] -> Printf.sprintf "the attributes that begin with %s" (String.concat " or " ps)
          | _ -> "any attribute" in
        ((file, line, n), if reached = [] then Printf.sprintf "%s:%d: %s() computes a name: it reaches no class of the program" file line n
         else Printf.sprintf "%s:%d: %s() computes a name: it reaches %s of %s%s" file line n which (String.concat ", " reached)
             (if List.mem "" !any then ", as the object may be anything there" else "")) :: out) s.computed_at [] |> List.sort compare |> List.map snd
  | _ -> match !why_open with
    | Some why -> [ "the types are not followed from place to place: " ^ why ]
    | None -> []
