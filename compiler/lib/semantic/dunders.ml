(* SPDX-License-Identifier: MIT *)
(* The special methods a class may define that the language's operations call: o[k], o[k] = v,
   del o[k], len(o), `x in o`, a loop over o, reversed(o), truth, < <= > >= and the binary
   operators with their in-place forms. Which method an operation calls and what its signature
   must be; the calls themselves are made in Check (dunder and the functions after it), as calls
   of the method, so that the passes after the checker see what runs. *)

module A = Syntax.Ast
open Hir

let error = Syntax.Diag.error

(* The method [name] an operation on a value of type [t] calls: one written in a class of the
   program or of a standard module, or one a host class's stub gives with its C++ name (Hir.is_host_special). *)
let find (t : ty) name =
  match t with
  | TClass c when not (is_typeddict c || is_namedtuple c || is_protocol c) -> (
    match find_method c name with
    | Some m when (m.mhost = None || is_host_special m) && not m.mcls.cbuiltin -> Some m
    | _ -> None)
  | _ -> None

(* The operators a host class may have, with their reflected forms *)
let host_reflected = [ ("__add__", "__radd__"); ("__sub__", "__rsub__"); ("__mul__", "__rmul__") ]

(* A host class's special method [name] of a value of type [t] *)
let host_special (t : ty) name = match find t name with Some m when is_host_special m -> Some m | _ -> None

(* The special methods a script class may not have where the host class it derives from has one of
   the same group: a call through the host's type goes to the host's, where CPython would ask the
   object's class (an override, or for a reflected one the right operand's class first). *)
let host_groups =
  [ [ "__eq__"; "__ne__"; "__hash__" ] ]
  @ List.map (fun (n, r) -> [ n; r; "__i" ^ String.sub n 2 (String.length n - 2) ]) host_reflected

(* A host container (a class with a host's __getitem__, or deriving from one), which a loop walks by its
   length and its items: its class, its __len__, and the C++ method that gives an item of an index
   known to be in range. *)
let host_container (t : ty) =
  match (t, find t "__getitem__", find t "__len__") with
  | TClass c, Some { mhost = Some h; _ }, Some len ->
    Option.map (fun at -> (c, len, at)) (Hashtbl.find_opt host_unchecked h.cpp)
  | _ -> None

(* The special methods with which a class deriving from a host container would change what the
   operations do that a call through the host's type does by the host's own. *)
let host_container_own = [ "__iter__"; "__contains__"; "__reversed__" ]

(* The method that decides the truth of a [t]; None where every object is true. *)
let truth (t : ty) = List.find_opt (fun n -> find t n <> None) [ "__bool__"; "__len__" ]

(* The first class below [c] with a method [name] of its own. *)
let rec below (c : cls) name =
  List.find_map (fun (k : cls) ->
      if List.exists (fun (m : meth) -> m.mname = name) k.methods then Some k else below k name)
    ((generic_of c).subclasses
     (* (a host class that derives from the host class c: no list of c's has it) *)
     @ (if c.chost = None then []
        else List.filter (fun (k : cls) -> k != c && k.chost <> None && subclass k c
                                           && List.exists (fun (m : meth) -> m.mname = name && is_host_special m) k.methods) !all_classes))

(* Class [k], with its module where it is not [c]'s. *)
let below_name (k : cls) (c : cls) =
  if k.cmod = (generic_of c).cmod then k.cname else Printf.sprintf "%s of module %s" k.cname (py_module_of k)

(* The class below [c] whose method decides the truth of its objects where [c] says otherwise. *)
let truth_below (c : cls) =
  let of_ n = Option.map (fun k -> (k, n)) (below c n) in
  match truth (TClass c) with
  | Some "__bool__" -> None   (* a virtual call *)
  | Some _ -> of_ "__bool__"   (* a class below decides by its __bool__, not the __len__ here *)
  | None -> (match of_ "__bool__" with Some r -> Some r | None -> of_ "__len__")

(* An object of a [t] (or None) tested by its truth, where a class below [t]'s would decide: an
   error, now or once every module is checked (Closed_world). *)
let check_truth loc (t : ty) =
  match t with
  | TClass c | TOptional (TClass c) when not c.cbuiltin ->
    Closed_world.check ("truth:" ^ c.cmod ^ "." ^ ty_name t) (fun () ->
        match truth_below c with
        | Some (k, m) ->
          error loc "a %s as a condition is not supported yet: %s, a class below %s, defines %s, which would decide: define it in %s too"
            (ty_name t) (below_name k c) c.cname m c.cname
        | None -> ())
  | _ -> ()

(* The method must take the [n] arguments the operation gives it. *)
let check_shape loc (c : cls) (m : meth) n =
  let ps = m.msig.params in
  if m.mast.type_params <> [] then error loc "%s.%s as a generic method is not supported yet" c.cname m.mname;
  if List.length ps <> n || List.exists (fun p -> p.pkind = KwOnly || p.pkind = VarArgs) ps then
    error loc "%s.%s must take self and %d parameter(s) here" c.cname m.mname n

(* Whether [c] is a standard module's class, whose __len__ is known not to be negative *)
let trusted (c : cls) = Stdmods.is_std_module (generic_of c).cmod

let unop (op : A.unaryop) =
  match op with A.USub -> Some "__neg__" | A.UAdd -> Some "__pos__" | A.Invert -> Some "__invert__" | A.Not -> None

let binop (op : A.binop) =
  match op with
  | A.Add -> Some "__add__" | A.Sub -> Some "__sub__" | A.Mult -> Some "__mul__" | A.Div -> Some "__truediv__"
  | A.FloorDiv -> Some "__floordiv__" | A.Mod -> Some "__mod__" | A.Pow -> Some "__pow__" | A.MatMult -> Some "__matmul__"
  | A.BitAnd -> Some "__and__" | A.BitOr -> Some "__or__" | A.BitXor -> Some "__xor__"
  | A.LShift -> Some "__lshift__" | A.RShift -> Some "__rshift__"

(* __iadd__ for +=, where [t]'s class has it (without it `x += v` is `x = x + v`) *)
let iop (t : ty) (op : A.binop) =
  match binop op with
  | Some n ->
    let n = "__i" ^ String.sub n 2 (String.length n - 2) in
    if find t n <> None then Some n else None
  | None -> None

(* `x op= v` where only a class below [t]'s has the in-place method: CPython calls it on an object
   of that class, where the static class says x = x op v. *)
let check_iop_below loc (t : ty) (op : A.binop) =
  match (t, binop op) with
  | TClass c, Some n when iop t op = None && not c.cbuiltin ->
    let n = "__i" ^ String.sub n 2 (String.length n - 2) in
    Closed_world.check ("iop:" ^ n ^ c.cmod ^ "." ^ ty_name t) (fun () -> match below c n with
    | Some k ->
      error loc "an augmented assignment to a %s is not supported yet: %s, a class below it, defines %s, which would be called on an object of it (define %s in %s, or write x = x op v)"
        c.cname (below_name k c) n n c.cname
    | None -> ())
  | _ -> ()

(* Whether `x op= v` of an x of type [t] is a call of its class's method, in place or not: x = x op v
   without an in-place one, as of a frozen value dataclass, whose operators C++ calls. *)
let aug (t : ty) (op : A.binop) =
  match t with
  | TClass _ -> iop t op <> None || (match binop op with Some n -> find t n <> None | None -> false)
  | _ -> false

let order (op : A.cmpop) =
  match op with A.Lt -> "__lt__" | A.LtE -> "__le__" | A.Gt -> "__gt__" | _ -> "__ge__"

(* A name, or a field path from one: read twice, it runs nothing and gives the same object. *)
let rec is_path (e : A.expr) = match e.desc with A.Name _ -> true | A.Attribute (b, _) -> is_path b | _ -> false

(* Whether [e] assigns a name itself (`:=`). *)
let rec assigns_name (e : A.expr) =
  (match e.desc with A.NamedExpr _ -> true | _ -> false) || List.exists assigns_name (Syntax.Ast_walk.children e)

let is_constant (e : A.expr) =
  match e.desc with
  | A.Constant _ | A.UnaryOp (A.USub, { desc = A.Constant _; _ }) -> true
  | _ -> false

(* Whether [e] may give an object with an __iter__ of its class, so that its type is worth asking
   (Check.iterator_arg): not a built-in's call, nor a display. *)
let rec may_iterate ~builtin (e : A.expr) =
  match e.desc with
  | A.Name _ | A.Attribute _ | A.Subscript _ -> true
  | A.Call ({ desc = A.Name n; _ }, _, _) -> not (builtin n)
  | A.Call ({ desc = A.Attribute (b, _); _ }, _, _) -> may_iterate ~builtin b
  | A.Call ({ desc = A.Subscript _; _ }, _, _) | A.BinOp _ -> true
  | _ -> false

(* A standard module's class that is a dict in CPython (collections.defaultdict, OrderedDict and
   Counter) and holds one here: its method giving that dict, where the language or a method of
   such a class reads a dict (dict(d), d == {...}, c.update(d)). *)
let as_dict (t : ty) =
  match t with
  | TClass c when trusted c && find t "_as_dict" <> None -> Some c
  | _ -> None

(* The keyword parameter of such a class's method that takes a dict given where its iterable is
   (overloads of methods are not supported yet): `Counter({"a": 1})` is Counter(_mapping={"a": 1}). *)
let mapping_param = "_mapping"

(* The text of a class given as a defaultdict's default_factory, which its repr shows. *)
let shown_param = "_shown"

(* The element type of an Iterable[T] parameter (an iterator's type), or of an `Iterable[T] | None`
   one whose None is only its default. *)
let iterable_param (t : ty) =
  match t with
  | TIter t | TOptional (TIter t) | TUnion [ TIter t; TNone ] -> Some t
  | _ -> None
