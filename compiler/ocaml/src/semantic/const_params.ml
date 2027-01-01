(* SPDX-License-Identifier: MIT *)
(* Constants through a call (docs/design/dynamic-speed.md, 2): `rows(data, "<hh", 4)` of a function without hints that
   gives its parameter to struct as the format.

   What struct.unpack() gives has a type where the format is known when compiling. Where a function gives one of its
   parameters to struct as the format, or to getattr(o, name) as the name, each constant that a call passes there
   makes a copy of the function with the constant in the parameter's place, which the call calls: an instance of its
   own for each. A call that passes something else keeps the function as it is written. At most [most] copies of a
   function: the calls past them keep it too.

   Of a function of a module's top, called by its name, and of a method whose name one class alone defines. What a
   method is called on is known only once types are: Check calls the method as written where it is of no type that
   has the copy, and where dynamic code may, the program is loaded again without copies of it ([general]).

   A constant may be what a branch of the function is not for: `if callable(key): return key(o)` with "x" for key. The
   branch does not run, and does not pass the check. A copy with an error in a statement that reads the parameter is
   left out in the next load, and its calls call the function as it is written ([failed]).

   The names of a module's imports are known only once all are loaded, and the copies have to be there before that:
   [find] notes what to copy, and the program is loaded again, where [module_] makes the copies. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk
module O = Syntax.Overloads

let most = 8
let in_all = 64
let rounds = 4   (* (a copy's own calls may pass the constant on) *)
let first = A.first_constant_copy

type copy = { k : int; name : string; values : (string * A.expr) list; of_ : A.funcdef;
              types : (string * string) list;  (** or, of a copy for the types that calls pass (Type_copies): those of its parameters *)
              known : (string * string) list;  (** ... and of those that the function never assigns: what isinstance() of them is *)
              reads : bool  (** getattr() is the builtin there: getattr(o, "x") is o.x *) }

let plain_name x =
  not (String.starts_with ~prefix:"__" x)
  && (match Syntax.Parse.expr_of_string x 0 (String.length x) 1 0 with { desc = A.Name n; _ } -> n = x | _ -> false | exception _ -> false)

(* Lifetime of these: one program (Front.load_program). The copies, by the file and the place of the function's def;
   the calls of one, by the file and the call's place: the name written and the copy's; the names that a module imports
   for its calls, by the file and the name there; how often [find] found some; the methods that dynamic code calls as
   written *)
let copies : (string * A.loc, copy list) Hashtbl.t = Hashtbl.create 8
type call = { called : string;  (** the function's own name, the last of m.f *)
              dotted : bool;  (** written as m.f: a plain name that an import inside a function binds stays *)
              copy : string }
let calls : (string * A.loc, call) Hashtbl.t = Hashtbl.create 16
let imports : (string * string, string) Hashtbl.t = Hashtbl.create 8
(* The defaults of parameters without a hint that are a name of such a constant, `def f(size=SIZE)` below `SIZE = 10` or an import of it,
   by the file and the default's place: the value, which stands there. (A default that a def computes is an Any: Dynamic.defaults.) *)
let defaults : (string * A.loc, A.expr) Hashtbl.t = Hashtbl.create 8
let general : (string, unit) Hashtbl.t = Hashtbl.create 4
let barred : (string * A.loc, (string * A.expr) list) Hashtbl.t = Hashtbl.create 4   (* the copies that did not pass, by their constants *)
let met : (string * A.loc * string, unit) Hashtbl.t = Hashtbl.create 4   (* the errors of copies in the loads before *)
let round = ref 0
let made = ref 0

let off = ref false   (* the hints found are written into the source, which has one def (snakehead annotate). Lifetime: the process *)
let forgotten = ref false   (* some copies were left out again since the last load *)

(* (what an error in one adds to the Anys is of that copy alone: those for types are never left out for it) *)
let keep = ref false   (* the program is loaded from the start with the copies that are there (Type_copies). Lifetime: that load *)
let reset () = if not !keep then (Hashtbl.reset defaults; Hashtbl.reset copies; Hashtbl.reset calls; Hashtbl.reset imports; round := 0; made := 0; Hashtbl.reset general; Hashtbl.reset barred; Hashtbl.reset met; forgotten := false)

let written n = match O.variant_of n with Some (k, name) when k >= first -> Some name | _ -> None
let is_copy n = written n <> None

(* The method [n] is called as written by dynamic code: no copies of it in the next load *)
let keep_general n =
  let of_n c = written c = Some n in
  Hashtbl.replace general n ();
  Hashtbl.filter_map_inplace (fun _ cs -> if List.exists (fun c -> of_n c.name) cs then None else Some cs) copies;
  Hashtbl.filter_map_inplace (fun _ c -> if of_n c.copy then None else Some c) calls;
  forgotten := true

let rec inside (e : A.expr) = e :: List.concat_map inside (W.children e)

(* What an error that the constant makes does not speak of: a name whose type is not found yet, or an Any *)
let of_types m =
  let has part = let n = String.length part in
    let rec go i = i + n <= String.length m && (String.sub m i n = part || go (i + 1)) in go 0 in
  List.exists has [ "Any"; "not known yet"; "cannot infer"; "is never called"; "called by nothing"; "add a hint"; "add hints" ]


(* An error at [l] of [file]: the copy that it is of, if it is of its constant. One that speaks of types is
   left to the other names of the function first: it counts where it is there [again] in a later load *)
let of_constant ~again file (l : A.loc) msg =
  let k = A.constant_copy l in
  if k = 0 then None
  else begin
    let l' = A.written l in
    let at (x : A.loc) = (x.line, x.col) in
    let within (s : A.stmt) = at s.sloc <= at l' && at l' <= (s.sloc.end_line, s.sloc.end_col) in
    let rec holds c (s : A.stmt) =
      within s && (List.exists (fun e -> List.exists (fun (e : A.expr) -> match e.desc with A.Name n -> List.mem_assoc n c.values | _ -> false) (inside e)) (W.own_exprs s)
                   || List.exists (List.exists (holds c)) (W.blocks s)
                   || (match s.s with A.FunctionDef f -> List.exists (holds c) f.body | _ -> false)) in
    let found = Hashtbl.fold (fun ((f, (def : A.loc)) as key) cs acc ->
        if f <> file || at def > at l' || (def.end_line, def.end_col) < at l' then acc
        else match List.find_opt (fun c -> c.types = [] && A.constant_copy (A.copied c.k def) = k) cs with Some c -> Some (key, c) | None -> acc) copies None in
    match found with
    | Some (key, c) when (again || not (of_types msg)) && (again || List.exists (holds c) c.of_.body) -> found
    | _ -> None
  end
let () = Anys.of_copy := (fun file l msg -> of_constant ~again:false file l msg <> None)

(* ... which the next load is without then *)
let failed ~again file l msg = match of_constant ~again file l msg with
    | Some (key, c) ->
      Hashtbl.add barred key c.values;
      Hashtbl.replace copies key (List.filter (fun d -> d != c) (Hashtbl.find copies key));
      Hashtbl.filter_map_inplace (fun _ d -> if d.copy = c.name then None else Some d) calls;
      Hashtbl.filter_map_inplace (fun _ n -> if n = c.name then None else Some n) imports;
      forgotten := true; true
    | None -> false

(* The errors of a load: those of copies are dealt with here. Whether any was *)
let failures (all : (string * A.loc * string) list) =
  List.fold_left (fun any (file, l, msg) ->
      let was = Hashtbl.mem met (file, l, msg) in
      if A.constant_copy l <> 0 then Hashtbl.replace met (file, l, msg) ();
      failed ~again:was file l msg || any) false all

(* The body of a copy for the types of its parameters: isinstance() of them is known, and what it rules out is left out *)
let for_types types = O.for_overload ~heads:(fun n -> Option.map (fun t -> [ t ]) (List.assoc_opt n types))

let literal_type (e : A.expr) = match e.desc with
  | A.Constant (A.Int _) | A.UnaryOp ((A.USub | A.UAdd), { desc = A.Constant (A.Int _); _ }) -> Some "int"
  | A.Constant (A.Float _) | A.UnaryOp ((A.USub | A.UAdd), { desc = A.Constant (A.Float _); _ }) -> Some "float"
  | A.Constant (A.Bool _) -> Some "bool" | A.Constant (A.Str _) -> Some "str" | A.Constant (A.Bytes _) -> Some "bytes"
  | A.Tuple _ -> Some "tuple"
  | _ -> None

(* The default [d] of a parameter that has the type [t] in a copy: where it is of another type every call of the copy gives
   the parameter, and a value of [t] stands there *)
let default_of t (d : A.expr) =
  let instead = match t with
    | "int" -> Some (A.Constant (A.Int "0")) | "float" -> Some (A.Constant (A.Float (0., "0.0"))) | "bool" -> Some (A.Constant (A.Bool false))
    | "str" -> Some (A.Constant (A.Str "")) | "bytes" -> Some (A.Constant (A.Bytes "")) | "tuple" -> Some (A.Tuple [])
    | _ -> None in
  if literal_type d = Some t then Some d else Option.map (fun desc -> { d with desc }) instead

(* A module's tree with its copies, each beside its function, and the calls and the imports of them *)
let module_ ~file (m : A.module_) : A.module_ =
  let known (s : A.stmt) = match s.s with
    | A.FunctionDef f ->
      let own (d : A.expr) = Option.value (Hashtbl.find_opt defaults (file, d.loc)) ~default:d in
      { s with s = A.FunctionDef { f with fargs = { f.fargs with defaults = List.map own f.fargs.defaults; kw_defaults = List.map (Option.map own) f.fargs.kw_defaults } } }
    | _ -> s in
  let m = if Hashtbl.length defaults = 0 then m else
      { A.body = List.map (fun (s : A.stmt) -> match s.s with
            | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map known c.cbody } }
            | _ -> known s) m.body } in
  if Hashtbl.length copies = 0 then m
  else begin
    let copy (s : A.stmt) (f : A.funcdef) (c : copy) =
      let of_type n = List.assoc_opt n c.types in
      let body = if c.known = [] then f.body else for_types c.known f.body in
      let body = List.map (Syntax.Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with
          | A.Name n when List.mem_assoc n c.values -> { (List.assoc n c.values) with loc = e.loc }
          | A.Call ({ desc = A.Name "getattr"; _ }, [ o; { desc = A.Constant (A.Str x); _ } ], []) when c.reads && plain_name x ->
            { e with desc = A.Attribute (o, x) }
          | _ -> e)) body in
      (* (the constant is its default too: no other is looked for; the other defaults are literals, plain_defaults) *)
      let a = f.fargs in
      let pos = a.posonlyargs @ a.args in
      let from = List.length pos - List.length a.defaults in
      let own (x : A.arg) (d : A.expr) = match List.assoc_opt x.name c.values, of_type x.name with
        | Some v, _ -> { v with loc = d.loc }
        | None, Some t -> Option.value (default_of t d) ~default:d
        | None, None -> d in
      let fargs = { a with defaults = List.mapi (fun i d -> own (List.nth pos (from + i)) d) a.defaults;
                           kw_defaults = List.map2 (fun x d -> Option.map (own x) d) a.kwonlyargs a.kw_defaults } in
      Hashtbl.replace Syntax.Diag.shown_names c.name f.fname;
      let at = A.copied c.k s.sloc in
      Syntax.Ctxmgr.name_source ~file c.name at.line f.fname;
      List.hd (Syntax.Decorate.copy_body c.k [ { s with s = A.FunctionDef { f with fname = c.name; fargs; body } } ]) in
    let beside (s : A.stmt) = match s.s with
      | A.FunctionDef f -> s :: List.map (copy s f) (Option.value (Hashtbl.find_opt copies (file, s.sloc)) ~default:[])
      | _ -> [ s ] in
    let call (e : A.expr) = match e.desc with
      | A.Call (g, args, kws) -> (
        match Hashtbl.find_opt calls (file, e.loc), g.desc with
        | Some c, A.Name m when c.called = m && not c.dotted -> { e with desc = A.Call ({ g with desc = A.Name c.copy }, args, kws) }
        | Some c, A.Attribute (b, m) when c.called = m -> { e with desc = A.Call ({ g with desc = A.Attribute (b, c.copy) }, args, kws) }
        | _ -> e)
      | _ -> e in
    let top (s : A.stmt) = match s.s with
      | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = List.concat_map beside c.cbody } } ]
      | A.ImportFrom (m, names, level) ->
        let more = List.concat_map (fun (a : A.alias) ->
            List.map (fun c -> { a with aname = c; asname = None }) (Hashtbl.find_all imports (file, Option.value a.asname ~default:a.aname))) names in
        [ { s with s = A.ImportFrom (m, names @ more, level) } ]
      | _ -> beside s in
    { A.body = List.map (Syntax.Ctxmgr.map_stmt call) (List.concat_map top m.body) }
  end

