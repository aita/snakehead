(* SPDX-License-Identifier: MIT *)
(* The warnings of the tag `unchecked-any` (docs/design/pedantic.md, 2.8): in dynamic code, what is done with an Any
   before the program has said which type it is, which typed code refuses.

   There is no list of what is refused here. The checker makes each operation on an Any a node of its own (Dyn, looked
   up when the program runs; DynTo, an Any where a type is expected), and what typed code allows is none of these: a
   name bound, a value passed on as an Any or put in a container, `is None`, isinstance(), a class pattern, narrow(). So
   the program that was checked says where the operations are. This reads it once, when it is as it will be compiled, and
   changes nothing. An operand counts that is an Any, or a container that holds some: the operation looks at them
   (sorted(xs)). [text] says the operations as typed code's errors do (Types.any_use). *)
module A = Syntax.Ast
open Hir

(* What an operation asks of which of its operands, in the words after "before"; None: nothing, as typed code allows it
   (a test of the type), or no operation of the program's (what the compiler writes for a name that may be unbound, a
   class's name as a value, ...) *)
let text op (args : expr list) =
  let head, rest = match String.index_opt op ':' with
    | Some i -> (String.sub op 0 i, String.sub op (i + 1) (String.length op - i - 1))
    | None -> (op, "") in
  let name = List.hd (String.split_on_char '/' rest) in
  let first = match args with x :: _ -> [ x ] | [] -> [] in
  let some what xs = Some (what, xs) in
  match head, name with
  | "getattr", _ -> some ("reading its attribute " ^ name) first
  | "setattr", _ -> some ("setting its attribute " ^ name) first
  | "callmethod", ("__enter__" | "__exit__") -> some "using it in a with statement" first
  | "callmethod", _ -> some ("calling its method " ^ name) args
  | "call", _ -> some "calling it" first
  | ("getitem" | "delitem"), _ -> some "indexing it" args
  | "setitem", _ -> some "indexing it" (match args with v :: k :: _ -> [ v; k ] | _ -> first)
  | "setslice", _ -> some "indexing it" (match args with v :: _ :: _ :: _ :: x :: _ -> [ v; x ] | _ -> first)
  | ("getslice" | "delslice"), _ -> some "indexing it" first
  | ("is" | "isnot" | "reflist" | "boxlist"), _ -> None
  | ("eq" | "ne" | "lt" | "le" | "gt" | "ge"), _ -> some "comparing it" args
  | ("contains" | "notcontains"), _ -> some "testing membership in it" (List.rev args)
  | "truth", _ -> some "using it as a condition (or test `x is not None`)" first
  | "iter", _ -> some "iterating it" first
  | "unpack", _ -> some "unpacking it" first
  | "format", _ -> some "formatting it" first
  | ("len" | "int" | "float" | "str" | "repr" | "abs" | "next"), _ -> some (Printf.sprintf "passing it to %s()" head) first
  | "builtin", ("isinstance" | "isinstance_builtin" | "union" | "unbound" | "defined" | "omitted" | "answer" | "peek" | "bound?" | "notimplemented"
               | "declined" | "typeobj" | "enum_twin" | "module_attribute" | "protocol" | "abstract" | "copied" | "members" | "float_result" | "exact") -> None
  | "builtin", ("type" | "typeis" | "typename") -> some "type() of it" first
  | "builtin", ("getattr" | "setattr" | "hasattr" | "delattr") -> some (name ^ "() of it") first
  | "builtin", ("seq_index" | "slice_bound") -> some "indexing with it" first
  | "builtin", "index_of" -> some "using it as an int" first
  | "builtin", "format" -> some "formatting it" args
  | "builtin", ("set_of" | "set_ofc") -> some "putting it in a set" args
  | "builtin", "dict_of" -> some "using it as a key" (List.filteri (fun i _ -> i mod 2 = 0) args)
  | "builtin", "bytes_like" -> some "passing it to bytes()" first
  | "builtin", _ ->
    (match String.index_opt name '*' with
     | Some i ->
       (* a display or a call with stars: only what is spread is looked at *)
       let starred = String.sub name (i + 1) (String.length name - i - 1) in
       some (if String.starts_with ~prefix:"set*" name then "unpacking it into a set" else "unpacking it") (List.filteri (fun i _ -> i >= String.length starred || starred.[i] <> '0') args)
     | None -> some (Printf.sprintf "passing it to %s()" name) args)
  | _ -> some "arithmetic" args

(* -- types that were tested ---------------------------------------------------------- *)

let containers = [ "dict"; "list"; "tuple"; "set"; "frozenset" ]
let numbers = [ "int"; "float"; "bool" ]
let sequences = [ "list"; "tuple"; "str"; "bytes"; "bytearray" ]
let known_types = "None" :: "str" :: "bytes" :: "bytearray" :: containers @ numbers

(* The attributes of the built-in types, beside those that every object has (__class__) *)
let str_and_bytes = [ "capitalize"; "center"; "count"; "endswith"; "expandtabs"; "find"; "index"; "isalnum"; "isalpha"; "isascii"; "isdigit"; "islower"; "isspace";
                      "istitle"; "isupper"; "join"; "ljust"; "lower"; "lstrip"; "partition"; "removeprefix"; "removesuffix"; "replace"; "rfind"; "rindex"; "rjust";
                      "rpartition"; "rsplit"; "rstrip"; "split"; "splitlines"; "startswith"; "strip"; "swapcase"; "title"; "translate"; "upper"; "zfill"; "maketrans" ]
let set_reads = [ "copy"; "difference"; "intersection"; "isdisjoint"; "issubset"; "issuperset"; "symmetric_difference"; "union" ]
let list_changes = [ "append"; "clear"; "copy"; "count"; "extend"; "index"; "insert"; "pop"; "remove"; "reverse"; "sort" ]
let attributes = function
  | "dict" -> [ "clear"; "copy"; "fromkeys"; "get"; "items"; "keys"; "pop"; "popitem"; "setdefault"; "update"; "values" ]
  | "list" -> list_changes
  | "tuple" -> [ "count"; "index" ]
  | "frozenset" -> set_reads
  | "set" -> set_reads @ [ "add"; "clear"; "difference_update"; "discard"; "intersection_update"; "pop"; "remove"; "symmetric_difference_update"; "update" ]
  | "str" -> [ "casefold"; "encode"; "format"; "format_map"; "isdecimal"; "isidentifier"; "isnumeric"; "isprintable" ] @ str_and_bytes
  | "bytes" -> [ "decode"; "fromhex"; "hex" ] @ str_and_bytes
  | "bytearray" -> [ "decode"; "fromhex"; "hex"; "resize" ] @ str_and_bytes @ list_changes
  | "int" | "bool" -> [ "as_integer_ratio"; "bit_count"; "bit_length"; "conjugate"; "denominator"; "from_bytes"; "imag"; "is_integer"; "numerator"; "real"; "to_bytes" ]
  | "float" -> [ "as_integer_ratio"; "conjugate"; "fromhex"; "from_number"; "hex"; "imag"; "is_integer"; "real" ]
  | _ -> []

(* The class of the program's that a test names in a module; None for another: nothing is said of it *)
let class_of md name =
  match Option.bind (Hashtbl.find_opt Context.pctx.module_globals md) (fun g -> Hashtbl.find_opt g name) with
  | Some (Context.GClass c) when not c.cbuiltin && c.chost = None && not (Stdmods.is_std_module c.cmod) -> Some c
  | _ -> None
let rec own_to_the_top (c : cls) = match c.base with None -> true | Some b -> not b.cbuiltin && b.chost = None && own_to_the_top b

(* The special methods that every object has *)
let of_every_object = [ "__class__"; "__doc__"; "__eq__"; "__ne__"; "__lt__"; "__le__"; "__gt__"; "__ge__"; "__hash__"; "__repr__"; "__str__"; "__format__"; "__init__"; "__new__"; "__dir__";
                        "__sizeof__"; "__reduce__"; "__reduce_ex__"; "__getattribute__"; "__setattr__"; "__delattr__"; "__dict__"; "__module__" ]

let has (c : cls) n =
  find_method c n <> None || find_field c n <> None || find_classvar c n <> None || const_owner c n <> None
  || List.exists (fun (f : field) -> f.fname = n) (generic_of c).dfields
  || List.mem n of_every_object || not (own_to_the_top c)
let has_method (c : cls) n = find_method c n <> None || not (own_to_the_top c)

let dunder_of = [ ("add", "add"); ("sub", "sub"); ("mul", "mul"); ("matmul", "matmul"); ("truediv", "truediv"); ("floordiv", "floordiv"); ("mod", "mod"); ("pow", "pow");
                  ("lshift", "lshift"); ("rshift", "rshift"); ("and", "and"); ("or", "or"); ("xor", "xor") ]
let binary op = if List.mem_assoc op dunder_of then Some op else
    let n = String.length op in
    if n > 1 && op.[0] = 'i' && List.mem_assoc (String.sub op 1 (n - 1)) dunder_of then Some (String.sub op 1 (n - 1)) else None

(* Whether a [op] b is defined for the two types, as CPython has it *)
let combines md op a b =
  let num t = List.mem t numbers and whole t = t = "int" || t = "bool" and one_of ts = List.mem a ts && List.mem b ts in
  let user t = if List.mem t known_types then None else Some (match class_of md t with
      | Some c -> has_method c ("__" ^ List.assoc op dunder_of ^ "__") || has_method c ("__r" ^ List.assoc op dunder_of ^ "__")
      | None -> true) in
  match user a, user b with
  | Some x, Some y -> x || y
  | Some x, None | None, Some x -> x
  | None, None ->
    match op with
    | "add" -> (num a && num b) || (a = b && List.mem a sequences) || one_of [ "bytes"; "bytearray" ]
    | "mul" -> (num a && num b) || (List.mem a sequences && whole b) || (whole a && List.mem b sequences)
    | "mod" -> (num a && num b) || List.mem a [ "str"; "bytes"; "bytearray" ]
    | "sub" -> (num a && num b) || one_of [ "set"; "frozenset" ]
    | "truediv" | "floordiv" | "pow" -> num a && num b
    | "and" | "or" | "xor" -> (whole a && whole b) || one_of [ "set"; "frozenset" ] || (op = "or" && a = "dict" && b = "dict")
    | "lshift" | "rshift" -> whole a && whole b
    | _ -> false

let ordered md a b =
  let num t = List.mem t numbers in
  if List.mem a known_types && List.mem b known_types then
    (num a && num b) || (a = b && a <> "dict" && a <> "None") || (List.mem a [ "set"; "frozenset" ] && List.mem b [ "set"; "frozenset" ])
  else List.exists (fun t -> not (List.mem t known_types) && match class_of md t with Some c -> has_method c "__lt__" || has_method c "__gt__" | None -> true) [ a; b ]

(* The names of the types of a value whose type the checker knows; "?" where it is no use to say *)
let rec names_of = function
  | TInt | TFixed _ -> [ "int" ] | TFloat -> [ "float" ] | TBool -> [ "bool" ] | TStr -> [ "str" ] | TBytes -> [ "bytes" ] | TByteArray -> [ "bytearray" ] | TNone -> [ "None" ]
  | TDict _ -> [ "dict" ] | TList _ -> [ "list" ] | TSet _ -> [ "set" ] | TFrozenSet _ -> [ "frozenset" ] | TTuple _ | TTupleOf _ -> [ "tuple" ]
  | TOptional t -> "None" :: names_of t
  | TUnion ts -> List.concat_map names_of ts
  | TLiteral (t, _) -> names_of t
  | _ -> [ "?" ]

(* Whether a value of the type [t], by its name, may be given where [target] is expected *)
let rec fits md target t =
  t = "?" || match target with
  | TAny -> true
  | TInt | TFixed _ -> t = "int" || t = "bool"
  | TFloat -> List.mem t numbers
  | TBool -> t = "bool"
  | TStr -> t = "str"
  | TBytes -> t = "bytes"
  | TByteArray -> t = "bytearray"
  | TNone -> t = "None"
  | TOptional x -> t = "None" || fits md x t
  | TUnion ts -> List.exists (fun x -> fits md x t) ts
  (* (its items are Anys still: a dict[str, int] is not known by the test) *)
  | TDict (_, v) -> t = "dict" && v = TAny
  | TList x -> t = "list" && x = TAny
  | TSet x -> t = "set" && x = TAny
  | TFrozenSet x -> t = "frozenset" && x = TAny
  | TTupleOf x -> t = "tuple" && x = TAny
  | TTuple _ -> false
  | TIter _ -> List.mem t containers
  | TClass c -> not (List.mem t known_types) && (match class_of md t with Some k -> subclass k c | None -> true)
  | _ -> not (List.mem t known_types)

(* What a str's method takes, where it is not a str alone *)
let str_takes = [ ("join", containers @ [ "str" ]); ("startswith", [ "str"; "tuple"; "int" ]); ("endswith", [ "str"; "tuple"; "int" ]) ]
                @ List.map (fun n -> (n, [ "str"; "int"; "None" ])) [ "split"; "rsplit"; "strip"; "lstrip"; "rstrip"; "find"; "rfind"; "index"; "rindex"; "count"; "replace" ]
                @ List.map (fun n -> (n, [ "str" ])) [ "partition"; "rpartition"; "removeprefix"; "removesuffix" ]

(* Whether an operation is defined for its operand number [i], of the type [t]; [others]: the types of each of the rest;
   [alone]: whether the operand can be of that type alone *)
let defined md op i t ~alone others_each =
  let others = List.concat others_each in
  (* whether each of the rest is known to be of other types than these *)
  let none_of ts xs = xs <> [] && List.for_all (fun o -> List.mem o known_types && not (List.mem o ts)) xs in
  let bytes_like = [ "bytes"; "bytearray" ] in
  let head, name = match String.index_opt op ':' with
    | Some i -> (String.sub op 0 i, List.hd (String.split_on_char '/' (String.sub op (i + 1) (String.length op - i - 1))))
    | None -> (op, "") in
  let user = if List.mem t known_types then None else Some (class_of md t) in
  let by ts dunders = match user with
    | None -> List.mem t ts
    | Some None -> true
    | Some (Some c) -> List.exists (has_method c) dunders in
  let has_name n = match user with
    | None -> List.mem n of_every_object || List.mem n (attributes t) || (List.mem t (sequences @ containers) && List.mem n [ "__len__"; "__iter__"; "__contains__"; "__getitem__" ])
    | Some None -> true
    | Some (Some c) -> has c n in
  let iterable = containers @ [ "str"; "bytes"; "bytearray" ] in
  match head with
  | "getattr" -> has_name name
  | "setattr" -> user <> None && has_name name
  | "callmethod" when i = 0 ->
    has_name name
    && (match t with
        | "dict" when name = "pop" -> others <> []
        | "set" when name = "pop" -> others = []
        | "str" -> not (List.mem "bytes" others)
        | "bytes" | "bytearray" -> not (List.mem "str" others) || List.mem name [ "decode"; "hex" ]
        | _ -> true)
  | "callmethod" ->
    (match others_each with
     | [ "str" ] :: _ -> (match List.assoc_opt name str_takes with Some ts -> not (List.mem t known_types) || List.mem t ts | None -> true)
     | _ -> true)
  | "call" -> i > 0 || by [] [ "__call__" ]
  | "getitem" -> i > 0 || by ("dict" :: sequences) [ "__getitem__" ] && not (List.mem t sequences && none_of [ "int"; "bool" ] others)
  | "setitem" -> i > 0 || by [ "dict"; "list"; "bytearray" ] [ "__setitem__" ]
  | "delitem" -> i > 0 || by [ "dict"; "list"; "bytearray" ] [ "__delitem__" ]
  | "getslice" -> by sequences [ "__getitem__" ]
  | "setslice" -> if i = 0 then by [ "list"; "bytearray" ] [ "__setitem__" ] else by iterable [ "__iter__" ]
  | "delslice" -> by [ "list"; "bytearray" ] [ "__delitem__" ]
  | "iter" | "unpack" -> by iterable [ "__iter__"; "__getitem__" ]
  | "contains" | "notcontains" ->
    let holds container item = match container with
      | "str" -> not (List.mem item known_types) || item = "str"
      | "bytes" | "bytearray" -> not (List.mem item known_types) || List.mem item ("int" :: "bool" :: bytes_like)
      | _ -> true in
    if i > 0 then List.for_all (fun c -> holds c t) others else by iterable [ "__contains__"; "__iter__"; "__getitem__" ] && List.for_all (holds t) others
  | "format" ->
    (* (an object without a __format__ takes no specification) *)
    let last = if name = "" then ' ' else name.[String.length name - 1] in
    name = "" || (match user with
        | Some None -> true
        | Some (Some c) -> has_method c "__format__"
        | None -> match last with
          | 'b' | 'c' | 'd' | 'o' | 'x' | 'X' | 'n' -> t = "int" || t = "bool"
          | 'e' | 'E' | 'f' | 'F' | 'g' | 'G' | '%' -> List.mem t numbers
          | 's' -> t = "str"
          | _ -> t = "str" || List.mem t numbers)
  | "len" -> by iterable [ "__len__" ]
  | "next" -> by [] [ "__next__" ]
  | "int" -> by ("str" :: "bytes" :: numbers) [ "__int__"; "__index__"; "__trunc__" ]
  | "float" -> by ("str" :: "bytes" :: numbers) [ "__float__"; "__index__" ]
  | "abs" -> by numbers [ "__abs__" ]
  | "neg" | "pos" -> by numbers [ "__" ^ head ^ "__" ]
  | "invert" -> by [ "int"; "bool" ] [ "__invert__" ]
  | "lt" | "le" | "gt" | "ge" -> List.for_all (fun o -> ordered md t o) others
  | "builtin" -> (
    match name with
    | "sum" -> t <> "str" && by iterable [ "__iter__"; "__getitem__" ]
    | "floor" | "ceil" | "trunc" -> by numbers [ "__" ^ name ^ "__"; "__float__" ]
    | "bytes" | "bytearray" | "bytes_like" -> by (containers @ bytes_like @ [ "int"; "bool" ]) [ "__bytes__"; "__iter__"; "__index__" ]
    | "sorted" | "any" | "all" | "list" | "tuple" | "set" | "frozenset" | "enumerate" | "zip" | "iter" | "map" | "filter" -> i > 0 || by iterable [ "__iter__"; "__getitem__" ]
    | "reversed" -> by [ "dict"; "list"; "tuple"; "str"; "bytes"; "bytearray" ] [ "__reversed__"; "__getitem__" ]
    | "min" | "max" -> if others = [] then by iterable [ "__iter__" ] else List.for_all (fun o -> ordered md t o) others
    | "round" -> by numbers [ "__round__" ]
    | "divmod" | "pow" -> by numbers [ "__divmod__"; "__pow__" ]
    | "seq_index" | "index_of" | "slice_bound" | "range" | "chr" | "hex" | "bin" | "oct" -> by [ "int"; "bool" ] [ "__index__" ]
    | "ord" -> by [ "str"; "bytes" ] []
    | "dict" -> by [ "dict"; "list"; "tuple" ] [ "keys" ]
    | _ when String.starts_with ~prefix:"dict*" name || String.starts_with ~prefix:"kwargs*" name || String.starts_with ~prefix:"kwargsof" name -> by [ "dict" ] [ "keys" ]
    | _ when String.contains name '*' -> by iterable [ "__iter__"; "keys" ]
    | _ -> true)
  | _ -> match binary head with
    (* (a str formats what follows its %, which no int does) *)
    | Some "mod" when i = 0 && t = "str" && not alone -> not (List.exists (fun o -> List.mem o numbers) others)
    | Some op -> List.for_all (fun o -> if i = 0 then combines md op t o else combines md op o t) others
    | None -> true

(* -- the operands -------------------------------------------------------------------- *)

(* Whether an operation looks at the items of a container it is given, and not at the container alone (its length, an
   item of it, a loop over it, which typed code has for a list[Any]) *)
let looks_inside op =
  match String.split_on_char ':' op with
  | "callmethod" :: n :: _ -> List.mem (List.hd (String.split_on_char '/' n)) [ "index"; "count"; "remove"; "sort"; "join" ]
  | "builtin" :: n :: _ -> String.starts_with ~prefix:"set*" n || List.mem (List.hd (String.split_on_char '/' n)) [ "sorted"; "min"; "max"; "sum"; "any"; "all"; "hash"; "set"; "frozenset"; "format"; "map"; "filter"; "set_of"; "set_ofc"; "dict_of" ]
  | [ op ] | op :: _ -> List.mem op [ "eq"; "ne"; "lt"; "le"; "gt"; "ge"; "contains"; "notcontains"; "str"; "repr"; "format"; "mod" ]
  | [] -> false

(* The operations whose result the compiler knows, and converts itself *)
let known_result op = op = "builtin:format" || op = "builtin:index_of" || op = "builtin:bytes_like" || String.starts_with ~prefix:"builtin:list*" op

let rec holds_anys = function
  | TList t | TSet t | TFrozenSet t | TTupleOf t | TOptional t | TIter t -> t = TAny || holds_anys t
  | TDict (k, v) -> k = TAny || v = TAny || holds_anys k || holds_anys v
  | TTuple ts | TUnion ts -> List.exists (fun t -> t = TAny || holds_anys t) ts
  | _ -> false

(* What makes a set or a dict of the values of a display *)
let is_display op = List.mem op [ "builtin:set_of"; "builtin:set_ofc"; "builtin:dict_of" ]

(* An operand: an Any; a value that holds some, with its type's name; one that is what a reported operation gives; or
   one of which there is nothing to say, as its type is known *)
type operand = Any of expr | Holds of expr * string | Reported | Settled

(* What is asked of an operand: an operation (its name, the operand's number, the types of the others), a type, or
   nothing that a type may lack *)
type ask = Operation of string * int * string list list | Place of ty | Value

(* By the expression itself, not by one like it *)
module Exprs = Hashtbl.Make (struct type t = expr let equal = ( == ) let hash (x : expr) = Hashtbl.hash x.loc end)

(* What the tree says: the types that were tested, by the places of the expressions, and where patterns are (Tested) *)
type tree = { md : string; tested : (A.loc, string list) Hashtbl.t; patterns : A.loc list;
              temps : (int, expr) Hashtbl.t; (* what the compiler's own variables hold here (`x and y`'s) *)
              given : (int, unit) Hashtbl.t;   (* the parameters that the compiler named itself *)
              (* the answers for an operation, which are asked for again by each one around it *)
              known : string list option Exprs.t; reported_ : bool Exprs.t }
let once table (x : expr) f = match x.e with
  | Call (Builtin { bk = Dyn _; _ }, _, _) -> (
    match Exprs.find_opt table x with
    | Some a -> a
    | None -> let a = f x in Exprs.replace table x a; a)
  | _ -> f x
let made (v : var) = String.starts_with ~prefix:"$" v.vname || v.vname = "_gen_iter"   (* (Genexp's parameter) *)
let held tree (v : var) f =
  let y = Hashtbl.find tree.temps v.vid in
  Hashtbl.remove tree.temps v.vid;   (* (one that holds itself) *)
  Fun.protect (fun () -> f y) ~finally:(fun () -> Hashtbl.replace tree.temps v.vid y)
let in_pattern tree (l : loc) =
  let l = A.written l in
  let at = (l.line, l.col) in
  List.exists (fun (p : A.loc) -> (p.line, p.col) <= at && at < (p.end_line, p.end_col)) tree.patterns

let bare (x : expr) = match x.e with Call (Builtin { bk = AnyBox | Dyn ("reflist" | "boxlist"); _ }, [ y ], _) -> y | _ -> x

let binops = [ ("add", A.Add); ("sub", Sub); ("mul", Mult); ("matmul", MatMult); ("truediv", Div); ("floordiv", FloorDiv); ("mod", Mod); ("pow", Pow);
               ("lshift", LShift); ("rshift", RShift); ("and", BitAnd); ("or", BitOr); ("xor", BitXor) ]

(* The types of an Any: tested, or what an operation gives of values whose types are known; None: not known *)
let rec known_types_of tree (x : expr) = once tree.known x @@ fun x ->
  match Hashtbl.find_opt tree.tested (A.written x.loc), x.e with
  | (Some _ as ts), _ -> ts
  | None, Call (Builtin { bk = Dyn op; _ }, args, _) -> (
    match binary op, args with
    | Some op, [ a; b ] ->
      let a = types tree a and b = types tree b in
      if Tested.numeric a && Tested.numeric b then Tested.arithmetic (List.assoc op binops) a b
      else if List.exists (fun x -> (bare x).ty = TAny && known_types_of tree (bare x) = Some [ "?" ]) args then Some [ "?" ] else None
    | _, [ a ] when op = "neg" || op = "pos" || op = "abs" ->
      let ts = types tree a in
      if Tested.numeric ts then Some ts else if (bare a).ty = TAny && known_types_of tree (bare a) = Some [ "?" ] then Some ts else None
    (* (an exception's own: a SystemExit's code is of any type, and no hint could say it) *)
    | _, [ a ] when op = "getattr:code" && (match (bare a).ty with TClass c -> c.cbuiltin | _ -> false) -> Some [ "?" ]
    | _, [ a ] when op = "getattr:args" && (match (bare a).ty with TClass _ -> true | _ -> false) -> Some [ "tuple" ]
    | _ -> match op with
      | "builtin:hash" | "builtin:id" | "builtin:ord" | "len" -> Some [ "int" ]
      | "builtin:hex" | "builtin:bin" | "builtin:oct" | "builtin:chr" | "str" | "repr" -> Some [ "str" ]
      | _ -> None)
  | None, Local v when made v && Hashtbl.mem tree.temps v.vid -> held tree v (fun y -> if y.ty = TAny then known_types_of tree y else Some (names_of y.ty))
  | None, _ -> None
and types tree (x : expr) =
  let y = bare x in
  if y.ty <> TAny then names_of y.ty else Option.value (known_types_of tree y) ~default:[ "?" ]

let rec operand ?(ask = Value) tree (x : expr) =
  (* a display: by its items, which may be of known types that are not one *)
  let display xs holds =
    let xs = List.map (operand tree) xs in
    if List.mem Reported xs then Reported else if List.exists (( <> ) Settled) xs then holds else Settled in
  match x.e with
  | Call (Builtin { bk = AnyBox | Dyn ("reflist" | "boxlist"); _ }, [ y ], _) ->
    if not (holds_anys y.ty) then Settled
    else (match y.e with
        | ListLit xs | TupleLit xs -> display xs (Holds (y, ty_name y.ty))
        | Comp (ss, _) ->
          let added = List.concat_map (fun (x : expr) -> match x.e with Call (Builtin { bk = Append; _ }, [ _; v ], _) -> [ v ] | _ -> []) (block_exprs ss) in
          if added = [] then Holds (y, ty_name y.ty) else display added (Holds (y, ty_name y.ty))
        | _ -> Holds (y, ty_name y.ty))
  | Call (Builtin { bk = Dyn op; _ }, xs, _) when is_display op ->
    display xs (Holds (x, List.hd (String.split_on_char '_' (String.sub op 8 (String.length op - 8)))))
  | Call (Builtin { bk = Dyn "builtin:union"; _ }, y :: _, _) -> operand ~ask tree y
  | Local v when made v && x.ty = TAny && Hashtbl.mem tree.temps v.vid -> held tree v (operand ~ask tree)
  (* (what a generator expression goes over, in the function it is: reported where it is given) *)
  | Local v when made v && Hashtbl.mem tree.given v.vid -> Settled
  | _ when x.ty <> TAny -> Settled
  | _ when known_types_of tree x <> None && not (is_reported tree x) ->
    let ts = Option.get (known_types_of tree x) in
    let fine t = match ask with Value -> true | Operation (op, i, others) -> t = "?" || defined tree.md op i t ~alone:(List.compare_length_with ts 1 = 0) others | Place target -> fits tree.md target t in
    if not (List.for_all fine ts) then Any x
    else (match List.find_opt (fun t -> List.mem t containers) ts with Some c -> Holds (x, c) | None -> Settled)
  | Call (Builtin { bk = Dyn op; _ }, args, _) -> if text op args = None then Settled else if is_reported tree x then Reported else Any x
  | _ -> Any x

(* Whether an operation is reported itself, or works on what a reported one gives; not where a pattern asks *)
and is_reported tree (x : expr) = once tree.reported_ x @@ fun x -> match x.e with
  | Call (Builtin { bk = Dyn op; _ }, args, _) when not (in_pattern tree x.loc) -> (
    match text op args with
    | None -> false
    | Some (_, xs) -> List.exists (fun (i, x) -> match operand ~ask:(asked tree op xs i) tree x with Any _ | Reported -> true | Holds _ -> looks_inside op | Settled -> false)
                        (List.mapi (fun i x -> (i, x)) xs))
  | _ -> false
and asked tree op xs i = Operation (op, i, List.filteri (fun j _ -> j <> i) (List.map (types tree) xs))

(* The functions of the standard modules' other forms (stdlib/_dyn_NAME.py) have no hints to say it: the parameters that
   take any value as it is, by their numbers *)
let takes_any = [ ("_dyn_functools.reduce", [ 2 ]); ("_dyn_itertools.accumulate", [ 2 ]); ("_dyn_functools.partial.__init__", [ 1; 2 ]);
                  ("_dyn_operator.is_", [ 0; 1 ]); ("_dyn_operator.is_not", [ 0; 1 ]); ("_dyn_operator.is_none", [ 0 ]); ("_dyn_operator.is_not_none", [ 0 ]);
                  ("_dyn_operator.setitem", [ 2 ]); ("_dyn_itertools.zip_longest", [ 1 ]) ]

(* The name a test has for a type *)
let type_word_of = function
  | TInt -> "int" | TFloat -> "float" | TBool -> "bool" | TStr -> "str" | TBytes -> "bytes" | TByteArray -> "bytearray" | TNone -> "None"
  | TList _ -> "list" | TDict _ -> "dict" | TSet _ -> "set" | TFrozenSet _ -> "frozenset" | TTuple _ | TTupleOf _ -> "tuple"
  | TClass c -> c.cname | TEnum en -> en.ename | _ -> "?"

(* [reported]: whether `untyped` says why the value at a place of a file is an Any *)
let add_warnings ~reported (p : program) =
  let file = !Syntax.Diag.file in
  List.iter (fun (m : module_) ->
      match Hashtbl.find_opt Log_calls.places m.mod_name, Hashtbl.find_opt mod_files m.mod_name with
      | Some (_, _, path), Some display when Anys_report.is_dynamic m.mod_name && Project.own_module path ->
        Syntax.Diag.file := display;
        let type_is n = match Option.bind (Hashtbl.find_opt Context.pctx.module_globals m.mod_name) (fun g -> Hashtbl.find_opt g n) with
          | Some (Context.GFunc f) -> Option.map (fun (ts, _) -> List.map type_word_of ts) (Hashtbl.find_opt Decl.type_is (f.fmod, f.name, f.floc_))
          | _ -> None in
        let tree = match Syntax.Mangle.module_ (Syntax.Parse.module_ m.source) with
          | tree -> { md = m.mod_name; tested = Tested.places ~type_is tree; patterns = Tested.patterns tree; temps = Hashtbl.create 4; given = Hashtbl.create 4; known = Exprs.create 64; reported_ = Exprs.create 64 }
          | exception Syntax.Diag.Error _ -> { md = m.mod_name; tested = Hashtbl.create 1; patterns = []; temps = Hashtbl.create 1; given = Hashtbl.create 1; known = Exprs.create 1; reported_ = Exprs.create 1 } in
        (* one for each operand: an index is tested, then converted *)
        let seen : (int * int, bool * (unit -> unit)) Hashtbl.t = Hashtbl.create 32 and order = ref [] in
        let note ~conversion (x : expr) warn =
          let l = A.written x.loc in
          let at = (l.line, l.col) in
          (* (what a pattern asks of its subject by itself, a literal's == too: a pattern is a test) *)
          if not (in_pattern tree l) then
            match Hashtbl.find_opt seen at with
            | Some (was_conversion, _) when conversion || not was_conversion -> ()
            | known ->
              if known = None then order := (at, l) :: !order;
              Hashtbl.replace seen at (conversion, fun () -> warn l) in
        (* what a test left open *)
        let left (x : expr) = match known_types_of tree x with
          | Some ts when not (List.mem "?" ts) && not (is_reported tree x) -> Printf.sprintf " (here it may be of the type%s %s)" (if List.length ts = 1 then "" else "s") (String.concat " or " ts)
          | _ -> "" in
        let hint = "test isinstance(x, T) first, or read it as one: narrow(T, x) of snakehead.types" in
        (* what a defaultdict or a Counter gives is an Any in dynamic code, whatever a hint says of it *)
        let hint_for (x : expr) = match x.e with
          | Operator (_, _, m, _, _) | Call (Method m, _, _) when String.starts_with ~prefix:Syntax.Twins.prefix m.mcls.cmod ->
            Printf.sprintf "in dynamic code the items of a %s are Anys, whatever hint it has: read one as its type, narrow(T, x) of snakehead.types" m.mcls.cname
          | _ -> hint in
        let used ?(inside = true) ?ask what x = match operand ?ask tree x with
          | Settled -> false
          | Reported -> true
          | Any x -> note ~conversion:false x (fun l -> Syntax.Diag.warn Syntax.Diag.Unchecked_any l ~hint:(hint_for x) "%s%s%s" Types.any_use_text what (left x)); true
          (* (a dict's keys are what `in` looks at) *)
          | Holds (_, name) when not inside || (what = "testing membership in it" && String.starts_with ~prefix:"dict" name) -> false
          | Holds (x, name) ->
            note ~conversion:false x (fun l ->
                Syntax.Diag.warn Syntax.Diag.Unchecked_any l ~hint:"test isinstance(x, T) of each of them first, or read it as one: narrow(T, x) of snakehead.types"
                  "the Any values in a %s must be narrowed before %s" name what); true in
        let converted t (y : expr) = note ~conversion:true y (fun l ->
            Syntax.Diag.warn Syntax.Diag.Unchecked_any l
              ~hint:(Printf.sprintf "test %s first, or read it as one: narrow(T, x) of snakehead.types" (Types.any_test t)) "%s%s" (Types.any_place_text t) (left y)) in
        (* the values that a star spreads, and those written out, of a call's list of arguments *)
        let spread name xs = List.iter (fun x -> ignore (used ("passing them to " ^ name) x)) xs in
        (* a function or a class of a standard module's other form: what it takes it uses *)
        let given fmod name (args : expr list) =
          if String.starts_with ~prefix:Syntax.Twins.prefix fmod && fmod <> Syntax.Twins.prefix ^ "typing" then
            let free = Option.value (List.assoc_opt (fmod ^ "." ^ name) takes_any) ~default:[] in
            let shown = List.hd (String.split_on_char '.' name) in
            let used x = used (Printf.sprintf "passing it to %s()" shown) x in
            ignore (List.exists Fun.id (List.mapi (fun i (x : expr) -> not (List.mem i free) && match x.e with
                | Call (Builtin { bk = Dyn op; _ }, xs, _) when known_result op -> List.exists used xs
                | Pack ys -> List.exists (fun (y, _) -> used y) ys
                | _ -> used x) args)) in
        let rec expr (x : expr) =
          (match x.e with
           | Call (Builtin { bk = Dyn op; _ }, args, _) -> (
             match text op args with
             | None -> ()
             | Some (what, xs) ->
               (* the first of them, as an error of typed code names one: the object, else what it is given *)
               ignore (List.fold_left (fun (found, i) x ->
                   let what = if i = 0 then what else match String.split_on_char ':' op with
                     | [ "callmethod"; n ] -> Printf.sprintf "passing it to %s()" (List.hd (String.split_on_char '/' n))
                     | [ ("getitem" | "setitem" | "delitem") ] -> "indexing with it"
                     | [ "setslice" ] -> "iterating it"
                     | [ ("contains" | "notcontains") ] -> "comparing it"
                     | _ -> what in
                   (found || used ~inside:(looks_inside op) ~ask:(asked tree op xs i) what x, i + 1)) (false, 0) xs);
               match String.split_on_char '/' op, List.map bare args with
               (* a call with a star, of a function whose parameters are not Anys *)
               | "call:" :: _, { e = FuncRef f; _ } :: { e = Call (Builtin { bk = Dyn list; _ }, xs, _); _ } :: _
                 when (String.starts_with ~prefix:"builtin:list*" list || String.starts_with ~prefix:"builtin:args*" list) && List.exists (fun (p : param) -> p.pty <> TAny && p.pty <> TTupleOf TAny && p.pty <> TList TAny) f.fsig.params ->
                 spread f.name xs
               | _ -> ())
           | Call (Builtin { bk = DynTo (t, _); _ }, [ y ], _) -> (
             match y.e with
             | Call (Builtin { bk = Dyn op; _ }, _, _) when known_result op || Hashtbl.mem Whose.checked (!Syntax.Diag.file, x.loc) -> ()
             (* (its result is its argument's type) *)
             | Call (Func { name = "copy" | "deepcopy"; fmod = "copy"; _ }, _, _) -> ()
             | _ ->
               match operand ~ask:(Place t) tree y with
               | Any y -> converted t y
               | Holds _ | Reported | Settled -> ())
           | Call (Builtin { bk = Print _; _ }, xs, _) -> List.iter (fun x -> ignore (used "printing it" x)) xs
           | Call ((Func f | Generic (f, _)), xs, _) -> given f.fmod f.name xs
           | Call (Ctor (c, _), xs, _) -> given c.cmod (c.cname ^ ".__init__") xs
           | Chain (xs, ops) ->
             List.iteri (fun i (op : A.cmpop) ->
                 let a = List.nth xs i and b = List.nth xs (i + 1) in
                 let name = match op with Lt -> "lt" | LtE -> "le" | Gt -> "gt" | GtE -> "ge" | _ -> "eq" in
                 match op with
                 | Is | IsNot -> ()
                 | _ -> ignore (used ~ask:(asked tree name [ a; b ] 0) "comparing it" a || used ~ask:(asked tree name [ a; b ] 1) "comparing it" b)) ops
           | _ -> ());
          List.iter expr (children x) in
        let body b = List.iter (iter_stmt (fun s ->
            List.iter expr (stmt_exprs s);
            match s.s with
            | Assign (v, x) when made v -> Hashtbl.replace tree.temps v.vid x
            | _ -> ())) b in
        List.iter (fun (f : func) ->
            if f.fmod = m.mod_name then begin
              List.iter (fun (x : param) -> if made x.pvar then Hashtbl.replace tree.given x.pvar.vid ()) f.fsig.params;
              body f.body
            end) (program_funcs p);
        Option.iter (fun (f : func) -> body f.body) m.main;
        List.iter (function
            (* (the methods that the compiler writes for a dataclass or a NamedTuple are at its class's first line) *)
            | IClass c -> List.iter (fun (x : meth) -> if (A.written x.mloc).line > (A.written c.cloc).line then body x.mbody) c.methods
            | IEnum e -> List.iter (fun ((_, f) : string * func) -> body f.body) e.emethods
            | _ -> ()) m.items;
        List.iter (fun (at, l) -> if not (reported display l) then (snd (Hashtbl.find seen at)) ()) (List.rev !order)
      | _ -> ()) p.modules;
  Syntax.Diag.file := file

let warn ~reported p = if Syntax.Diag.anywhere Syntax.Diag.Unchecked_any then add_warnings ~reported p
