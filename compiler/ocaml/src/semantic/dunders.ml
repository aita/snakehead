(* SPDX-License-Identifier: MIT *)
(* The special methods a class may define that the language's operations call: o[k], o[k] = v,
   del o[k], len(o), `x in o`, a loop over o, reversed(o), truth, < <= > >= and the binary
   operators with their in-place forms. Which method an operation calls and what its signature
   must be; the calls themselves are made in Check (dunder and the functions after it), as calls
   of the method, so that the passes after the checker see what runs. *)

open Hir
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module SW = Syntax.Ast_walk
module Lower = H1.Lower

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

(* __radd__ for +: the right operand's method, which CPython calls where the left's class has none
   or answers NotImplemented *)
let reflected op = Option.map (fun n -> "__r" ^ String.sub n 2 (String.length n - 2)) (binop op)

let all_binops = [ A.Add; A.Sub; A.Mult; A.Div; A.FloorDiv; A.Mod; A.Pow; A.MatMult; A.BitAnd; A.BitOr; A.BitXor; A.LShift; A.RShift ]

(* The operator whose method [name] is, and whether it is the reflected one *)
let op_of_method name =
  List.find_map (fun op ->
      if binop op = Some name then Some (op, false) else if reflected op = Some name then Some (op, true) else None) all_binops