(* The formats of the fields that hold a struct.Struct (`self.s = struct.Struct("<hhi")`), by the field's name, where one
   statement of the whole program stores an attribute of that name, whatever its object. Lifetime: one load *)
let struct_fields : (string, string) Hashtbl.t = Hashtbl.create 4

(* -- what to copy -- *)

type unit_in = {
  name : string;  (** the module's Python name *)
  file : string;  (** its file, as errors name it *)
  ast : A.module_;
  takes_part : bool;  (** its names without hints have types that are looked for *)
  defs : (string, A.stmt) Hashtbl.t;
  imported : string -> (string * string) option;  (** the module and the name there of a name that an import binds, or of "m.x" *)
  by_from : string -> bool;  (** an import from a module at its top names it *)
  cyclic : bool;  (** its imports lead back to it: another module's code may run before its top is done *)
}

type fn = { u : unit_in; cls : string option; f : A.funcdef; sloc : A.loc; needs : string list }

let rec exprs (s : A.stmt) =
  W.own_exprs s @ List.concat_map (List.concat_map exprs) (W.blocks s)
  @ (match s.s with A.FunctionDef f -> List.concat_map exprs f.body | A.Delete ts -> ts | _ -> [])

let rec exprs_all (s : A.stmt) = match s.s with
  | A.ClassDef c -> c.cdecorators @ c.bases @ List.concat_map exprs_all c.cbody
  | A.FunctionDef f -> f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults @ List.concat_map exprs_all f.body
  | _ -> W.own_exprs s @ (match s.s with A.Delete ts -> ts | _ -> []) @ List.concat_map (List.concat_map exprs_all) (W.blocks s)

let formats = [ "unpack"; "unpack_from"; "iter_unpack"; "pack"; "pack_into"; "Struct" ]

(* Every name that something in [body] binds, in whatever scope of it: a function's or a lambda's parameter, a variable of a
   comprehension, a target, an import, a def, a class, an `as`, a capture of a pattern, `:=`, nonlocal. A name that is none
   of these is the module's or a builtin wherever [body] reads it. (More than each scope's own, which costs a copy only.) *)
let bound_inside (body : A.stmt list) =
  let found = Hashtbl.create 32 in
  let add n = Hashtbl.replace found n () in
  let params (a : A.arguments) = List.iter (fun (x : A.arg) -> add x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
  let targets t = List.iter add (W.target_names t) in
  let rec expr (e : A.expr) =
    (match e.desc with
     | A.Lambda (a, _) -> params a
     | A.NamedExpr (t, _) -> targets t
     | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) -> List.iter (fun (g : A.comprehension) -> targets g.target) gs
     | _ -> ());
    List.iter expr (W.children e) in
  let defaults (a : A.arguments) = List.iter expr (a.defaults @ List.filter_map Fun.id a.kw_defaults) in
  let rec stmt (s : A.stmt) =
    List.iter expr (W.own_exprs s);
    (match s.s with
     | A.Assign (ts, _) | A.Delete ts -> List.iter targets ts
     | A.AugAssign (t, _, _) | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> targets t
     | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter targets i.optional_vars) items
     | A.Try (_, hs, _, _) -> List.iter (fun (h : A.handler) -> Option.iter add h.hname; Option.iter expr h.htype) hs
     | A.Import _ | A.ImportFrom _ -> List.iter add (W.import_names s)
     | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> List.iter add (W.pattern_names c.pattern)) cases
     | A.Nonlocal ns -> List.iter add ns
     | A.FunctionDef f -> add f.fname; params f.fargs; defaults f.fargs; List.iter expr f.decorators; List.iter stmt f.body
     | A.ClassDef c -> add c.cname; List.iter expr (c.bases @ c.cdecorators); List.iter stmt c.cbody
     | _ -> ());
    List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt body;
  Hashtbl.mem found

