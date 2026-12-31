(* SPDX-License-Identifier: MIT *)
(* Ordinary classes held by value (docs/design/value-classes.md): a class whose __init__ only copies its parameters into
   fields that are values, and whose objects nothing in the program can tell from copies of them, is checked again as the
   frozen dataclass it could have been written as.

   The program is checked as it is first, so that what it is refused or warned for does not depend on this. [choose] then
   takes the classes of the right shape (by their trees) and walks the checked program: a class stays only while each use of
   its objects is one that is listed here as allowed. A use that is missing from the list costs speed; a list of what
   disqualifies would, with a gap, change what a program prints. *)

open Hir
module A = H1.Tree
module W = H1.Walk
module S = Syntax.Ast
module SW = Syntax.Ast_walk

(* `snakehead build` and `run` of a program without a host, which the compiler sees whole (Driver.Build), and the report *)
let enabled = ref false

(* SNAKEHEAD_VALUE_CLASSES: off, or check (the tests'): a second check that fails is the compiler's fault *)
let setting () = Sys.getenv_opt "SNAKEHEAD_VALUE_CLASSES"

(* A control (snakehead-formal --hold): classes of the right shape held by value whatever the walk says of them *)
let forced : string list ref = ref []

(* A module's tree, and its names *)
type unit_ = { cname : string; ast : A.module_ }

(* What became of a class: its bytes, or why it is an object and where that is said (a file and a line) *)
type verdict = Value of int | Object of string * (string * A.loc) option

(* Each ordinary class of the program with an __init__: its module and name, its place, what became of it. For the report. *)
let report : ((string * string) * A.loc * verdict) list ref = ref []

(* -- the shape, by the tree ------------------------------------------------------------------- *)

let refused_methods =
  [ "__new__"; "__del__"; "__setattr__"; "__delattr__"; "__getattr__"; "__getattribute__"; "__init_subclass__"; "__set_name__"; "__post_init__" ]

let is_docstring (s : A.stmt) = match s.s with A.Expr { desc = A.Constant (A.Str _); _ } -> true | _ -> false

let init_of (c : A.classdef) =
  List.find_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f when f.fname = "__init__" -> Some f | _ -> None) c.cbody

(* The fields of an __init__ that only copies: each parameter after self with its annotation, its default and the place it is
   stored at; or why it does not. *)
let copied (f : A.funcdef) =
  let a = f.fargs in
  if f.decorators <> [] || f.is_async || a.vararg <> None || a.kwarg <> None || a.kwonlyargs <> [] || a.posonlyargs <> [] then
    Error "its __init__ has other parameters than plain ones"
  else match a.args with
    | [] | [ _ ] -> Error "its __init__ takes nothing"
    | self :: params ->
      let body = List.filter (fun s -> not (is_docstring s)) f.body in
      let store (s : A.stmt) =
        let of_ (t : A.expr) (v : A.expr) =
          match (t.desc, v.desc) with
          | A.Attribute ({ desc = A.Name (o, _); _ }, x), A.Name (p, _) when o = self.name && x = p -> Some (p, s.sloc)
          | _ -> None in
        match s.s with
        | A.Assign ([ t ], v) -> of_ t v
        | A.AnnAssign (t, ann, Some v, _) -> (
          (* (an annotation that is not the parameter's would convert) *)
          match of_ t v with
          | Some (p, l) when List.exists (fun (q : A.arg) -> q.name = p && match q.annotation with
              | Some b -> Syntax.Decorate.same b ann | None -> false) params -> Some (p, l)
          | _ -> None)
        | _ -> None in
      let stores = List.map store body in
      if List.mem None stores then Error "its __init__ does more than copy its parameters into fields of their names"
      else begin
        let stores = List.filter_map Fun.id stores in
        let names = List.map (fun (p : A.arg) -> p.name) params in
        if List.sort compare (List.map fst stores) <> List.sort compare names then Error "its __init__ does not store each parameter once"
        else if List.exists (fun (p : A.arg) -> p.annotation = None) params then Error "a parameter of its __init__ has no type"
        else begin
          let constant (d : A.expr) = match d.desc with
            | A.Constant (A.Int _ | A.Float _ | A.Bool _) | A.UnaryOp (A.USub, { desc = A.Constant (A.Int _ | A.Float _); _ }) -> true
            | _ -> false in
          if not (List.for_all constant a.defaults) then Error "a default of its __init__ is no number"
          else begin
            let n = List.length params and k = List.length a.defaults in
            Ok (List.mapi (fun i (p : A.arg) ->
                (p.name, Option.get p.annotation, (if i >= n - k then Some (List.nth a.defaults (i - (n - k))) else None), List.assoc p.name stores)) params)
          end
        end
      end

(* A store to a field of the first parameter in a method (not the only way to change one: the walk sees every store by its
   type; this spares most classes that change the second check) *)
let stores_own (f : A.funcdef) =
  match f.fargs.posonlyargs @ f.fargs.args with
  | [] -> None
  | self :: _ ->
    let own (t : A.expr) = W.exists_expr (fun (t : A.expr) -> match t.desc with A.Attribute ({ desc = A.Name (o, _); _ }, _) -> o = self.name | _ -> false) t in
    let rec at (s : A.stmt) =
      let hit = match s.s with
        | A.Assign (ts, _) -> List.exists (fun (t : A.expr) -> match t.desc with A.Attribute _ | A.Tuple _ | A.List _ -> own t | _ -> false) ts
        | A.AugAssign ({ desc = A.Attribute _; _ } as t, _, _) | A.AnnAssign (({ desc = A.Attribute _; _ } as t), _, _, _) -> own t
        | _ -> false in
      if hit then Some s.sloc
      else match s.s with
        | A.If (_, a, b) | A.While (_, a, b) | A.For (_, _, a, b) -> List.find_map at (a @ b)
        | A.With (_, b) -> List.find_map at b
        | A.Try (b, hs, o, g) -> List.find_map at (b @ List.concat_map (fun (h : A.handler) -> h.hbody) hs @ o @ g)
        | _ -> None in
    List.find_map at f.body

let shape (c : A.classdef) =
  if c.bases <> [] || c.keywords <> [] then Error ("it has a base", None)
  else if c.cdecorators <> [] then Error ("it has a decorator", None)
  else if c.ctype_params <> [] then Error ("it is generic", None)
  else
    let member (s : A.stmt) = match s.s with
      | A.FunctionDef f when List.mem f.fname refused_methods -> Some ("it defines " ^ f.fname, Some s.sloc)
      | A.FunctionDef { decorators; _ } when List.exists (fun (d : A.expr) -> match d.desc with A.Attribute (_, ("setter" | "deleter")) -> true | _ -> false) decorators ->
        Some ("it has a property that is stored to", Some s.sloc)
      | A.FunctionDef f when f.fname <> "__init__" -> Option.map (fun l -> ("a field is assigned outside __init__", Some l)) (stores_own f)
      | A.FunctionDef _ | A.Pass | A.AnnAssign ({ desc = A.Name _; _ }, _, None, _) -> None
      | _ when is_docstring s -> None
      | _ -> Some ("its body has more than methods", Some s.sloc) in
    match List.find_map member c.cbody with
    | Some e -> Error e
    | None ->
      match Option.map copied (init_of c) with
      | None -> Error ("it has no __init__", None)
      | Some (Error e) -> Error (e, None)
      | Some (Ok fields) -> Ok fields

(* The class as the frozen dataclass: its fields where __init__ stores them, its other methods as they are *)
let rewritten (s : A.stmt) (c : A.classdef) fields =
  let flag name = { A.arg = Some name; value = A.mk (A.Constant (A.Bool false)) s.sloc; kloc = s.sloc } in
  let decorator = A.mk (A.Call (A.mk (A.Name ("dataclass", A.Made)) s.sloc, [],
                                { (flag "frozen") with value = A.mk (A.Constant (A.Bool true)) s.sloc } :: List.map flag [ "eq"; "repr"; "match_args" ])) s.sloc in
  let field (n, ann, default, l) = { A.s = A.AnnAssign (A.mk (A.Name (n, A.Made)) l, ann, default, true); sloc = l } in
  let doc, rest = List.partition is_docstring c.cbody in
  let methods = List.filter (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> f.fname <> "__init__" | _ -> false) rest in
  { s with s = A.ClassDef { c with cdecorators = [ decorator ]; cbody = doc @ List.map field fields @ methods } }

let rewrite chosen (u : unit_) : A.module_ =
  { A.body = List.map (fun (s : A.stmt) ->
        match s.s with
        | A.ClassDef c when List.mem (u.cname, c.cname) chosen -> (match shape c with Ok fields -> rewritten s c fields | Error _ -> s)
        | _ -> s) u.ast.body }

(* -- the walk over the checked program ---------------------------------------------------------- *)

(* The runtime's methods and functions that move the objects of a container or give one back, and compare none: a list's or a
   dict's (where the class is no key), and those that call the program's function with each *)
let moving = function
  | CMethod n -> List.mem n [ "pop"; "insert"; "extend"; "clear"; "reverse"; "copy"; "erase"; "slice"; "set_slice"; "get"; "get_or_none"; "pop_or_none"; "sort_by" ]
  | CFunc n -> List.mem n [ "snakehead::to_tuple"; "snakehead::sorted_by"; "snakehead::list_min_by"; "snakehead::list_max_by"; "snakehead::map_iter"; "snakehead::filter_iter" ]
  | CForm -> false

(* Whether a == b or a != b of two objects of [c] calls a method of the class that takes the other as it is: not one that
   takes an `object`, for which it would be boxed. *)
let compares_itself op (c : cls) =
  let takes name = match find_method c name with Some { msig = { params = [ p ]; _ }; _ } -> p.pty <> TAny | _ -> false in
  match op with
  | A.Eq -> takes "__eq__"
  | A.NotEq -> takes "__eq__" && find_method c "__ne__" = None
  | _ -> false

let own_text (c : cls) = find_method c "__repr__" <> None

let choose (p : program) (units : unit_ list) : (string * string) list =
  report := [];
  (* (a frozen dataclass too that is an object now, and would be a value once each class of its fields is one: [frozen]) *)
  let live : (string * string, cls * A.loc) Hashtbl.t = Hashtbl.create 8 in
  let key (c : cls) = let g = generic_of c in (g.cmod, g.cname) in
  let classes = program_classes p in
  let say k loc v = report := (k, loc, v) :: !report in
  let mine (u : unit_) = not (Stdmods.is_std_module u.cname) in
  (* as a frozen dataclass it would be held by reference (Decl.may_be_value) *)
  let unsure (k : cls) =
    let own (u : unit_) = u.cname = k.cmod && List.exists (fun (s : A.stmt) -> match s.s with
        | A.ClassDef c -> c.cname = k.cname && not (Own_eq.sure_of_itself c (List.map (fun (f : field) -> (f.fname, f.fty)) k.fields))
        | _ -> false) u.ast.body in
    List.exists own units in
  List.iter (fun (u : unit_) ->
      if mine u then
        List.iter (fun (s : A.stmt) ->
            match s.s with
            | A.ClassDef c when init_of c <> None -> (
              match List.find_opt (fun (k : cls) -> k.cmod = u.cname && k.cname = c.cname) classes with
              | None -> ()   (* not reached *)
              | Some k ->
                match shape c with
                | Error (why, at) -> say (key k) s.sloc (Object (why, Option.map (fun l -> (u.cname, l)) at))
                | Ok _ when k.subclasses <> [] -> say (key k) s.sloc (Object ("it has a subclass", None))
                | Ok _ -> Hashtbl.replace live (key k) (k, s.sloc))
            | _ -> ()) u.ast.body) units;
  let frozen = ref [] in
  if Hashtbl.length live > 0 then begin
    List.iter (fun (c : cls) ->
        if c.frozen && (not c.value) && c.base = None && c.tparams = [] && c.origin = None && c.chost = None && not c.cbuiltin && not (Stdmods.is_std_module c.cmod) && not (unsure c) then
          frozen := c :: !frozen) classes;
    let rec settle () =
      let is_one (k : cls) = Hashtbl.mem live (key k) || List.memq k !frozen in
      let left = List.filter (fun (c : cls) -> List.for_all (fun (f : field) -> match f.fty with TClass k -> k.value || is_one k | t -> is_value_ty t) c.fields) !frozen in
      if List.length left < List.length !frozen then (frozen := left; settle ()) in
    settle ();
    List.iter (fun (c : cls) -> Hashtbl.replace live (key c) (c, c.cloc)) !frozen;
    let is_live (c : cls) = Hashtbl.mem live (key c) in
    let drop at why (c : cls) =
      match Hashtbl.find_opt live (key c) with
      | Some (_, loc) -> Hashtbl.remove live (key c); say (key c) loc (Object (why, at))
      | None -> () in
    let here l = Some (!cur_mod, l) in
    (* (Hir.classes_in_ty, and what it leaves out) *)
    let rec named t = match t with
      | TArray t | TJob t | TCoro t | TType t -> named t
      | TGen (a, b, c) -> named a @ named b @ named c
      | TList t | TTupleOf t | TOptional t | TMaybe t | TIter t | TSet t | TFrozenSet t -> named t
      | TTuple ts | TUnion ts -> List.concat_map named ts
      | TDict (k, v) | TDictView (_, k, v) -> named k @ named v
      | TFunc (ps, r) -> List.concat_map named (r :: ps)
      | t -> classes_in_ty [] t in
    (* ... and those in the fields of the classes it names whose ==, hash() and text are made of their fields' (a dataclass's,
       a NamedTuple's); [stop]: a class that has its own *)
    let within ?(stop = fun _ -> false) t =
      let seen = ref [] in
      let rec go (c : cls) =
        let c = generic_of c in
        if not (List.memq c !seen) then begin
          seen := c :: !seen;
          if not (stop c) then begin
            let rec up (k : cls) = if k.dataclass then List.iter (fun (f : field) -> List.iter go (named f.fty)) k.fields; Option.iter up k.base in
            up c;
            List.iter go c.subclasses
          end
        end in
      List.iter go (named t);
      List.filter is_live !seen in
    let mentions t = within t <> [] in
    let lose loc why t = List.iter (drop (here loc) why) (within t) in
    List.iter (fun (x : expr) -> List.iter (drop None "a function whose result is a TypeIs[T] tells of it") (within x.ty)) !Narrow.told_of;
    let direct = function TClass c | TOptional (TClass c) when is_live c -> Some c | _ -> None in
    (* the classes that something else than a local or a parameter holds: too much to copy past 32 bytes *)
    let held : (string * string, string * A.loc) Hashtbl.t = Hashtbl.create 8 in
    let holds loc t = List.iter (fun c -> if not (Hashtbl.mem held (key c)) then Hashtbl.replace held (key c) (!cur_mod, loc)) (List.filter is_live (named t)) in
    (* in a program with threads: those in a container, in a module variable, in a cell that functions share, or as one of a field's
       several types. Such a place may be another thread's as well, and a value of several words there is read and written with
       more care than a reference (snakehead::load) *)
    let loose : (string * string, string * A.loc) Hashtbl.t = Hashtbl.create 8 in
    let loosely loc t = List.iter (fun c -> if not (Hashtbl.mem loose (key c)) then Hashtbl.replace loose (key c) (!cur_mod, loc)) (List.filter is_live (named t)) in
    let holds loc t = (match t with TClass _ -> () | t -> loosely loc t); holds loc t in
    let holds_items loc t = match t with TClass _ | TOptional (TClass _) -> () | t -> holds loc t in

    let rec expr (x : expr) =
      let l = x.loc in
      holds_items l x.ty;
      let refuse why = List.iter (fun (y : expr) -> lose l why y.ty) (children x); lose l why x.ty in
      let text why (y : expr) = List.iter (fun c -> if not (own_text c) then drop (here l) why c) (within ~stop:own_text y.ty) in
      (match x.e with
       | Local _ | Self | None_ | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | EnumMember _ | Const _ -> ()
       | Field _ | IfExp _ | ListLit _ | TupleLit _ | Pack _ | IsNone _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _
       | CallValue _ | Closure _ | Comp _ -> ()
       | NotNone (_, (Passed | Attr _)) -> ()
       | NotNone (_, (AttrStore _ | KeyOf | Raises _)) -> refuse "it is used in a way that needs an object"
       | FuncRef f -> if f.generator <> None then refuse "a generator function that takes it is used as a value"
       | Operator (_, _, m, _, _) -> if m.mhost <> None then refuse "an operator of a host class takes it"
       | Index (o, i) ->
         lose l "it is a key" i.ty;
         (match o.ty with TDict (k, _) -> lose l "it is a key" k | TList _ | TTuple _ | TTupleOf _ -> () | t -> lose l "it is indexed" t)
       | Arith (op, a, b) ->
         (match (op, a.ty, b.ty) with
          | (A.Add | A.Mult), (TList _ | TTuple _ | TTupleOf _ | TInt), (TList _ | TTuple _ | TTupleOf _ | TInt) -> ()
          | _ -> refuse "an operator is used on it")
       | Compare (op, a, b) ->
         (match (a.ty, b.ty) with
          | TClass c, TClass d when is_live c && c == d && compares_itself op c -> ()
          | _ -> refuse "it is compared by identity, or in a container")
       | Truth y -> (match y.ty with TList _ | TDict _ | TSet _ | TTuple _ | TTupleOf _ -> () | _ -> refuse "it is used as a condition")
       | Format ps -> List.iter (function FLit _ | FFixed _ -> () | FValue y -> text "its default text is shown" y) ps
       | Call (callee, xs, _) -> call l refuse text x callee xs
       | TypeRef t -> lose l "the class itself is a value" t
       | InstanceOf (_, c) | NarrowedAs (_, c, _, _) -> drop (here l) "it is asked for by its type" c; refuse "it is asked for by its type"
       | Chain _ | And _ | Or _ | Neg _ | Not _ | ToFloat _ | Widen _ | TypeOf _ | HasField _ | GenericRef _ | BoundMethod _ ->
         refuse "it is used in a way that needs an object");
      List.iter expr (children x);
      (match x.e with Comp (b, v) -> block b; var l v | _ -> ())

    and call l refuse text (x : expr) callee xs =
      match callee with
      | Func { extern = None; _ } | Method { mhost = None; _ } | Super { mhost = None; _ } -> ()
      | Ctor (c, _) when c.chost = None && (not c.cbuiltin) && (c.ckind = CKPlain || c.ckind = CKNamedTuple) && c.targs = [] && not (subclass c Exceptions.base_exc) -> ()
      | Func _ | Method _ | Super _ -> refuse "a function of a host's takes it"
      | Ctor _ -> refuse "it is given to a class that may show its identity"
      | Generic (_, ts) | GenericMethod (_, ts) -> List.iter (lose l "a generic function takes it") ts; refuse "a generic function takes it"
      | Builtin { bk; info } -> (
        (match bk with
         | AnyIs t | AnyGet t | Narrow t | DynTo (t, _) | Hash t | Reflect (_, Some t) -> lose l "it is asked for by its type" t
         | _ -> ());
        let args = List.map (fun (y : expr) -> y.ty) xs in
        match (bk, info.bcall, args) with
        | (Len | Append | ClassObject _), _, _ -> ()
        | (Print _ | StrOf | ReprOf), _, _ -> List.iter (text "its default text is shown") xs
        | (DictLit | DictSet), _, _ -> (match x.ty, args with TDict (k, _), _ | _, TDict (k, _) :: _ -> lose l "it is a key" k | _ -> refuse "it is in a dict")
        | (Contains _ | DelItem), _, (TDict (k, _) :: _ | _ :: TDict (k, _) :: _) -> lose l "it is a key" k
        | DictView _, _, [ TDict (k, _) ] -> lose l "it is a key" k
        | _, how, _ when moving how -> List.iter (function TDict (k, _) -> lose l "it is a key" k | _ -> ()) args
        | IterOp ("iter" | "reversed" | "zip" | "enumerate" | "borrow"), _, _ -> ()
        | _ -> if List.exists mentions (x.ty :: args) then refuse "a built-in that may show its identity takes it")

    and block b = List.iter stmt b

    and stmt (s : stmt) =
      let l = s.sloc in
      let assigned (o : expr) = Option.iter (drop (here l) "a field is assigned outside __init__") (direct o.ty) in
      (match s.s with
       | Assign (v, _) -> var l v
       | SetField (o, _, _, _) | AugField (o, _, _, _, _) -> assigned o
       | SetIndex (o, i, _) | AugIndex (o, i, _, _) ->
         lose l "it is a key" i.ty;
         (match o.ty with TDict (k, _) -> lose l "it is a key" k | TList _ -> () | t -> lose l "it is indexed" t)
       | AugLocal (v, op, x) -> (match v.vty with TList _ when op = A.Add -> () | t -> lose l "an operator is used on it" t; lose l "an operator is used on it" x.ty)
       | Unpack (vs, x) -> List.iter (var l) vs; Option.iter (drop (here l) "it is unpacked") (direct x.ty)
       | ForList (v, x, _) -> var l v; Option.iter (drop (here l) "it is iterated") (direct x.ty)
       | ForIter (v, _, _) -> var l v
       | ForRange _ | ExprStmt _ | If _ | While _ | Break | Continue | Pass | Return _ | Try _ | SuperInit | BaseInit _ -> ()
       | Raise (x, _) -> Option.iter (fun (x : expr) -> lose l "it is raised" x.ty) x
       | With (m, _, _, _, _) -> lose l "it is a context manager" m.ty
       | Yield (_, v) | YieldFrom (_, v) -> Option.iter (var l) v
       | Await (x, _) -> lose l "it is awaited" x.ty);
      List.iter expr (stmt_exprs s);
      List.iter block (stmt_blocks s)

    and var l (v : var) =
      if v.vglobal <> None || v.boxed then loosely l v.vty;
      if v.vglobal <> None then holds l v.vty else holds_items l v.vty in

    let signature l (g : signature) =
      holds l g.ret;
      List.iter (fun q -> holds_items l q.pty; Option.iter expr q.pdefault) g.params in
    let func (f : func) =
      signature f.floc_ f.fsig;
      Option.iter (holds f.floc_) f.generator;
      if f.extern = None then block f.body in
    List.iter (fun (m : module_) ->
        enter_mod m.mod_name;
        List.iter (function
            | IFunc f -> func f
            | IConst k -> expr k.kvalue
            | IEnum _ -> ()
            | IClass c ->
              let live_one = is_live c in
              List.iter (fun (f : field) ->
                  if live_one && find_method c f.fname <> None then drop (here f.floc) "a method has the name of a field" c;
                  holds f.floc f.fty; Option.iter expr f.fdefault; Option.iter expr f.fopts.ffactory_x) c.fields;
              List.iter (fun (me : meth) ->
                  signature me.mloc me.msig;
                  (* (its own __init__ stores its fields: the shape says how) *)
                  if not (live_one && me.mname = "__init__") then block me.mbody) c.methods) m.items;
        List.iter (fun (f, _) -> func f) m.closures;
        List.iter (fun (f, _) -> func f) m.method_closures) p.modules;

    List.iter (fun (c, _) -> if unsure c then
                  drop (Option.map (fun (m : meth) -> (c.cmod, m.mloc)) (find_method c "__eq__")) "its __eq__ may say that an object is not equal to itself" c)
      (List.of_seq (Hashtbl.to_seq_values live));

    (* the fields: values all, those of each other's types too *)
    let rec value_field = function
      | TClass c when is_live c -> true
      | t -> is_value_ty t in
    (* the size, as C++ lays the struct out; past 32 bytes a copy costs more than a pointer where something holds the objects *)
    let rec layout (c : cls) =
      let size, align = List.fold_left (fun (at, most) (f : field) ->
          let n, a = match f.fty with
            | TClass k -> layout k
            | TBool | TLiteral (TBool, _) | TFixed (I8 | U8) -> (1, 1)
            | TFixed (I16 | U16) -> (2, 2)
            | TFixed (I32 | U32 | F32) | TEnum _ | TLiteral (TEnum _, _) -> (4, 4)
            | _ -> (8, 8) in
          ((at + a - 1) / a * a + n, max most a)) (0, 1) c.fields in
      ((size + align - 1) / align * align, align) in
    let all () = List.of_seq (Hashtbl.to_seq live) in
    let rec settle () =
      let before = Hashtbl.length live in
      List.iter (fun (_, ((c : cls), _)) ->
          Option.iter (fun (f : field) -> enter_mod c.cmod; drop (here f.floc) (Printf.sprintf "its field %s is no value" f.fname) c)
            (List.find_opt (fun (f : field) -> not (value_field f.fty)) c.fields)) (all ());
      List.iter (fun (k, ((c : cls), _)) ->
          if List.for_all (fun (f : field) -> value_field f.fty) c.fields then
            let size = fst (layout c) in
            if size > 64 then drop None (Printf.sprintf "it has %d bytes, more than 64" size) c
            else if size > 32 then
              match Hashtbl.find_opt held k with
              | Some at -> drop (Some at) (Printf.sprintf "it has %d bytes, more than 32, and is held by more than locals and parameters" size) c
              | None -> ()
            else if !Syntax.Threads.on && size > 8 then
              match (Hashtbl.find_opt loose k, Hashtbl.find_opt held k) with
              | Some at, _ -> drop (Some at) (Printf.sprintf "the program has threads, and a container or a variable that they may share holds it, of %d bytes" size) c
              | None, Some at when size <> 16 ->
                drop (Some at) (Printf.sprintf "the program has threads, it has %d bytes, not 16, and is held by more than locals and parameters" size) c
              | _ -> ()) (all ());
      (* a frozen dataclass that must stay an object, and would be a value by its fields alone *)
      List.iter (fun (c : cls) ->
          if not (is_live c) && List.for_all (fun (f : field) -> value_field f.fty) c.fields then
            List.iter (fun (f : field) -> List.iter (drop None (Printf.sprintf "%s, a frozen dataclass that holds it, must stay an object" c.cname))
                (List.filter is_live (named f.fty))) c.fields) !frozen;
      if Hashtbl.length live < before then settle () in
    settle ();
    Hashtbl.iter (fun k (c, loc) -> say k loc (Value (fst (layout c)))) live
  end;
  let held = Hashtbl.fold (fun k ((c : cls), _) acc -> if List.memq c !frozen then acc else k :: acc) live [] in
  let against = List.concat_map (fun (u : unit_) ->
      List.filter_map (fun (s : A.stmt) -> match s.s with
          | A.ClassDef c when mine u && List.mem c.cname !forced && Result.is_ok (shape c) -> Some (u.cname, c.cname)
          | _ -> None) u.ast.body) units in
  List.sort_uniq compare (against @ held)

(* How many classes, frozen dataclasses among them, are values by this *)
let count () = List.length (List.filter (function _, _, Value _ -> true | _ -> false) !report)

(* Why no class is looked at, where that is so: for the report *)
let off = ref None

(* The second check failed: every class is an object *)
let gave_up why =
  report := List.map (fun (k, loc, v) -> (k, loc, match v with Value _ -> Object ("the program does not check with it as a value: " ^ why, None) | v -> v)) !report

(* A line for each class, in the order of the files and lines *)
let lines () =
  let file m = Option.value (Hashtbl.find_opt mod_files m) ~default:m in
  let all = List.sort_uniq compare (List.map (fun ((m, n), (loc : A.loc), v) -> (file m, loc.line, n, v)) !report) in
  (match !off with Some why when !enabled -> [ "no ordinary class is held by value: " ^ why ] | _ -> [])
  @ List.map (fun (f, line, n, v) ->
      Printf.sprintf "%s:%d: %s is %s" f line n
        (match v with
         | Value size -> Printf.sprintf "held by value (%d bytes)" size
         | Object (why, at) ->
           Printf.sprintf "an object: %s%s" why
             (match at with Some (m, (l : A.loc)) when l.line > 0 -> Printf.sprintf " (%s:%d)" (file m) l.line | _ -> ""))) all
