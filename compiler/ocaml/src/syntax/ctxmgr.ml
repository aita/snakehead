(* SPDX-License-Identifier: MIT *)
(* contextlib's names the compiler knows (C7, SPEC.md 4.2), rewritten on each module right
   after it is parsed, before its imports are resolved:

   - A function decorated @contextmanager (from contextlib import contextmanager, or
     @contextlib.contextmanager) becomes its generator and a function of its name that makes
     the context manager from it, as CPython's decorator does when it is applied:

       @contextmanager                         def opened(name: str) -> _GeneratorContextManager[int]:
       def opened(name: str) -> Iterator[int]:     return _GeneratorContextManager[int](_contextmanager_opened(name))
           ...                                 def _contextmanager_opened(name: str) -> Generator[int, None, None]:
                                                   ...

     typeshed types the decorator with a ParamSpec (Callable[P, Iterator[T]] to Callable[P,
     _GeneratorContextManager[T]]), which the checker does not have: here the function keeps
     its own parameters. stdlib/contextlib.py's _GeneratorContextManager is CPython's logic
     (throw() into the generator), imported at the top of the module under a hidden name ($...),
     with Generator (collections.abc's, under its own name, which the module may not define).
   - nullcontext() is contextlib's _NullContext(), whose __enter__ gives None: typeshed's
     overload of __init__ for no argument (nullcontext[None]), as overloaded methods and None as
     a type argument are not supported yet.

   The names are found by the module's own imports, as written. Other uses of contextmanager
   (as a value, on an async def, with other decorators) are compile-time errors. *)

module A = Ast
module W = Ast_walk

let error = Diag.error

(* The hidden names the rewrite gives the module (Names.hidden: "$", which no Python name holds) *)
let gcm_name = "$GeneratorContextManager"
let gcm_none_name = "$GeneratorContextManagerNone"
let null_name = "$NullContext"

(* Generator as the checker reads it in an annotation: by its name (Types.ann_ty), which a
   compiler-own name may not be imported under another of *)
let generator_name = "Generator"

(* The name of a decorated function's generator: _contextmanager_f, or with a number after it
   where the module uses that name already (in any scope) *)
let generator_of used fname =
  let base = "_contextmanager_" ^ fname in
  let rec free k =
    let n = if k = 1 then base else base ^ "_" ^ string_of_int k in
    if Hashtbl.mem used n then free (k + 1) else (Hashtbl.replace used n (); n) in
  free 1

(* The generators the rewrite made, by their module's file (Diag.file, the module's display
   name) and their location, which is the decorator's (the wrapper keeps the def's): closed by
   their __exit__, so never dropped unfinished once entered (Passes' warning does not apply). *)
let generated : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 8

(* The @contextmanager functions, by file and place, through whose yield every exception passes
   on: none of their handlers around it runs to its end, returns, breaks or continues. A with of
   a call of one swallows nothing. *)
let passes_on : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 8

let rec always_raises (body : A.stmt list) =
  let rec leaves (s : A.stmt) =
    (match s.s with A.Return _ | A.Break | A.Continue -> true | _ -> false) || List.exists (List.exists leaves) (W.blocks s) in
  (match List.rev body with { s = A.Raise _; _ } :: _ -> true | _ -> false) && not (List.exists leaves body)

and raises_through (body : A.stmt list) =
  List.for_all (fun (s : A.stmt) ->
      match s.s with
      | A.Try (b, hs, o, f) ->
        (not (W.contains_yield b) || List.for_all (fun (h : A.handler) -> always_raises h.hbody) hs)
        && f_plain f && List.for_all raises_through ((b :: List.map (fun (h : A.handler) -> h.hbody) hs) @ [ o ])
      | A.With (_, b) -> not (W.contains_yield b)
      | A.FunctionDef _ | A.ClassDef _ -> true
      | _ -> List.for_all raises_through (W.blocks s)) body

(* a finally that a jump does not leave (it would drop the exception) *)
and f_plain (f : A.stmt list) =
  List.for_all (fun (s : A.stmt) ->
      match s.s with A.Return _ | A.Break | A.Continue -> false | _ -> List.for_all f_plain (W.blocks s)) f

let is_generated (loc : A.loc) = Hashtbl.mem generated (!Diag.file, loc)

(* The decorated function's own name, by its module's file (as [generated]), its generator's name
   and line: the name a traceback gives the generator's frame (CPython's frame is the decorated
   function's) *)
let source_names : (string * string * int, string) Hashtbl.t = Hashtbl.create 8

let name_source ?(file = !Diag.file) gname line name = Hashtbl.replace source_names (file, gname, line) name

let source_name ?(file = !Diag.file) gname line = Hashtbl.find_opt source_names (file, gname, line)

(* -- a map over the expressions of a module ------------------------------------------- *)

let rec map_expr f (e : A.expr) : A.expr =
  let m = map_expr f in
  let mo = Option.map m in
  let gens = List.map (fun (g : A.comprehension) -> { A.target = m g.target; iter = m g.iter; ifs = List.map m g.ifs }) in
  let desc = match e.desc with
    | A.BoolOp (o, xs) -> A.BoolOp (o, List.map m xs)
    | A.NamedExpr (a, b) -> A.NamedExpr (m a, m b)
    | A.BinOp (a, o, b) -> A.BinOp (m a, o, m b)
    | A.UnaryOp (o, a) -> A.UnaryOp (o, m a)
    | A.Lambda (args, b) -> A.Lambda (map_args f args, m b)
    | A.IfExp (a, b, c) -> A.IfExp (m a, m b, m c)
    | A.Dict (ks, vs) -> A.Dict (List.map mo ks, List.map m vs)
    | A.Set xs -> A.Set (List.map m xs)
    | A.ListComp (x, gs) -> A.ListComp (m x, gens gs)
    | A.SetComp (x, gs) -> A.SetComp (m x, gens gs)
    | A.DictComp (k, v, gs) -> A.DictComp (m k, m v, gens gs)
    | A.GeneratorExp (x, gs) -> A.GeneratorExp (m x, gens gs)
    | A.Yield v -> A.Yield (mo v)
    | A.YieldFrom v -> A.YieldFrom (m v)
    | A.Await v -> A.Await (m v)
    | A.Compare (a, os, cs) -> A.Compare (m a, os, List.map m cs)
    | A.Call (g, args, kws) -> A.Call (m g, List.map m args, List.map (fun (k : A.keyword) -> { k with value = m k.value }) kws)
    | A.FormattedValue (v, c, s) -> A.FormattedValue (m v, c, mo s)
    | A.JoinedStr xs -> A.JoinedStr (List.map m xs)
    | A.Attribute (a, n) -> A.Attribute (m a, n)
    | A.Subscript (a, b) -> A.Subscript (m a, m b)
    | A.Starred a -> A.Starred (m a)
    | A.List xs -> A.List (List.map m xs)
    | A.Tuple xs -> A.Tuple (List.map m xs)
    | A.Slice (a, b, c) -> A.Slice (mo a, mo b, mo c)
    | (A.Constant _ | A.Name _) as d -> d in
  f { e with desc }

and map_args f (a : A.arguments) =
  { a with defaults = List.map (map_expr f) a.defaults; kw_defaults = List.map (Option.map (map_expr f)) a.kw_defaults }

(* The annotations of [s] and of what it holds, each by [f] *)
let rec map_hints f (s : A.stmt) : A.stmt =
  let hint = Option.map f in
  let arg (a : A.arg) = { a with annotation = hint a.annotation } in
  match s.s with
  | A.FunctionDef fd ->
    let a = fd.fargs in
    let fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                         kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } in
    { s with s = A.FunctionDef { fd with fargs; returns = hint fd.returns; body = List.map (map_hints f) fd.body } }
  | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map (map_hints f) c.cbody } }
  | A.AnnAssign (t, h, v, simple) -> { s with s = A.AnnAssign (t, f h, v, simple) }
  | _ -> Ast_walk.map_blocks (List.map (map_hints f)) s

