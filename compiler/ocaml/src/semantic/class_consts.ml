(* SPDX-License-Identifier: MIT *)
(* The constants of a class body (`NAMES = ["a", "b"]`, `LIMIT: Final = 3`, `T: ClassVar[...] = v`),
   rewritten where a module is loaded.

   A number or a bool written as one (`sides = 3`, `mask = 1 << sides`) stays in the class: a static
   constexpr member (Hir.cls.classvars). Any other value is a module variable (or, where it
   folds, a module constant) under a hidden name, assigned by a statement after the class: CPython
   evaluates it once, when the class statement runs, which is there. The class body keeps the
   name and which variable holds it (Hir.cls.moved). In both, a name the class body bound before
   is read through the class.

   ClassVar[T] of an int, float, bool, Enum or fixed-width type with a constant value is read by
   Decl.class_members as written, and a dataclass's annotated names without ClassVar are its fields. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk
module Diag = Syntax.Diag

(* What the class body's annotation of a constant becomes: one a subclass may give another value, or
   a Final. *)
let const_mark = Names.hidden "class_const"
let final_mark = Names.hidden "class_final"
(* a constant's annotation, as (whether it is Final, the type written beside a number) *)
let mark_of (ann : A.expr) =
  let final n = if n = final_mark then Some true else if n = const_mark then Some false else None in
  match ann.desc with
  | A.Name n -> Option.map (fun f -> (f, None)) (final n)
  | A.Subscript ({ desc = A.Name n; _ }, t) -> Option.map (fun f -> (f, Some t)) (final n)
  | _ -> None

(* Which classes of the program's modules bind each name as a constant, and whether one of them has
   a base: a constant read through an object may be a subclass's only then. By the module's
   C++ name and the class. Lifetime: one program (Front.load_program resets it). *)
let binders : (string, (string * string * bool) list) Hashtbl.t = Hashtbl.create 16

let note_binder md (c : A.classdef) n =
  let l = Option.value (Hashtbl.find_opt binders n) ~default:[] in
  let k = (md, c.cname, c.bases <> []) in
  if not (List.mem k l) then Hashtbl.replace binders n (k :: l)

(* -- the class attributes the program assigns (`C.count += 1`) --

   Any module may assign one, and the module of the class has to know it: such a number is a
   variable too, no member of the class. So a program is loaded again once an assignment of an
   attribute held otherwise is found (Front.load_program). Lifetime of the four: one program. *)

(* the attributes to hold as variables: module, class, name *)
let assigned : (string * string * string, unit) Hashtbl.t = Hashtbl.create 8
(* the assignments found, `N.x = v`, as (N, x), and what `from m import C as D` calls C *)
let targets : (string * string, unit) Hashtbl.t = Hashtbl.create 8
let aliases : (string, string) Hashtbl.t = Hashtbl.create 8
(* the constants that are not Final *)
let changeable : (string * string * string) list ref = ref []

(* those a ClassVar declares, which an object is not given a value of *)
let class_only : (string * string * string, unit) Hashtbl.t = Hashtbl.create 8
(* what objects are given a value of, `o.x = v`: every x *)
let object_targets : (string, unit) Hashtbl.t = Hashtbl.create 8

(* A class's attribute has to be a field of its objects too (Hir.instance_attributes, set before it
   is raised): the program is loaded again. *)
exception Load_again
(* Another: that what was put apart (Apart) cannot stay so. The program is loaded from the start, without *)
exception Together

(* The fields that ordinary classes declare in their bodies, `x: T` alone (Decl.class_members). Lifetime:
   one program. *)
let declared : Hir.field list ref = ref []

(* The classes, by module and name, whose objects the program prints and that no class gives a text: object's __repr__,
   <__main__.C object at 0x...>, written into them when the program is loaded again. Lifetime: one program. *)
let printed_plain : (string * string, unit) Hashtbl.t = Hashtbl.create 4
let print_plain (cs : Hir.cls list) =
  let fresh = List.filter (fun (c : Hir.cls) -> not (Hashtbl.mem printed_plain (c.cmod, c.cname))) cs in
  if fresh <> [] then (List.iter (fun (c : Hir.cls) -> Hashtbl.replace printed_plain (c.cmod, c.cname) ()) fresh; raise Load_again)
(* (at the REPL's prompt every one without: a class whose objects the session has cannot get a method later) *)
let all_plain = ref false
let plain_texts ~md (m : A.module_) : A.module_ =
  let own (s : A.stmt) = match s.s with A.FunctionDef f -> f.fname = "__repr__" | _ -> false in
  let plain (c : A.classdef) =
    Hashtbl.mem printed_plain (md, c.cname) || (!all_plain && c.bases = [] && c.cdecorators = [] && not (List.exists own c.cbody)) in
  (* (by an import too, and any of them where one is of a module's every name) *)
  let rec imports n (s : A.stmt) = (match s.s with
      | A.Import als | A.ImportFrom (_, als, _) ->
        List.exists (fun (a : A.alias) -> a.aname = "*" || Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname)) = n) als
      | _ -> false) || List.exists (List.exists (imports n)) (Syntax.Ast_walk.blocks s) in
  let defined n = Syntax.Ast_walk.binding_sites m.body n > 0 || List.exists (imports n) m.body in
  if Hashtbl.length printed_plain = 0 && not !all_plain then m
  else { A.body = List.map (fun (s : A.stmt) -> match s.s with
      | A.ClassDef c when plain c ->
        let text = "\"<\" + type(self).__module__ + \".\" + type(self).__qualname__ + \" object at \" + hex(id(self)) + \">\"" in
        let value = Syntax.Parse.expr_of_string text 0 (String.length text) s.sloc.line (- s.sloc.col) in
        (* (the built-in ones, whatever the module defines by those names) *)
        let value = Syntax.Ctxmgr.map_expr (fun (e : A.expr) -> match e.desc with
            | A.Name ("type" | "hex" | "id" as n) when defined n -> { e with desc = A.Name (Context.Hidden.builtin n) }
            | _ -> e) value in
        let arg = { A.name = "self"; annotation = None; aloc = s.sloc } in
        let fargs = { A.posonlyargs = []; args = [ arg ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
        let def = { A.sloc = s.sloc; s = A.FunctionDef { A.fname = "__repr__"; fargs; body = [ { A.sloc = s.sloc; s = A.Return (Some value) } ]; decorators = [];
                                                         returns = Some (A.mk (A.Name "str") s.sloc); type_params = []; is_async = false } } in
        { s with s = A.ClassDef { c with cbody = c.cbody @ [ def ] } }
      | _ -> s) m.body }

(* The attributes with a hint and a value in the body of a class of dynamic code (x: int = 1) that something stores: in the next load
   they are what `x = 1` is there. By the class's name and the attribute's: the type, where it is a plain one, for what conflicts with the
   hint (Hint_conflicts). Lifetime: one program. *)
let stored_hinted : (string * string, Hir.ty option) Hashtbl.t = Hashtbl.create 4

(* Whether o[a:b] of dynamic code may give a class of the program a slice object: each such module that writes a slice
   imports the class (stdlib/_dyn_slice.py) when the program is loaded again. Lifetime: one program. *)
let slices = ref false
let slices_at_load = ref false   (* its value as this load began *)
let slices_asked () = !slices && not !slices_at_load   (* whether this load found that the next is with them *)
let slice_name = "_snk_slice"
let need_slices () = slices := true; if not !slices_at_load then raise Load_again
let slice_objects (m : A.module_) : A.module_ =
  let module I = Syntax.Implicit_import in
  let named = I.(reads "slice" m.body || annotates "slice" m.body) && not (I.binds "slice" m.body) in
  let written = !slices_at_load && (let found = ref false in
                            List.iter (fun s -> ignore (Syntax.Ctxmgr.map_stmt (fun (e : A.expr) -> (match e.desc with A.Slice _ -> found := true | _ -> ()); e) s)) m.body;
                            !found) in
  let import n body = I.add ~m:"_dyn_slice" ~as_:n "slice" body in
  (* (a module whose names nothing reads is not loaded) *)
  let read (body : A.stmt list) = match body with s :: _ -> body @ [ { s with s = A.Expr (A.mk (A.Name slice_name) s.sloc) } ] | [] -> body in
  let body = if written then import slice_name (read m.body) else m.body in
  { A.body = if named then import "slice" body else body }

(* the same of the standard library's own text, and what that makes so: classes are told by their bare names here, and a class
   of the program may have the name of one of its *)
let own_targets : (string * string, unit) Hashtbl.t = Hashtbl.create 8
let own_aliases : (string, string) Hashtbl.t = Hashtbl.create 8
let own_objects : (string, unit) Hashtbl.t = Hashtbl.create 8
let own : (string * string * string, unit) Hashtbl.t = Hashtbl.create 8

(* [first]: not where the program is taken again with more Anys: what the standard library's own text makes so stays then, or
   each such round would load the program as often again to find it *)
let reset ~again ~first =
  if not again && first then slices := false;
  slices_at_load := !slices;
  Syntax.Docs.asked_at_load := !Syntax.Docs.asked;
  declared := [];
  if not again then begin
    if first then (Hashtbl.reset own; Hashtbl.reset printed_plain);
    let keep k v = if Hashtbl.mem own k then Some v else None in
    Hashtbl.filter_map_inplace keep assigned; Hashtbl.filter_map_inplace keep Hir.instance_attributes
  end;
  Hashtbl.reset class_only; Hashtbl.reset object_targets;
  Hashtbl.reset binders; Hashtbl.reset targets; Hashtbl.reset aliases; changeable := [];
  Hashtbl.reset own_targets; Hashtbl.reset own_aliases; Hashtbl.reset own_objects

let note_assignments ~standard (m : A.module_) =
  let note k = Hashtbl.replace targets k (); if standard then Hashtbl.replace own_targets k () in
  let rec target (t : A.expr) = match t.desc with
    | A.Attribute ({ desc = A.Name n | A.Attribute (_, n); _ }, x) -> 
      note (n, x); Hashtbl.replace object_targets x (); if standard then Hashtbl.replace own_objects x ()
    | A.Tuple xs | A.List xs -> List.iter target xs
    | A.Starred x -> target x
    | _ -> () in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.Assign (ts, _) -> List.iter target ts
     | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> target t
     | A.With (items, _) -> List.iter (fun (it : A.withitem) -> Option.iter target it.optional_vars) items
     | A.ImportFrom (_, names, _) ->
       List.iter (fun (a : A.alias) -> Option.iter (fun n ->
           Hashtbl.add aliases n a.aname; if standard then Hashtbl.add own_aliases n a.aname) a.asname) names
     | A.FunctionDef f -> List.iter stmt f.body
     | A.ClassDef c -> List.iter stmt c.cbody; List.iter (class_method c) c.cbody
     | _ -> ());
    List.iter (List.iter stmt) (W.blocks s)
  (* cls.x = v in a class method: the class's (Check_assign.class_attr_target) *)
  and class_method (c : A.classdef) (s : A.stmt) =
    match s.s with
    | A.FunctionDef { decorators; fargs = { posonlyargs = []; args = first :: _; _ }; body; _ }
      when List.exists (fun (d : A.expr) -> d.desc = A.Name "classmethod") decorators ->
      let rec own (t : A.expr) = match t.desc with
        | A.Attribute ({ desc = A.Name n; _ }, x) when n = first.name -> note (c.cname, x)
        | A.Tuple xs | A.List xs -> List.iter own xs
        | A.Starred x -> own x
        | _ -> () in
      let rec inside (s : A.stmt) =
        (match s.s with
         | A.Assign (ts, _) -> List.iter own ts
         | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> own t
         | A.With (items, _) -> List.iter (fun (it : A.withitem) -> Option.iter own it.optional_vars) items
         | _ -> ());
        List.iter (List.iter inside) (W.blocks s) in
      List.iter inside body
    | _ -> () in
  List.iter stmt m.body

(* Whether an assignment was found of an attribute not held as a variable yet *)
let found_assigned () =
  let met targets aliases (_, c, x) =
    Hashtbl.mem targets (c, x) || Hashtbl.fold (fun n a acc -> acc || (a = c && Hashtbl.mem targets (n, x))) aliases false in
  let more = List.filter (fun k -> not (Hashtbl.mem assigned k) && met targets aliases k) !changeable in
  List.iter (fun k -> Hashtbl.replace assigned k (); if met own_targets own_aliases k then Hashtbl.replace own k ()) more;
  more <> []

(* The attribute [x] of class [c] is given to an object: it, and the other attributes of [c] that
   some object is given one of, are fields too when the program is loaded again *)
let make_instance_attribute ~standard md c x =
  let mine = List.filter_map (fun (m, k, y) -> if m = md && k = c && Hashtbl.mem object_targets y then Some y else None) !changeable in
  List.iter (fun y ->
      if not (Hashtbl.mem class_only (md, c, y) || Hashtbl.mem assigned (md, c, y)) then begin
        Hashtbl.replace Hir.instance_attributes (md, c, y) ();
        if standard && (y = x || Hashtbl.mem own_objects y) then Hashtbl.replace own (md, c, y) ()
      end) (x :: mine);
  raise Load_again

(* What a module's tree goes by here (Front_units.key_now): its attributes held as variables and as fields, its classes given a text *)
type held = { as_variables : (string * string) list; as_fields : (string * string) list; texts : string list; every_text : bool }
let held ~md =
  let mine t = List.sort compare (Hashtbl.fold (fun (m, c, x) () l -> if m = md then (c, x) :: l else l) t []) in
  { as_variables = mine assigned; as_fields = mine Hir.instance_attributes;
    texts = List.sort compare (Hashtbl.fold (fun (m, c) () l -> if m = md then c :: l else l) printed_plain []); every_text = !all_plain }

(* What the rewriting of a module's classes told the others, to be told again in a load that takes the tree of the one before (Front_load.take_kept) *)
type told = { t_binders : (string * (string * string * bool) list) list; t_changeable : (string * string * string) list; t_only : (string * string * string) list }
let told ~md =
  { t_binders = List.sort compare (Hashtbl.fold (fun n l acc -> match List.filter (fun (m, _, _) -> m = md) l with [] -> acc | mine -> (n, mine) :: acc) binders []);
    t_changeable = List.filter (fun (m, _, _) -> m = md) !changeable;
    t_only = List.sort compare (Hashtbl.fold (fun ((m, _, _) as k) () l -> if m = md then k :: l else l) class_only []) }
let tell t =
  List.iter (fun (n, mine) ->
      let l = Option.value (Hashtbl.find_opt binders n) ~default:[] in
      Hashtbl.replace binders n (List.filter (fun k -> not (List.mem k l)) mine @ l)) t.t_binders;
  changeable := t.t_changeable @ !changeable;
  List.iter (fun k -> Hashtbl.replace class_only k ()) t.t_only

(* The class and the constant a hidden name holds. Lifetime: the process. *)
let constant_of : (string, string * string) Hashtbl.t = Hashtbl.create 16

(* The hidden class method that gives a constant's value for the class of the object it is called
   on (Check_names.const_getter), [depth] that of the class it is made for *)
let getter n depth = Names.hidden (Printf.sprintf "get%d_%s" depth n)

let is_getter n = String.starts_with ~prefix:(Names.hidden "get") n

(* The constant's name of a getter's *)
let getter_of n =
  Option.map (fun i -> String.sub n (i + 1) (String.length n - i - 1)) (String.index_opt n '_')

(* Whether two classes of the program bind [n], one of them below some class. *)
let open_ended = ref false   (* the REPL: a later chunk may add a class *)

(* The modules of the classes below the program's that a module loaded while it runs derives from (Driver.Adapters), and the
   classes that have one there, by C++ module and name: such a class may be given any constant later. Lifetime: one program *)
let adapter_prefix = "_snakehead_sub"
let is_adapter md = String.starts_with ~prefix:adapter_prefix md
let adapted : (string * string, unit) Hashtbl.t = Hashtbl.create 8

let maybe_overridden n =
  !open_ended
  || match Hashtbl.find_opt binders n with
  | Some (_ :: _ :: _ as l) -> List.exists (fun (_, _, based) -> based) l
  | _ -> false

(* [e] with the names the class body bound before ([bound]) read through class [c]. The body of a
   lambda or a comprehension (but its first iterable) does not see them, as in CPython. *)
let rec through_class c bound (e : A.expr) : A.expr =
  let go = through_class c bound in
  let gens = function
    | [] -> []
    | (g : A.comprehension) :: rest -> { g with iter = go g.iter } :: rest in
  let kws = List.map (fun (k : A.keyword) -> { k with value = go k.value }) in
  let mk d = { e with desc = d } in
  match e.desc with
  | A.Name n when List.mem n bound -> mk (A.Attribute (A.mk (A.Name c) e.loc, n))
  | A.Name _ | A.Constant _ -> e
  (* (a lambda's defaults are evaluated in the class body, what it reads when it is called is not the class's) *)
  | A.Lambda (a, b) -> mk (A.Lambda ({ a with defaults = List.map go a.defaults; kw_defaults = List.map (Option.map go) a.kw_defaults }, b))
  | A.BoolOp (o, xs) -> mk (A.BoolOp (o, List.map go xs))
  | A.List xs -> mk (A.List (List.map go xs))
  | A.Tuple xs -> mk (A.Tuple (List.map go xs))
  | A.Set xs -> mk (A.Set (List.map go xs))
  | A.JoinedStr xs -> mk (A.JoinedStr (List.map go xs))
  | A.BinOp (a, o, b) -> mk (A.BinOp (go a, o, go b))
  | A.Subscript (a, b) -> mk (A.Subscript (go a, go b))
  | A.UnaryOp (o, a) -> mk (A.UnaryOp (o, go a))
  | A.Attribute (a, n) -> mk (A.Attribute (go a, n))
  | A.Starred a -> mk (A.Starred (go a))
  | A.IfExp (a, b, d) -> mk (A.IfExp (go a, go b, go d))
  | A.Compare (a, ops, cs) -> mk (A.Compare (go a, ops, List.map go cs))
  | A.Call (f, args, ks) -> mk (A.Call (go f, List.map go args, kws ks))
  | A.FormattedValue (v, conv, spec) -> mk (A.FormattedValue (go v, conv, Option.map go spec))
  | A.Slice (a, b, d) -> mk (A.Slice (Option.map go a, Option.map go b, Option.map go d))
  | A.Dict (ks, vs) -> mk (A.Dict (List.map (Option.map go) ks, List.map go vs))
  | A.ListComp (x, gs) -> mk (A.ListComp (x, gens gs))
  | A.SetComp (x, gs) -> mk (A.SetComp (x, gens gs))
  | A.GeneratorExp (x, gs) -> mk (A.GeneratorExp (x, gens gs))
  | A.DictComp (k, v, gs) -> mk (A.DictComp (k, v, gens gs))
  | A.NamedExpr _ | A.Yield _ | A.YieldFrom _ | A.Await _ -> e

(* [finals]: the module's constants bound before the class, with their values; [enum]: whether a name
   is an Enum of the module *)
let class_ ~const_shape ~md ~taken ~finals ~enum (c : A.classdef) (s : A.stmt) : A.stmt list =
  let dataclass = List.exists (fun (d : A.expr) -> match d.desc with
      | A.Name "dataclass" | A.Call ({ desc = A.Name "dataclass"; _ }, _, _) -> true | _ -> false) c.cdecorators in
  let bound = ref [] and numbers = ref [] and after = ref [] in
  (* the type of a number or a bool written as one, of such constants of the class, where C++
     has it as a constant expression: not a true division, a float's // and %, or arithmetic on
     bools *)
  let rec kind (e : A.expr) =
    match e.desc with
    | A.Constant (A.Int _) -> Some `Int
    | A.Constant (A.Float _) -> Some `Float
    | A.Constant (A.Bool _) -> Some `Bool
    | A.Name n when List.mem_assoc n !numbers -> kind (List.assoc n !numbers)
    | A.Name n when not (List.mem n !bound) -> Option.bind (List.assoc_opt n finals) kind
    | A.UnaryOp (o, x) -> (
      match o, kind x with
      | (A.USub | A.UAdd), ((Some (`Int | `Float)) as k) -> k
      | A.Invert, Some `Int -> Some `Int
      | _ -> None)
    | A.BinOp (a, o, b) -> (
      match o, kind a, kind b with
      | (A.Add | A.Sub | A.Mult | A.FloorDiv | A.Mod | A.LShift | A.RShift | A.BitOr | A.BitAnd | A.BitXor), Some `Int, Some `Int -> Some `Int
      | A.Pow, Some `Int, Some `Int when (match b.desc with A.Constant _ -> true | _ -> false) -> Some `Int   (* (not negative) *)
      | (A.Add | A.Sub | A.Mult), Some (`Int | `Float), Some (`Int | `Float) -> Some `Float
      | (A.BitOr | A.BitAnd | A.BitXor), Some `Bool, Some `Bool -> Some `Bool
      | _ -> None)
    | _ -> None in
  let number e = kind e <> None in
  (* such an expression, with the constants it names written out: the class statement cannot read
     the class *)
  let rec written (e : A.expr) =
    match e.desc with
    | A.Name n when List.mem_assoc n !numbers -> { (List.assoc n !numbers : A.expr) with loc = e.loc }
    | A.UnaryOp (o, x) -> { e with desc = A.UnaryOp (o, written x) }
    | A.BinOp (a, o, b) -> { e with desc = A.BinOp (written a, o, written b) }
    | _ -> e in
  let is_assigned n = !open_ended || Hashtbl.mem assigned (md, c.cname, n) in
  let is_objects n = Hashtbl.mem Hir.instance_attributes (md, c.cname, n) in
  let scalar_ann (a : A.expr) = match a.desc with A.Name ("int" | "float" | "bool") -> true | _ -> false in
  (* [ann]: its type as annotated, if one is *)
  let constant (st : A.stmt) n nloc ~final ann (v : A.expr) =
    if List.mem n !bound then Diag.error st.sloc "%s is assigned twice in the body of class %s: not supported yet" n c.cname;
    let value = through_class c.cname !bound v in
    let mark = A.mk (A.Name (if final then final_mark else const_mark)) nloc in
    bound := n :: !bound;
    note_binder md c n;
    let target = A.mk (A.Name n) nloc in
    if not final then changeable := (md, c.cname, n) :: !changeable;
    let varies = not final && is_assigned n in
    if (not varies) && not (is_objects n) && c.ctype_params = [] && number v && (match ann with None -> true | Some a -> scalar_ann a) && not (W.always_raises v) then begin
      let value = written v in
      numbers := (n, value) :: !numbers;
      let mark = match ann with Some t -> A.mk (A.Subscript (mark, t)) nloc | None -> mark in
      { st with s = A.AnnAssign (target, mark, Some value, true) }
    end
    else begin
      let rec fresh k =
        let h = Syntax.Made.name Syntax.Made.class_const ([ c.cname; n ] @ (if k = 0 then [] else [ string_of_int k ])) in
        if Hashtbl.mem taken h then fresh (k + 1) else h in
      let h = fresh 0 in
      Hashtbl.replace taken h ();
      Hashtbl.replace Diag.shown_names h (c.cname ^ "." ^ n);
      Hashtbl.replace constant_of h (c.cname, n);
      let var = A.mk (A.Name h) nloc in
      let reads_class = value != v && W.exists_expr (fun (x : A.expr) -> match x.desc with
          | A.Attribute ({ desc = A.Name k; _ }, m) -> k = c.cname && List.mem m !bound | _ -> false) value in
      if varies then Hashtbl.replace Hir.rebound_vars (md, h) ();
      let assign = match ann with
        | None when varies -> A.Assign ([ var ], value)
        | Some a -> A.AnnAssign (var, a, Some value, true)
        (* (not a module constant where it reads the class, whose constants are declared after those) *)
        | None when reads_class -> A.Assign ([ var ], value)
        (* (nothing in it yet, `items = []`: what it holds is inferred, as a module variable's is: Check_inferred.partial_value) *)
        | None when W.empty_holder value || W.displays_lambda value -> A.Assign ([ var ], value)
        (* (nor where it is an expression the constant declarations do not take: a name's or an
           attribute's value, None, bytes, arithmetic) *)
        | None when (match value.desc with A.Attribute ({ desc = A.Name e; _ }, _) when enum e -> false | A.Constant (A.Bytes _ | A.None_) | A.Name _ | A.Attribute _ | A.BinOp _ | A.UnaryOp _ -> true | _ -> false) ->
          A.Assign ([ var ], value)
        | None -> A.AnnAssign (var, A.mk (A.Name "Final") nloc, Some value, true) in
      after := { st with s = assign } :: !after;
      (* the type of the objects' own (Decl.class_members) *)
      let ann = match ann, value.desc with
        | None, _ when number v -> Some (A.mk (A.Name (match kind v with Some `Int -> "int" | Some `Bool -> "bool" | _ -> "float")) nloc)
        | None, A.Constant (A.Str _) -> Some (A.mk (A.Name "str") nloc)
        | None, A.Constant (A.Bytes _) -> Some (A.mk (A.Name "bytes") nloc)
        (* (an empty one: its own kind stands for the type that inference finds, Decl.empty_attribute) *)
        | None, _ when W.empty_or_none value -> Some value
        | _ -> ann in
      let mark = match ann with
        | Some t when is_objects n -> A.mk (A.Subscript (mark, t)) nloc
        | _ -> mark in
      { st with s = A.AnnAssign (target, mark, Some (A.mk (A.Name h) nloc), true) }
    end in
  let name (a : A.expr) = match a.desc with
    | A.Name n -> Some n
    | A.Attribute ({ desc = A.Name "typing"; _ }, n) -> Some n
    | _ -> None in
  let wrapped (a : A.expr) = match a.desc with
    | A.Subscript (w, t) -> Option.map (fun n -> (n, Some t)) (name w)
    | _ -> Option.map (fun n -> (n, None)) (name a) in
  let kept_classvar (t : A.expr) (v : A.expr) =
    (* a scalar or an Enum's member: Decl.class_members' own *)
    (match t.desc with A.Name ("str" | "bytes") -> false | A.Name _ | A.Attribute _ -> true | _ -> false)
    && (match v.desc with A.Constant (A.Str _ | A.Bytes _ | A.None_) -> false | _ -> true)
    && const_shape v && c.ctype_params = []
    && (number v || not (W.exists_expr (fun (x : A.expr) -> match x.desc with A.BinOp _ | A.UnaryOp _ -> true | _ -> false) v))
    && not (List.exists (fun n -> W.exists_expr (fun (x : A.expr) -> x.desc = A.Name n) v && not (List.mem_assoc n !numbers)) !bound) in
  let cbody = List.map (fun (st : A.stmt) ->
      match st.s with
      | A.Assign ([ { desc = A.Name n; loc } ], v) when not (String.length n > 4 && String.starts_with ~prefix:"__" n && String.ends_with ~suffix:"__" n) -> constant st n loc ~final:false None v
      | A.AnnAssign ({ desc = A.Name n; loc }, ann, Some v, _) when n <> "__slots__" -> (
        match wrapped ann with
        | Some ("ClassVar", None) -> Hashtbl.replace class_only (md, c.cname, n) (); constant st n loc ~final:false None v
        | Some ("ClassVar", Some t) -> (
          Hashtbl.replace class_only (md, c.cname, n) ();
          match wrapped t with
          | Some ("Final", t) -> constant st n loc ~final:true t v
          | _ when kept_classvar t v && not (is_assigned n || is_objects n) ->
            changeable := (md, c.cname, n) :: !changeable;
            bound := n :: !bound;
            note_binder md c n;
            { st with s = A.AnnAssign (A.mk (A.Name n) loc, ann, Some (written v), true) }
          | _ -> constant st n loc ~final:false (Some t) v)
        | Some ("Final", _) when dataclass ->
          Diag.error st.sloc "%s: Final of a dataclass is a field to dataclasses: not supported yet; write ClassVar[Final[...]] for a constant of the class" n
        | Some ("Final", t) -> constant st n loc ~final:true t v
        | _ when not dataclass -> constant st n loc ~final:false (Some ann) v
        | _ -> st)
      | _ -> st) c.cbody in
  { s with s = A.ClassDef { c with cbody } } :: List.rev !after

(* A class body's `x: T` with `x = v` after it, as `x: T = v` (not a dataclass's, where v is a field's default) *)
let declared_first (c : A.classdef) =
  let binds n (s : A.stmt) = match s.s with A.Assign ([ { desc = A.Name m; _ } ], _) -> m = n | _ -> false in
  let dataclass = List.exists (fun (d : A.expr) -> match d.desc with
      | A.Name "dataclass" | A.Call ({ desc = A.Name "dataclass"; _ }, _, _) -> true | _ -> false) c.cdecorators in
  let rec go hints = function
    | [] -> []
    | ({ A.s = A.AnnAssign ({ desc = A.Name n; _ }, t, None, _); _ }) :: rest when List.exists (binds n) rest -> go ((n, t) :: hints) rest
    | ({ A.s = A.Assign ([ ({ desc = A.Name n; _ } as x) ], v); _ } as s) :: rest when List.mem_assoc n hints ->
      { s with s = A.AnnAssign (x, List.assoc n hints, Some v, true) } :: go (List.remove_assoc n hints) rest
    | s :: rest -> s :: go hints rest in
  if dataclass then c else { c with cbody = go [] c.cbody }

(* A class body's `A, B = 0, 1` and `A = B = 0`, each as an assignment a name. *)
let single_targets (c : A.classdef) =
  let rec pairs (t : A.expr) (v : A.expr) = match t.desc, v.desc with
    | A.Name _, _ -> Some [ (t, v) ]
    | (A.Tuple ts | A.List ts), (A.Tuple vs | A.List vs) when List.length ts = List.length vs ->
      List.fold_right2 (fun t v rest -> match pairs t v, rest with Some a, Some b -> Some (a @ b) | _ -> None) ts vs (Some [])
    | _ -> None in
  let reads (t : A.expr) v = W.exists_expr (fun (x : A.expr) -> x.desc = t.desc) v in
  let one (st : A.stmt) =
    let assign (t, v) = { st with s = A.Assign ([ t ], v) } in
    match st.s with
    | A.Assign ([ { desc = A.Tuple _ | A.List _; _ } as t ], v) -> (
      match pairs t v with
      | Some ps ->
        (* every value is read before the first name is bound *)
        ignore (List.fold_left (fun before (t, (v : A.expr)) ->
            if List.exists (fun b -> reads b v) before then
              Diag.error v.loc "a value of this assignment reads a name it binds: not supported yet in a class body";
            t :: before) [] ps);
        List.map assign ps
      | None -> [ st ])
    | A.Assign (({ desc = A.Name _; _ } as first) :: (_ :: _ as more), v) when List.for_all (fun (t : A.expr) -> match t.desc with A.Name _ -> true | _ -> false) more ->
      let again = match v.desc with A.Constant _ -> v | _ -> first in
      assign (first, v) :: List.map (fun t -> assign (t, again)) more
    | _ -> [ st ] in
  { c with cbody = List.concat_map one c.cbody }

(* A name of a class's body that is both a value and a method (a property): CPython keeps the later, and here each
   would live on, the value as a variable of the module. And a field that a method sets by the name of a method, which
   the field hides in CPython. (Not where the value is made of the method, `x = staticmethod(x)`, which has an error of its
   own; a property is set by its setter; dynamic code asks as it runs, Check_attributes.stored_over; the fields of a dataclass and of a base class: Check.one_name.) *)
let one_meaning ~dynamic (m : A.module_) =
  let rec stmt (s : A.stmt) = match s.s with
    | A.ClassDef c ->
      let reads n v = W.exists_expr (fun (x : A.expr) -> x.desc = A.Name n) v in
      let values = List.concat_map (fun (s : A.stmt) -> match s.s with
          | A.Assign (ts, v) -> List.filter_map (fun n -> if reads n v then None else Some (n, s.sloc)) (List.concat_map W.target_names ts)
          | A.AnnAssign ({ desc = A.Name n; _ }, _, Some v, _) when not (reads n v) -> [ (n, s.sloc) ]
          | _ -> []) c.cbody in
      let set (s : A.stmt) = match s.s with
        | A.FunctionDef { fargs = { posonlyargs = self :: _; _ } | { posonlyargs = []; args = self :: _; _ }; body; _ } ->
          let rec target (t : A.expr) = match t.desc with
            | A.Attribute ({ desc = A.Name n; _ }, x) when n = self.name -> [ (x, t.loc) ]
            | A.Tuple ts | A.List ts -> List.concat_map target ts
            | A.Starred t -> target t
            | _ -> [] in
          let rec stmt (s : A.stmt) =
            (match s.s with
             | A.Assign (ts, _) -> List.concat_map target ts
             | A.AnnAssign (t, _, _, _) -> target t
             | _ -> []) @ List.concat_map (List.concat_map stmt) (W.blocks s) in
          List.concat_map stmt body
        | _ -> [] in
      let fields = List.concat_map set c.cbody in
      let decorated f (s : A.stmt) = match s.s with A.FunctionDef g -> g.fname = f && g.decorators <> [] | _ -> false in
      List.iter (fun (s : A.stmt) -> match s.s with
          | A.FunctionDef f ->
            let both kind (l : A.loc) =
              let property = List.exists (fun (d : A.expr) -> match d.desc with A.Name "property" -> true | _ -> false) f.decorators in
              Syntax.Diag.error (if l.line > s.sloc.line then l else s.sloc) "%s is a %s of the class %s (line %d) and a %s of it (line %d): not supported yet, give one of them another name"
                f.fname kind c.cname l.line (if property then "property" else "method") s.sloc.line in
            Option.iter (both "value") (List.assoc_opt f.fname values);
            (* (a decorator may make a property, or another thing that takes an assignment) *)
            if not (dynamic || List.exists (decorated f.fname) c.cbody) then Option.iter (both "field") (List.assoc_opt f.fname fields)
          | _ -> ()) c.cbody;
      List.iter stmt c.cbody
    | A.FunctionDef f -> List.iter stmt f.body
    | _ -> List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt m.body

let unpacked (m : A.module_) =
  { A.body = List.map (fun (s : A.stmt) -> match s.s with
        | A.ClassDef c -> { s with s = A.ClassDef (declared_first (single_targets c)) }
        | _ -> s) m.body }

(* The module [m] ([md] its C++ name) with its classes' constants rewritten; not those of the
   classes whose bodies are read otherwise (an Enum's members, a NamedTuple's, a TypedDict's and a
   Protocol's names). *)
let module_ ~const_shape ~md (m : A.module_) : A.module_ =
  note_assignments ~standard:(Stdmods.in_dir !Syntax.Diag.file) m;
  let m = unpacked m in
  let taken = Hashtbl.create 8 in
  let classes = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c -> Some (c.cname, c) | _ -> None) m.body in
  (* what a name the module imports is in its module (`from enum import Enum as E`) *)
  let imported n =
    List.find_map (fun (s : A.stmt) -> match s.s with
        | A.ImportFrom (Some ("enum" | "typing"), aliases, 0) ->
          List.find_map (fun (a : A.alias) -> if a.asname = Some n then Some a.aname else None) aliases
        | _ -> None) m.body in
  let rec structural depth (c : A.classdef) =
    depth > 0
    && List.exists (fun (b : A.expr) ->
        let n = match b.desc with A.Name n -> Option.value (imported n) ~default:n | A.Attribute (_, n) -> n | _ -> "" in
        List.mem n [ "Enum"; "IntEnum"; "StrEnum"; "Flag"; "IntFlag"; "NamedTuple"; "TypedDict"; "Protocol" ]
        || (match List.assoc_opt n classes with Some k -> structural (depth - 1) k | None -> false)) c.bases in
  let enum n = match List.assoc_opt n classes with
    | Some k -> List.exists (fun (b : A.expr) -> match b.desc with A.Name ("Enum" | "IntEnum" | "StrEnum" | "Flag" | "IntFlag") -> true | _ -> false) k.bases
    | None -> false in
  let finals = ref [] in
  { A.body = List.concat_map (fun (s : A.stmt) ->
        Option.iter (fun d -> finals := d :: !finals) (W.final_scalar s);
        match s.s with
        | A.ClassDef c when not (structural (List.length m.body) c) -> class_ ~const_shape ~md ~taken ~finals:!finals ~enum c s
        | _ -> [ s ]) m.body }