(* The same of a function, its parameters too *)
let bound_in (f : A.funcdef) = bound_inside [ { A.s = A.FunctionDef { f with fname = "" }; sloc = A.no_loc } ]

(* Attributes that a statement of the program stores, by name, whatever the object, a class's own among them ([n] times: the
   values where they are one target's, with the names bound around them); and whether some may be stored by a name that
   is computed. Lifetime: one load (find_struct_fields, find) *)
let stores : (string, (unit_in * (string -> bool) * A.expr) option) Hashtbl.t = Hashtbl.create 64
let by_name = ref false

(* The statements of the module's top that bind [n] there, with those that do in a block of theirs *)
let bindings (u : unit_in) n =
  let rec binds (s : A.stmt) =
    let shallow = match s.s with
      | A.FunctionDef f -> f.fname = n
      | A.ClassDef c -> c.cname = n
      | _ -> bound_inside [ { s with s = (match s.s with
          | A.If (c, _, _) -> A.If (c, [], []) | A.While (c, _, _) -> A.While (c, [], []) | A.For (t, i, _, _) -> A.For (t, i, [], [])
          | A.With (i, _) -> A.With (i, []) | A.Try (_, hs, _, _) -> A.Try ([], List.map (fun (h : A.handler) -> { h with hbody = [] }) hs, [], [])
          | A.Match (x, cs) -> A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = [] }) cs)
          | d -> d) } ] n in
    shallow || List.exists (List.exists binds) (W.blocks s) in
  List.filter binds u.ast.body

