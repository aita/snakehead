(* SPDX-License-Identifier: MIT *)
(* The loader (Front): the scopes of a module's names, for what a name is there: a module, a definition of another
   one, or the code's own. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk
open Front_find

(* [f ()], or [none] when it defers: [u] is then loaded again once the cycle is (settle). *)
let deferring (st : state) (u : unit_) ~none f =
  try f () with Defer -> Hashtbl.replace st.incomplete u.pyname (); none

(* -- scopes ----------------------------------------------------------------------- *)

(* Dynamic code reads [x] of module [m], which has no such name: CPython's AttributeError where that runs. The
   parts that follow it. *)
exception Absent of string * string * string list
(* The first such read in the first load of a program with the marker, which is that of an ordinary program and ends for it: not
   before the flow of types has had its turn, which comes in that load alone (load_program_once) *)
let absent_read : (string * exn) option ref = ref None
let absent_ended = ref false   (* (the load ended for it) *)

(* What a name stands for in a scope, as far as imports go: a module, another module's
   definition (the name the checker sees bound to it), or a local of the scope that hides
   both. An import inside a function binds its names only after it ([since]). *)
type bind = BMod of string | BKey of string | BLocal

(* [top]: the module's own scope's entry (a def, a class, an import at the top), not a local's. *)
type entry = { bind : bind; since : A.loc option; top : bool }

module Scope = Map.Make (String)
type env = entry Scope.t

(* [names] in the scope [env]: of two of a name the first counts, and before any of [env] *)
let within (env : env) (names : (string * entry) list) : env = List.fold_left (fun env (n, e) -> Scope.add n e env) env (List.rev names)
let lookup (env : env) n = Scope.find_opt n env

let module_of (env : env) n = match lookup env n with Some { bind = BMod m; _ } -> Some m | _ -> None

(* The direct subexpressions of [e], not inside a lambda (a scope of its own). *)
let children (e : A.expr) : A.expr list = match e.desc with A.Lambda _ -> [] | _ -> W.children e

let target_names = W.target_names

(* x := ... binds x in the enclosing function, even inside a comprehension. *)
let rec walrus_names (e : A.expr) =
  (match e.desc with A.NamedExpr ({ desc = A.Name n; _ }, _) -> [ n ] | _ -> []) @ List.concat_map walrus_names (children e)

(* The names a scope's body binds (Python: assigned anywhere in it, not in a nested scope),
   other than by imports; and the names it declares global. *)
let rec scope_names (body : A.stmt list) : string list * string list =
  let w = walrus_names and opt f = Option.fold ~none:[] ~some:f in
  let both = List.map (fun (s : A.stmt) ->
      let own = match s.s with
        | A.FunctionDef f -> ([ f.fname ], [])
        | A.ClassDef c -> ([ c.cname ], [])
        | A.Assign (ts, v) -> (List.concat_map target_names ts @ w v, [])
        | A.AugAssign (t, _, v) -> (target_names t @ w v, [])
        | A.AnnAssign (t, _, v, _) -> (target_names t @ opt w v, [])
        | A.Delete ts -> (List.concat_map target_names ts, [])
        | A.For (t, it, _, _) -> (target_names t @ w it, [])
        | A.While (t, _, _) | A.If (t, _, _) -> (w t, [])
        | A.With (items, _) -> (List.concat_map (fun (it : A.withitem) -> w it.context_expr @ opt target_names it.optional_vars) items, [])
        | A.Try (_, hs, _, _) -> (List.filter_map (fun (h : A.handler) -> h.hname) hs, [])
        | A.Return (Some e) | A.Expr e -> (w e, [])
        | A.Raise (a, b) -> (opt w a @ opt w b, [])
        | A.Assert (a, b) -> (w a @ opt w b, [])
        | A.Global ns -> ([], ns)
        | A.Match (x, cases) ->
          (w x @ List.concat_map (fun (c : A.match_case) -> W.pattern_names c.pattern @ opt w c.guard) cases, [])
        | A.Return None | A.Import _ | A.ImportFrom _ | A.Nonlocal _ | A.Pass | A.Break | A.Continue -> ([], []) in
      let inner = List.map scope_names (W.blocks s) in
      (fst own @ List.concat_map fst inner, snd own @ List.concat_map snd inner)) body in
  (List.concat_map fst both, List.concat_map snd both)

(* The imports inside the compound statements of a function (if, for, while, try, with), where each stands. Whether one ran decides
   whether its names are bound: they may be read after it in its own block alone, where it ran. *)
let inside_blocks : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 4   (* (by their module's name) *)
let nested_imports (body : A.stmt list) : A.stmt list =
  let places n b =
    let found = ref [] in
    List.iter (fun s -> ignore (Syntax.Ctxmgr.map_stmt (fun (e : A.expr) -> if e.desc = A.Name n then found := e.loc :: !found; e) s)) b;
    List.length !found in
  let imports = ref [] in
  let rec block ~top (b : A.stmt list) = match b with
    | [] -> ()
    | s :: rest ->
      (match s.s with
       | A.Import _ | A.ImportFrom _ -> if not top then imports := (s, rest) :: !imports
       | _ -> List.iter (block ~top:false) (W.blocks s));
      block ~top rest in
  block ~top:true body;
  if !imports <> [] then begin
    let rec bound (s : A.stmt) = W.import_names s @ List.concat_map (List.concat_map bound) (W.blocks s) in
    let all = List.concat_map bound body and assigned, globals = scope_names body in
    List.iter (fun ((s : A.stmt), rest) ->
        List.iter (fun n ->
            if List.length (List.filter (( = ) n) all) > 1 || List.mem n assigned || List.mem n globals || places n body <> places n rest then
              error s.sloc "an import inside an if, a for, a while, a try or a with of a function binds %s, which may be read only after it in the same block: whether it ran would decide what the name is" n)
          (W.import_names s)) !imports
  end;
  List.rev_map fst !imports

(* The module's `from __future__ import ...` statements (specification 3.2), as CPython 3.14
   takes them: only as the module's first statements after its docstring, and only the
   features CPython defines. `annotations` postpones every annotation (PEP 563), which changes
   nothing here: Snakehead already reads annotations as CPython 3.14 evaluates them, lazily
   (PEP 649), so a class defined below may be named unquoted in either case. The features
   always on in Python 3 (generator_stop, division...) are no-ops, as in CPython.
   barry_as_FLUFL, which changes the grammar (`<>` for `!=`), is not supported. Gives the
   module's body without them. *)
let future_noops = [ "nested_scopes"; "generators"; "division"; "absolute_import"; "with_statement"; "print_function";
                     "unicode_literals"; "generator_stop"; "annotations" ]

let strip_future (body : A.stmt list) =
  let is_future (s : A.stmt) = match s.s with A.ImportFrom (Some "__future__", _, 0) -> true | _ -> false in
  let feature (a : A.alias) =
    if List.mem a.aname future_noops then ()
    else if a.aname = "barry_as_FLUFL" then
      error a.alias_loc "from __future__ import barry_as_FLUFL is not supported: it changes the grammar (`<>` for `!=`), which Snakehead's parser does not"
    else error a.alias_loc "future feature %s is not defined" a.aname in
  let doc, rest = match body with
    | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d) :: rest -> ([ d ], rest)
    | _ -> ([], body) in
  let rec leading = function
    | { A.s = A.ImportFrom (Some "__future__", names, 0); _ } :: rest -> List.iter feature names; leading rest
    | rest -> rest in
  let rest = leading rest in
  let rec misplaced (b : A.stmt list) =
    List.iter (fun (s : A.stmt) ->
        if is_future s then error s.sloc "from __future__ imports must occur at the beginning of the file";
        (match s.s with A.FunctionDef f -> misplaced f.body | A.ClassDef c -> misplaced c.cbody | _ -> ());
        List.iter misplaced (W.blocks s)) b in
  misplaced rest;
  doc @ rest

(* -- loading ---------------------------------------------------------------------- *)

(* [x], which module [m] imports, named through [m]: mypy --strict takes it as private to [m]. *)
let not_reexported loc m x =
  error loc "module %s imports %s but does not re-export it (mypy --strict: no implicit re-export): import it from where it is defined, or write `import ... as %s` / `from ... import %s as %s` in %s, or list it in its __all__"
    m x x x x m

(* [x], which module [m] does not define: a name of a standard module that is not there yet
   (stdlib/traceback.py, SPEC.md 4.2) is labelled as such. *)
let no_name loc m x =
  let not_yet =
    [ ( "traceback",
        [ "format_exception_only"; "format_list"; "format_stack"; "print_tb"; "print_list"; "print_last"; "print_stack";
          "extract_stack"; "walk_stack"; "walk_tb"; "clear_frames"; "TracebackException"; "StackSummary" ] ) ] in
  (* threading's (SPEC.md 5.3), each with what does its work here *)
  let threading =
    [ ("current_thread", "give the thread's function its Thread or a name, or compare get_ident()");
      ("main_thread", "keep get_ident() of the main thread");
      ("local", "keep what is a thread's own in an object made by its function");
      ("Timer", "a Thread that waits on an Event with a timeout (event.wait(interval)) and then calls the function");
      ("Semaphore", "a Condition and a count"); ("BoundedSemaphore", "a Condition and a count");
      ("excepthook", "catch the exception in the thread's function");
      ("enumerate", "keep the Threads in a list"); ("active_count", "keep the Threads in a list") ] in
  (* gc's, which say how CPython's own collector works *)
  let gc =
    [ ("get_count", "there are no generations; snakehead.heap_info() has the heap's figures");
      ("get_stats", "there are no generations; snakehead.heap_info() has the heap's figures");
      ("get_threshold", "there are no generations, and the collector paces itself");
      ("set_threshold", "there are no generations, and the collector paces itself; disable() and enable() hold it off for a while") ] in
  match List.assoc_opt m not_yet with
  | _ when m = "concurrent.futures" -> Pools.no_name loc x
  | _ when m = "gc" && List.mem_assoc x gc -> error loc "gc.%s is not supported: %s" x (List.assoc x gc)
  | _ when m = "gc" && List.mem x [ "callbacks"; "garbage"; "get_debug"; "set_debug"; "get_objects"; "get_referents"; "get_referrers"; "is_finalized"; "is_tracked"; "DEBUG_COLLECTABLE"; "DEBUG_LEAK"; "DEBUG_SAVEALL"; "DEBUG_STATS"; "DEBUG_UNCOLLECTABLE" ] ->
    error loc "gc.%s is not supported: Snakehead's gc has collect, enable, disable, isenabled, freeze, unfreeze and get_freeze_count" x
  | _ when m = "threading" && List.mem_assoc x threading ->
    error loc "threading.%s is not supported by Snakehead yet (SPEC.md 5.3): %s" x (List.assoc x threading)
  | Some names when List.mem x names -> error loc "%s.%s is not supported by Snakehead yet (SPEC.md 4.2)" m x
  | _ when Hashtbl.mem Syntax.Decorate.left_out x ->
    error loc "%s of module %s takes a ParamSpec's Callable: it is supported only as a decorator of its own module's functions (docs/design/decorators.md)" x m
  | _ when m = Log_calls.log_module ->
    error loc "snakehead.log has no %s%s" x
      (match x with
       | "critical" | "fatal" -> ": write log.log(log.CRITICAL, ...), or log.error(...)"
       | "exception" -> ": write log.error(..., error=e)"
       | "getLogger" -> ": a call logs under its module's name; log.logger(name) is for another"
       | "File" | "on_error" | "span" | "traced" | "current_span" | "adopt_logging" -> " yet"
       | _ -> "")
  | _ when m = "contextlib" && (x = "AbstractContextManager" || x = "AbstractAsyncContextManager") ->
    error loc "from contextlib import %s is not supported yet: name the class of the objects, with its __enter__ and __exit__" x
  | _ -> error loc "module %s has no name %s" m x

(* The packages above module [m] that have an __init__.py, outermost first: importing
   a.b.c runs a's, then a.b's, as CPython runs them. A package being loaded is left out: its
   __init__.py is running already (CPython finds it in sys.modules). *)
let parent_packages (st : state) m =
  let parts = String.split_on_char '.' m in
  let n = List.length parts in
  List.filter_map (fun i ->
      let p = String.concat "." (List.filteri (fun j _ -> j <= i) parts) in
      if i < n - 1 && find_file st p <> None && not (List.mem p st.stack) then Some p else None) (List.init n Fun.id)

(* Where a module imports one of the program's modules, a marker of it in its place: the
   module's initialisation (or the function) runs that one's there (W.import_marker). *)
let marker (s : A.stmt) pyname =
  let l = s.sloc in
  { A.s = A.Expr (A.mk (A.Call (A.mk (A.Name W.import_marker) l, [ A.mk (A.Constant (A.Str (cpp_module_name pyname))) l ], [])) l); sloc = l }

(* The markers of an import inside a function: each of the program's modules it imports (a
   package before the submodules taken from it), whose initialisation runs there, at the first
   call that reaches it, as CPython runs it. *)
let function_markers (st : state) (s : A.stmt) ~need absolute_of =
  let has m = find_file st m <> None in
  let with_parents m = List.map (fun p -> need p; marker s p) (parent_packages st m) @ [ marker s m ] in
  match s.s with
  | A.Import aliases -> List.concat_map (fun (a : A.alias) -> if has a.aname then with_parents a.aname else []) aliases
  | A.ImportFrom (modname, names, level) ->
    let absolute = absolute_of modname level in
    (if has absolute then with_parents absolute else List.map (fun p -> need p; marker s p) (parent_packages st absolute))
    @ List.filter_map (fun (a : A.alias) -> let sub = absolute ^ "." ^ a.aname in if has sub then Some (marker s sub) else None) names
  | _ -> []

(* An operator as an augmented assignment writes it (`+` of `+=`). *)
let binop_text (o : A.binop) =
  match o with
  | A.Add -> "+" | A.Sub -> "-" | A.Mult -> "*" | A.MatMult -> "@" | A.Div -> "/" | A.Mod -> "%" | A.Pow -> "**"
  | A.LShift -> "<<" | A.RShift -> ">>" | A.BitOr -> "|" | A.BitXor -> "^" | A.BitAnd -> "&" | A.FloorDiv -> "//"

(* The scope the loader is rewriting (W.top_uses): where it starts. *)
let cur_scope : A.loc ref = ref A.no_loc

let in_scope (loc : A.loc) f =
  let saved = !cur_scope in
  cur_scope := loc;
  Fun.protect ~finally:(fun () -> cur_scope := saved) f

(* Whether uses are recorded: not in an annotation, which CPython does not evaluate where it is
   written (PEP 649: a function's, a class's and the module's are evaluated lazily, a local
   variable's never). *)
let recording = ref true

let in_annotation f =
  let saved = !recording in
  recording := false;
  Fun.protect ~finally:(fun () -> recording := saved) f

(* The parameter that is the object or the class in the method being rewritten, and its class. *)
let receiver : (string * string) option ref = ref None
let with_receiver r f =
  let saved = !receiver in
  receiver := r;
  Fun.protect ~finally:(fun () -> receiver := saved) f

(* Where self.B read a class defined inside a class: the file, the place, the method's class and B
   (inner_overridden). Lifetime: one program. *)
let method_def = ref false   (* the def rewritten next is a method's own *)
let through_object : (string * A.loc * (unit_ * string) * string) list ref = ref []

(* A use of [n] in the scope being rewritten, when [u]'s top binds it by a def, a class, an
   import (of the program's modules or of the standard library's) or a constant (u.top_lines). *)
let top_use (u : unit_) n =
  match Hashtbl.find_opt u.top_lines n with
  | Some (line, import) when !recording ->
    let key = (u.cname, !cur_scope.line, !cur_scope.col) in
    let old = Option.value (Hashtbl.find_opt W.top_uses key) ~default:[] in
    if not (List.exists (fun (x : W.top_use) -> x.tu_name = n) old) then
      Hashtbl.replace W.top_uses key ({ W.tu_name = n; tu_line = line; tu_import = import } :: old)
  | _ -> ()