(* The operator as CPython's TypeErrors name it *)
let op_text (op : A.binop) =
  match op with
  | A.Add -> "+" | A.Sub -> "-" | A.Mult -> "*" | A.Div -> "/" | A.FloorDiv -> "//" | A.Mod -> "%" | A.MatMult -> "@"
  | A.Pow -> "** or pow()" | A.BitAnd -> "&" | A.BitOr -> "|" | A.BitXor -> "^" | A.LShift -> "<<" | A.RShift -> ">>"

(* CPython's TypeError for the operator or the comparison whose method [name] is, where every method
   declines: its text before the first operand's class, between the two and after them; and whether
   [name]'s receiver is the right operand *)
let declined_text name =
  match op_of_method name with
  | None when name = "__divmod__" || name = "__rdivmod__" -> Some ("unsupported operand type(s) for divmod(): '", name = "__rdivmod__")
  | Some (op, reflected) -> Some (Printf.sprintf "unsupported operand type(s) for %s: '" (op_text op), reflected)
  | None ->
    let order = [ ("__lt__", "<"); ("__le__", "<="); ("__gt__", ">"); ("__ge__", ">=") ] in
    Option.map (fun o -> (Printf.sprintf "'%s' not supported between instances of '" o, false)) (List.assoc_opt name order)

let members = function TUnion ts -> ts | TOptional t -> [ t; TNone ] | t -> [ t ]

(* What isinstance() tests of the parameter [other] of [m] tell: of the members [left] of its type,
   those for which the test may hold and those for which it may not (an object of a class may be of
   one below it, which only the object says: it is among both); None for another test *)
let operand_test (m : meth) other =
  let tracked = not (Hashtbl.mem (W.assigned_names m.mast.body) other) in
  let names (t : ty) = match t with
    | TClass c when c.tparams = [] -> List.map (fun (k : cls) -> (generic_of k).cname) (c :: strict_ancestors c)
    | TInt -> [ "int" ] | TFloat -> [ "float" ] | TStr -> [ "str" ] | TBool -> [ "bool"; "int" ]
    | _ -> [] in
  let rec may_be n (t : ty) = match t with
    | TAny -> true
    | TClass c when c.tparams = [] -> List.exists (fun (k : cls) -> k.cname = n || may_be n (TClass k)) (generic_of c).subclasses
    | _ -> false in
  let rec test left (e : A.expr) =
    match e.desc with
    | A.Call ({ desc = A.Name ("isinstance", _); _ }, [ { desc = A.Name (x, _); _ }; t ], []) when x = other && tracked ->
      let ts = List.filter_map (fun (t : A.expr) -> match t.desc with A.Name (n, _) -> Some n | _ -> None) (match t.desc with A.Tuple ts -> ts | _ -> [ t ]) in
      let holds m = List.exists (fun n -> List.mem n ts) (names m) in
      Some (List.filter (fun m -> holds m || List.exists (fun n -> may_be n m) ts) left, List.filter (fun m -> not (holds m)) left)
    | A.UnaryOp (A.Not, a) -> Option.map (fun (a, b) -> (b, a)) (test left a)
    | _ -> None in
  test

(* Whether [m] may return NotImplemented for an operand of type [given], or of its parameter's: a `return
   NotImplemented` that isinstance() tests of the parameter do not show to be out of reach
   (`if isinstance(other, T): return ...` of an `other: T`, then it). A host's operator answers for
   all its parameter takes. *)
let declines ?given (m : meth) =
  m.mhost = None &&
  let test = operand_test m (match m.msig.params with [ p ] -> p.pname | _ -> "") in
  let leaves (b : A.stmt list) = match List.rev b with { A.s = A.Return _ | A.Raise _; _ } :: _ -> true | _ -> false in
  let rec block left (b : A.stmt list) =
    match b with
    | _ when left = [] -> false
    | [] -> false
    | { A.s = A.Return (Some { desc = A.Name ("NotImplemented", _); _ }); _ } :: _ -> true
    | { A.s = A.Return _ | A.Raise _; _ } :: _ -> false
    | ({ A.s = A.FunctionDef _ | A.ClassDef _; _ }) :: rest -> block left rest
    | { A.s = A.If (c, body, orelse); _ } :: rest -> (
      match test left c with
      | Some (yes, no) ->
        block yes body || block no orelse
        || block ((if leaves body then [] else yes) @ (if leaves orelse then [] else no)) rest
      | None -> block left body || block left orelse || block left rest)
    | s :: rest -> List.exists (block left) (W.blocks s) || block left rest in
  block (match (given, m.msig.params) with Some t, _ -> members t | None, [ p ] -> members p.pty | _ -> [ TNone ]) m.mast.body

(* The method of a class that __eq__ is for an `other` of any type (Eq_object); and those left out for an error *)
let eq_object = "$eq_object"
let eq_left_out : (cls * meth) list ref = ref []

(* Whether [m] returns NotImplemented for every operand of type [t], one its parameter does not take;
   [or_false]: or False. A host's operator does: its C++ is not there for another type, and its CPython
   twin says so (docs/hosts.md) *)
let declines_type ?(or_false = false) (t : ty) (m : meth) =
  is_host_special m ||
  let test = operand_test m (match m.msig.params with [ p ] -> p.pname | _ -> "") in
  (* `No: another answer on some path; `On: it runs on past its end for some *)
  let rec block left (b : A.stmt list) =
    match b with
    | _ when left = [] -> `Yes
    | [] -> `On
    | { A.s = A.Return (Some { desc = A.Name ("NotImplemented", _); _ }); _ } :: _ -> `Yes
    | { A.s = A.Return (Some { desc = A.Constant A.None_; _ }); _ } :: _ when m.mname = eq_object -> `Yes   (* (its NotImplemented) *)
    | { A.s = A.Return (Some { desc = A.Constant (A.Bool false); _ }); _ } :: _ when or_false -> `Yes
    | { A.s = A.Return (Some ({ desc = A.Call _; _ } as c)); _ } :: _ when or_false && (match test left c with Some ([], _) -> true | _ -> false) -> `Yes
    (* `return isinstance(other, C) and ...` *)
    | { A.s = A.Return (Some { desc = A.BoolOp (A.And, c :: _); _ }); _ } :: _
      when or_false && (match test left c with Some ([], _) -> true | _ -> false) -> `Yes
    | { A.s = A.If (c, body, orelse); _ } :: rest -> (
      let yes, no = Option.value (test left c) ~default:(left, left) in
      match (block yes body, block no orelse) with
      | `No, _ | _, `No -> `No
      | `Yes, `Yes -> `Yes
      | a, b -> block ((if a = `On then yes else []) @ (if b = `On then no else [])) rest)
    (* (what runs before the answer would run in CPython: nothing that calls) *)
    | ({ A.s = A.Assign _ | A.AnnAssign _ | A.Expr _ | A.Pass | A.FunctionDef _; _ } as s) :: rest
      when (match s.s with   (* (only locals: a field or an item assigned is seen after) *)
          | A.Assign (ts, _) -> List.for_all (fun (t : A.expr) -> match t.desc with A.Name _ -> true | _ -> false) ts
          | A.AnnAssign ({ desc = A.Name _; _ }, _, _, _) -> true
          | A.AnnAssign _ -> false
          | _ -> true)
        && not (List.exists (W.exists_expr (fun (e : A.expr) -> match e.desc with A.Call _ | A.Await _ -> true | _ -> false)) (W.stmt_exprs s)) ->
      block left rest
    | _ -> `No in
  block (members t) m.mast.body = `Yes

(* The classes at or below [c] that define a method [name] of their own *)
let rec own_below (c : cls) name =
  let c = generic_of c in
  (* (one of a wider signature than its base's is under a hidden name: Hir.bridges) *)
  let is_it (m : meth) =
    shown_own m.mname = name && not (List.mem_assq m !bridges) in
  (match List.find_opt is_it c.methods with Some m -> [ (c, m) ] | None -> [])
  @ List.concat_map (fun k -> own_below k name) c.subclasses

(* The methods [name] an object of a [c] may have: [c]'s, own or inherited, and those of the classes
   below it *)
let rop_methods (c : cls) name =
  (match find (TClass c) name with Some m -> [ (generic_of m.mcls, m) ] | None -> []) @ List.concat_map (fun k -> own_below k name) (generic_of c).subclasses

(* `a op b` where an object of b's static type may be of a class derived from a's: CPython calls
   that class's __rop__ before a's __op__, where it has another than a's class. Which it is, only
   the objects say: an error, now or once every module is checked (Closed_world). *)
let rec check_reflected_first loc (a : ty) (b : ty) op =
  Option.iter (fun rn -> check_first loc a b (Option.get (binop op)) rn) (reflected op)
(* (of a method and its reflected one: divmod()'s too) *)
and check_first loc (a : ty) (b : ty) n rn =
  match (a, b) with
  | TClass ca, TClass cb when not (ca.cbuiltin || cb.cbuiltin) ->
    let ga = generic_of ca and gb = generic_of cb in
    if subclass ga gb || subclass gb ga then
      Closed_world.check (Printf.sprintf "%s:%s:%s:%s" rn ga.cname gb.cname ga.cmod) (fun () ->
          let own = Option.map (fun (m : meth) -> generic_of m.mcls) (find a rn) in
          let first = List.find_opt (fun ((k : cls), _) -> k != ga && subclass k ga && not (match own with Some o -> o == k | None -> false)) (own_below ga rn) in
          match first with
          | Some (k, _) when subclass k gb || subclass gb k ->
            error loc "%s, a class below %s, defines %s, which CPython calls before %s's %s where the right operand is an object of it: not supported yet"
              (below_name k ca) ca.cname rn ca.cname n
          | _ -> ())
  | _ -> ()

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

(* The order whose method CPython asks the right operand for *)
let mirrored (op : A.cmpop) = match op with A.Lt -> A.Gt | A.Gt -> A.Lt | A.LtE -> A.GtE | A.GtE -> A.LtE | op -> op

(* The runtime function that answers whether b's class is a proper subclass of a's, so that `a < b`
   asks b.__gt__(a) first (Check_comparisons.object_order_of), and whether the program has a call of it: for objects of a class
   that turns out to have none below it, Hold leaves a.__lt__(b) alone *)
let reflected_first = "snakehead::reflected_first"
let any_reflected = ref false

(* The method an order that functools.total_ordering made asks (Total_ordering sets it), else the method itself: the made
   one gives its NotImplemented *)
let order_root : (meth -> meth option) ref = ref (fun _ -> None)
let made_from (m : meth) = Option.value (!order_root m) ~default:m
let declines_order ~given m = declines ~given (made_from m)

(* `a op b`, an order of an object of [ca], where no other than its method [name] is called: an
   error where CPython would ask another, b's mirrored method ([swapped]: b's class has one). *)
let check_order loc (ca : cls) (b : ty) op ~swapped =
  let name = order op and other = order (mirrored op) in
  let ga = generic_of ca in
  match b with
  | TClass cb when not cb.cbuiltin ->
    let gb = generic_of cb in
    let theirs = rop_methods cb other in
    let related = subclass ga gb || subclass gb ga in
    (match List.find_opt (fun ((k : cls), _) -> k != ga && subclass k ga) (own_below gb other) with
     | Some (k, _) when related && not swapped ->
       error loc "%s, a class below %s, defines %s, which CPython calls before %s's %s where the right operand is an object of it: not supported yet (define %s in %s too)"
         (below_name k ca) ca.cname other ca.cname name other cb.cname
     | _ -> ());
    (match List.find_opt (fun (_, m) -> declines_order ~given:(TClass ca) m) theirs with
     | Some ((k : cls), _) when related && swapped && ga.subclasses <> [] ->
       error loc "%s.%s, which CPython calls first where the right operand's class derives from the left's, may return NotImplemented for an object of %s, and CPython would then call %s.%s: not supported yet"
         k.cname other ca.cname ca.cname name
     | _ -> ());
    (match List.find_opt (fun (_, m) -> declines_order ~given:b m) (rop_methods ca name) with
     | Some ((k : cls), _) when List.exists (fun (_, m) -> not (declines_type (TClass ca) (made_from m))) theirs ->
       error loc "%s.%s may return NotImplemented for an object of %s, and CPython would then call %s.%s: not supported yet" k.cname name cb.cname cb.cname other
     | _ -> ())
  | _ -> ()

(* The runtime function `return NotImplemented` of a __eq__ or a __ne__ is: false, and the thread's mark
   that says why. A method that never declines an operand of its parameter's type has none. *)
let decline = "snakehead::decline"
let may_decline_eq (m : meth) =
  (m.mname = "__eq__" || m.mname = "__ne__") && m.mcls.chost = None && not m.mcls.value && declines m

(* `super().__eq__(other)` anywhere but where a __eq__ or a __ne__ returns it ([answer]: as it is): its mark
   is taken away, which the comparison running this would read as its own answer's. Only as a
   statement: Hold refuses a use of the answer, which would be False for a NotImplemented. *)
let undeclined = "snakehead::undeclined"
let rec settles (m : meth) =
  may_decline_eq m || match Option.bind m.mcls.base (fun b -> find_method b m.mname) with Some k -> settles k | None -> false
let rec answer (x : expr) = match x.e with
  | Call (Builtin { info = { bcall = CFunc f; _ }; _ }, [ y ], _) when f = undeclined -> y
  | Call ((Builtin { bk = AnyBox; _ } as b), [ y ], order) -> { x with e = Call (b, [ answer y ], order) }
  | IfExp (c, a, b) -> { x with e = IfExp (c, answer a, answer b) }
  | And xs -> { x with e = And (last_answer xs) }
  | Or xs -> { x with e = Or (last_answer xs) }
  | _ -> x
and last_answer = function [] -> [] | [ x ] -> [ answer x ] | x :: rest -> x :: last_answer rest

(* Whether a checked __eq__ or __ne__ declines: by its own `return NotImplemented`, or as it returns the
   answer of one that does (`return super().__eq__(other)`). Read from its body, which a program's HIR
   read back (-X from-hir) has too, and not from its syntax tree. *)
let body_declines (m : meth) =
  let rec go seen (m : meth) =
    (not (List.memq m seen)) && (m.mname = "__eq__" || m.mname = "__ne__") && m.mcls.chost = None && not m.mcls.value
    && List.exists (exists_stmt (fun (s : stmt) ->
        let rec given (x : expr) = match[@warning "-4"] x.e with
          | Call ((Super k | Method k), _, _) -> go (m :: seen) k
          | Call (Builtin { bk = AnyBox; _ }, [ y ], _) -> given y
          | IfExp (_, a, b) -> given a || given b
          | And xs | Or xs -> given (List.nth xs (List.length xs - 1))
          | _ -> false in
        (match[@warning "-4"] s.s with Return (Some x) -> given x | _ -> false)
        || List.exists (exists_expr (fun (x : expr) ->
            match[@warning "-4"] x.e with
            | Call (Builtin { bk = Dyn "builtin:declined"; _ }, _, _) -> true   (* of dynamic code *)
            | Call (Builtin { info = { bcall = CFunc f; _ }; _ }, _, _) -> f = decline
            | _ -> false)) (stmt_exprs s))) m.mbody in
  go [] m

(* A finally clause of a method that declined runs with the mark put aside ([put_aside], [put_back]: Hold) *)
let put_aside = "snakehead::put_aside"
let put_back = "snakehead::put_back"

(* Whether the program has a method that sets the mark, or a call of undeclined *)
let any_decline = ref false

(* Whether an order's method may decline an operand of its own class, or gives the answer of super()'s that may *)
let rec order_declines (m : meth) =
  List.mem m.mname [ "__lt__"; "__le__"; "__gt__"; "__ge__" ] && m.mcls.chost = None
  && (declines ~given:(TClass m.mcls) m
      || (List.exists (W.exists_expr (fun (e : A.expr) -> match e.desc with
          | A.Attribute ({ desc = A.Call ({ desc = A.Name ("super", _); _ }, _, _); _ }, n) -> n = m.mname
          | _ -> false)) (List.concat_map W.stmt_exprs m.mast.body)
          && match Option.bind m.mcls.base (fun b -> find_method b m.mname) with Some k -> order_declines k | None -> false))

(* Whether == or != of two objects of class [c] may meet a method that declines: the comparison then reads
   that mark (snakehead::asked) *)
let eq_may_decline (c : cls) =
  c.chost = None && (not c.value) && List.exists (fun (_, m) -> body_declines m) (rop_methods c "__eq__" @ rop_methods c "__ne__")

(* Whether `a == b` of an [a] and a [b], of types no object has both of, is False as CPython finds it:
   each class's __eq__, its own, inherited or below, answers NotImplemented or False for the other
   (as the one @dataclass makes does, and the one every object has). The class of a __eq__ that may
   answer otherwise, if there is one. *)
(* (those methods as written: __eq__'s own body is for its class alone where there is such a method beside it) *)
let eq_written (c : cls) =
  let same (k : cls) = let k = generic_of k and c = generic_of c in subclass k c || subclass c k in
  let copies = rop_methods c eq_object @ List.filter (fun (k, _) -> same k) !eq_left_out in
  if copies = [] then rop_methods c "__eq__" else copies
let eq_other_type (a : ty) (b : ty) =
  let one (t : ty) (other : ty) = match t with
    | TClass c ->
      List.find_map (fun ((k : cls), m) -> if declines_type ~or_false:true other m then None else Some k)
        (eq_written c @ rop_methods c "__ne__")
    | _ -> None in
  match one a b with Some k -> Some k | None -> one b a

(* A name, or a field path from one: read twice, it runs nothing and gives the same object. *)
let rec is_path (e : A.expr) = match e.desc with A.Name _ -> true | A.Attribute (b, _) -> is_path b | _ -> false

(* Whether [e] assigns a name itself (`:=`). *)
let rec assigns_name (e : A.expr) =
  (match e.desc with A.NamedExpr _ -> true | _ -> false) || List.exists assigns_name (W.children e)

let is_constant (e : A.expr) =
  match e.desc with
  | A.Constant _ | A.UnaryOp (A.USub, { desc = A.Constant _; _ }) -> true
  | _ -> false

(* Whether [e] may give an object with an __iter__ of its class, so that its type is worth asking
   (Check_comprehensions.iterator_arg): not a built-in's call, nor a display. *)
let rec may_iterate ~builtin (e : A.expr) =
  match e.desc with
  | A.Name _ | A.Attribute _ | A.Subscript _ -> true
  | A.Call ({ desc = A.Name (n, _); _ }, _, _) -> not (builtin n)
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