(* Whether nothing but its own statement gives [n], a name of a module's top, a value *)
let bound_once u n =
  List.length (bindings u n) = 1 && not (List.mem n (W.rebound_globals u.ast.body)) && not (Hashtbl.mem stores n) && not !by_name

(* Whether running a statement of a module's top runs no function of the program: until then none of them has read a
   variable of the module *)
let rec quiet units u (s : A.stmt) =
  let hooks = lazy (List.exists (fun v -> List.exists (fun n -> bound_inside v.ast.body n) [ "__init_subclass__"; "__set_name__"; "__class_getitem__" ]) units) in
  let own = lazy (bound_inside u.ast.body) in
  let rec expr (e : A.expr) = match e.desc with
    | A.Constant _ | A.Name _ | A.Lambda _ -> true
    | A.Tuple xs | A.List xs | A.BoolOp (_, xs) -> List.for_all expr xs
    | A.Set xs -> List.for_all literal xs
    | A.Dict (ks, vs) -> List.for_all (function Some k -> literal k | None -> false) ks && List.for_all expr vs
    | A.UnaryOp (_, x) -> literal x
    | A.BinOp (a, _, b) -> simple a && simple b
    | A.IfExp (c, a, b) -> simple c && expr a && expr b
    (* (of the standard library's, with nothing of the program's that it may call) *)
    | A.Call (g, args, kws) ->
      (match Option.bind (W.dotted_name g) u.imported with
       | Some (m, _) -> not (List.exists (fun v -> v.name = m) units)
       | None -> (match g.desc with
           | A.Name (("len" | "bytes" | "bytearray" | "range" | "int" | "float" | "str" | "tuple" | "list" | "dict" | "set" | "frozenset" | "ord" | "chr" | "object") as n) -> not (Lazy.force own n)
           | _ -> false))
      && List.for_all simple (args @ List.map (fun (k : A.keyword) -> k.value) kws)
    | _ -> false
  and literal (e : A.expr) = match e.desc with
    | A.Constant _ -> true
    | A.Tuple xs -> List.for_all literal xs
    | A.UnaryOp (_, x) -> literal x
    | _ -> false
  (* a literal, or a module variable that holds one *)
  and simple (e : A.expr) = match e.desc with
    | A.Name n -> (match bindings u n with
        | [ { A.s = A.Assign ([ { desc = A.Name _; _ } ], x) | A.AnnAssign ({ desc = A.Name _; _ }, _, Some x, _); _ } ] -> literal x
        | _ -> false)
    | A.BinOp (a, _, b) -> simple a && simple b
    | _ -> literal e in
  let defaults (a : A.arguments) = List.for_all expr (a.defaults @ List.filter_map Fun.id a.kw_defaults) in
  match s.s with
  | A.Pass | A.Import _ | A.ImportFrom _ -> true
  | _ when W.marker_module s <> None -> true
  | A.Expr e -> expr e
  | A.Assign (ts, v) -> List.for_all (fun (t : A.expr) -> match t.desc with A.Name _ -> true | _ -> false) ts && expr v
  | A.AnnAssign ({ desc = A.Name _; _ }, _, v, _) -> Option.fold ~none:true ~some:expr v
  | A.FunctionDef f ->
    defaults f.fargs
    && List.for_all (fun (d : A.expr) -> match d.desc with A.Name ("staticmethod" | "classmethod" | "property") -> true | A.Attribute ({ desc = A.Name _; _ }, "setter") -> true | _ -> false) f.decorators
  | A.ClassDef c -> c.cdecorators = [] && c.keywords = [] && (c.bases = [] || not (Lazy.force hooks)) && List.for_all (quiet units u) c.cbody
  | A.If (c, a, b) -> simple c && List.for_all (quiet units u) (a @ b)
  | _ -> false

(* ... and whether [n], bound by one statement, has its value before any function of the program runs *)
let before_all units u n =
  let rec go = function
    | [] -> false
    | s :: rest -> List.memq s (bindings u n) || (quiet units u s && go rest) in
  not u.cyclic && go u.ast.body

(* No default of [f] but literals and names, which give the same object whichever copy's def reads them (not the
   compiler's own names for a computed one: Def_defaults, Dynamic) *)
let plain_defaults (f : A.funcdef) =
  let rec literal (e : A.expr) = match e.desc with
    | A.Constant _ -> true
    | A.Name n -> not (Names.is_hidden n || Def_defaults.is_hidden n || String.contains n '$' || String.starts_with ~prefix:"_dyn" n)
    | A.Tuple xs -> List.for_all literal xs
    | A.UnaryOp (_, x) -> literal x
    | _ -> false in
  List.for_all literal (f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults)

let builtin_getattr u (f : A.funcdef) =
  u.imported "getattr" = None && bindings u "getattr" = [] && not (List.mem "getattr" (W.rebound_globals u.ast.body)) && not (bound_in f "getattr")

(* The parameters of [f] that its body needs to be constants, and gives no other value *)
let needed u ~is_method (f : A.funcdef) =
  let a = match f.fargs with   (* (a method's self is given by no argument) *)
    | { posonlyargs = _ :: rest; _ } as a when is_method -> { a with posonlyargs = rest }
    | { posonlyargs = []; args = _ :: rest; _ } as a when is_method -> { a with args = rest }
    | a -> a in
  let params = List.filter_map (fun (x : A.arg) -> match x.annotation with
      | None | Some { desc = A.Name "Any"; _ } -> Some x.name   (* (an Any that Dynamic wrote, or the source) *)
      | _ -> None) (a.posonlyargs @ a.args @ a.kwonlyargs) in
  let bound = bound_inside f.body in
  let params = if plain_defaults f then List.filter (fun p -> not (bound p)) params else [] in
  if params = [] then []
  else begin
    let found = ref [] and getattr = lazy (builtin_getattr u f) in
    let read (e : A.expr) = List.iter (fun (x : A.expr) -> match x.desc with
        | A.Name n when List.mem n params && not (List.mem n !found) -> found := n :: !found
        | _ -> ()) (inside e) in
    List.iter (fun (e : A.expr) -> match e.desc with
        | A.Call ({ desc = A.Name "getattr"; _ }, [ _; { desc = A.Name _; _ } as x ], []) when Lazy.force getattr -> read x
        | A.Call (g, x :: _, _) -> (
          match Option.bind (W.dotted_name g) u.imported with
          | Some ("struct", n) when List.mem n formats -> read x
          | _ -> ())
        | _ -> ()) (List.concat_map inside (List.concat_map exprs f.body));
    !found
  end

(* A str or a bytes known when compiling: a literal, a sum of them, or a module variable that one statement gives its value,
   before any function runs. [local]: the names that are not the module's where [e] stands. *)
let rec constant units u ?(depth = 0) ~local (e : A.expr) : A.expr option =
  match e.desc with
  | A.Constant (A.Str _ | A.Bytes _) -> Some e
  | A.BinOp (a, A.Add, b) -> (
    match constant units u ~depth ~local a, constant units u ~depth ~local b with
    | Some { desc = A.Constant (A.Str a); _ }, Some { desc = A.Constant (A.Str b); _ } -> Some { e with desc = A.Constant (A.Str (a ^ b)) }
    | _ -> None)
  | A.Name _ | A.Attribute _ when depth < 4 -> (
    let once v n = match bindings v n with
      | [ { A.s = A.Assign ([ { desc = A.Name _; _ } ], x) | A.AnnAssign ({ desc = A.Name _; _ }, _, Some x, _); _ } ] when bound_once v n && before_all units v n ->
        Option.map (fun (c : A.expr) -> { c with loc = e.loc }) (constant units v ~depth:(depth + 1) ~local:(fun _ -> false) x)
      | _ -> None in
    match W.dotted_parts e with
    | Some (head :: _ as parts) when not (local head || local (String.concat "." parts)) -> (
      match u.imported (String.concat "." parts), parts with
      | Some (m, n), _ -> Option.bind (List.find_opt (fun v -> v.name = m) units) (fun v -> once v n)
      | None, [ n ] when not (String.contains n '.') -> once u n
      | None, _ -> None)
    | _ -> None)
  | _ -> None

(* Notes the defaults that are names of constants (defaults). Whether there are more than before *)
let find_defaults (units : unit_in list) =
  let more = ref false in
  let value u (d : A.expr) =
    let once v n = match bindings v n with
      | [ { A.s = A.Assign ([ { desc = A.Name _; _ } ], x) | A.AnnAssign ({ desc = A.Name _; _ }, _, Some x, _); _ } ]
        when Def_defaults.literal x && bound_once v n && before_all units v n -> Some { x with loc = d.loc }
      | _ -> None in
    match d.desc with
    | A.Name n when not (String.contains n '$') -> (
      match u.imported n with
      | Some (m, x) when u.by_from n -> Option.bind (List.find_opt (fun v -> v.name = m) units) (fun v -> once v x)
      | Some _ -> None
      | None -> once u n)
    | _ -> None in
  let def u ~own (f : A.funcdef) =
    let a = f.fargs in
    let pos = a.posonlyargs @ a.args in
    let from = List.length pos - List.length a.defaults in
    let one (x : A.arg) (d : A.expr) =
      if x.annotation = None && not (Hashtbl.mem defaults (u.file, d.loc)) && (match d.desc with A.Name n -> not (own n) | _ -> false) then
        Option.iter (fun v -> Hashtbl.replace defaults (u.file, d.loc) v; more := true) (value u d) in
    List.iteri (fun i d -> one (List.nth pos (from + i)) d) a.defaults;
    List.iter2 (fun x d -> Option.iter (one x) d) a.kwonlyargs a.kw_defaults in
  List.iter (fun u -> if u.takes_part then List.iter (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef f -> def u ~own:(fun _ -> false) f
      | A.ClassDef c ->
        let own = bound_inside c.cbody in
        List.iter (fun (m : A.stmt) -> match m.s with A.FunctionDef f -> def u ~own f | _ -> ()) c.cbody
      | _ -> ()) u.ast.body) units;
  !more

let find_stores (units : unit_in list) =
  Hashtbl.reset stores; by_name := false;
  let store ?value x = Hashtbl.add stores x value in
  let rec stmt u ~in_class ~local (s : A.stmt) =
    let target ?value (t : A.expr) = List.iter (fun (e : A.expr) -> match e.desc with
        | A.Attribute (_, x) -> store ?value:(if e == t then value else None) x
        | A.Name x when in_class -> store x
        | _ -> ()) (inside t) in
    (match s.s with
     | A.Assign ([ t ], v) | A.AnnAssign (t, _, Some v, _) -> target ~value:(u, local, v) t
     | A.Assign (ts, _) | A.Delete ts -> List.iter target ts
     | A.AnnAssign (t, _, None, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> target t
     | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter target i.optional_vars) items
     | A.FunctionDef f ->
       if in_class then store f.fname;
       let own = bound_in f in
       List.iter (stmt u ~in_class:false ~local:(fun n -> local n || own n)) f.body
     | A.ClassDef c ->
       if in_class then store c.cname;
       List.iter (stmt u ~in_class:true ~local) c.cbody
     | _ -> ());
    List.iter (List.iter (stmt u ~in_class ~local)) (W.blocks s) in
  List.iter (fun u ->
      List.iter (fun (e : A.expr) -> match e.desc with
          | A.Name ("setattr" | "delattr" | "vars" | "exec" | "eval" | "globals") | A.Attribute (_, ("__dict__" | "__setattr__" | "__delattr__" | "update_from")) -> by_name := true
          | _ -> ()) (List.concat_map inside (List.concat_map exprs_all u.ast.body));
      List.iter (stmt u ~in_class:false ~local:(fun _ -> false)) u.ast.body) units

(* (after find_stores) *)
let find_struct_fields (units : unit_in list) =
  Hashtbl.reset struct_fields;
  if not !by_name then
    Hashtbl.iter (fun x value -> match value with
        | Some (u, local, { A.desc = A.Call (g, [ f ], []); _ }) when List.length (Hashtbl.find_all stores x) = 1
                                                                     && (match W.dotted_parts g with Some (head :: _) -> not (local head) | _ -> false)
                                                                     && Option.bind (W.dotted_name g) u.imported = Some ("struct", "Struct") ->
          (match constant units u ~local f with
           | Some { desc = A.Constant (A.Str s | A.Bytes s); _ } -> Hashtbl.replace struct_fields x s
           | _ -> ())
        | _ -> ()) stores

let is_static (f : A.funcdef) = List.exists (fun (d : A.expr) -> d.desc = A.Name "staticmethod") f.decorators

(* What the call passes for each parameter that [fn] needs, where it is a constant *)
let given units u ~local fn (args : A.expr list) (kws : A.keyword list) =
  let a = fn.f.fargs in
  let pos = a.posonlyargs @ a.args in
  let skip = if fn.cls <> None && not (is_static fn.f) then 1 else 0 in
  if List.exists (fun (x : A.expr) -> match x.desc with A.Starred _ -> true | _ -> false) args || List.exists (fun (k : A.keyword) -> k.arg = None) kws then []
  else
    List.filter_map (fun p ->
        let index = List.find_index (fun (x : A.arg) -> x.name = p) pos in
        let default = match index with
          | Some i ->
            let from = List.length pos - List.length a.defaults in
            if i >= from then List.nth_opt a.defaults (i - from) else None
          | None -> Option.bind (List.find_index (fun (x : A.arg) -> x.name = p) a.kwonlyargs) (fun i -> List.nth a.kw_defaults i) in
        let value = match Option.bind index (fun i -> if i < skip then None else List.nth_opt args (i - skip)) with
          | Some x -> Some (u, local, x)
          | None -> (
            match List.find_opt (fun (k : A.keyword) -> k.arg = Some p) kws with
            | Some k -> Some (u, local, k.value)
            | None -> Option.map (fun d -> (fn.u, (fun _ -> true), d)) default) in
        Option.bind value (fun (v, local, x) -> Option.map (fun c -> (p, c)) (constant units v ~local x))) (List.sort compare fn.needs)

let same a b = List.length a = List.length b && List.for_all2 (fun (p, (x : A.expr)) (q, (y : A.expr)) -> p = q && x.desc = y.desc) a b

(* The call at [at] of [u], of the function named [called] there, is to call its copy [c]: whether that is new *)
let note u at ~called ~dotted c =
  let noted = { called; dotted; copy = c } in
  Hashtbl.find_opt calls (u.file, at) <> Some noted && begin
    Hashtbl.replace calls (u.file, at) noted;
    if u.by_from called && not (List.mem c (Hashtbl.find_all imports (u.file, called))) then Hashtbl.add imports (u.file, called) c;
    true
  end

(* [f] of each call in [ours] of one of [fns], which are in [units] *)
let calls_of units fns f ours =
  let call u local (e : A.expr) = match e.desc with
    | A.Call (g, args, kws) ->
      let note ?(dotted = false) n fn = f u ~local e.loc n ~dotted fn args kws in
      let top m n = List.find_opt (fun fn -> fn.cls = None && fn.u.name = m && fn.f.fname = n) fns in
      (match g.desc with
       | A.Name n when not (local n) -> (
         match u.imported n with
         | Some (m, x) when u.by_from n -> Option.iter (note n) (top m x)
         | Some (m, x) when String.contains n '.' -> Option.iter (note ~dotted:true x) (top m x)   (* (m.x, one name by now) *)
         | Some _ -> ()
         | None -> Option.iter (note n) (top u.name n))
       | A.Attribute (b, n) -> (
         match (match W.dotted_name b with
             | Some d when not (local (List.hd (String.split_on_char '.' d))) -> u.imported (d ^ "." ^ n)
             | _ -> None) with
         | Some (m, x) -> Option.iter (note n) (top m x)
         (* (C.m(o, ...) gives self as an argument) *)
         | None when (match W.dotted_name b with
             | Some d ->
               let is_class v x = match Hashtbl.find_opt v.defs x with Some { A.s = A.ClassDef _; _ } -> true | _ -> false in
               is_class u d || (match u.imported d with Some (m, x) -> List.exists (fun v -> v.name = m && is_class v x) units | None -> false)
             | None -> false)
                     && List.exists (fun fn -> fn.cls <> None && fn.f.fname = n && fn.f.decorators = []) fns -> ()
         | None -> Option.iter (note n) (List.find_opt (fun fn -> fn.cls <> None && fn.f.fname = n) fns))
       | _ -> ())
    | _ -> () in
  let each u local es = List.iter (fun e -> List.iter (call u local) (inside e)) es in
  let none _ = false in
  (* (a def's decorators and defaults run around it, in a class with the class's own names) *)
  let rec stmt u ~local (s : A.stmt) = match s.s with
    | A.FunctionDef f ->
      each u local (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults);
      let own = bound_in f in
      each u own (List.concat_map exprs f.body)
    | A.ClassDef c ->
      let own = bound_inside c.cbody in
      each u local (c.bases @ c.cdecorators);
      List.iter (stmt u ~local:own) c.cbody
    | _ ->
      (* (what it binds is the module's, or of a function in it: bound_once would say which, but not where) *)
      let own = bound_inside [ s ] in
      each u (fun n -> local n || own n) (exprs s) in
  List.iter (fun u -> List.iter (stmt u ~local:none) u.ast.body) ours

(* Notes the copies to make and the calls of them. Whether there are more than before: the program is to be loaded again. *)
let find (units : unit_in list) : bool =
  let ours = List.filter (fun u -> u.takes_part) units in
  let fns = ref [] and methods : (string, int) Hashtbl.t = Hashtbl.create 64 in
  let candidate u cls (s : A.stmt) (f : A.funcdef) =
    let plain = List.for_all (fun (d : A.expr) -> match d.desc with A.Name ("staticmethod" | "classmethod") -> true | _ -> false) f.decorators in
    if plain && not (f.is_async || String.starts_with ~prefix:"__" f.fname || String.starts_with ~prefix:"$" f.fname) then
      match needed u ~is_method:(cls <> None && not (is_static f)) f with
      | [] -> ()
      | needs -> fns := { u; cls; f; sloc = s.sloc; needs } :: !fns in
  if !round < rounds then
    List.iter (fun u ->
        List.iter (fun (s : A.stmt) -> match s.s with
            | A.FunctionDef f when (match Hashtbl.find_opt u.defs f.fname with Some d -> d.sloc = s.sloc | None -> false) -> if u.takes_part then candidate u None s f
            | A.ClassDef c ->
              List.iter (fun (m : A.stmt) -> match m.s with
                  | A.FunctionDef f ->
                    Hashtbl.replace methods f.fname (1 + Option.value (Hashtbl.find_opt methods f.fname) ~default:0);
                    if u.takes_part then candidate u (Some c.cname) m f
                  | _ -> ()) c.cbody
            | _ -> ()) u.ast.body) units;
  (* (a method that no attribute may stand before: its def is the one store of its name) *)
  let fns = List.filter (fun fn ->
      if fn.cls = None then bound_once fn.u fn.f.fname
      else Hashtbl.find_opt methods fn.f.fname = Some 1 && not (Hashtbl.mem general fn.f.fname) && List.length (Hashtbl.find_all stores fn.f.fname) = 1 && not !by_name) !fns in
  let more = ref false in
  if fns <> [] then begin
    let copy_for fn values =
      let key = (fn.u.file, fn.sloc) in
      let have = Option.value (Hashtbl.find_opt copies key) ~default:[] in
      if List.exists (same values) (Hashtbl.find_all barred key) then None else
      match List.find_opt (fun c -> same c.values values) have with
      | Some c -> Some c.name
      | None when List.length have >= most || !made >= in_all -> None
      | None ->
        let k = List.fold_left (fun k c -> max k (c.k + A.constant_copies_apart)) first have in
        let c = { k; name = O.variant k fn.f.fname; values; types = []; known = []; of_ = fn.f; reads = builtin_getattr fn.u fn.f } in
        incr made;
        Hashtbl.replace copies key (have @ [ c ]);
        Some c.name in
    calls_of units fns (fun u ~local at n ~dotted fn args kws ->
        match given units u ~local fn args kws with
        | [] -> ()
        | values -> Option.iter (fun c -> if note u at ~called:n ~dotted c then more := true) (copy_for fn values))
      ours
  end;
  if !more then incr round;
  !more
