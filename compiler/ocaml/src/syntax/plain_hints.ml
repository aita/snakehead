(* SPDX-License-Identifier: MIT *)
(* A module in python mode without its hints (docs/no-hints.md, "Hints in dynamic code").

   CPython reads no hint as a program runs: `def f(x: float)` is given an int and keeps it, `n: int = None` is fine. So the hints go before
   anything looks at the tree, and the types are found as those of a program without hints:

       def f(x: float, n: int = None) -> str: ...      -->     def f(x, n=None): ...
       total: int = 0                                  -->     total = 0

   What stays: the fields of a class that something reads the hints of (@dataclass, a NamedTuple, a TypedDict, a Protocol), each as one of Any
   where a value shows that its hint is not the type of all that it holds ([guessed]), with its InitVar or KW_ONLY; the hints of a def with a decorator of snakehead's; the class that @f.register reads
   (Syntax.Singledispatch, before this). What `if TYPE_CHECKING:` holds goes too: it is False as a program runs.

   Type arguments of a base go as well, and Generic, which gives nothing but them: `class A(Generic[T], Base[int])` is `class A(Base)`. `A[int]` of such
   a class is A.

   Typed code that imports such a module takes what it gets of it to be what the hints there say ([shown]), and has it tested (Semantic.Border).
   Not in a program that a host calls, whose C++ has the types of the hints (Front.load_program). *)

module A = Ast
module W = Ast_walk

(* Whether the program is one whose hints go, and whether it has typed code, and a module in python mode. Lifetime: one program *)
let on = ref false
let typed_code = ref false
let python_code = ref false
(* Raised where the program asks what its hints leave open (the warnings untyped and unchecked-any): those are of the program as its hints have it *)
exception Hints_looked_at
let of_hints = [ Diag.Untyped; Diag.Unchecked_any ]
(* whether this load is the one with the hints that only finds those, and what it found: the warnings, and the ignore comments of their tags that it
   judged. Lifetime: one program *)
let looking = ref false
let found : (Diag.warning list * (string * Diag.ignore_) list) option ref = ref None

(* (`snakehead check` and the tools may ask for the hints as they were: SNAKEHEAD_PLAIN_HINTS=0) *)
let allowed = Sys.getenv_opt "SNAKEHEAD_PLAIN_HINTS" <> Some "0"

let last = Loaded.last
let used_any = ref false
let any loc = used_any := true; A.mk (A.Name "Any") loc
let is names (e : A.expr) = match e.desc with A.Name _ | A.Attribute _ -> List.mem (last e) names | _ -> false

(* The hints that such fields keep as a guess: the file as errors name it, the hint and the field. Each place that gives the field a value is looked at as
   for a type that was found, which no value may be made fit, and the first one that does not prove it makes the field one of Any
   (Semantic.Front, Semantic.Dropped_hints). Lifetime: one program *)
let guessed : (string * A.expr * string) list ref = ref []
let no_guess = ref false   (* (none of them any more: a program that they leave without types, which the others would find) *)

(* A fixed width as a hint (`x: i32`) says what is computed, and CPython computes another thing: an error in python mode *)
let fixed = [ "i8"; "i16"; "i32"; "i64"; "u8"; "u16"; "u32"; "u64"; "f32"; "f64" ]
let refuse_fixed (m : A.module_) =
  let names = Hashtbl.create 4 in
  let rec imports (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (Some ("snakehead" | "snakehead.types"), als, 0) ->
       List.iter (fun (a : A.alias) -> if List.mem a.aname fixed then Hashtbl.replace names (Option.value a.asname ~default:a.aname) a.aname) als
     | _ -> ());
    List.iter (List.iter imports) (W.blocks s) in
  List.iter imports m.body;
  if Hashtbl.length names > 0 then begin
    let hint (h : A.expr) = ignore (W.exists_expr (fun (e : A.expr) -> match e.desc with
        | A.Name n when Hashtbl.mem names n ->
          Diag.error e.loc "%s is a hint that changes what is computed, and in python mode a hint is a comment: write int or float here, or the module in mode=snakehead" n
        | _ -> false) h) in
    let arg (a : A.arg) = Option.iter hint a.annotation in
    let rec stmt (s : A.stmt) =
      (match s.s with
       | A.FunctionDef { fargs = a; returns; body; _ } ->
         List.iter arg (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg); Option.iter hint returns; List.iter stmt body
       | A.ClassDef c -> List.iter stmt c.cbody
       | A.AnnAssign (_, h, _, _) -> hint h
       | _ -> ());
      match s.s with A.FunctionDef _ | A.ClassDef _ -> () | _ -> List.iter (List.iter stmt) (W.blocks s) in
    List.iter stmt m.body
  end

