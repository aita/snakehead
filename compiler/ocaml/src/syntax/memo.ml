(* SPDX-License-Identifier: MIT *)
(* functools.cache and lru_cache on a function of the module's top (docs/design/decorators.md,
   section 7; docs/types.md, "Decorators"), written into the program as Syntax.Decorate writes its
   other decorators. For

       @cache
       def f(x: int, y: int = 2) -> str: ...

   the module gets

       def _decorated_f(x: int, y: int = 2) -> str: ...      # the def
       $cache_f: dict[tuple[int, int, int], str] = {}        # and $hits_f, $misses_f
       def $cached_f($how: int, x: int, y: int) -> str: ...  # looks up, or calls _decorated_f
       def $value_f(x: int, y: int) -> str: ...              # f as a function value
       def f(x: int, y: int = 2) -> str: ...                 # the signature calls are checked by
       def $info_f() -> CacheInfo: ...
       def $clear_f() -> None: ...

   and the checker (Check_calls.memo_call) makes a call of f one of $cached_f, with how the call gives its
   arguments, which is a part of CPython's key. Functions whose names start with `$` have no frame
   and count no depth, as CPython's wrapper, which is C. *)

module A = Ast

let cached n = "$cached_" ^ n
let value n = "$value_" ^ n
let info n = "$info_" ^ n
let clear n = "$clear_" ^ n

(* A cached function without all its hints: the wrappers written here name its types, which are found only when its calls are checked.
   So the program is loaded without the decorator first ([ask]), the types that its def is given there are kept ([keep], which the
   inference calls), and the next load has them as its hints. By the file and the def's place; [refused]: no one type was found, or
   that load had an error, and the def is asked for its hints as before. Lifetime: one program *)
type types = { params : (string * string) list; ret : string; line : string  (** as --report=types has it *) }
let asked : (string * Ast.loc, unit) Hashtbl.t = Hashtbl.create 4
let found : (string * Ast.loc, types) Hashtbl.t = Hashtbl.create 4
let refused : (string * Ast.loc, unit) Hashtbl.t = Hashtbl.create 4
let reset () = Hashtbl.reset asked; Hashtbl.reset found; Hashtbl.reset refused
let refuse_asked () =
  let any = Hashtbl.length asked > 0 in
  Hashtbl.iter (fun k () -> Hashtbl.replace refused k ()) asked; Hashtbl.reset asked; any

let all_params (f : A.funcdef) = f.fargs.posonlyargs @ f.fargs.args @ f.fargs.kwonlyargs
let hinted ~self (f : A.funcdef) =
  f.returns <> None && List.for_all (fun (x : A.arg) -> x.annotation <> None) (match all_params f with _ :: r when self -> r | r -> r)

(* The def with the types found for it *)
let with_found file (at : A.loc) (f : A.funcdef) =
  match Hashtbl.find_opt found (file, at) with
  | None -> f
  | Some t ->
    let hint text = Parse.expr_of_string text 0 (String.length text) at.line at.col in
    let arg (x : A.arg) = match x.annotation, List.assoc_opt x.name t.params with
      | None, Some h -> { x with annotation = Some (hint h) }
      | _ -> x in
    let a = f.fargs in
    { f with fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; kwonlyargs = List.map arg a.kwonlyargs };
             returns = (match f.returns with None -> Some (hint t.ret) | r -> r) }

(* Whether the load is to go without the decorator *)
let ask ~self file (at : A.loc) (f : A.funcdef) =
  if hinted ~self f || Hashtbl.mem refused (file, at) || f.is_async || Ast_walk.contains_yield f.body || f.type_params <> []
     || f.fargs.vararg <> None || f.fargs.kwarg <> None then false
  else (Hashtbl.replace asked (file, at) (); true)

(* The function a name above stands for, as the program names it *)
let shown n =
  let rec strip = function
    | [] -> n
    | p :: rest -> if String.starts_with ~prefix:p n then String.sub n (String.length p) (String.length n - String.length p) else strip rest in
  strip [ cached ""; value ""; info ""; clear "" ]

(* What goes with the lookup $cached_f where the program reaches it: a call or f.cache_info() of
   another module names only f *)
let parts n =
  if String.starts_with ~prefix:(cached "") n then List.map (fun part -> part (shown n)) [ value; info; clear ] else []

