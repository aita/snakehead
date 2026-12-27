(* SPDX-License-Identifier: MIT *)
(* Decorators written in the program (docs/design/decorators.md), rewritten on each module right
   after it is parsed, before its imports are resolved:

       @a(1)                          def _decorated_f(x: int) -> int:
       @b                                 ...
       def f(x: int) -> int:          f = a(1)(b(_decorated_f))
           ...

   which is what CPython runs: f is a module variable (a local, in a function's body) holding the
   function value the decorators give. Where every decorator of f is transparent (a function of
   this module that only wraps: a nested def and its return), f is the wrapper itself, a function
   with the decorated one and the decorator's constant arguments written in, and the application
   is only checked ([checked_name]); a ParamSpec decorator has this form only.

   The decorators the compiler knows (@noalloc, @overload, @dataclass, @property...) stay on the
   definition. functools.wraps(f) on a def of a function's body is dropped: what it copies cannot
   be read from a function value. *)

module A = Ast
module W = Ast_walk

let error = Diag.error

(* The name of the statement `$decorated(d(f))`: an application checked and not run *)
let checked_name = "$decorated"

(* The annotation of a variable of dynamic code, Any whatever the module imports (Types.ann_ty) *)
let any_name = "$any"

(* The name of the statement `$decorated_class(d(C), d)`: d called with the class, which it must
   give back (Check: [gives_back]) *)
let class_name = "$decorated_class"

(* The ParamSpec decorators left out of the modules read, by name: for the error of a module that
   imports one (Front) *)
let left_out : (string, unit) Hashtbl.t = Hashtbl.create 4

(* The modules whose decorators the compiler knows, and those decorators' names, which stay known
   where the module does not import them (the checker's error asks for the import) *)
let known_modules = [ "snakehead"; "snakehead.pragma"; "snakehead.types"; "snakehead.runtime"; "typing"; "abc"; "dataclasses"; "contextlib"; "functools"; "enum"; "warnings" ]

let known_names =
  [ "noalloc"; "noraise"; "final"; "override"; "overload"; "cpp"; "contextmanager"; "dataclass"; "abstractmethod";
    "staticmethod"; "classmethod"; "property" ]

(* The name a decorator starts with: d of @d, @d(1), @d.m *)
let rec root (d : A.expr) =
  match d.desc with
  | A.Name n -> Some n
  | A.Attribute (a, _) | A.Call (a, _, _) | A.Subscript (a, _) -> root a
  | _ -> None

(* `@ffi.def_extern()`, on a function C calls: the compiler's own (Cdata_check), where `ffi` comes
   from a module cffi made *)
let is_def_extern (d : A.expr) =
  match d.desc with
  | A.Call ({ desc = A.Attribute ({ desc = A.Name _; _ }, "def_extern"); _ }, _, _)
  | A.Attribute ({ desc = A.Name _; _ }, "def_extern") -> true
  | _ -> false

(* The names the module's top binds: true to the program's (a def, a class, a variable, an import
   of another module), false to a known module's *)
let top_names (body : A.stmt list) =
  let t = Hashtbl.create 32 in
  let rec walk (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f -> Hashtbl.replace t f.fname true
     | A.ClassDef c -> Hashtbl.replace t c.cname true
     | A.ImportFrom (m, als, level) ->
       let own = level > 0 || not (List.mem (Option.value m ~default:"") known_modules) in
       List.iter (fun (a : A.alias) -> Hashtbl.replace t (Option.value a.asname ~default:a.aname) own) als
     | A.Import als ->
       List.iter (fun (a : A.alias) ->
           let bound = match a.asname with Some n -> n | None -> List.hd (String.split_on_char '.' a.aname) in
           Hashtbl.replace t bound (not (List.mem a.aname known_modules))) als
     | _ -> ());
    List.iter (List.iter walk) (W.blocks s) in
  List.iter walk body;
  Hashtbl.iter (fun n () -> Hashtbl.replace t n true) (W.assigned_names body);
  t

(* -- transparent decorators ------------------------------------------------------------ *)

(* A decorator that only wraps: its parameter (the decorated function), the wrapper, whether it is
   under functools.wraps, the ParamSpec's name and its result's type parameter, if any *)
type wrapping = { fparam : string; wrapper : A.funcdef; wloc : A.loc; wrapped : bool; pspec : (string * string option) option;
                  state : A.stmt list }

(* [state] of a wrapping: what the decorator does before it defines the wrapper, once for each function it
   decorates: it sets variables that the wrapper uses, or calls something. Each application's are written after the
   function, with a module variable for each of the decorator's ([kept]).
   What has a scope or a place of its own (a lambda, a comprehension) is none of it. *)
let state_names (state : A.stmt list) =
  List.sort_uniq compare (List.filter_map (fun (s : A.stmt) -> match s.s with
      | A.Assign ([ { desc = A.Name n; _ } ], _) | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> Some n
      | _ -> None) state)

let is_state (s : A.stmt) =
  let plain = ref true in
  let see (e : A.expr) =
    (match e.desc with
     | A.Lambda _ | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ | A.NamedExpr _ | A.Await _ | A.Yield _ | A.YieldFrom _ -> plain := false
     | _ -> ());
    e in
  ignore (Ctxmgr.map_stmt see s);
  !plain && (match s.s with
      | A.Assign ([ { desc = A.Name _; _ } ], _) | A.AnnAssign ({ desc = A.Name _; _ }, _, Some _, _) | A.Expr _ -> true
      | _ -> false)

let without_doc (b : A.stmt list) =
  match b with { s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } :: rest -> rest | b -> b

(* Two annotations written alike, whatever their places *)
let rec same (a : A.expr) (b : A.expr) =
  let strip (e : A.expr) = Ctxmgr.map_expr (fun x -> { x with loc = A.no_loc }) e in
  match (a.desc, b.desc) with
  | A.Constant (A.Str x), A.Constant (A.Str y) -> x = y
  | A.Constant (A.Str x), _ -> (match b.desc with A.Name y -> x = y | _ -> false)
  | _, A.Constant (A.Str _) -> same b a
  | _ -> strip a = strip b

let plain_name (e : A.expr) = match e.desc with A.Name n -> Some n | _ -> None

(* Callable[[A, B], R] or Callable[P, R]: its parameters and its result *)
let callable (e : A.expr option) =
  match e with
  | Some { desc = A.Subscript (c, { desc = A.Tuple [ ps; r ]; _ }); _ }
    when (match c.desc with A.Name "Callable" | A.Attribute (_, "Callable") -> true | _ -> false) ->
    (match ps.desc with
     | A.List ps -> Some (`Types ps, r)
     | A.Name p -> Some (`Spec p, r)
     | _ -> None)
  | _ -> None

let is_wraps known (d : A.expr) =
  match d.desc with
  | A.Call ({ desc = A.Name w; _ }, [ { desc = A.Name _; _ } ], []) -> Hashtbl.mem known w
  | A.Call ({ desc = A.Attribute ({ desc = A.Name m; _ }, "wraps"); _ }, [ { desc = A.Name _; _ } ], []) -> Hashtbl.mem known (m ^ ".wraps")
  | _ -> false

(* The names a def's body uses (in any scope inside it) and those it assigns *)
let uses n (b : A.stmt list) =
  let found = ref false in
  ignore (List.map (Ctxmgr.map_stmt (fun e -> (match e.desc with A.Name x when x = n -> found := true | _ -> ()); e)) b);
  let rec walk (s : A.stmt) =
    (match s.s with A.Nonlocal ns | A.Global ns -> if List.mem n ns then found := true
                  | A.FunctionDef f -> List.iter walk f.body | _ -> ());
    List.iter (List.iter walk) (W.blocks s) in
  List.iter walk b;
  !found

(* Whether a def of the wrapper's, or itself, assigns a variable that is not the wrapper's own *)
let rebinds own (b : A.stmt list) =
  let locals = W.assigned_names b in
  let found = ref false in
  let rec walk (s : A.stmt) =
    (match s.s with
     | A.Nonlocal ns -> if List.exists (fun n -> not (Hashtbl.mem locals n || List.mem n own)) ns then found := true
     | A.FunctionDef f -> List.iter walk f.body
     | _ -> ());
    List.iter (List.iter walk) (W.blocks s) in
  List.iter walk b;
  !found

(* Whether [b] or a scope inside it (a def, a lambda, a comprehension, a clause, a pattern) binds
   [n]: a name the expansion replaces must mean the decorator's everywhere. [own] false: not
   counting the assignments of [b]'s own scope *)
let binds ?(own = true) n (b : A.stmt list) =
  let found = ref false in
  let is (x : A.arg) = if x.name = n then found := true in
  let args (a : A.arguments) =
    List.iter is (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
  let expr (e : A.expr) =
    (match e.desc with
     | A.Lambda (a, _) -> args a
     | A.ListComp (_, gs) | A.SetComp (_, gs) | A.DictComp (_, _, gs) | A.GeneratorExp (_, gs) ->
       List.iter (fun (g : A.comprehension) -> if List.mem n (W.target_names g.target) then found := true) gs
     | A.NamedExpr (t, _) -> if List.mem n (W.target_names t) then found := true
     | _ -> ());
    e in
  let rec body b =
    if Hashtbl.mem (W.assigned_names b) n then found := true;
    List.iter stmt b
  and stmt (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f -> args f.fargs; body f.body
     | A.ClassDef c -> if c.cname = n then found := true; body c.cbody
     | A.Global ns | A.Nonlocal ns -> if List.mem n ns then found := true
     | A.Try (_, hs, _, _) -> if List.exists (fun (h : A.handler) -> h.hname = Some n) hs then found := true
     | A.Import als | A.ImportFrom (_, als, _) ->
       if List.exists (fun (a : A.alias) -> Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname)) = n) als then found := true
     | _ -> ());
    List.iter (List.iter stmt) (W.blocks s) in
  if own then body b else List.iter stmt b;
  List.iter (fun s -> ignore (Ctxmgr.map_stmt expr s)) b;
  !found

(* The wrapper's body [b] with the decorator's variable [n], which it reads and, where it declares it
   `nonlocal`, assigns, as the module variable [n']; None where a scope in it has another variable of the name *)
let kept n n' (b : A.stmt list) =
  let other = ref false in
  let declared b =
    let found = ref false in
    let rec walk (s : A.stmt) =
      (match s.s with A.Nonlocal ns -> if List.mem n ns then found := true | _ -> ());
      List.iter (List.iter walk) (W.blocks s) in
    List.iter walk b;
    !found in
  let rec scope b =
    if Hashtbl.mem (W.assigned_names b) n && not (declared b) then other := true;
    List.iter inner b
  and inner (s : A.stmt) =
    (match s.s with A.FunctionDef f -> scope f.body | _ -> ());
    List.iter (List.iter inner) (W.blocks s) in
  scope b;
  let rec globals (s : A.stmt) : A.stmt list =
    let bs = List.concat_map globals in
    match s.s with
    | A.Nonlocal ns when List.mem n ns ->
      (match List.filter (fun m -> m <> n) ns with [] -> [] | rest -> [ { s with s = A.Nonlocal rest } ])
      @ [ { s with s = A.Global [ n' ] } ]
    | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = bs f.body } } ]
    | d ->
      [ { s with s = (match d with
            | A.If (c, x, o) -> A.If (c, bs x, bs o)
            | A.While (c, x, o) -> A.While (c, bs x, bs o)
            | A.For (t, it, x, o) -> A.For (t, it, bs x, bs o)
            | A.With (items, x) -> A.With (items, bs x)
            | A.Try (x, hs, o, f) -> A.Try (bs x, List.map (fun (h : A.handler) -> { h with hbody = bs h.hbody }) hs, bs o, bs f)
            | A.Match (x, cs) -> A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = bs c.mbody }) cs)
            | d -> d) } ] in
  let rename (e : A.expr) = match e.desc with A.Name m when m = n -> { e with desc = A.Name n' } | _ -> e in
  let b = List.map (Ctxmgr.map_stmt rename) (List.concat_map globals b) in
  (* (what is left of the name: a parameter, a def, an `except ... as`, a pattern) *)
  if !other || binds n b then None else Some b

(* [body] (a decorator's, its parameter [fparam] and result annotated) as a wrapper and its
   return, or why it is not *)
let wrapping wraps ~(params : A.arguments) ~returns ~(type_params : A.type_param list) (body : A.stmt list) : (wrapping, string) result =
  let rec split state = function
    | (s : A.stmt) :: rest when is_state s -> split (s :: state) rest
    | rest -> (List.rev state, rest) in
  let state, body = split [] (without_doc body) in
  let names = state_names state in
  match (params, body) with
  | ( { posonlyargs = []; args = [ fp ]; vararg = None; kwonlyargs = []; kwarg = None; defaults = []; _ },
      [ { s = A.FunctionDef w; sloc = wloc }; { s = A.Return (Some { desc = A.Name r; _ }); _ } ] ) when r = w.fname -> (
    let wrapped, others = List.partition (is_wraps wraps) w.decorators in
    let a = w.fargs in
    let own = List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
    let wrapped_it = List.for_all (fun (d : A.expr) -> match d.desc with
        | A.Call (_, [ { desc = A.Name x; _ } ], _) -> x = fp.name | _ -> false) wrapped in
    if others <> [] || not wrapped_it then Error "its wrapper is decorated"
    else if w.is_async || W.contains_yield w.body then Error "its wrapper is a generator or an async function"
    else if w.type_params <> [] then Error "its wrapper is generic"
    else if rebinds (names @ own) w.body then Error "its wrapper assigns a variable of the decorator (nonlocal)"
    else if uses w.fname w.body then Error (Printf.sprintf "its wrapper names itself (%s)" w.fname)
    else if List.mem fp.name (names @ own) || binds fp.name w.body then Error (Printf.sprintf "its wrapper binds %s again" fp.name)
    else match List.find_opt (fun n -> List.mem n own || kept n "$kept" w.body = None) names with
    | Some n -> Error (Printf.sprintf "its wrapper has another variable named %s, as the decorator's" n)
    | None ->
      let specs, tvars = List.partition (fun (t : A.type_param) -> String.starts_with ~prefix:"**" t.tname) type_params in
      match (specs, callable fp.annotation, callable returns) with
      | [], Some (`Types _, _), Some (`Types ps, r) when tvars = [] ->
        let given = a.posonlyargs @ a.args in
        if a.vararg <> None || a.kwarg <> None || a.kwonlyargs <> [] || a.defaults <> [] then Error "its wrapper has other parameters than the Callable it gives"
        else if List.length given = List.length ps
             && List.for_all2 (fun (x : A.arg) t -> match x.annotation with Some u -> same u t | None -> false) given ps
             && (match w.returns with Some u -> same u r | None -> false)
        then Ok { fparam = fp.name; wrapper = w; wloc; wrapped = wrapped <> []; pspec = None; state }
        else Error "its wrapper is not annotated as the Callable it gives"
      | [ spec ], Some (`Spec p, res), Some (`Spec q, out) ->
        let name = String.sub spec.tname 2 (String.length spec.tname - 2) in
        let part (x : A.arg option) k = match x with
          | Some { annotation = Some { desc = A.Attribute ({ desc = A.Name s; _ }, k'); _ }; _ } -> s = name && k = k'
          | _ -> false in
        let result = match (tvars, plain_name res) with
          | [ t ], Some n when t.tname = n && t.tbound = None -> Some (Some n)
          | [], _ -> Some None
          | _ -> None in
        if p <> name || q <> name then Error "its Callables take other parameters than its ParamSpec's"
        else if result = None then Error "it has type parameters besides its ParamSpec and its function's result"
        else if a.posonlyargs @ a.args @ a.kwonlyargs <> [] || not (part a.vararg "args" && part a.kwarg "kwargs") then
          Error (Printf.sprintf "its wrapper's parameters are not *args: %s.args, **kwargs: %s.kwargs" name name)
        else if List.exists (fun (x : A.arg) -> binds x.name w.body) (Option.to_list a.vararg @ Option.to_list a.kwarg) then
          Error "its wrapper binds the name of its *args or **kwargs again"
        else if not (match w.returns with Some u -> same u out | None -> false) then Error "its wrapper is not annotated as the Callable it gives"
        else Ok { fparam = fp.name; wrapper = w; wloc; wrapped = wrapped <> []; pspec = Some (name, Option.get result); state }
      | _ :: _, _, _ -> Error "its annotations are not Callable[P, R]"
      | [], _, _ -> Error "its types are not Callable[[A, B], R] of known types")
  | _ -> Error "it does more than set variables, define a function and return it"

(* The module's functions by name: those defined once, undecorated, which a decorator may be *)
let functions (body : A.stmt list) =
  let t = Hashtbl.create 16 in
  List.iter (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef f -> Hashtbl.replace t f.fname (if W.binding_sites body f.fname > 1 then None else Some f)
      | _ -> ()) body;
  t

let is_paramspec (f : A.funcdef) =
  let spec (f : A.funcdef) = List.exists (fun (t : A.type_param) -> String.starts_with ~prefix:"**" t.tname) f.type_params in
  spec f || List.exists (fun (s : A.stmt) -> match s.s with A.FunctionDef g -> spec g | _ -> false) f.body

let rec constant (e : A.expr) =
  match e.desc with
  | A.Constant _ -> true
  | A.UnaryOp ((A.USub | A.UAdd | A.Invert | A.Not), x) -> constant x
  | _ -> false

(* What decorator [d] is: a wrapping and what its factory's parameters hold (the parameter's name
   and annotation, a constant); or why not.
   One defined below its use ([later]) is no such: CPython raises NameError there, as the value
   form's check of the initialisation's order says. *)
let transparent wraps funcs ~later (d : A.expr) : (wrapping * (string * A.expr * A.expr) list, string) result =
  let find n : A.funcdef option = Option.join (Hashtbl.find_opt funcs n) in
  if (match root d with Some n -> later n d.loc | None -> false) then Error "it is defined only later in the module (CPython raises NameError here)"
  else
  match d.desc with
  | A.Name n -> (
    match find n with
    | Some f when f.decorators = [] && not f.is_async ->
      Result.map (fun w -> (w, [])) (wrapping wraps ~params:f.fargs ~returns:f.returns ~type_params:f.type_params f.body)
    | _ -> Error "it is not a function of this module")
  | A.Call ({ desc = A.Name n; _ }, args, kws) -> (
    match find n with
    | Some f when f.decorators = [] && not f.is_async -> (
      let a = f.fargs in
      match without_doc f.body with
      | [ { s = A.FunctionDef g; _ }; { s = A.Return (Some { desc = A.Name r; _ }); _ } ]
        when r = g.fname && g.decorators = [] && not g.is_async ->
        if a.vararg <> None || a.kwarg <> None then Error "it takes *args or **kwargs"
        else begin
          let positional = a.posonlyargs @ a.args in
          let nd = List.length a.defaults and np = List.length positional in
          let value i (x : A.arg) =
            match List.nth_opt args i with
            | Some v when i < np -> Some v
            | _ -> (
              match List.find_opt (fun (k : A.keyword) -> k.arg = Some x.name) kws with
              | Some k -> Some k.value
              | None -> if i < np then (if i >= np - nd then Some (List.nth a.defaults (i - (np - nd))) else None)
                else Option.join (List.nth_opt a.kw_defaults (i - np))) in
          let given = List.mapi (fun i (x : A.arg) -> (x.name, value i x)) (positional @ a.kwonlyargs) in
          let known (k : A.keyword) = match k.arg with Some n -> List.mem_assoc n given | None -> false in
          if List.length args > np || not (List.for_all known kws) || List.exists (fun (_, v) -> v = None) given then
            Error "its arguments do not fit"
          else if not (List.for_all (fun (_, v) -> constant (Option.get v)) given) then Error "its arguments are not constants"
          else
            match wrapping wraps ~params:g.fargs ~returns:g.returns ~type_params:(f.type_params @ g.type_params) g.body with
            | Error e -> Error e
            | Ok w ->
              let wa = w.wrapper.fargs in
              let own = wa.posonlyargs @ wa.args @ Option.to_list wa.vararg @ Option.to_list wa.kwarg in
              let taken n = n = w.fparam || List.exists (fun (x : A.arg) -> x.name = n) own || binds n w.wrapper.body in
              let anns = List.map (fun (x : A.arg) -> (x.name, x.annotation)) (positional @ a.kwonlyargs) in
              if List.exists (fun (n, _) -> taken n) given then Error "its wrapper binds the name of an argument of the decorator again"
              else if List.exists (fun (_, t) -> t = None) anns then Error "its parameters are not annotated"
              else Ok (w, List.map (fun (n, v) -> (n, Option.get (List.assoc n anns), Option.get v)) given)
        end
      | _ -> Error "it does more than define a decorator and return it")
    | _ -> Error "it is not a function of this module")
  | _ -> Error "it is not a function of this module"

(* Whether a class decorator gives back the class it is given, as its code shows: every return of
   [f] is its first parameter, which it never assigns; [called], of a decorator with arguments,
   those of the function it defines and returns *)
let rec gives_back ~called (f : A.funcdef) =
  let rec returns (s : A.stmt) =
    (match s.s with A.Return v -> [ v ] | _ -> []) @ List.concat_map returns (List.concat (W.blocks s)) in
  let all = List.concat_map returns f.body in
  let named n = all <> [] && List.for_all (function Some { A.desc = A.Name m; _ } -> m = n | _ -> false) all in
  if called then
    List.exists (fun (s : A.stmt) -> match s.s with
        | A.FunctionDef g -> named g.fname && W.binding_sites f.body g.fname = 1 && gives_back ~called:false g
        | _ -> false) f.body
  else
    match f.fargs.posonlyargs @ f.fargs.args with
    | p :: _ -> named p.name && not (Hashtbl.mem (W.assigned_names f.body) p.name) && not (rebinds [] f.body)
    | [] -> false

(* -- the expansion --------------------------------------------------------------------- *)

(* A wrapper's body where the function it calls, [target], returns None, which is no value of the
   subset's: its calls are statements, and a variable that holds only their result is None; one
   that is bound otherwise too (by a def, a pattern, in a scope inside, `global`) is [refused].
   The variable stays, True once it is assigned, and a statement that reads it reads that first:
   so a read before the assignment is found as any variable's is. *)
let without_result ~target ~refused (body : A.stmt list) =
  let is_call (e : A.expr) = match e.desc with A.Call ({ desc = A.Name n; _ }, _, _) -> n = target | _ -> false in
  let held = Hashtbl.create 4 in
  (* the result, or a variable that holds it (`out: R = r`) *)
  let is_none (e : A.expr) = is_call e || (match e.desc with A.Name n -> Hashtbl.mem held n | A.Constant A.None_ -> true | _ -> false) in
  let rec find (s : A.stmt) =
    (match s.s with
     | A.Assign ([ { desc = A.Name r; _ } ], v) | A.AnnAssign ({ desc = A.Name r; _ }, _, Some v, _)
       when is_none v && v.desc <> A.Constant A.None_ -> Hashtbl.replace held r ()
     | _ -> ());
    List.iter (List.iter find) (W.blocks s) in
  let rec grow () = let k = Hashtbl.length held in List.iter find body; if Hashtbl.length held > k then grow () in
  grow ();
  let rec other (s : A.stmt) =
    (match s.s with
     | A.Assign ([ { desc = A.Name _; _ } ], v) | A.AnnAssign ({ desc = A.Name _; _ }, _, Some v, _) when is_none v -> ()
     | A.Assign _ | A.AnnAssign _ | A.AugAssign _ | A.For _ | A.With _ ->
       Hashtbl.iter (fun n () -> Hashtbl.remove held n) (W.assigned_names [ { s with s = (match s.s with A.For (t, i, _, _) -> A.For (t, i, [], []) | A.With (i, _) -> A.With (i, []) | d -> d) } ])
     | _ -> ());
    List.iter (List.iter other) (W.blocks s) in
  let rec shrink () = let k = Hashtbl.length held in List.iter other body; if Hashtbl.length held < k then shrink () in
  shrink ();
  let results = Hashtbl.create 4 in
  let rec count (s : A.stmt) =
    (match s.s with
     | A.Assign ([ { desc = A.Name r; _ } ], v) | A.AnnAssign ({ desc = A.Name r; _ }, _, Some v, _) when is_none v ->
       Hashtbl.replace results r (1 + Option.value (Hashtbl.find_opt results r) ~default:0)
     | _ -> ());
    List.iter (List.iter count) (W.blocks s) in
  List.iter count body;
  let bare n = W.binding_sites body n > Option.value (Hashtbl.find_opt results n) ~default:0 in
  Hashtbl.iter (fun n () -> if bare n || binds ~own:false n body then refused n) held;
  let none (e : A.expr) = match e.desc with
    | A.Name n when Hashtbl.mem held n -> { e with desc = A.Constant A.None_ } | _ -> e in
  let reads (es : A.expr list) (s : A.stmt) =
    let found = ref [] in
    let see (e : A.expr) =
      (match e.desc with A.Name n when Hashtbl.mem held n && not (List.mem n !found) -> found := n :: !found | _ -> ()); e in
    List.iter (fun e -> ignore (Ctxmgr.map_expr see e)) es;
    List.rev_map (fun n -> { s with A.s = A.Expr (A.mk (A.Name n) s.A.sloc) }) !found in
  let assigned (s : A.stmt) r =
    { s with A.s = A.Assign ([ A.mk (A.Name r) s.A.sloc ], A.mk (A.Constant (A.Bool true)) s.A.sloc) } in
  let rec stmt (s : A.stmt) : A.stmt list =
    let b = List.concat_map stmt in
    let whole (s' : A.stmt) =   (* a statement without blocks: what it reads, in any part of it *)
      let es = ref [] in
      ignore (Ctxmgr.map_stmt (fun e -> es := e :: !es; e) s');
      reads !es s @ [ Ctxmgr.map_stmt none s' ] in
    match s.s with
    | A.Assign ([ { desc = A.Name r; _ } ], v) | A.AnnAssign ({ desc = A.Name r; _ }, _, Some v, _) when is_call v && Hashtbl.mem held r ->
      reads [ v ] s @ [ { s with s = A.Expr (Ctxmgr.map_expr none v) }; assigned s r ]
    | A.Assign ([ { desc = A.Name r; _ } ], v) | A.AnnAssign ({ desc = A.Name r; _ }, _, Some v, _) when is_none v && Hashtbl.mem held r ->
      reads [ v ] s @ [ assigned s r ]
    | A.Return (Some v) when is_call v -> reads [ v ] s @ [ { s with s = A.Expr (Ctxmgr.map_expr none v) }; { s with s = A.Return None } ]
    | A.If (c, x, o) -> reads [ c ] s @ [ { s with s = A.If (Ctxmgr.map_expr none c, b x, b o) } ]
    | A.While (c, x, o) -> reads [ c ] s @ [ { s with s = A.While (Ctxmgr.map_expr none c, b x, b o) } ]
    | A.For (t, it, x, o) -> reads [ it ] s @ [ { s with s = A.For (t, Ctxmgr.map_expr none it, b x, b o) } ]
    | A.With (items, x) ->
      reads (List.map (fun (i : A.withitem) -> i.context_expr) items) s
      @ [ { s with s = A.With (List.map (fun (i : A.withitem) -> { i with context_expr = Ctxmgr.map_expr none i.context_expr }) items, b x) } ]
    | A.Try (x, hs, o, f) ->
      [ { s with s = A.Try (b x, List.map (fun (h : A.handler) -> { h with hbody = b h.hbody }) hs, b o, b f) } ]
    | A.Match (x, cs) ->
      (* (the subject and the guards, then the bodies) *)
      reads (x :: List.filter_map (fun (c : A.match_case) -> c.guard) cs) s @
      (match (Ctxmgr.map_stmt none { s with s = A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = [] }) cs) }).s with
       | A.Match (x, heads) ->
         [ { s with s = A.Match (x, List.map2 (fun (h : A.match_case) (c : A.match_case) -> { h with mbody = b c.mbody }) heads cs) } ]
       | _ -> [ s ])
    | _ -> whole s in
  List.concat_map stmt body

(* The wrapper's own variable [n] in [body] (a local, a comprehension's, a lambda's parameter) under
   the name [n'], as the decorated function has a parameter [n]; None where [n] is not such a one:
   a name of the module's, or bound otherwise (a def, an `except ... as`, a pattern) *)
let renamed n n' (body : A.stmt list) =
  let bound = ref (Hashtbl.mem (W.assigned_names body) n) and other = ref false in
  let expr (e : A.expr) =
    let gens (gs : A.comprehension list) =
      List.iter (fun (g : A.comprehension) -> if List.mem n (W.target_names g.target) then bound := true) gs in
    match e.desc with
    | A.Name m when m = n -> { e with desc = A.Name n' }
    | A.ListComp (_, gs) | A.SetComp (_, gs) | A.DictComp (_, _, gs) | A.GeneratorExp (_, gs) -> gens gs; e
    | A.Lambda (a, b) ->
      let arg (x : A.arg) = if x.name = n then (bound := true; { x with name = n' }) else x in
      { e with desc = A.Lambda ({ a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args;
                                         kwonlyargs = List.map arg a.kwonlyargs; vararg = Option.map arg a.vararg }, b) }
    | _ -> e in
  let rec odd (s : A.stmt) =
    (match s.s with
     | A.FunctionDef g ->
       let a = g.fargs in
       if g.fname = n || List.exists (fun (x : A.arg) -> x.name = n)
            (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) then other := true;
       List.iter odd g.body
     | A.Try (_, hs, _, _) -> if List.exists (fun (h : A.handler) -> h.hname = Some n) hs then other := true
     | A.Match (_, cs) -> if List.exists (fun (c : A.match_case) -> List.mem n (W.pattern_names c.pattern)) cs then other := true
     | A.Nonlocal ns | A.Global ns -> if List.mem n ns then other := true
     | _ -> ());
    List.iter (List.iter odd) (W.blocks s) in
  List.iter odd body;
  (* (looked at first: map_expr gives a comprehension with its targets renamed already) *)
  List.iter (fun s -> ignore (Ctxmgr.map_stmt (fun e -> ignore (expr e); e) s)) body;
  if !other || not !bound then None else Some (List.map (Ctxmgr.map_stmt expr) body)

(* The wrappers written out so far in the module *)
let copies = ref 0

(* [body] with every place in it the [k]-th copy's (Ast.copied) *)
let copy_body k (body : A.stmt list) =
  let at = A.copied k in
  let expr (e : A.expr) =
    let arg (x : A.arg) = { x with aloc = at x.aloc } in
    let desc = match e.desc with
      | A.Lambda (a, b) ->
        A.Lambda ({ a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                           kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg }, b)
      | A.Call (f, xs, kws) -> A.Call (f, xs, List.map (fun (kw : A.keyword) -> { kw with kloc = at kw.kloc }) kws)
      | d -> d in
    { A.desc; loc = at e.loc } in
  let rec pattern (p : A.pattern) =
    let ps = List.map pattern in
    { A.ploc = at p.ploc;
      p = (match p.p with
          | A.MatchSequence xs -> A.MatchSequence (ps xs)
          | A.MatchMapping (ks, xs, r) -> A.MatchMapping (ks, ps xs, r)
          | A.MatchClass (c, xs, ns, ys) -> A.MatchClass (c, ps xs, ns, ps ys)
          | A.MatchAs (q, n) -> A.MatchAs (Option.map pattern q, n)
          | A.MatchOr xs -> A.MatchOr (ps xs)
          | (A.MatchValue _ | A.MatchSingleton _ | A.MatchStar _) as d -> d) } in
  let rec stmt (s : A.stmt) =
    let b = List.map stmt in
    { A.sloc = at s.sloc;
      s = (match s.s with
          | A.FunctionDef g ->
            let arg (x : A.arg) = { x with aloc = at x.aloc } in
            let a = g.fargs in
            A.FunctionDef { g with body = b g.body;
                                   fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                                                    kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } }
          | A.ClassDef c -> A.ClassDef { c with cbody = b c.cbody }
          | A.If (c, x, o) -> A.If (c, b x, b o)
          | A.While (c, x, o) -> A.While (c, b x, b o)
          | A.For (t, it, x, o) -> A.For (t, it, b x, b o)
          | A.With (items, x) -> A.With (items, b x)
          | A.Try (x, hs, o, f) -> A.Try (b x, List.map (fun (h : A.handler) -> { h with hbody = b h.hbody; hloc = at h.hloc }) hs, b o, b f)
          | A.Match (x, cs) -> A.Match (x, List.map (fun (c : A.match_case) -> { c with pattern = pattern c.pattern; mbody = b c.mbody }) cs)
          | d -> d) } in
  List.map (fun s -> stmt (Ctxmgr.map_stmt expr s)) body

(* The wrapper [w] as a function [name] of its own, calling [target] (the decorated function's
   def [fd], or the wrapper below in a stack), whose __name__ is [shown]; [consts]: the module
   variables that hold the decorator's arguments, by its parameters *)
let expand ~fresh (w : wrapping) consts ~(target : string) ~(shown : string) ~(fd : A.funcdef) name (loc : A.loc) : A.funcdef =
  let map f (b : A.stmt list) = List.map (Ctxmgr.map_stmt f) b in
  (* (the first too: a decorator that is no ParamSpec's stays in the module as it is written) *)
  incr copies;
  let wd = { w.wrapper with body = copy_body !copies w.wrapper.body } in
  let base (e : A.expr) =
    match e.desc with
    | A.Attribute ({ desc = A.Name n; _ }, "__name__") when n = target -> { e with desc = A.Constant (A.Str shown) }
    | A.Name n when n = w.fparam -> { e with desc = A.Name target }
    | A.Name n when List.mem_assoc n consts -> { e with desc = A.Name (List.assoc n consts) }
    | _ -> e in
  match w.pspec with
  | None ->
    let a = wd.fargs in
    { wd with fname = name; decorators = []; body = map base wd.body;
              fargs = { a with posonlyargs = a.posonlyargs @ a.args; args = [] } }
  | Some (_, result) ->
    let a = fd.fargs in
    let vararg = (Option.get wd.fargs.vararg).name and kwarg = (Option.get wd.fargs.kwarg).name in
    (* the wrapper's *args and **kwargs, under names no parameter of the function has *)
    let args = "$args" and kwargs = "$kwargs" in
    let wbody = map (fun (e : A.expr) -> match e.desc with
        | A.Name n when n = vararg -> { e with desc = A.Name args }
        | A.Name n when n = kwarg -> { e with desc = A.Name kwargs }
        | _ -> base e) wd.body in
    let ret = match fd.returns with
      | Some r -> r
      | None -> error loc "%s needs a return annotation to be decorated" fd.fname in
    (* the decorated function's parameters, under names the wrapper does not use *)
    let params = a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg in
    (match a.kwarg with Some k -> error k.aloc "**%s of a decorated function is not supported" k.name | None -> ());
    let wbody = List.fold_left (fun body (x : A.arg) ->
        if not (uses x.name body) then body
        else
          match renamed x.name (fresh x.name) body with
          | Some body -> body
          | None ->
            error x.aloc "the parameter %s of %s has a name its decorator's wrapper (%s) uses for something else: not supported yet, rename one"
              x.name fd.fname wd.fname) wbody params in
    let name_of (x : A.arg) l = A.mk (A.Name x.name) l in
    let typed (e : A.expr) =
      match (e.desc, result) with
      | A.Name n, Some r when n = r -> { ret with loc = e.loc }
      | _ -> e in
    let call (e : A.expr) =
      match e.desc with
      | A.Call (f, [ { desc = A.Starred { desc = A.Name x; _ }; _ } ], [ { A.arg = None; value = { desc = A.Name y; _ }; _ } ])
        when x = args && y = kwargs ->
        let l = e.loc in
        let positional = List.map (fun x -> name_of x l) (a.posonlyargs @ a.args) in
        let rest = match a.vararg with Some v -> [ A.mk (A.Starred (name_of v l)) l ] | None -> [] in
        let kws = List.map (fun (x : A.arg) -> { A.arg = Some x.name; value = name_of x l; kloc = l }) a.kwonlyargs in
        { e with desc = A.Call (f, positional @ rest, kws) }
      | _ -> e in
    (* the annotations of the wrapper's body (which map_stmt leaves as they are) *)
    let ann (e : A.expr) =
      let e = match e.desc with
        | A.Constant (A.Str t) when Some t = result -> { e with desc = A.Name t }
        | _ -> e in
      Ctxmgr.map_expr typed e in
    let rec retype (s : A.stmt) =
      let b = List.map retype in
      { s with s = (match s.s with
            | A.AnnAssign (t, a, v, simple) -> A.AnnAssign (t, ann a, v, simple)
            | A.FunctionDef g ->
              let arg (x : A.arg) = { x with A.annotation = Option.map ann x.annotation } in
              let a = g.fargs in
              A.FunctionDef { g with body = b g.body; returns = Option.map ann g.returns;
                                     fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args;
                                                      kwonlyargs = List.map arg a.kwonlyargs; vararg = Option.map arg a.vararg } }
            | A.If (c, x, o) -> A.If (c, b x, b o)
            | A.While (c, x, o) -> A.While (c, b x, b o)
            | A.For (t, it, x, o) -> A.For (t, it, b x, b o)
            | A.With (items, x) -> A.With (items, b x)
            | A.Try (x, hs, o, f) -> A.Try (b x, List.map (fun (h : A.handler) -> { h with hbody = b h.hbody }) hs, b o, b f)
            | A.Match (x, cases) -> A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = b c.mbody }) cases)
            | d -> d) } in
    let body = List.map retype (map call wbody) in
    let refused n =
      error w.wloc "%s holds what %s gives, None, and is bound to something else in %s too: not supported yet, rename one"
        n fd.fname wd.fname in
    let body = if A.is_none_type ret then without_result ~target ~refused body else body in
    if uses args body || uses kwargs body then
      error w.wloc "this wrapper uses *%s or **%s otherwise than as %s(*%s, **%s): a ParamSpec decorator is written into the function it decorates (docs/design/decorators.md)"
        vararg kwarg w.fparam vararg kwarg;
    { wd with fname = name; decorators = []; body; fargs = a; returns = Option.map ann wd.returns }

(* The wrapper [w] of the method [fd] of the class [cname], whose own def is now the method [target]
   beside it: a method that calls it as `self.target(...)`. (The name is the class's own, so no
   subclass's method takes its place there.) *)
let expand_method ~fresh (w : wrapping) consts ~cname ~target ~shown ~(fd : A.funcdef) name (loc : A.loc) : A.funcdef =
  let wd = w.wrapper in
  (* the wrapper's first parameter is the method's self *)
  let w = match (w.pspec, wd.fargs.posonlyargs @ wd.fargs.args) with
    | Some _, _ -> w
    | None, [] -> error loc "%s wraps a function without parameters: a method has self" wd.fname
    | None, first :: rest ->
      let body =
        if first.name = "self" then wd.body
        else if uses "self" wd.body || List.exists (fun (x : A.arg) -> x.name = "self") rest || binds first.name wd.body then
          error w.wloc "the first parameter of %s, %s, is self in the method %s.%s, and has another meaning there: not supported yet, name it self"
            wd.fname first.name cname fd.fname
        else List.map (Ctxmgr.map_stmt (fun e -> match e.desc with A.Name n when n = first.name -> { e with desc = A.Name "self" } | _ -> e)) wd.body in
      { w with wrapper = { wd with body; fargs = { wd.fargs with posonlyargs = []; args = { first with name = "self"; annotation = None } :: rest } } } in
  let g = expand ~fresh w consts ~target ~shown ~fd name loc in
  let bound (e : A.expr) =
    match e.desc with
    | A.Call ({ desc = A.Name n; _ } as f, ({ desc; _ } as self) :: args, kws) when n = target && (match desc with A.Starred _ -> false | _ -> true) ->
      { e with desc = A.Call ({ f with desc = A.Attribute (self, target) }, args, kws) }
    | _ -> e in
  let body = List.map (Ctxmgr.map_stmt bound) g.body in
  if uses target body then
    error w.wloc "%s uses %s otherwise than by calling it: on a method (%s.%s) that is not supported yet" wd.fname w.fparam cname fd.fname;
  (* (a property's getter is written with self alone) *)
  let fargs = match g.fargs with
    | { posonlyargs = [ self ]; args = []; _ } as a -> { a with posonlyargs = []; args = [ self ] }
    | a -> a in
  { g with body; fargs }

(* -- the module ------------------------------------------------------------------------- *)

let wraps_misused loc = error loc "functools.wraps is supported only as @wraps(f) on a def of a function's body"

let cache_misused loc n = error loc "functools.%s is supported only as a decorator of a function at the module's top" n

(* functools.wraps(f) is dropped (above), so a wrapper of dynamic code has its own __name__, where CPython's has f's: an error where
   the module reads it, its __qualname__ or its __wrapped__ of what a decorator of the module with @wraps gave: a def under it, a
   variable set to a call of it, that call; or of the function given to one, where a def has two of them. *)
let refuse_wrapped_names wraps (body : A.stmt list) =
  let rec inside (s : A.stmt) = match s.s with
    | A.FunctionDef f -> List.exists (is_wraps wraps) f.decorators || List.exists inside f.body
    | _ -> List.exists (List.exists inside) (W.blocks s) in
  let wrapping = List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f when List.exists inside f.body -> Some f.fname | _ -> None) body in
  let from_wrapping e = match root e with Some n -> List.mem n wrapping | None -> false in
  let names = Hashtbl.create 8 and given = Hashtbl.create 4 and stacked = ref false in
  let is_call (e : A.expr) = match e.desc with A.Call _ -> from_wrapping e | _ -> false in
  let rec note (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f ->
       let own = List.filter from_wrapping f.decorators in
       if own <> [] then Hashtbl.replace names f.fname ();
       if List.length own > 1 then stacked := true;
       List.iter (fun (d : A.expr) -> match d.desc with
           | A.Call (_, [ { desc = A.Name n; _ } ], []) when is_wraps wraps d -> Hashtbl.replace given n ()
           | _ -> ()) f.decorators;
       List.iter note f.body
     | A.ClassDef c -> List.iter note c.cbody
     | A.Assign (ts, v) when is_call v -> List.iter (fun t -> List.iter (fun n -> Hashtbl.replace names n ()) (W.target_names t)) ts
     | _ -> ());
    List.iter (List.iter note) (W.blocks s) in
  List.iter note body;
  let read (x : A.expr) n loc =
    let wrong = match x.desc with
      | A.Name v -> Hashtbl.mem names v || (!stacked && Hashtbl.mem given v)
      | _ -> is_call x in
    if wrong && List.mem n [ "__name__"; "__qualname__"; "__wrapped__" ] then
      error loc "%s of a function under functools.wraps() is not supported in dynamic code: wraps() does nothing here, so it would be the wrapper's own, not that of the function it wraps (Snakehead 0.4 has it)" n in
  let expr (e : A.expr) =
    (match e.desc with
     | A.Attribute (x, n) -> read x n e.loc
     | A.Call ({ desc = A.Name "getattr"; _ }, x :: { desc = A.Constant (A.Str n); _ } :: _, []) -> read x n e.loc
     | _ -> ());
    e in
  List.iter (fun s -> ignore (Ctxmgr.map_stmt expr s)) body

let module_ ?(dynamic = false) (m : A.module_) : A.module_ =
  copies := 0;
  let any = ref false in
  let rec look (s : A.stmt) =
    (match s.s with
     | A.FunctionDef f -> if f.decorators <> [] then any := true; List.iter look f.body
     | A.ClassDef c -> if c.cdecorators <> [] then any := true; List.iter look c.cbody
     | _ -> ());
    List.iter (List.iter look) (W.blocks s) in
  List.iter look m.body;
  (* functools.wraps, as the module names it *)
  let wraps = Hashtbl.create 4 in
  let rec imports (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (Some "functools", als, 0) ->
       List.iter (fun (a : A.alias) -> if a.aname = "wraps" then Hashtbl.replace wraps (Option.value a.asname ~default:"wraps") ()) als
     | A.Import als ->
       List.iter (fun (a : A.alias) -> if a.aname = "functools" then Hashtbl.replace wraps (Option.value a.asname ~default:"functools" ^ ".wraps") ()) als
     | _ -> ());
    List.iter (List.iter imports) (W.blocks s);
    match s.s with A.FunctionDef f -> List.iter imports f.body | A.ClassDef c -> List.iter imports c.cbody | _ -> () in
  List.iter imports m.body;
  if dynamic && Hashtbl.length wraps > 0 then refuse_wrapped_names wraps m.body;
  (* functools.cache and lru_cache, the same *)
  let caches = Hashtbl.create 4 in
  let known = [ "cache"; "lru_cache" ] in
  let rec imports (s : A.stmt) =
    (match s.s with
     | A.ImportFrom (Some "functools", als, 0) ->
       List.iter (fun (a : A.alias) -> if List.mem a.aname known then Hashtbl.replace caches (Option.value a.asname ~default:a.aname) a.aname) als
     | A.Import als ->
       List.iter (fun (a : A.alias) -> if a.aname = "functools" then
                     List.iter (fun n -> Hashtbl.replace caches (Option.value a.asname ~default:"functools" ^ "." ^ n) n) known) als
     | _ -> ());
    List.iter (List.iter imports) (W.blocks s) in
  List.iter imports m.body;
  (* (a name the module binds again itself is no longer functools') *)
  Hashtbl.filter_map_inplace (fun n k -> if W.binding_sites m.body n > 0 then None else Some k) caches;
  if not !any && Hashtbl.length wraps = 0 && Hashtbl.length caches = 0 then m
  else begin
    let top = top_names m.body in
    let names = lazy (Ctxmgr.names_of m) in
    (* a name made of f, or of [parts] of it *)
    let fresh ?(parts = []) fname =
      let used = Lazy.force names in
      let rec free k =
        let n = Made.name Made.decorated ((fname :: parts) @ (if k = 1 then [] else [ string_of_int k ])) in
        if Hashtbl.mem used n then free (k + 1) else (Hashtbl.replace used n (); n) in
      free 1 in
    let funcs = functions m.body in
    let later n (l : A.loc) =
      List.exists (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> f.fname = n && s.sloc.line > l.line | _ -> false) m.body in
    (* whether the program wrote decorator [d], in a scope whose locals are [locals] *)
    let user locals d =
      if is_def_extern d then false
      else
      match root d with
      | Some n -> List.exists (fun (t : (string, unit) Hashtbl.t) -> Hashtbl.mem t n) locals
                  || (match Hashtbl.find_opt top n with Some own -> own | None -> not (List.mem n known_names))
      | None -> true in
    (* the functions of the module's top that are variables now *)
    let values = Hashtbl.create 4 in
    let overloaded = Hashtbl.create 4 in
    List.iter (fun (s : A.stmt) -> match s.s with
        | A.FunctionDef f when List.exists (fun d -> root d = Some "overload" || root d = Some "typing") f.decorators -> Hashtbl.replace overloaded f.fname ()
        | _ -> ()) m.body;
    (* an unannotated decorator: mypy's untyped decorator *)
    let untyped (d : A.expr) =
      match Option.bind (root d) (fun n -> Option.join (Hashtbl.find_opt funcs n)) with
      | Some (g : A.funcdef) -> g.returns = None || List.exists (fun (x : A.arg) -> x.annotation = None) (g.fargs.posonlyargs @ g.fargs.args @ g.fargs.kwonlyargs)
      | None -> false in
    (* the arguments of the decorator [d] that its wrapper [w] uses, each a module variable of the
       parameter's type (written in as constants, a test of one, `if n == 0`, would be decided when
       compiling): the statements that set them, their names by the parameters', and the wrapper
       with what reads them at its start *)
    let arguments ?(of_method = []) fname (d : A.expr) (w : wrapping) consts =
      let fresh n = fresh ~parts:(of_method @ [ n ]) fname in
      let held = List.filter_map (fun (n, t, v) -> if uses n w.wrapper.body || uses n w.state then Some (n, fresh n, t, v) else None) consts in
      (* (their place is the decorator's end, its start being the wrapper's; after the
         wrapper, whose uses are else taken for theirs: Check.check_init_order) *)
      let after = { d.A.loc with A.line = d.A.loc.end_line; col = d.A.loc.end_col } in
      let sets = List.map (fun (_, x, t, v) ->
          { A.s = A.AnnAssign (A.mk (A.Name x) after, t, Some v, true); sloc = after }) held in
      (* (one of another type than a number, a str or a bool, `str | None`: read into a local
         of the wrapper first, which its tests narrow, as they do the closure's variable) *)
      let read = List.map (fun (n, x, (t : A.expr), _) -> match t.desc with
          | A.Name ("int" | "float" | "str" | "bool") -> (n, x, None)
          | _ -> let l = fresh n in (n, l, Some (l, x, t))) held in
      let with_locals (g : A.funcdef) =
        let at_start = match g.body with s :: _ -> { s.sloc with end_line = s.sloc.line; end_col = s.sloc.col } | [] -> d.A.loc in
        let locals = List.filter_map (fun (_, _, l) -> Option.map (fun (l, x, t) ->
            { A.s = A.AnnAssign (A.mk (A.Name l) at_start, t, Some (A.mk (A.Name x) at_start), true); sloc = at_start }) l) read in
        { g with body = locals @ g.body } in
      (* the decorator's variables, each a module variable of this application's: the wrapper with them, and,
         once it is known what the wrapper calls ([target], whose __name__ is [shown]) and gives, what sets them *)
      let vars = List.map (fun n -> (n, fresh n)) (state_names w.state) in
      let body = List.fold_left (fun b (n, x) -> Option.get (kept n x b)) w.wrapper.body vars in
      let w' = { w with wrapper = { w.wrapper with body } } in
      let consts = List.map (fun (n, x, _, _) -> (n, x)) held in
      let before ~target ~shown ~(returns : A.expr option) =
        let result = Option.bind w.pspec snd in
        let rec place (e : A.expr) =
          let e = Ctxmgr.map_expr (fun e -> { e with loc = after }) e in
          Ctxmgr.map_expr (fun e -> match e.desc with
              | A.Call (f, xs, kws) -> { e with desc = A.Call (f, xs, List.map (fun (k : A.keyword) -> { k with kloc = after }) kws) }
              | A.Constant (A.Str t) when Some t = result -> place (Option.value returns ~default:e)
              | _ -> e) e in
        let typed (e : A.expr) = match (e.desc, returns) with
          | A.Name n, Some r when Some n = result -> { r with loc = e.loc }
          | _ -> e in
        let value (e : A.expr) = match e.desc with
          | A.Attribute ({ desc = A.Name n; _ }, "__name__") when n = target -> { e with desc = A.Constant (A.Str shown) }
          | A.Name n when n = w.fparam -> { e with desc = A.Name target }
          | A.Name n when List.mem_assoc n vars -> { e with desc = A.Name (List.assoc n vars) }
          | A.Name n when List.mem_assoc n consts -> { e with desc = A.Name (List.assoc n consts) }
          | _ -> e in
        List.map (fun (s : A.stmt) ->
            let s = match s.s with
              | A.AnnAssign (t, a, v, simple) -> { s with s = A.AnnAssign (t, Ctxmgr.map_expr typed (place a), v, simple) }
              | _ -> s in
            let s = Ctxmgr.map_stmt value s in
            let d = match s.s with
              | A.AnnAssign (t, a, v, simple) -> A.AnnAssign (place t, a, Option.map place v, simple)
              | A.Assign (ts, v) -> A.Assign (List.map place ts, place v)
              | A.Expr e -> A.Expr (place e)
              | d -> d in
            { A.s = d; sloc = after }) w.state in
      (sets, List.map (fun (n, x, _) -> (n, x)) read, with_locals, w', before) in
    let decorated ~at_top locals (s : A.stmt) (f : A.funcdef) (user_ds : A.expr list) kept =
      let first = List.hd f.decorators in
      (* the function's place is its first decorator's `@`, a wrapper's its decorator's name: each
         has a place of its own (the uses in a scope and the warnings go by it), none after the
         statement that applies the decorators *)
      let at = { s.sloc with A.line = first.loc.line; col = max 0 (first.loc.col - 1) } in
      if (f.is_async || W.contains_yield f.body) && not dynamic then
        error first.loc "a decorator on a generator or an async function is not supported yet: such a one is not a function value here";
      if at_top && Hashtbl.mem overloaded f.fname then error first.loc "a decorator on an overloaded function is not supported";
      (match List.find_opt is_def_extern kept with
       | Some k -> error k.loc "def_extern() on a decorated function is not supported: put it on a function of its own that calls this one"
       | None -> ());
      (match kept with
       | (k : A.expr) :: _ when k.loc.line < (List.nth user_ds (List.length user_ds - 1)).loc.line ->
         error k.loc "this decorator is on the function other decorators give: put it below them, next to the def"
       | _ -> ());
      let shadowed d = match root d with Some n -> List.exists (fun t -> Hashtbl.mem t n) locals | None -> true in
      if not dynamic then
        List.iter (fun (d : A.expr) -> if not (shadowed d) && untyped d then
              error d.loc "an untyped decorator makes %s untyped (mypy --strict: disallow_untyped_decorators): annotate %s"
                f.fname (Option.value (root d) ~default:"it")) user_ds;
      let shapes = List.map (fun d -> if shadowed d then Error "it is not a function of this module" else transparent wraps funcs ~later d) user_ds in
      List.iter2 (fun (d : A.expr) shape ->
          match (shape, Option.bind (root d) (fun n -> Option.join (Hashtbl.find_opt funcs n))) with
          | Error why, Some g when not (shadowed d) && is_paramspec g ->
            error d.loc "the ParamSpec decorator %s is not supported: %s (docs/design/decorators.md)" g.fname why
          | _ -> ()) user_ds shapes;
      let spec = List.exists (function Ok ({ pspec = Some _; _ }, _) -> true | _ -> false) shapes in
      (* (one that keeps something is a value where it can be: its variables live in its closure) *)
      let shapes = if spec then shapes else List.map (function
          | Ok ({ state = _ :: _; _ }, _) -> Error "it does more than define a function and return it" | s -> s) shapes in
      let expanded = at_top && f.type_params = [] && List.for_all Result.is_ok shapes in
      if spec && not expanded then begin
        let why =
          if not at_top then "on a nested function"
          else if f.type_params <> [] then "on a generic function"
          else "with a decorator that is not written into the function" in
        error first.loc "a ParamSpec decorator %s is not supported yet (docs/design/decorators.md)" why
      end;
      let impl = fresh f.fname in
      Ctxmgr.name_source impl at.line f.fname;
      let def = { A.s = A.FunctionDef { f with fname = impl; decorators = kept }; sloc = at } in
      let name n (l : A.loc) = A.mk (A.Name n) l in
      let set n v (l : A.loc) = { A.s = A.Assign ([ name n l ], v); sloc = l } in
      (* f's own name, in dynamic code an Any from the start: its body may call it, and is read before
         what the decorators give *)
      let bind v (l : A.loc) =
        if dynamic && at_top then { A.s = A.AnnAssign (name f.fname l, name any_name l, Some v, true); sloc = l } else set f.fname v l in
      if not expanded then begin
        if at_top then Hashtbl.replace values f.fname ();
        (* the decorators evaluated from the top down, then applied from the bottom up, each at
           its own line; one alone in one statement *)
        match user_ds with
        | [ d ] -> [ def; bind (A.mk (A.Call (d, [ name impl d.loc ], [])) d.loc) d.loc ]
        | _ ->
          let held = List.map (fun (d : A.expr) -> match d.desc with
              | A.Name _ | A.Attribute _ -> (None, d)
              | _ -> let n = fresh f.fname in (Some (set n d d.loc), { d with desc = A.Name n })) user_ds in
          let rec apply target = function
            | [] -> []
            | [ (d : A.expr) ] -> [ bind (A.mk (A.Call (d, [ name target d.loc ], [])) d.loc) d.loc ]
            | d :: above -> let n = fresh f.fname in set n (A.mk (A.Call (d, [ name target d.loc ], [])) d.loc) d.loc :: apply n above in
          def :: List.filter_map fst held @ apply impl (List.rev_map snd held)
      end
      else begin
        (* from the one next to the def up: each wrapper calls the function below it *)
        let n = List.length user_ds in
        let _, _, _, defs =
          List.fold_left (fun (k, target, (shown, fd), defs) (d, shape) ->
              let w, consts = Result.get_ok shape in
              let name = if k = n then f.fname else fresh f.fname in
              let sets, read, locals_of, w, before = arguments f.fname d w consts in
              let g = expand ~fresh w read ~target ~shown ~fd name d.A.loc in
              Ctxmgr.name_source name d.A.loc.line w.wrapper.fname;
              let check = if w.pspec <> None then []
                else [ { A.s = A.Expr (A.mk (A.Call (A.mk (A.Name checked_name) d.loc, [ A.mk (A.Call (d, [ A.mk (A.Name target) d.loc ], [])) d.loc ], [])) d.loc); sloc = d.loc } ] in
              let g = locals_of g in
              (k + 1, name, ((if w.wrapped then shown else w.wrapper.fname), { g with fname = f.fname }),
               defs @ check @ ({ A.s = A.FunctionDef g; sloc = d.A.loc } :: sets) @ before ~target ~shown ~returns:fd.A.returns))
            (1, impl, (f.fname, f), []) (List.rev (List.combine user_ds shapes)) in
        def :: defs
      end in
    (* a method, written into the class as its own def and a method for each wrapper; and what
       comes after the class: the decorators' arguments, and each application checked, of a lambda
       that calls the method (a method is no value of its own here) *)
    let decorated_method ~cname (s : A.stmt) (f : A.funcdef) (user_ds : A.expr list) kept : A.stmt list * A.stmt list =
      let first = List.hd f.decorators in
      let at = { s.sloc with A.line = first.loc.line; col = max 0 (first.loc.col - 1) } in
      if f.is_async || W.contains_yield f.body then
        error first.loc "a decorator on a generator or an async method is not supported yet: such a one is not a function value here";
      if List.mem f.fname [ "__init__"; "__new__"; "__del__"; "__post_init__" ] then
        error first.loc "a decorator on %s is not supported yet: what it assigns to self is read from its own code" f.fname;
      if f.type_params <> [] then error first.loc "a decorator on a generic method is not supported yet";
      let last = (List.nth user_ds (List.length user_ds - 1)).loc in
      let named names (d : A.expr) = match d.desc with
        | A.Name n | A.Attribute ({ desc = A.Name _; _ }, n) -> List.mem n names | _ -> false in
      (* those above go to what the decorators give; those next to the def that say something of
         the method as a whole do too *)
      let above, below = List.partition (fun (d : A.expr) -> d.loc.line < last.line) kept in
      let below_all, below = List.partition (named [ "override"; "final" ]) below in
      List.iter (fun (d : A.expr) ->
          if named [ "staticmethod"; "classmethod" ] d then
            error d.loc "a static or class method with a decorator is not supported yet") (above @ below);
      List.iter (fun (d : A.expr) ->
          if named [ "property"; "abstractmethod" ] d then
            error d.loc "put this decorator above the others: here they are given what it makes, not a function") below;
      List.iter (fun d -> if untyped d then
              error d.A.loc "an untyped decorator makes %s untyped (mypy --strict: disallow_untyped_decorators): annotate %s"
                f.fname (Option.value (root d) ~default:"it")) user_ds;
      let shapes = List.map (fun (d : A.expr) -> match transparent wraps funcs ~later d with
          | Ok x -> x
          | Error why -> error d.loc "this decorator on a method is not supported yet: %s (docs/design/decorators.md)" why) user_ds in
      (* (the class's own name: a subclass's of the same name is in another module; Decl rejects
         two that are alike even so) *)
      (* an abstract method without a body of its own: no call runs it, or what is around it; but
         one that returns None is a method as another, which super().m() may call *)
      let bodyless = List.for_all (fun (s : A.stmt) -> match s.s with
          | A.Pass | A.Expr { desc = A.Constant (A.Ellipsis | A.Str _); _ } -> true | _ -> false) f.body in
      let none = match f.returns with Some { desc = A.Constant (A.None_ | A.Str "None"); _ } -> true | _ -> false in
      if bodyless && not none && List.exists (named [ "abstractmethod" ]) above then
        ([ { A.s = A.FunctionDef { f with decorators = above @ below_all }; sloc = at } ], [])
      else
      let own k = fresh (Printf.sprintf "%s_%d_%s_%s" (Filename.remove_extension (Filename.basename !Diag.file)) (String.length cname) cname k) in
      let impl = own f.fname in
      Ctxmgr.name_source impl at.line f.fname;
      let body = if bodyless then [ { A.s = A.Pass; sloc = at } ] else f.body in
      let def = { A.s = A.FunctionDef { f with fname = impl; decorators = below; body }; sloc = at } in
      let n = List.length user_ds in
      let _, _, _, defs, after =
        List.fold_left (fun (k, target, (shown, (fd : A.funcdef)), defs, after) ((d : A.expr), (w, consts)) ->
            let name = if k = n then f.fname else own f.fname in
            let count (a : A.arguments) = List.length (a.posonlyargs @ a.args) in
            let given = count w.wrapper.fargs and own = fd.fargs in
            if w.pspec = None
            && (given < count own - List.length own.defaults || (given > count own && own.vararg = None)
                || List.mem None own.kw_defaults) then
              error d.loc "%s takes a function of %d parameters, and %s.%s has others (self is one)"
                (Option.value (root d) ~default:"it") (count w.wrapper.fargs) cname f.fname;
            if List.exists (fun s -> uses w.fparam [ Ctxmgr.map_stmt (fun e -> match e.desc with
                | A.Attribute ({ desc = A.Name n; _ }, "__name__") when n = w.fparam -> { e with desc = A.Constant A.None_ } | _ -> e) s ]) w.state then
              error d.loc "%s uses the function itself before it defines its wrapper: on a method (%s.%s) that is not supported yet"
                (Option.value (root d) ~default:"it") cname f.fname;
            let sets, read, with_locals, w, before = arguments ~of_method:[ f.fname ] cname d w consts in
            let g = with_locals (expand_method ~fresh w read ~cname ~target ~shown ~fd name d.loc) in
            Ctxmgr.name_source name d.loc.line w.wrapper.fname;
            let g = if k = n then { g with decorators = above @ below_all } else g in
            let check =
              if w.pspec <> None then []
              else begin
                let l = d.loc in
                let ps = List.mapi (fun i (x : A.arg) -> { x with name = Printf.sprintf "a%d" i; annotation = None })
                    (w.wrapper.fargs.posonlyargs @ w.wrapper.fargs.args) in
                let args = List.map (fun (x : A.arg) -> A.mk (A.Name x.name) l) ps in
                let call = A.mk (A.Call (A.mk (A.Attribute (List.hd args, target)) l, List.tl args, [])) l in
                let lambda = A.mk (A.Lambda ({ w.wrapper.fargs with posonlyargs = []; args = ps; defaults = [] }, call)) l in
                [ { A.s = A.Expr (A.mk (A.Call (A.mk (A.Name checked_name) l, [ A.mk (A.Call (d, [ lambda ], [])) l ], [])) l); sloc = l } ]
              end in
            (k + 1, name, ((if w.wrapped then shown else w.wrapper.fname), { g with fname = f.fname }),
             defs @ [ { A.s = A.FunctionDef g; sloc = d.loc } ], after @ check @ sets @ before ~target ~shown ~returns:fd.returns))
          (1, impl, (f.fname, f), [], []) (List.rev (List.combine user_ds shapes)) in
      (def :: defs, after) in
    (* the class, then each decorator called with it, from the bottom up, at the class statement's
       place in the module's top (an error is the decorator's line's) *)
    let decorated_class (def : A.stmt) cname (user_ds : A.expr list) kept =
      List.iter (fun (d : A.expr) -> if untyped d && not dynamic then
            error d.loc "an untyped decorator makes %s untyped (mypy --strict: disallow_untyped_decorators): annotate %s"
              cname (Option.value (root d) ~default:"it");
          match Option.bind (root d) (fun n -> Option.join (Hashtbl.find_opt funcs n)) with
          | Some g when is_paramspec g -> error d.loc "a ParamSpec decorator on a class is not supported"
          | _ -> ()) user_ds;
      (match kept with
       | (k : A.expr) :: _ when k.loc.line < (List.nth user_ds (List.length user_ds - 1)).loc.line ->
         error k.loc "this decorator is on the class other decorators give: put it below them, next to the class"
       | _ -> ());
      let name n (l : A.loc) = A.mk (A.Name n) l in
      let held = match user_ds with
        | [ d ] -> [ (None, d, d) ]
        | _ -> List.map (fun (d : A.expr) -> match d.desc with
            | A.Name _ | A.Attribute _ -> (None, d, d)
            | _ ->
              let n = fresh cname in
              (Some { A.s = A.Assign ([ name n d.loc ], d); sloc = d.loc }, { d with desc = A.Name n }, d)) user_ds in
      let apply (_, (d : A.expr), written) =
        let l = d.loc in
        { A.s = A.Expr (A.mk (A.Call (name class_name l, [ A.mk (A.Call (d, [ name cname l ], [])) l; written ], [])) l); sloc = l } in
      (* (the class statement at its first decorator's line, before what calls them) *)
      let first = (List.hd user_ds).loc in
      { def with sloc = { def.sloc with A.line = first.line; col = max 0 (first.col - 1) } }
      :: List.filter_map (fun (s, _, _) -> s) held @ List.rev_map apply held in
    let cached = ref false and cacheinfo = lazy (fresh "CacheInfo") in
    (* what the decorated methods of the class being read leave for after it *)
    let after_class = ref [] in
    let rec block ~at_top ~in_class locals (b : A.stmt list) = List.concat_map (stmt ~at_top ~in_class locals) b
    and stmt ~at_top ~in_class locals (s : A.stmt) =
      match s.s with
      | A.FunctionDef f ->
        let own = W.assigned_names f.body in
        List.iter (fun (x : A.arg) -> Hashtbl.replace own x.name ())
          (f.fargs.posonlyargs @ f.fargs.args @ f.fargs.kwonlyargs @ Option.to_list f.fargs.vararg @ Option.to_list f.fargs.kwarg);
        List.iter (fun (st : A.stmt) -> match st.s with A.FunctionDef g -> Hashtbl.replace own g.fname () | _ -> ()) f.body;
        let f = { f with body = block ~at_top:false ~in_class:None (own :: locals) f.body } in
        let f = if at_top || in_class <> None then f else { f with decorators = List.filter (fun d -> not (is_wraps wraps d)) f.decorators } in
        let user_ds, kept = List.partition (user locals) f.decorators in
        let memo = List.filter_map (fun (d : A.expr) -> match root d with
            | Some n when not (List.exists (fun t -> Hashtbl.mem t n) locals) -> Option.map (fun k -> (d, k)) (Memo.kind caches d)
            | _ -> None) f.decorators in
        (match in_class with
         | _ when memo <> [] ->
           let (d : A.expr), kind = List.hd memo in
           if dynamic then error d.loc "functools.cache is not supported in dynamic code yet";
           if in_class = None && not at_top then error d.loc "functools.cache on a nested function is not supported yet: put the function at the module's top";
           if List.length f.decorators > 1 then error d.loc "functools.cache with another decorator is not supported yet";
           let at = { s.sloc with A.line = d.loc.line; col = max 0 (d.loc.col - 1) } in
           (match in_class with
            | Some (cname, _) ->
              if cname = "" then error d.loc "functools.cache on a method of a class inside a function is not supported yet: put the class at the module's top";
              if String.length f.fname > 1 && String.sub f.fname 0 2 = "__" then error d.loc "functools.cache on %s is not supported yet" f.fname;
              Ctxmgr.name_source (Memo.method_impl !Diag.file cname f.fname) at.line f.fname;
              cached := true;
              let defs, after = Memo.expand_method kind f ~cname ~place:at ~cacheinfo:(Lazy.force cacheinfo) d.loc in
              after_class := !after_class @ after;
              defs
            | None ->
           if W.binding_sites m.body f.fname > 1 then error d.loc "%s is cached and defined more than once: not supported" f.fname;
           let impl = fresh f.fname in
           Ctxmgr.name_source impl at.line f.fname;
           cached := true;
           Memo.expand kind f ~def:{ A.s = A.FunctionDef { f with fname = impl; decorators = [] }; sloc = at } ~impl
             ~cacheinfo:(Lazy.force cacheinfo) d.loc)
         | _ when user_ds = [] -> [ { s with s = A.FunctionDef f } ]
         | None -> decorated ~at_top locals s f user_ds kept
         | Some (cname, names) ->
           (* `@x.setter`, or a function of the class body: the checker's to reject *)
           let ours (d : A.expr) = match root d with Some n -> Hashtbl.mem top n && not (Hashtbl.mem names n) | None -> false in
           if cname = "" || not (List.for_all ours user_ds) then [ { s with s = A.FunctionDef f } ]
           else begin
             let defs, after = decorated_method ~cname s f user_ds kept in
             after_class := !after_class @ after;
             defs
           end)
      | A.ClassDef c ->
        let user_ds, kept = List.partition (user locals) c.cdecorators in
        let user_ds, kept = if at_top then (user_ds, kept) else ([], c.cdecorators) in
        (* (the names the class body binds hide the module's there; "": a class of a function's
           or of a block, whose methods' decorators the checker rejects) *)
        let own = W.assigned_names c.cbody in
        let saved = !after_class in
        after_class := [];
        let cbody = block ~at_top:false ~in_class:(Some ((if at_top && not dynamic then c.cname else ""), own)) locals c.cbody in
        let def = { s with s = A.ClassDef { c with cdecorators = kept; cbody } } in
        let after = !after_class in
        after_class := saved;
        if user_ds = [] then def :: after
        else begin
          let applied = decorated_class def c.cname user_ds kept in
          List.hd applied :: after @ List.tl applied
        end
      | _ ->
        let r = block ~at_top:false ~in_class:None locals in
        [ { s with s = (match s.s with
              | A.If (c, x, o) -> A.If (c, r x, r o)
              | A.While (c, x, o) -> A.While (c, r x, r o)
              | A.For (t, it, x, o) -> A.For (t, it, r x, r o)
              | A.With (items, x) -> A.With (items, r x)
              | A.Try (x, hs, o, f) -> A.Try (r x, List.map (fun (h : A.handler) -> { h with hbody = r h.hbody }) hs, r o, r f)
              | A.Match (x, cases) -> A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = r c.mbody }) cases)
              | d -> d) } ] in
    let body = block ~at_top:true ~in_class:None [] m.body in
    (* `if __name__ == "__main__": main()` of such a one: a block of the module's top, not the
       call of a def *)
    let body = List.map (fun (s : A.stmt) -> match (W.is_main_guard s, s.s) with
        | Some n, A.If (c, b, o) when Hashtbl.mem values n -> { s with s = A.If (c, b @ [ { s with s = A.Pass } ], o) }
        | _ -> s) body in
    (* a ParamSpec decorator is written into the functions it decorates: nothing is left of it *)
    let specs = List.filter_map (fun (s : A.stmt) -> match s.s with
        | A.FunctionDef f when is_paramspec f -> Some f.fname | _ -> None) m.body in
    let body =
      if specs = [] then body
      else begin
        List.iter (fun n -> Hashtbl.replace left_out n ()) specs;
        let kept = List.filter (fun (s : A.stmt) -> match s.s with
            | A.FunctionDef f -> not (List.mem f.fname specs) | _ -> true) body in
        let check (e : A.expr) =
          (match e.desc with
           | A.Name n when List.mem n specs ->
             error e.loc "%s takes a ParamSpec's Callable: it is supported only as a decorator of this module's functions, and of the methods of its classes at the top (docs/design/decorators.md)" n
           | _ -> ());
          e in
        List.map (Ctxmgr.map_stmt check) kept
      end in
    let body =
      if not !cached then body
      else begin
        (* the class of cache_info()'s results, imported before anything else *)
        let l = (List.hd m.body).sloc in
        let l = { l with end_line = l.line; end_col = l.col } in
        let import = { A.s = A.ImportFrom (Some "functools", [ { A.aname = "CacheInfo"; asname = Some (Lazy.force cacheinfo); alias_loc = l } ], 0); sloc = l } in
        match body with
        | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> doc :: import :: rest
        | _ -> import :: body
      end in
    if Hashtbl.length wraps = 0 && Hashtbl.length caches = 0 then { A.body = body }
    else begin
      (* what is left of wraps, and its import, which is gone *)
      let check hidden (e : A.expr) =
        let free n = not (List.mem n hidden) in
        match e.desc with
        | A.Name n when Hashtbl.mem wraps n && free n -> wraps_misused e.loc
        | A.Name n when Hashtbl.mem caches n && free n -> cache_misused e.loc n
        | A.Attribute ({ desc = A.Name m; _ }, n) when Hashtbl.mem caches (m ^ "." ^ n) && free m -> cache_misused e.loc n
        | A.Attribute ({ desc = A.Name m; _ }, "wraps") when Hashtbl.mem wraps (m ^ ".wraps") && free m -> wraps_misused e.loc
        | _ -> () in
      (* (in each scope but where a local of the name hides it) *)
      let rec expr hidden (e : A.expr) =
        check hidden e;
        let inner names xs = List.iter (expr (names @ hidden)) xs in
        match e.desc with
        | A.Lambda (a, b) ->
          List.iter (expr hidden) (a.defaults @ List.filter_map Fun.id a.kw_defaults);
          inner (List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)) [ b ]
        | A.ListComp (_, gs) | A.SetComp (_, gs) | A.DictComp (_, _, gs) | A.GeneratorExp (_, gs) ->
          inner (List.concat_map (fun (g : A.comprehension) -> W.target_names g.target) gs) (W.children e)
        | _ -> List.iter (expr hidden) (W.children e) in
      let rec stmt hidden (s : A.stmt) =
        match s.s with
        | A.FunctionDef f ->
          List.iter (expr hidden) (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults);
          let own = Hashtbl.fold (fun n _ acc -> n :: acc) (W.scope_bindings f) [] in
          List.iter (stmt (own @ hidden)) f.body
        | A.ClassDef c ->
          List.iter (expr hidden) (c.cdecorators @ c.bases);
          (* (its body's names are no names of its methods) *)
          let own = Hashtbl.fold (fun n _ acc -> n :: acc) (W.assigned_names c.cbody) [] in
          List.iter (fun (s : A.stmt) -> match s.s with
              | A.FunctionDef _ -> stmt hidden s | _ -> stmt (own @ hidden) s) c.cbody
        | _ -> List.iter (expr hidden) (W.stmt_exprs s); List.iter (List.iter (stmt hidden)) (W.blocks s) in
      List.iter (stmt []) body;
      let rec drop (s : A.stmt) =
        match s.s with
        | A.ImportFrom (Some "functools", aliases, 0) -> (
          match List.filter (fun (a : A.alias) -> not (List.mem a.aname ("wraps" :: known))) aliases with
          | [] -> { s with s = A.Pass }
          | kept -> { s with s = A.ImportFrom (Some "functools", kept, 0) })
        | A.FunctionDef fd -> { s with s = A.FunctionDef { fd with body = List.map drop fd.body } }
        | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = List.map drop c.cbody } }
        | _ -> s in
      { A.body = List.map drop body }
    end
  end