(* What a field keeps of its hint; a ClassVar is none, but a name of the class's *)
let class_var (a : A.expr) = is [ "ClassVar" ] a || (match a.desc with A.Subscript (b, _) -> is [ "ClassVar" ] b | _ -> false)
let rec field name (a : A.expr) = match a.desc with
  | A.Subscript (b, i) when is [ "Final" ] b -> field name i
  | _ when is [ "KW_ONLY"; "InitVar" ] a -> a
  | A.Subscript (b, i) when is [ "InitVar" ] b -> { a with desc = A.Subscript (b, any i.loc) }
  (* (a Final is held to by no one here) *)
  | _ when is [ "Any"; "Final" ] a || a.desc = A.Constant A.None_ -> any a.loc
  | _ -> guessed := (!Diag.file, a, name) :: !guessed; a
(* (`b: str = None`: a `str | None`, a better guess) *)
let with_value (a : A.expr) (v : A.expr option) =
  let has_it (e : A.expr) = is [ "Any"; "object"; "Optional"; "Union"; "Final"; "ClassVar"; "InitVar"; "KW_ONLY"; "Annotated"; "ReadOnly" ] e in
  match v, a.desc with
  | Some { desc = A.Constant A.None_; _ }, (A.Name _ | A.Attribute _ | A.Subscript (_, _))
    when not (has_it a || (match a.desc with A.Subscript (b, _) -> has_it b | _ -> false)) ->
    { a with desc = A.BinOp (a, A.BitOr, { a with desc = A.Constant A.None_ }) }
  | _ -> a
(* (`x: "ClassVar[int]"`: dataclasses reads the text) *)
let written (a : A.expr) = match a.desc with
  | A.Constant (A.Str s) when List.exists (fun w -> Ast_walk.mentions_word w s) [ "ClassVar"; "InitVar"; "KW_ONLY" ] -> (try W.parse_string_annotation a.loc s with Diag.Error _ -> a)
  | _ -> a

(* @dataclass(order=True), whose comparisons the checker writes for fields of types that have an order: __lt__ and the others written out, as the fields
   are Any's now. Those of a class above are asked of dataclasses.fields() *)
let orders = [ ("__lt__", A.Lt); ("__le__", A.LtE); ("__gt__", A.Gt); ("__ge__", A.GtE) ]
let used_order = ref false
let with_order (c : A.classdef) loc : A.classdef =
  let is_order (k : A.keyword) = k.arg = Some "order" && k.value.desc = A.Constant (A.Bool true) in
  let found = List.exists (fun (d : A.expr) -> match d.desc with A.Call (f, _, kws) -> last f = "dataclass" && List.exists is_order kws | _ -> false) c.cdecorators in
  if not found || List.exists (fun (n, _) -> List.exists (fun s -> W.def_name s = Some n) c.cbody) orders then c
  else begin
    let n = ref 0 in
    let e desc = incr n; A.mk desc { loc with A.col = 400_000 + !n } in
    let name x = e (A.Name x) in
    let compared = List.filter_map (fun (s : A.stmt) -> match s.s with
        | A.AnnAssign ({ desc = A.Name f; _ }, h, v, _) when not (class_var (written h)) && not (is [ "KW_ONLY" ] (written h))
                                                            && not (match (written h).desc with A.Subscript (b, _) -> is [ "InitVar" ] b | _ -> is [ "InitVar" ] (written h)) ->
          (match v with
           | Some { desc = A.Call (g, _, kws); _ } when last g = "field"
                                                       && List.exists (fun (k : A.keyword) -> k.arg = Some "compare" && k.value.desc = A.Constant (A.Bool false)) kws -> None
           | _ -> Some f)
        | _ -> None) c.cbody in
    let arg name : A.arg = { A.name; annotation = None; aloc = loc } in
    let meth (m, op) : A.stmt =
      let st s = { A.s; sloc = loc } in
      let body =
        if c.bases <> [] then begin
          used_order := true;
          [ st (A.Return (Some (e (A.Call (name "_snk_dataclass_order", [ name "self"; name "other"; e (A.Constant (A.Str m)) ], []))))) ]
        end
        else
          let of_ o = e (A.Tuple (List.map (fun f -> e (A.Attribute (name o, f))) compared)) in
          let type_ o = e (A.Call (name "type", [ name o ], [])) in
          [ st (A.If (e (A.Compare (type_ "other", [ A.Is ], [ type_ "self" ])), [ st (A.Return (Some (e (A.Compare (of_ "self", [ op ], [ of_ "other" ]))))) ], []));
            st (A.Return (Some (name "NotImplemented"))) ] in
      st (A.FunctionDef { A.fname = m; type_params = []; decorators = []; returns = None; is_async = false; body;
                          fargs = { A.posonlyargs = []; args = [ arg "self"; arg "other" ]; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } }) in
    let without (d : A.expr) = match d.desc with A.Call (f, xs, kws) when last f = "dataclass" -> { d with desc = A.Call (f, xs, List.filter (fun k -> not (is_order k)) kws) } | _ -> d in
    { c with cdecorators = List.map without c.cdecorators; cbody = c.cbody @ List.map meth orders }
  end

(* What typed code is told of a module's names, by the file as errors name it and the name there: the result of "f" or "C.m", the field "C.x", the
   variable "x"; and by what its imports bind, `if TYPE_CHECKING:`'s too, where each name of such a hint is from. Lifetime: one program *)
let shown : (string * string, A.expr) Hashtbl.t = Hashtbl.create 16
let origins : (string * string, string * string) Hashtbl.t = Hashtbl.create 16
(* ... and the parameters' hints of each function of the module's, for one that typed code has as a value *)
let shown_params : (string * string, A.expr list) Hashtbl.t = Hashtbl.create 16
(* ... and which of those names are of functions: a decorator's result under one has another type than what the function gives *)
let functions : (string * string, unit) Hashtbl.t = Hashtbl.create 16
(* ... and the files of those modules: what has no hint there is an Any for typed code, whatever type was found for it (Semantic.Border) *)
let files : (string, unit) Hashtbl.t = Hashtbl.create 16
(* ... and the hints of the parameters that have one, by the function's name or "C.m" *)
let shown_args : (string * string, (string * A.expr) list) Hashtbl.t = Hashtbl.create 16
let note_shown (m : A.module_) =
  let file = !Diag.file in
  Hashtbl.replace files file ();
  let note n h = Hashtbl.replace shown (file, n) h in
  let rec own pre (s : A.stmt) = match s.s with
    | A.AnnAssign ({ desc = A.Attribute ({ desc = A.Name "self"; _ }, f); _ }, h, _, _) -> note (pre ^ f) h
    | A.FunctionDef _ | A.ClassDef _ -> ()
    | _ -> List.iter (List.iter (own pre)) (W.blocks s) in
  let rec stmt pre (s : A.stmt) = match s.s with
    (* (one that has several: overloads, a property's setter after its getter) *)
    | A.FunctionDef f when List.exists (fun (d : A.expr) -> match d.desc with A.Attribute (_, ("setter" | "deleter")) -> true | _ -> is [ "overload" ] d) f.decorators -> ()
    | A.FunctionDef f ->
      Hashtbl.replace functions (file, pre ^ f.fname) ();
      (match f.returns with
       | Some h when not (f.is_async || W.contains_yield f.body) -> note (pre ^ f.fname) h
       | _ -> Hashtbl.remove shown (file, pre ^ f.fname));
      let a = f.fargs in
      Hashtbl.replace shown_args (file, pre ^ f.fname)
        (if f.decorators <> [] then [] else List.filter_map (fun (x : A.arg) -> Option.map (fun h -> (x.name, h)) x.annotation) (a.posonlyargs @ a.args @ a.kwonlyargs));
      let hints = List.filter_map (fun (x : A.arg) -> x.annotation) (a.posonlyargs @ a.args) in
      if pre = "" && a.vararg = None && a.kwarg = None && a.kwonlyargs = [] && f.decorators = [] && List.compare_lengths hints (a.posonlyargs @ a.args) = 0 then
        Hashtbl.replace shown_params (file, f.fname) hints
      else Hashtbl.remove shown_params (file, f.fname);
      if pre <> "" then List.iter (own pre) f.body
    | A.ClassDef c -> List.iter (stmt (pre ^ c.cname ^ ".")) c.cbody
    | A.AnnAssign ({ desc = A.Name n; _ }, h, _, _) -> if not (is [ "TypeAlias" ] h) then note (pre ^ n) h
    | A.ImportFrom (Some src, als, 0) when pre = "" -> List.iter (fun (a : A.alias) -> Hashtbl.replace origins (file, Option.value a.asname ~default:a.aname) (src, a.aname)) als
    | _ -> List.iter (List.iter (stmt pre)) (W.blocks s) in
  List.iter (stmt "") m.body

(* [keeps]: the names of the module's top whose hints stay (Crossing_names) *)
let module_ ?(keeps = fun _ -> false) (m : A.module_) : A.module_ =
  used_order := false; used_any := false;
  python_code := true;
  note_shown m;
  (* the names of snakehead's own, whose decorators read hints *)
  let own = Hashtbl.create 4 in
  let rec imports (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (Some src, als, 0) when src = "snakehead" || String.starts_with ~prefix:"snakehead." src ->
       List.iter (fun (a : A.alias) -> Hashtbl.replace own (Option.value a.asname ~default:a.aname) ()) als
     | A.Import als -> List.iter (fun (a : A.alias) -> if String.starts_with ~prefix:"snakehead" a.aname then Hashtbl.replace own (Option.value a.asname ~default:"snakehead") ()) als
     | _ -> ());
    List.iter (List.iter imports) (W.blocks s) in
  List.iter imports m.body;
  let rec root (e : A.expr) = match e.desc with A.Name n -> n | A.Attribute (b, _) | A.Call (b, _, _) | A.Subscript (b, _) -> root b | _ -> "" in
  (* (a type that only snakehead has: f32, a Ptr) *)
  let special (h : A.expr) = Hashtbl.length own > 0 && W.exists_expr (fun e -> match e.desc with A.Name n -> Hashtbl.mem own n | _ -> false) h in
  let hint = function Some h when special h -> Some h | _ -> None in
  let bare (a : A.arg) = { a with A.annotation = hint a.annotation } in
  let arguments (a : A.arguments) =
    { a with posonlyargs = List.map bare a.posonlyargs; args = List.map bare a.args; vararg = Option.map bare a.vararg;
             kwonlyargs = List.map bare a.kwonlyargs; kwarg = Option.map bare a.kwarg } in
  (* the classes with type arguments, by the names that the module has for them *)
  let generic = Hashtbl.create 4 in
  let rec classes (s : A.stmt) =
    (match s.s with
     | A.ClassDef c ->
       if c.ctype_params <> [] || List.exists (fun (b : A.expr) -> match b.desc with A.Subscript (b, _) -> is [ "Generic"; "Protocol" ] b | _ -> false) c.bases then if not (keeps c.cname) then Hashtbl.replace generic c.cname ();
       List.iter classes c.cbody
     | A.FunctionDef f -> List.iter classes f.body
     | _ -> ());
    List.iter (List.iter classes) (W.blocks s) in
  List.iter classes m.body;
  let bases bs = List.filter_map (fun (b : A.expr) -> match b.desc with
      | _ when is [ "Generic" ] b -> None
      | A.Subscript (b, _) when is [ "Generic" ] b -> None
      | A.Subscript ({ desc = A.Name n; _ }, _) when keeps n -> Some b
      | A.Subscript (({ desc = A.Name _ | A.Attribute _; _ } as b), _) -> Some b
      | _ -> Some b) bs in
  let expr (e : A.expr) = match e.desc with
    (* (list[int]() is list()) *)
    | A.Call ({ desc = A.Subscript (({ desc = A.Name ("list" | "dict" | "set" | "tuple" | "frozenset" | "deque" | "defaultdict" | "OrderedDict" | "Counter"); _ } as c), _); _ }, xs, kws) ->
      { e with desc = A.Call (c, xs, kws) }
    | A.Subscript (({ desc = A.Name n; _ } as c), _) when Hashtbl.mem generic n -> c | _ -> e in
  let reads names (body : A.stmt list) = List.exists (fun (t : A.type_param) -> Implicit_import.reads t.tname body) names in
  (* (typing's @final holds no one to anything) *)
  let unheld ds = List.filter (fun (d : A.expr) -> not (match d.desc with
      | A.Name n -> Hashtbl.find_opt origins (!Diag.file, n) = Some ("typing", "final") || Hashtbl.find_opt origins (!Diag.file, n) = Some ("typing_extensions", "final")
      | A.Attribute ({ desc = A.Name "typing"; _ }, "final") -> true
      | _ -> false)) ds in
  let rec block ?within ~fields body = match List.concat_map (stmt ?within ~fields) body, body with
    | [], s :: _ -> [ { s with A.s = A.Pass } ]
    | ss, _ -> ss
  and stmt ?within ~fields (s : A.stmt) : A.stmt list = match s.s with
    | A.FunctionDef f when List.exists (fun d -> Hashtbl.mem own (root d)) f.decorators -> [ s ]
    | A.FunctionDef f ->
      let body = block ~within:f ~fields:false f.body in
      [ { s with s = A.FunctionDef { f with decorators = unheld f.decorators; type_params = (if reads f.type_params body then f.type_params else []); fargs = arguments f.fargs; returns = hint f.returns; body } } ]
    | A.ClassDef c ->
      let c = with_order c s.sloc in
      (* (@f.register on a method, of a functools.singledispatchmethod: the class that its hint names) *)
      let registered (x : A.stmt) = match x.s with
        | A.FunctionDef ({ fargs = { posonlyargs; args; _ }; _ } as f) ->
          let by = match posonlyargs @ args with _ :: { A.annotation = Some h; _ } :: _ -> Some h | _ -> None in
          let decorator (d : A.expr) = match d.desc, by with A.Attribute (_, "register"), Some h -> { d with desc = A.Call (d, [ h ], []) } | _ -> d in
          { x with s = A.FunctionDef { f with decorators = List.map decorator f.decorators } }
        | _ -> x in
      let c = { c with cdecorators = unheld c.cdecorators; cbody = List.map registered c.cbody } in
      let cbody_params = if reads c.ctype_params c.cbody then c.ctype_params else [] in
      [ { s with s = A.ClassDef { c with ctype_params = cbody_params; bases = bases c.bases; cbody = block ~fields:(c.cdecorators <> [] || Loaded.reads_hints c || List.exists (is [ "<namedtuple>" ]) c.bases) c.cbody } } ]
    | A.AnnAssign (_, h, _, _) when special h -> [ s ]
    | A.AnnAssign (_, h, _, _) when is [ "TypeAlias" ] h -> [ s ]
    | A.AnnAssign (t, h, v, simple) when fields && not (class_var (written h)) -> [ { s with s = A.AnnAssign (t, field (last t) (with_value (written h) v), v, simple) } ]
    | A.AnnAssign (t, _, Some v, _) -> [ { s with s = A.Assign ([ t ], v) } ]
    (* (`y: int` alone makes y the function's own, which a read before a value finds unbound) *)
    | A.AnnAssign (({ desc = A.Name n; _ } as t), h, None, true) when Option.fold ~none:false ~some:(fun f -> W.only_declared f n) within ->
      [ { s with s = A.Assign ([ t ], { h with desc = A.Constant A.None_ }) }; { s with s = A.Delete [ t ] } ]
    | A.AnnAssign _ -> []
    | A.If (t, _, orelse) when is [ "TYPE_CHECKING" ] t -> List.concat_map (stmt ?within ~fields) orelse
    | A.If ({ desc = A.UnaryOp (A.Not, t); _ }, body, _) when is [ "TYPE_CHECKING" ] t -> List.concat_map (stmt ?within ~fields) body
    | _ -> [ W.map_blocks (fun b -> if b = [] then [] else block ?within ~fields b) s ] in
  (* (a block of imports for type checkers stays where the module reads one of their names as it runs: that read is CPython's NameError,
     Front.type_only_guards) *)
  let stays (s : A.stmt) = match s.s with
    | A.FunctionDef { fname = n; _ } | A.ClassDef { cname = n; _ } | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> keeps n
    | _ -> false in
  let top (s : A.stmt) = if W.type_checking_block s <> None || stays s then [ s ] else stmt ~fields:false s in
  let body = List.concat_map top m.body in
  let body = List.concat_map (fun (s : A.stmt) -> match W.type_checking_block s with
      | Some block when not (List.exists (fun n -> Implicit_import.reads n (List.filter (fun t -> W.type_checking_block t = None) body)) (List.concat_map W.import_names block)) -> []
      | _ -> [ s ]) body in
  let body = List.map (Ctxmgr.map_stmt expr) body in
  (* (`Rows = list[Row]` of a `type Row = ...`: an alias, which no hint says any more, and as a value it would read an alias) *)
  let body = List.fold_left (fun (names, out) (s : A.stmt) -> match s.s with
      | A.AnnAssign ({ desc = A.Name n; _ }, { desc = A.Name "TypeAlias"; _ }, Some _, _) -> (n :: names, s :: out)
      | A.Assign ([ ({ desc = A.Name n; _ } as t) ], v) when List.exists (fun n -> W.exists_expr (fun e -> e.A.desc = A.Name n) v) names && W.type_alias body s <> None ->
        (n :: names, { s with s = A.AnnAssign (t, A.mk (A.Name "TypeAlias") A.no_loc, Some v, true) } :: out)
      | _ -> (names, s :: out)) ([], []) body |> snd |> List.rev in
  let body = if !used_any && not (Implicit_import.binds "Any" body) then Implicit_import.add ~m:"typing" "Any" body else body in
  { A.body = if !used_order then Implicit_import.add ~m:"_dyn_dataclasses" ~as_:"_snk_dataclass_order" "_order" body else body }

(* The TypeVars that only hints read, by the file as errors name it: a module that imports one from there finds none (Front), and reads it in hints alone.
   Lifetime: one program *)
let gone : (string * string, unit) Hashtbl.t = Hashtbl.create 4

(* The names that a module imports and reads nowhere now, by the name errors give the module: one of typing and its like that Snakehead does not have
   is no error there (Check.import_names). A TypeVar that only hints read goes. Lifetime: one program *)
let unread : (string * string, unit) Hashtbl.t = Hashtbl.create 16
let without_unread (m : A.module_) : A.module_ =
  let body = List.filter (fun (s : A.stmt) -> match s.s with
      | A.Assign ([ { desc = A.Name n; _ } ], { desc = A.Call (f, _, _); _ }) when is [ "TypeVar"; "ParamSpec"; "TypeVarTuple" ] f ->
        List.length (List.filter (fun s -> Implicit_import.reads n [ s ]) m.body) > (if Implicit_import.reads n [ s ] then 1 else 0)
        || (Hashtbl.replace gone (!Diag.file, n) (); false)
      | _ -> true) m.body in
  let body = if body = [] then m.body else body in
  let rec imports (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (_, als, _) ->
       List.iter (fun (a : A.alias) -> let n = Option.value a.asname ~default:a.aname in
                   if not (Implicit_import.reads n body) then Hashtbl.replace unread (!Diag.file, n) ()) als
     | _ -> ());
    List.iter (List.iter imports) (W.blocks s) in
  List.iter imports body;
  { A.body }