let rec map_stmt f (s : A.stmt) : A.stmt =
  let m = map_expr f and b = List.map (map_stmt f) in
  let mo = Option.map m in
  let rec pat (p : A.pattern) =
    let p' = match p.p with
      | A.MatchValue e -> A.MatchValue (m e)
      | A.MatchSequence ps -> A.MatchSequence (List.map pat ps)
      | A.MatchMapping (ks, ps, r) -> A.MatchMapping (List.map m ks, List.map pat ps, r)
      | A.MatchClass (c, ps, ks, kps) -> A.MatchClass (m c, List.map pat ps, ks, List.map pat kps)
      | A.MatchAs (q, n) -> A.MatchAs (Option.map pat q, n)
      | A.MatchOr ps -> A.MatchOr (List.map pat ps)
      | (A.MatchSingleton _ | A.MatchStar _) as d -> d in
    { p with p = p' } in
  let desc = match s.s with
    | A.FunctionDef fd ->
      A.FunctionDef { fd with fargs = map_args f fd.fargs; body = b fd.body; decorators = List.map m fd.decorators }
    | A.ClassDef c ->
      A.ClassDef { c with bases = List.map m c.bases; cbody = b c.cbody; cdecorators = List.map m c.cdecorators;
                          keywords = List.map (fun (k : A.keyword) -> { k with value = m k.value }) c.keywords }
    | A.Return v -> A.Return (mo v)
    | A.Delete xs -> A.Delete (List.map m xs)
    | A.Assign (ts, v) -> A.Assign (List.map m ts, m v)
    | A.AugAssign (t, o, v) -> A.AugAssign (m t, o, m v)
    | A.AnnAssign (t, a, v, simple) -> A.AnnAssign (m t, a, mo v, simple)
    | A.For (t, it, body, o) -> A.For (m t, m it, b body, b o)
    | A.While (c, body, o) -> A.While (m c, b body, b o)
    | A.If (c, body, o) -> A.If (m c, b body, b o)
    | A.With (items, body) ->
      A.With (List.map (fun (it : A.withitem) -> { A.context_expr = m it.context_expr; optional_vars = mo it.optional_vars }) items, b body)
    | A.Raise (x, y) -> A.Raise (mo x, mo y)
    | A.Try (body, hs, o, fin) ->
      A.Try (b body, List.map (fun (h : A.handler) -> { h with htype = mo h.htype; hbody = b h.hbody }) hs, b o, b fin)
    | A.Assert (x, y) -> A.Assert (m x, mo y)
    | A.Expr e -> A.Expr (m e)
    | A.Match (x, cases) ->
      A.Match (m x, List.map (fun (c : A.match_case) -> { A.pattern = pat c.pattern; guard = mo c.guard; mbody = b c.mbody }) cases)
    | (A.Import _ | A.ImportFrom _ | A.Global _ | A.Nonlocal _ | A.Pass | A.Break | A.Continue) as d -> d in
  { s with s = desc }

(* -- the module's names for contextlib's ------------------------------------------------ *)

(* The names a module binds to contextlib's [name] (from contextlib import name [as x]) and to
   contextlib itself (import contextlib [as m]), in any of its blocks. *)
let bindings (body : A.stmt list) name =
  let direct = ref [] and modules = ref [] in
  let rec walk (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (Some "contextlib", aliases, 0) ->
       List.iter (fun (a : A.alias) -> if a.aname = name then direct := Option.value a.asname ~default:a.aname :: !direct) aliases
     | A.Import aliases ->
       List.iter (fun (a : A.alias) -> if a.aname = "contextlib" then modules := Option.value a.asname ~default:"contextlib" :: !modules) aliases
     | _ -> ());
    List.iter (List.iter walk) (W.blocks s);
    match s.s with
    | A.FunctionDef f -> List.iter walk f.body
    | A.ClassDef c -> List.iter walk c.cbody
    | _ -> () in
  List.iter walk body;
  (!direct, !modules)

let names_it (direct, modules) (e : A.expr) name =
  match e.desc with
  | A.Name n -> List.mem n direct
  | A.Attribute ({ desc = A.Name m; _ }, a) -> a = name && List.mem m modules
  | _ -> false

(* -- @contextmanager ------------------------------------------------------------------ *)

(* An annotation as written, for a message *)
let rec annotation_text (e : A.expr) =
  match e.desc with
  | A.Name n -> n
  | A.Attribute (b, n) -> annotation_text b ^ "." ^ n
  | A.Subscript (b, i) -> annotation_text b ^ "[" ^ annotation_text i ^ "]"
  | A.Tuple xs | A.List xs -> String.concat ", " (List.map annotation_text xs)
  | A.Constant A.None_ -> "None"
  | A.Constant (A.Str t) -> "\"" ^ t ^ "\""
  | A.BinOp (a, A.BitOr, b) -> annotation_text a ^ " | " ^ annotation_text b
  | _ -> "..."

(* The yield type of a @contextmanager function's annotation, and its generator's annotation:
   Iterator[Y] becomes Generator[Y, None, None]; Generator[Y, S, R] stays. *)
let unannotated_text (fd : A.funcdef) =
  Printf.sprintf "a @contextmanager function needs its result annotated -> Iterator[T] or -> Generator[T, None, None] (%s)" fd.fname

let yield_type (fd : A.funcdef) loc =
  let annotation_needed () = error loc "%s" (unannotated_text fd) in
  let ret = match fd.returns with
    | Some { desc = A.Constant (A.Str s); loc } -> W.parse_string_annotation loc s
    | Some r -> r
    | None -> annotation_needed () in
  let unquote (y : A.expr) = match y.desc with A.Constant (A.Str s) -> W.parse_string_annotation y.loc s | _ -> y in
  match ret.desc with
  | A.Subscript (base, idx) -> (
    match Option.map List.rev (W.dotted_parts base) with
    | Some ("Iterator" :: _) ->
      let y = unquote idx in
      let none = A.mk (A.Constant A.None_) idx.loc in
      (y, A.mk (A.Subscript (A.mk (A.Name generator_name) base.loc, A.mk (A.Tuple [ y; none; none ]) idx.loc)) ret.loc)
    | Some ("Generator" :: _) -> (
      let none_t (e : A.expr) = match e.desc with A.Constant A.None_ -> true | _ -> false in
      match idx.desc with
      | A.Tuple [ y; snd; r ] when none_t snd && none_t r -> (unquote y, ret)
      | A.Tuple [ _; _; _ ] ->
        (* typeshed takes any Iterator[T]; CPython sends None and drops the return value, but
           _GeneratorContextManager takes a Generator[T, None, None] (None as a type argument
           of a class is not supported yet) *)
        error ret.loc "a @contextmanager function annotated %s is not supported yet: annotate it -> Iterator[T] or -> Generator[T, None, None] (it is sent None, and its return value is dropped)"
          (annotation_text ret)
      | A.Tuple _ -> annotation_needed ()
      | _ ->
        (* Generator[Y]: the defaults (PEP 696) are None *)
        let y = unquote idx in
        let none = A.mk (A.Constant A.None_) idx.loc in
        (y, A.mk (A.Subscript (A.mk (A.Name generator_name) base.loc, A.mk (A.Tuple [ y; none; none ]) idx.loc)) ret.loc))
    | _ -> annotation_needed ())
  | _ -> annotation_needed ()

(* The function [fd] decorated @contextmanager (a method when [in_class]): its two functions. *)
let split ~in_class ~gname (s : A.stmt) (fd : A.funcdef) =
  let loc = s.sloc in
  if fd.is_async then error loc "@contextmanager of an async def is not supported (asynccontextmanager comes with async with)";
  if not (W.contains_yield fd.body) then
    error loc "a @contextmanager function must be a generator (a yield in its body); CPython fails when it is entered";
  if List.length fd.decorators > 1 then error loc "a @contextmanager function takes no other decorator here";
  let y, gen_ret = yield_type fd loc in
  let a = fd.fargs in
  let name (x : A.arg) = A.mk (A.Name x.name) x.aloc in
  let positional = a.posonlyargs @ a.args in
  let receiver, positional = match (in_class, positional) with
    | true, self :: rest -> (Some self, rest)
    | true, [] -> error loc "a method needs self"
    | false, ps -> (None, ps) in
  let args = List.map name positional @ (match a.vararg with Some v -> [ A.mk (A.Starred (name v)) v.aloc ] | None -> []) in
  let kws = List.map (fun (x : A.arg) -> { A.arg = Some x.name; value = name x; kloc = x.aloc }) a.kwonlyargs
            @ (match a.kwarg with Some k -> [ { A.arg = None; value = name k; kloc = k.aloc } ] | None -> []) in
  let callee = match receiver with
    | Some self -> A.mk (A.Attribute (name self, gname)) loc
    | None -> A.mk (A.Name gname) loc in
  (* of None: a class of its own, as None as a type argument is not supported yet *)
  let gcm = match y.desc with
    | A.Constant A.None_ -> A.mk (A.Name gcm_none_name) loc
    | _ -> A.mk (A.Subscript (A.mk (A.Name gcm_name) loc, y)) loc in
  let made = A.mk (A.Call (gcm, [ A.mk (A.Call (callee, args, kws)) loc ], [])) loc in
  let doc = match fd.body with ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d) :: _ -> [ d ] | _ -> [] in
  let wrapper = { fd with decorators = []; returns = Some gcm; body = doc @ [ { A.s = A.Return (Some made); sloc = loc } ] } in
  (* the wrapper passes every argument, so the generator takes no defaults *)
  let gen = { fd with fname = gname; decorators = []; returns = Some gen_ret;
                      fargs = { a with defaults = []; kw_defaults = List.map (fun _ -> None) a.kwonlyargs } } in
  (* the generator at the decorator's place, so that it and the wrapper have places of their own
     (Passes keys warnings by place); first, since a nested wrapper's closure calls it *)
  let at = match fd.decorators with
    | d :: _ -> { loc with A.line = d.loc.line; col = d.loc.col }
    | [] -> loc in
  Hashtbl.replace generated (!Diag.file, at) ();
  if raises_through fd.body then Hashtbl.replace passes_on (!Diag.file, loc) ();
  name_source gname at.line fd.fname;
  [ { A.s = A.FunctionDef gen; sloc = at }; { s with s = A.FunctionDef wrapper } ]

(* -- the module ----------------------------------------------------------------------- *)

(* Every name module [m] spells, in any scope *)
let names_of (m : A.module_) =
  let t = Hashtbl.create 64 in
  let add n = Hashtbl.replace t n () in
  let note (e : A.expr) = (match e.desc with A.Name n | A.Attribute (_, n) -> add n | _ -> ()); e in
  let rec walk (st : A.stmt) =
    (match st.s with
     | A.FunctionDef fd ->
       add fd.fname;
       List.iter (fun (x : A.arg) -> add x.name)
         (fd.fargs.posonlyargs @ fd.fargs.args @ fd.fargs.kwonlyargs @ Option.to_list fd.fargs.vararg @ Option.to_list fd.fargs.kwarg);
       List.iter walk fd.body
     | A.ClassDef c -> add c.cname; List.iter walk c.cbody
     | A.Import als | A.ImportFrom (_, als, _) -> List.iter (fun (a : A.alias) -> add (Option.value a.asname ~default:a.aname)) als
     | A.Global ns | A.Nonlocal ns -> List.iter add ns
     | _ -> ());
    List.iter (List.iter walk) (W.blocks st) in
  List.iter walk m.body;
  ignore (List.map (map_stmt note) m.body);
  t

(* A decorated function without a result's annotation, by its module's file: an error, but in dynamic code, whose
   contextmanager takes any generator function (stdlib/_dyn_contextlib.py). [module_] leaves it as it is. *)
let unannotated : (string, A.loc * string) Hashtbl.t = Hashtbl.create 4

let module_ (m : A.module_) : A.module_ =
  Hashtbl.remove unannotated !Diag.file;
  let cm = bindings m.body "contextmanager" and nc = bindings m.body "nullcontext" in
  let used = ref false and dynamic_method = ref false in
  (* every name the module spells, in any scope: a generator's name is none of them *)
  let names = lazy (names_of m) in
  let rec block ~in_class (b : A.stmt list) =
    List.concat_map (fun (s : A.stmt) ->
        match s.s with
        | A.FunctionDef ({ returns = None; is_async = false; _ } as fd) when List.exists (fun d -> names_it cm d "contextmanager") fd.decorators ->
          if not (Hashtbl.mem unannotated !Diag.file) then Hashtbl.replace unannotated !Diag.file (s.sloc, unannotated_text fd);
          if in_class && List.length fd.decorators = 1 && fd.fargs.args <> [] then begin
            (* (a method: the function that the decorator would make of it, written out) *)
            dynamic_method := true;
            let gname = generator_of (Lazy.force names) fd.fname and self = List.hd fd.fargs.args in
            let e d = A.mk d s.sloc and arg name = { A.name; annotation = None; aloc = s.sloc } in
            let made = e (A.Call (e (A.Name gcm_name), [ e (A.Attribute (e (A.Name self.name), gname)); e (A.Name "args"); e (A.Name "kwds") ], [])) in
            let fargs = { A.posonlyargs = [ self ]; args = []; vararg = Some (arg "args"); kwonlyargs = []; kw_defaults = []; kwarg = Some (arg "kwds"); defaults = [] } in
            let at = (List.hd fd.decorators).loc in
            [ inner ~in_class { A.s = A.FunctionDef { fd with fname = gname; decorators = [] }; sloc = { s.sloc with line = at.line; col = at.col } };
              { s with s = A.FunctionDef { fd with decorators = []; fargs; body = [ { A.s = A.Return (Some made); sloc = s.sloc } ] } } ]
          end
          else [ inner ~in_class s ]
        | A.FunctionDef fd when List.exists (fun d -> names_it cm d "contextmanager") fd.decorators ->
          used := true;
          List.map (inner ~in_class) (split ~in_class ~gname:(generator_of (Lazy.force names) fd.fname) s fd)
        | _ -> [ inner ~in_class s ]) b
  and inner ~in_class (s : A.stmt) =
    match s.s with
    | A.FunctionDef fd -> { s with s = A.FunctionDef { fd with body = block ~in_class:false fd.body } }
    | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = block ~in_class:true c.cbody } }
    | _ ->
      let sub = W.blocks s in
      if sub = [] then s
      else
        (* the blocks of a compound statement: rebuilt with each rewritten *)
        let r = block ~in_class in
        { s with s = (match s.s with
              | A.If (c, x, o) -> A.If (c, r x, r o)
              | A.While (c, x, o) -> A.While (c, r x, r o)
              | A.For (t, it, x, o) -> A.For (t, it, r x, r o)
              | A.With (items, x) -> A.With (items, r x)
              | A.Try (x, hs, o, f) -> A.Try (r x, List.map (fun (h : A.handler) -> { h with hbody = r h.hbody }) hs, r o, r f)
              | A.Match (x, cases) -> A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = r c.mbody }) cases)
              | d -> d) } in
  let has_cm = fst cm <> [] || snd cm <> [] and has_nc = fst nc <> [] || snd nc <> [] in
  if not has_cm && not has_nc then m
  else begin
    let body = if has_cm then block ~in_class:false m.body else m.body in
    (* what is left of contextmanager: a use other than as a decorator *)
    let body =
      if not has_cm || Hashtbl.mem unannotated !Diag.file then body
      else begin
        let check (e : A.expr) =
          if names_it cm e "contextmanager" then error e.loc "contextmanager is supported only as a decorator (@contextmanager)";
          e in
        let body = List.map (map_stmt check) body in
        (* the imports of contextmanager itself: the decorator is gone *)
        let rec drop (s : A.stmt) =
          match s.s with
          | A.ImportFrom (Some "contextlib", aliases, 0) -> (
            match List.filter (fun (a : A.alias) -> a.aname <> "contextmanager") aliases with
            | [] -> [ { s with s = A.Pass } ]
            | kept -> [ { s with s = A.ImportFrom (Some "contextlib", kept, 0) } ])
          | A.FunctionDef fd -> [ { s with s = A.FunctionDef { fd with body = List.concat_map drop fd.body } } ]
          | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = List.concat_map drop c.cbody } } ]
          | _ -> [ s ] in
        List.concat_map drop body
      end in
    (* nullcontext() is contextlib's _NullContext() *)
    let empty_null = ref false in
    let body =
      if not has_nc then body
      else
        List.map (map_stmt (fun (e : A.expr) ->
            match e.desc with
            | A.Call (f, [], []) when names_it nc f "nullcontext" ->
              empty_null := true;
              { e with desc = A.Call (A.mk (A.Name null_name) f.loc, [], []) }
            | _ -> e)) body in
    if not !used && not !empty_null && not !dynamic_method then { A.body }
    else begin
      let at = match body with s :: _ -> { s.sloc with end_line = s.sloc.line; end_col = s.sloc.col } | [] -> A.no_loc in
      let import m aname asname = { A.s = A.ImportFrom (Some m, [ { A.aname; asname; alias_loc = at } ], 0); sloc = at } in
      let imports =
        (if !dynamic_method then [ import "contextlib" "GeneratorContextManager" (Some gcm_name) ] else [])
        @ (if !used then [ import "contextlib" "_GeneratorContextManager" (Some gcm_name);
                         import "contextlib" "_GeneratorContextManagerNone" (Some gcm_none_name);
                         import "collections.abc" generator_name None ] else [])
        @ if !empty_null then [ import "contextlib" "_NullContext" (Some null_name) ] else [] in
      (* after the docstring, which stays the module's *)
      let body = match body with
        | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> doc :: imports @ rest
        | _ -> imports @ body in
      { A.body }
    end
  end
