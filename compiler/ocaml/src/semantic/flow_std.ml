(* SPDX-License-Identifier: MIT *)
(* The flow of types (Flow): what the standard modules' classes, the built-in types' methods and the built-in
   functions give. *)

open Flow_base
open Flow_names
module A = Syntax.Ast
module W = Syntax.Ast_walk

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

let join0 a b = match a, b with Of x, Of y -> Of (S.union x y) | _ -> Top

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