(* The name of the type of the dict: `$memo[tuple[...], T]`, a dict[tuple[...], T] whose key's items
   may be what a dict's key alone may (Types.ann_ty) *)
let table = "$memo"

(* The local of the lookup that holds the key *)
let key = "$key"

(* What a decorator of functools' says: at most how many entries (None: any number) *)
type kind = { maxsize : int option }

(* What the module's names [known] ("cache", or "functools.cache") mean by decorator [d] *)
let kind known (d : A.expr) : kind option =
  let named (e : A.expr) = match e.desc with
    | A.Name n -> Hashtbl.find_opt known n
    | A.Attribute ({ desc = A.Name m; _ }, n) -> Hashtbl.find_opt known (m ^ "." ^ n)
    | _ -> None in
  match (named d, d.desc) with
  | Some "cache", _ -> Some { maxsize = None }
  | Some "lru_cache", _ -> Some { maxsize = Some 128 }
  | _, A.Call (g, args, kws) when named g = Some "lru_cache" ->
    let size (e : A.expr) = match e.desc with
      | A.Constant A.None_ -> None
      | A.Constant (A.Int s) when int_of_string_opt s <> None -> int_of_string_opt s
      | A.UnaryOp (A.USub, { desc = A.Constant (A.Int _); _ }) -> Some 0
      | _ -> Diag.error e.loc "lru_cache's maxsize is an int written here or None: another expression is not supported yet" in
    let off (e : A.expr) = match e.desc with
      | A.Constant (A.Bool false) -> ()
      | _ -> Diag.error e.loc "lru_cache(typed=True) is not supported yet" in
    let r = ref (Some 128) in
    List.iteri (fun i e -> match i with
        | 0 -> r := size e
        | 1 -> off e
        | _ -> Diag.error d.loc "lru_cache() takes maxsize and typed") args;
    List.iter (fun (k : A.keyword) -> match k.arg with
        | Some "maxsize" when args = [] -> r := size k.value
        | Some "typed" when List.length args < 2 -> off k.value
        | _ -> Diag.error k.kloc "lru_cache() takes maxsize and typed") kws;
    Some { maxsize = !r }
  | _, A.Call (g, _, _) when named g = Some "cache" ->
    Diag.error d.loc "cache is written without a call: @cache"
  | _ -> None

(* How a call gives a function's arguments: [np] by position, then the keywords [kws], each the
   place of its parameter among [n]. A number for each way; [apart]: the one argument is of
   another type than the int or str a key of its own kind is for (_make_key's fasttypes) *)
let how_given ~n ~np ~apart (kws : int list) =
  let code = List.fold_left (fun c i -> Int64.add (Int64.mul c (Int64.of_int (n + 2))) (Int64.of_int (i + 1))) (Int64.of_int (np + 1)) kws in
  if apart then Int64.neg code else code

let all_by_position at n = A.mk (A.Constant (A.Int (Int64.to_string (how_given ~n ~np:n ~apart:false [])))) at

(* The statements for [f], whose def is [def] under the name [impl]; [at] is the decorator's place,
   [cacheinfo] the module's name for CacheInfo; [on_self]: [impl] is a method of the first
   parameter *)
let expand ?(on_self = false) (k : kind) (f : A.funcdef) ~(def : A.stmt) ~impl ~cacheinfo (at : A.loc) : A.stmt list =
  let a = f.fargs in
  let unsupported fmt = Diag.error at fmt in
  if f.is_async || Ast_walk.contains_yield f.body then
    unsupported "a cached generator or async function is not supported: the cache would keep the generator, which runs once";
  if f.type_params <> [] then unsupported "a cached generic function is not supported yet";
  (match (a.vararg, a.kwarg) with
   | None, None -> ()
   | _ -> unsupported "a cached function with *args or **kwargs is not supported yet");
  let params = a.posonlyargs @ a.args @ a.kwonlyargs in
  if List.length params > 12 then unsupported "a cached function with more than 12 parameters is not supported yet";
  let ann (x : A.arg) = match x.annotation with Some t -> t | None -> unsupported "%s needs type hints to be cached" f.fname in
  let ret = match f.returns with Some r -> r | None -> unsupported "%s needs a return annotation to be cached" f.fname in
  let none = A.is_none_type ret in
  let e d = A.mk d at in
  let s d = { A.s = d; sloc = at } in
  let name n = e (A.Name n) and int n = e (A.Constant (A.Int (string_of_int n))) in
  let sub t xs = e (A.Subscript (name t, match xs with [ x ] -> x | _ -> e (A.Tuple xs))) in
  let call n xs = e (A.Call (name n, xs, [])) in
  let set n v = s (A.Assign ([ name n ], v)) in
  let declare n t v = s (A.AnnAssign (name n, t, Some v, true)) in
  let add n = s (A.AugAssign (name n, A.Add, int 1)) in
  let ret_ v = s (A.Return (Some v)) in
  let cache = "$cache_" ^ f.fname and hits = "$hits_" ^ f.fname and misses = "$misses_" ^ f.fname in
  let how = "$how" and result = "$result" in
  let len x = call "$builtin_len" [ x ] in   (* (Context.Hidden.builtin: whatever `len` is in the program) *)
  let arg ?t n : A.arg = { name = n; annotation = t; aloc = at } in
  let args xs : A.arguments = { posonlyargs = []; args = xs; vararg = None; kwonlyargs = []; kw_defaults = []; kwarg = None; defaults = [] } in
  let plain = List.map (fun (x : A.arg) -> arg ~t:(ann x) x.name) params in
  let fn fname fargs returns body = s (A.FunctionDef { fname; fargs; body; decorators = []; returns = Some returns; type_params = []; is_async = false }) in
  let given = List.map (fun (x : A.arg) -> name x.name) params in
  let real =   (* the def called, its keyword-only parameters by keyword *)
    let xs = List.map (fun (x : A.arg) -> name x.name) (a.posonlyargs @ a.args) in
    let callee, xs = if on_self then (e (A.Attribute (List.hd xs, impl)), List.tl xs) else (name impl, xs) in
    e (A.Call (callee, xs,
               List.map (fun (x : A.arg) -> { A.arg = Some x.name; value = name x.name; kloc = at }) a.kwonlyargs)) in
  let item = e (A.Subscript (name cache, name key)) in
  let found = e (A.Compare (name key, [ A.In ], [ name cache ])) in
  let value_t = if none then name "bool" else ret in
  let run = if none then [ s (A.Expr real); declare result (name "bool") (e (A.Constant (A.Bool true))) ] else [ declare result ret real ] in
  let give = if none then s (A.Return None) else ret_ (name result) in
  let store = s (A.Assign ([ item ], name result)) in
  let uncached = [ add misses ] @ (if none then [ s (A.Expr real); s (A.Return None) ] else [ ret_ real ]) in
  let body =
    [ s (A.Global [ hits; misses ]) ]
    @ (if k.maxsize = Some 0 then uncached
       else
         [ set key (if params = [] then name how else e (A.Tuple (name how :: given)));
           s (A.If (found,
                    add hits
                    :: (match k.maxsize with
                        | None -> if none then [ s (A.Return None) ] else [ ret_ item ]
                        | Some _ ->   (* used last: to the end of the dict *)
                          [ declare result value_t (e (A.Call (e (A.Attribute (name cache, "pop")), [ name key ], []))); store; give ]),
                    [])) ]
         @ (add misses :: run)
         @ (match k.maxsize with
             | None -> [ store ]
             | Some n ->   (* (a call inside this one may have stored the key already: it stays) *)
               [ s (A.If (e (A.Compare (name key, [ A.NotIn ], [ name cache ])),
                          [ s (A.If (e (A.Compare (len (name cache), [ A.GtE ], [ int n ])),
                                     [ s (A.Expr (e (A.Call (e (A.Attribute (name cache, "drop_first")), [], [])))) ],
                                     []));
                            store ],
                          [])) ])
         @ [ give ]) in
  let all = e (A.Call (name (cached f.fname), all_by_position at (List.length params) :: given, [])) in
  let through = if none then [ s (A.Expr all) ] else [ ret_ all ] in
  (* each at a place of its own, on the decorator's line: a scope is known by its place *)
  let spread i (s : A.stmt) = if i = 0 then s else { s with sloc = { at with col = at.A.col + i; end_line = at.A.line; end_col = at.A.col + i } } in
  let size = match k.maxsize with None -> e (A.Constant A.None_) | Some n -> int n in
  List.mapi spread
  [ def;
    declare cache (sub table [ (if params = [] then name "int" else sub "tuple" (name "int" :: List.map ann params)); value_t ]) (e (A.Dict ([], [])));
    set hits (int 0); set misses (int 0);
    fn (cached f.fname) (args (arg ~t:(name "int") how :: plain)) ret body;
    fn (value f.fname) (args plain) ret through;
    s (A.FunctionDef { f with decorators = []; body = through });
    fn (info f.fname) (args []) (name cacheinfo) [ ret_ (call cacheinfo [ name hits; name misses; size; len (name cache) ]) ];
    fn (clear f.fname) (args []) (e (A.Constant A.None_))
      [ s (A.Global [ hits; misses ]); s (A.Expr (e (A.Call (e (A.Attribute (name cache, "clear")), [], []))));
        set hits (int 0); set misses (int 0) ] ]

(* The name $cached_ and the others are given for the method [m] of the class [c], and the
   method's def's own. (The class's length: class A's B_c and class A_B's c are two; the file: a
   subclass of the same name is in another.) *)
let method_key c m = Made.path [ c; m ]
let method_impl file c m =
  Printf.sprintf "_cached_%s_%d_%s_%s" (Filename.remove_extension (Filename.basename file)) (String.length c) c m

(* The method [f] of the class [cname]: what stands in the class for it (its def under a name of
   its own, and a method that asks the lookup, for a call that is not one of the lookup itself: of a
   bound method, through a Protocol), and what follows the class: a function's statements, for one
   whose first parameter is self *)
let expand_method (k : kind) (f : A.funcdef) ~cname ~(place : A.loc) ~cacheinfo (at : A.loc) : A.stmt list * A.stmt list =
  let a = f.fargs in
  let key = method_key cname f.fname and impl = method_impl !Diag.file cname f.fname in
  let name n = A.mk (A.Name n) at in
  let self = "$self" in
  let first, posonlyargs, rest = match (a.posonlyargs, a.args) with
    | x :: p, r -> (x, p, r)
    | [], x :: r -> (x, [], r)
    | [], [] -> Diag.error at "a method takes self" in
  let shown_self : A.arg = { first with name = self; annotation = Some (name cname) } in
  let def = { A.s = A.FunctionDef { f with fname = impl; decorators = [] }; sloc = place } in
  (* self is the first of the lookup's parameters, whatever the kinds of the others *)
  let as_function = { f with fname = key; decorators = [];
                             fargs = { a with posonlyargs = shown_self :: posonlyargs; args = rest } } in
  let after = match expand ~on_self:true k as_function ~def ~impl ~cacheinfo at with
    | _ :: after -> List.filter (fun (s : A.stmt) -> match s.s with A.FunctionDef g -> g.fname <> key | _ -> true) after
    | [] -> [] in
  let given = List.map (fun (x : A.arg) -> name x.name) (posonlyargs @ rest @ a.kwonlyargs) in
  let ask = A.mk (A.Call (name (cached key), all_by_position at (1 + List.length given) :: name first.name :: given, [])) at in
  let body = match f.returns with
    | Some r when A.is_none_type r -> [ { A.s = A.Expr ask; sloc = at } ]
    | _ -> [ { A.s = A.Return (Some ask); sloc = at } ] in
  ([ def; { A.s = A.FunctionDef { f with decorators = []; body }; sloc = at } ], after)

(* The lookups $cached_f of a module of a program that imports threading (SPEC.md 5.3): as [expand] wrote
   them, "is it there" and "take it" are two operations, between which another thread may drop the key, and
   a thread that uses a key takes it out and puts it back, while another finds none. Here a value is read
   first, and a key that is gone by then is a miss; a use moves the key to the dict's end in one
   operation (to_end, the runtime's); and a value is stored in one, then the oldest dropped if there are
   too many: as each thread that adds one drops one, there are at most as many again as threads
   between the two. Counted without a loss (Lstmt: snakehead::count_lookup). CPython's cache does each of these
   under its one lock. After the modules are loaded (Front.load_program), when it is known. *)
let for_threads (m : A.module_) : A.module_ =
  let hit at (then_ : A.stmt list) =
    let e d = A.mk d at and s d = { A.s = d; sloc = at } in
    let body = match then_ with
      | [ count; { s = A.AnnAssign (r, t, Some { desc = A.Call ({ desc = A.Attribute (cache, "pop"); _ }, [ key ], []); _ }, x); _ } as d; _store; give ] ->
        [ { d with s = A.AnnAssign (r, t, Some (e (A.Subscript (cache, key))), x) };
          s (A.Expr (e (A.Call (e (A.Attribute (cache, "to_end")), [ key ], []))));
          count; give ]
      | b -> b in
    let gone = { A.htype = Some (e (A.Name "KeyError")); hname = None; hbody = [ s A.Pass ]; hloc = at } in
    [ s (A.Try (body, [ gone ], [], [])) ] in
  let stmt (s : A.stmt) = match s.s with
    | A.If (({ desc = A.Compare (_, [ A.In ], [ _ ]); _ } as found), b, []) -> [ { s with s = A.If (found, hit s.sloc b, []) } ]
    | A.If ({ desc = A.Compare (key, [ A.NotIn ], [ cache ]); _ },
            [ ({ s = A.If (({ desc = A.Compare (size, [ A.GtE ], [ most ]); _ } as c), drop, []); _ } as full); { s = A.Assign (_, value); _ } ], []) ->
      let e d = A.mk d s.sloc in
      [ { s with s = A.Expr (e (A.Call (e (A.Attribute (cache, "setdefault")), [ key; value ], []))) };
        { full with s = A.If ({ c with desc = A.Compare (size, [ A.Gt ], [ most ]) }, drop, []) } ]
    | _ -> [ s ] in
  { A.body = List.map (fun (s : A.stmt) -> match s.s with
        | A.FunctionDef f when String.starts_with ~prefix:(cached "") f.fname -> { s with s = A.FunctionDef { f with body = List.concat_map stmt f.body } }
        | _ -> s) m.body }

(* A cache's count of hits or misses, by its name *)
let is_count n = String.starts_with ~prefix:"$hits_" n || String.starts_with ~prefix:"$misses_" n
