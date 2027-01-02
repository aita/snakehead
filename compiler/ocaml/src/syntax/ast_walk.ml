(* SPDX-License-Identifier: MIT *)
(* Walking the syntax tree: the children of every node, and the questions the checker and
   the loader ask of definitions and bodies (what a name is defined by, which names a body
   assigns, which names a definition refers to, the main guard, docstrings). *)

module A = Ast

(* -- the traversal ---------------------------------------------------------------- *)

(* The expressions directly inside an expression: all of them (a lambda's body and defaults,
   a comprehension's targets, iterables and conditions too), in source order. *)
let children (e : A.expr) : A.expr list =
  let gens = List.concat_map (fun (g : A.comprehension) -> g.target :: g.iter :: g.ifs) in
  match e.desc with
  | A.BoolOp (_, xs) | A.List xs | A.Tuple xs | A.Set xs | A.JoinedStr xs -> xs
  | A.BinOp (a, _, b) | A.NamedExpr (a, b) | A.Subscript (a, b) -> [ a; b ]
  | A.UnaryOp (_, a) | A.Attribute (a, _) | A.Starred a | A.YieldFrom a | A.Await a -> [ a ]
  | A.IfExp (a, b, c) -> [ a; b; c ]
  | A.Compare (a, _, cs) -> a :: cs
  | A.Call (f, args, kws) -> (f :: args) @ List.map (fun (k : A.keyword) -> k.value) kws
  | A.FormattedValue (v, _, s) -> v :: Option.to_list s
  | A.Yield v -> Option.to_list v
  | A.Slice (a, b, c) -> List.filter_map Fun.id [ a; b; c ]
  | A.Dict (ks, vs) -> List.filter_map Fun.id ks @ vs
  | A.ListComp (x, gs) | A.SetComp (x, gs) | A.GeneratorExp (x, gs) -> x :: gens gs
  | A.DictComp (k, v, gs) -> k :: v :: gens gs
  | A.Lambda (a, body) -> a.defaults @ List.filter_map Fun.id a.kw_defaults @ [ body ]
  | A.Constant _ | A.Name _ -> []

(* [e] with the names it reads that [f] gives an expression for (at a place) replaced by it; not
   those a lambda or a comprehension inside binds, nor what `:=` assigns *)
let rec replace_names (f : string -> A.loc -> A.expr option) (e : A.expr) : A.expr =
  let go = replace_names f in
  let hiding names g = replace_names (fun n l -> if List.mem n names then None else f n l) g in
  let rec names (t : A.expr) = match t.desc with
    | A.Name n -> [ n ]
    | A.Tuple xs | A.List xs -> List.concat_map names xs
    | A.Starred x -> names x
    | _ -> [] in
  let comp (xs : A.expr list) (gs : A.comprehension list) =
    let bound = List.concat_map (fun (g : A.comprehension) -> names g.target) gs in
    let inner = hiding bound in
    (List.map inner xs,
     List.mapi (fun i (g : A.comprehension) -> { g with iter = (if i = 0 then go g.iter else inner g.iter); ifs = List.map inner g.ifs }) gs) in
  let mk desc = { e with desc } in
  let opt = Option.map go in
  match e.desc with
  | A.Name n -> Option.value (f n e.loc) ~default:e
  | A.Constant _ -> e
  | A.BoolOp (o, xs) -> mk (A.BoolOp (o, List.map go xs))
  | A.List xs -> mk (A.List (List.map go xs))
  | A.Tuple xs -> mk (A.Tuple (List.map go xs))
  | A.Set xs -> mk (A.Set (List.map go xs))
  | A.JoinedStr xs -> mk (A.JoinedStr (List.map go xs))
  | A.BinOp (a, o, b) -> mk (A.BinOp (go a, o, go b))
  | A.NamedExpr (t, v) -> mk (A.NamedExpr (t, go v))
  | A.Subscript (a, b) -> mk (A.Subscript (go a, go b))
  | A.UnaryOp (o, a) -> mk (A.UnaryOp (o, go a))
  | A.Attribute (a, n) -> mk (A.Attribute (go a, n))
  | A.Starred a -> mk (A.Starred (go a))
  | A.Yield a -> mk (A.Yield (opt a))
  | A.YieldFrom a -> mk (A.YieldFrom (go a))
  | A.Await a -> mk (A.Await (go a))
  | A.IfExp (a, b, c) -> mk (A.IfExp (go a, go b, go c))
  | A.Compare (a, ops, cs) -> mk (A.Compare (go a, ops, List.map go cs))
  | A.Call (g, args, ks) -> mk (A.Call (go g, List.map go args, List.map (fun (k : A.keyword) -> { k with value = go k.value }) ks))
  | A.FormattedValue (v, c, s) -> mk (A.FormattedValue (go v, c, opt s))
  | A.Slice (a, b, c) -> mk (A.Slice (opt a, opt b, opt c))
  | A.Dict (ks, vs) -> mk (A.Dict (List.map opt ks, List.map go vs))
  | A.Lambda (a, body) ->
    let own = List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
    mk (A.Lambda ({ a with defaults = List.map go a.defaults; kw_defaults = List.map opt a.kw_defaults }, hiding own body))
  | A.ListComp (x, gs) -> (match comp [ x ] gs with [ x ], gs -> mk (A.ListComp (x, gs)) | _ -> e)
  | A.SetComp (x, gs) -> (match comp [ x ] gs with [ x ], gs -> mk (A.SetComp (x, gs)) | _ -> e)
  | A.GeneratorExp (x, gs) -> (match comp [ x ] gs with [ x ], gs -> mk (A.GeneratorExp (x, gs)) | _ -> e)
  | A.DictComp (k, v, gs) -> (match comp [ k; v ] gs with [ k; v ], gs -> mk (A.DictComp (k, v, gs)) | _ -> e)

(* Whether [p] holds of [e] or of an expression inside it. *)
let rec exists_expr p (e : A.expr) = p e || List.exists (exists_expr p) (children e)

(* Whether a program read so far holds an assignment expression (Walrus.check sets it): what
   looks for them costs a program without one nothing. *)
let any_walrus = ref false

(* The names `:=` binds in an expression, in its own scope: one in a comprehension binds in the
   scope around it (PEP 572), one in a lambda's body does not. *)
let rec walrus_in (e : A.expr) =
  if not !any_walrus then []
  else
    match e.desc with
    | A.NamedExpr ({ desc = A.Name n; _ }, v) -> n :: walrus_in v
    | A.Lambda (a, _) -> List.concat_map walrus_in (a.defaults @ List.filter_map Fun.id a.kw_defaults)
    | _ -> List.concat_map walrus_in (children e)

(* The names a pattern binds (captures, `as` targets, `*rest` and `**rest`), in source order. *)
let rec pattern_names (p : A.pattern) : string list =
  match p.p with
  | A.MatchValue _ | A.MatchSingleton _ -> []
  | A.MatchSequence ps | A.MatchOr ps -> List.concat_map pattern_names ps
  | A.MatchMapping (_, ps, rest) -> List.concat_map pattern_names ps @ Option.to_list rest
  | A.MatchClass (_, ps, _, kps) -> List.concat_map pattern_names (ps @ kps)
  | A.MatchStar n -> Option.to_list n
  | A.MatchAs (q, n) -> (match q with Some q -> pattern_names q | None -> []) @ Option.to_list n

(* The expressions in a pattern: the values compared (literals, dotted names), mapping keys and
   the classes of class patterns. *)
let rec pattern_exprs (p : A.pattern) : A.expr list =
  match p.p with
  | A.MatchValue e -> [ e ]
  | A.MatchSingleton _ | A.MatchStar _ -> []
  | A.MatchSequence ps | A.MatchOr ps -> List.concat_map pattern_exprs ps
  | A.MatchMapping (ks, ps, _) -> ks @ List.concat_map pattern_exprs ps
  | A.MatchClass (c, ps, _, kps) -> c :: List.concat_map pattern_exprs (ps @ kps)
  | A.MatchAs (q, _) -> (match q with Some q -> pattern_exprs q | None -> [])

(* The blocks of a compound statement that run as part of it (if, while, for, with, try: the
   bodies, handlers, else and finally clauses), in source order; not a nested def's or class's
   body, which is a scope of its own. *)
let blocks (s : A.stmt) : A.stmt list list =
  match s.s with
  | A.If (_, b, o) | A.While (_, b, o) | A.For (_, _, b, o) -> [ b; o ]
  | A.With (_, b) -> [ b ]
  | A.Try (b, hs, o, f) -> (b :: List.map (fun (h : A.handler) -> h.hbody) hs) @ [ o; f ]
  | A.Match (_, cases) -> List.map (fun (c : A.match_case) -> c.mbody) cases
  | _ -> []

(* Whether a `break` in the block leaves the loop whose body it is: one in a nested loop's body leaves that loop, one in
   its else block this one *)
let rec breaks (body : A.stmt list) =
  List.exists (fun (s : A.stmt) -> match s.s with
      | A.Break -> true
      | A.For (_, _, _, o) | A.While (_, _, o) -> breaks o
      | A.FunctionDef _ | A.ClassDef _ -> false
      | _ -> List.exists breaks (blocks s)) body

(* The statement with each of those blocks changed. *)
let map_blocks (f : A.stmt list -> A.stmt list) (s : A.stmt) : A.stmt =
  match s.s with
  | A.If (c, b, o) -> { s with s = A.If (c, f b, f o) }
  | A.While (c, b, o) -> { s with s = A.While (c, f b, f o) }
  | A.For (t, it, b, o) -> { s with s = A.For (t, it, f b, f o) }
  | A.With (items, b) -> { s with s = A.With (items, f b) }
  | A.Try (b, hs, o, fin) -> { s with s = A.Try (f b, List.map (fun (h : A.handler) -> { h with hbody = f h.hbody }) hs, f o, f fin) }
  | A.Match (x, cases) -> { s with s = A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = f c.mbody }) cases) }
  | _ -> s

(* [s] with [f] of each whole expression of its own and of its blocks', targets too (not a def's or a class's) *)
let rec map_own_exprs (f : A.expr -> A.expr) (s : A.stmt) : A.stmt =
  let b = List.map (map_own_exprs f) and fo = Option.map f in
  let d = match s.s with
    | A.Return v -> A.Return (fo v)
    | A.Delete ts -> A.Delete (List.map f ts)
    | A.Assign (ts, v) -> A.Assign (List.map f ts, f v)
    | A.AugAssign (t, o, v) -> A.AugAssign (f t, o, f v)
    | A.AnnAssign (t, a, v, _) -> (match v with Some v -> A.Assign ([ f t ], f v) | None -> A.AnnAssign (t, a, None, false))
    | A.For (t, it, x, y) -> A.For (f t, f it, b x, b y)
    | A.While (c, x, y) -> A.While (f c, b x, b y)
    | A.If (c, x, y) -> A.If (f c, b x, b y)
    | A.With (items, x) -> A.With (List.map (fun (i : A.withitem) -> { A.context_expr = f i.context_expr; optional_vars = fo i.optional_vars }) items, b x)
    | A.Raise (x, y) -> A.Raise (fo x, fo y)
    | A.Try (x, hs, o, fin) -> A.Try (b x, List.map (fun (h : A.handler) -> { h with htype = fo h.htype; hbody = b h.hbody }) hs, b o, b fin)
    | A.Assert (x, y) -> A.Assert (f x, fo y)
    | A.Expr e -> A.Expr (f e)
    | A.Match (x, cases) -> A.Match (f x, List.map (fun (c : A.match_case) -> { c with guard = fo c.guard; mbody = b c.mbody }) cases)
    | d -> d in
  { s with s = d }

(* Every expression a statement evaluates when it runs, those of its blocks included (not a
   nested def's or class's, nor annotations or del targets); an assignment's value before its
   targets. *)
let own_exprs (s : A.stmt) : A.expr list =
  match s.s with
  | A.Expr e -> [ e ]
  | A.Assign (ts, v) -> v :: ts
  | A.AugAssign (t, _, v) -> [ t; v ]
  | A.AnnAssign (t, _, v, _) -> Option.to_list v @ [ t ]
  | A.Return v -> Option.to_list v
  | A.Raise (x, y) -> Option.to_list x @ Option.to_list y
  | A.If (c, _, _) | A.While (c, _, _) -> [ c ]
  | A.For (t, it, _, _) -> [ t; it ]
  | A.With (items, _) -> List.concat_map (fun (it : A.withitem) -> it.context_expr :: Option.to_list it.optional_vars) items
  | A.Assert (x, y) -> x :: Option.to_list y
  | A.Match (x, cases) ->
    x :: List.concat_map (fun (c : A.match_case) -> pattern_exprs c.pattern @ Option.to_list c.guard) cases
  | _ -> []

(* Whether a body speaks, at any depth, of an attribute [n] *)
let rec exists_attribute n (body : A.stmt list) =
  let named (e : A.expr) = match e.desc with A.Attribute (_, x) -> x = n | _ -> false in
  List.exists (fun (s : A.stmt) ->
      List.exists (exists_expr named) (own_exprs s) || List.exists (exists_attribute n) (blocks s)
      || (match s.s with A.FunctionDef f -> exists_attribute n f.body | A.ClassDef c -> exists_attribute n c.cbody | _ -> false)) body

(* The same, with those of the statements in its blocks. *)
let rec stmt_exprs (s : A.stmt) : A.expr list =
  own_exprs s @ List.concat_map (List.concat_map stmt_exprs) (blocks s)

(* -- names ------------------------------------------------------------------------ *)

(* a.b.c as [ "a"; "b"; "c" ] *)
let rec dotted_parts (e : A.expr) =
  match e.desc with
  | A.Name n -> Some [ n ]
  | A.Attribute (b, x) -> Option.map (fun d -> d @ [ x ]) (dotted_parts b)
  | _ -> None

(* a.b.c as "a.b.c" *)
let dotted_name (e : A.expr) = Option.map (String.concat ".") (dotted_parts e)

(* Whether what a name is given holds nothing yet, and does not say what it is to hold: `[]`, `{}`, `set()`, `deque()`,
   `defaultdict(int)` *)
let empty_holder (v : A.expr) =
  match v.desc with
  | A.List [] | A.Dict ([], []) | A.Call ({ desc = A.Name ("list" | "dict" | "set"); _ }, [], []) -> true
  | A.Call (f, _, _) -> (
    match dotted_name f with
    | Some n -> List.mem (List.hd (List.rev (String.split_on_char '.' n))) [ "defaultdict"; "deque"; "Counter"; "OrderedDict"; "Queue"; "LifoQueue"; "PriorityQueue"; "SimpleQueue" ]
    | None -> false)
  | _ -> false

(* ... or None, for a while *)
let empty_or_none (v : A.expr) = v.desc = A.Constant A.None_ || empty_holder v

(* Whether a display has a lambda in it, `{"add": lambda a, b: a + b}`: the type of what holds it says the lambda's *)
let rec displays_lambda (e : A.expr) =
  let holds (x : A.expr) = (match x.desc with A.Lambda _ -> true | _ -> false) || displays_lambda x in
  match e.desc with
  | A.List xs | A.Tuple xs | A.Dict (_, xs) -> List.exists holds xs
  | _ -> false

(* Whether [text] has the name [n] as a word *)
let mentions_word n text =
  let ident c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' || Char.code c >= 128 in
  let k = String.length n and len = String.length text in
  let rec at i = i + k <= len && ((String.sub text i k = n && (i = 0 || not (ident text.[i - 1])) && (i + k = len || not (ident text.[i + k]))) || at (i + 1)) in
  at 0

(* The names an assignment target binds. *)
let rec target_names (e : A.expr) =
  match e.desc with
  | A.Name n -> [ n ]
  | A.Tuple xs | A.List xs -> List.concat_map target_names xs
  | A.Starred x -> target_names x
  | _ -> []

(* _x and __x are private; dunder names (__init__) are protocol, not private. *)
let is_private n =
  let k = String.length n in
  k > 0 && n.[0] = '_' && not (k > 4 && String.sub n 0 2 = "__" && String.sub n (k - 2) 2 = "__")

(* A type's text as an expression. The name of a class defined in a function, `f.<locals>.C` (Local_classes), is one name in it: read
   under another that parses. With [made], for the compiler's own text, so are the names with a number, `C$1` and `m.C$1` *)
let expr_of_text ?(made = false) s =
  let kept = ref [] in
  let local = "<locals>" in
  let hidden s =
    let n = String.length s in
    let part c = match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '.' | '<' | '>' | '\x80' .. '\xff' -> true | '$' -> made | _ -> false in
    let out = Buffer.create n in
    let rec go i =
      if i < n then
        if not (part s.[i]) then (Buffer.add_char out s.[i]; go (i + 1))
        else begin
          let j = ref i in
          while !j < n && part s.[!j] do incr j done;
          let word = String.sub s i (!j - i) in
          if (mentions_word "locals" word && String.contains word '<') || String.contains word '$' then begin
            let name = Printf.sprintf "_snk_local_%d" (List.length !kept) in
            kept := (name, word) :: !kept;
            Buffer.add_string out name
          end else Buffer.add_string out word;
          go !j
        end in
    go 0;
    Buffer.contents out in
  let rec find i = i + String.length local <= String.length s && (String.sub s i (String.length local) = local || find (i + 1)) in
  let s' = if find 0 || (made && String.contains s '$') then hidden s else s in
  let e = Parse.expr_of_string s' 0 (String.length s') 1 0 in
  if !kept = [] then e
  else
    let named l w =
      let name n = { A.desc = A.Name n; loc = l } in
      if String.contains w '<' then name w
      else match String.split_on_char '.' w with
        | [] -> name w
        | first :: rest -> List.fold_left (fun m n -> { A.desc = A.Attribute (m, n); loc = l }) (name first) rest in
    replace_names (fun n l -> Option.map (named l) (List.assoc_opt n !kept)) e

(* A hint's text, read as an expression, at the place [l] *)
let rec relocate (l : A.loc) (e : A.expr) : A.expr =
  let r = relocate l in
  let desc = match e.desc with
    | A.Subscript (a, b) -> A.Subscript (r a, r b)
    | A.Attribute (a, x) -> A.Attribute (r a, x)
    | A.Tuple xs -> A.Tuple (List.map r xs)
    | A.List xs -> A.List (List.map r xs)
    | A.BinOp (a, op, b) -> A.BinOp (r a, op, r b)
    | d -> d in
  { A.desc; loc = l }

(* A string annotation ("Node"), parsed as the expression it holds. (Each text once: every str of a module is tried as one, in each
   load of the program.) *)
let parse_string_annotation : A.loc -> string -> A.expr =
  let parsed = Hashtbl.create 64 in
  fun loc s ->
    let r = match Hashtbl.find_opt parsed s with
      | Some r -> r
      | None ->
        let r = try Ok (expr_of_text s) with Diag.Error (_, msg) -> Error msg in
        Hashtbl.replace parsed s r; r in
    match r with Ok e -> e | Error msg -> Diag.error loc "invalid annotation %S: %s" s msg

(* -- definitions ------------------------------------------------------------------ *)

(* The name a top-level statement defines: a function, a class, a constant. *)
let def_name (s : A.stmt) =
  match s.s with
  | A.FunctionDef f -> Some f.fname
  | A.ClassDef c -> Some c.cname
  | A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> Some n
  | A.Assign ([ { desc = A.Name n; _ } ], _) -> Some n
  | _ -> None

(* A `NAME: Final = value` of literals, names and operators on them: a module constant unless
   a name in it is a module variable. *)
let final_scalar (s : A.stmt) =
  let rec scalar (e : A.expr) =
    match e.desc with
    | A.Constant _ | A.Name _ | A.Attribute ({ desc = A.Name _; _ }, _) -> true
    | A.Call ({ desc = A.Name ("i8" | "i16" | "i32" | "i64" | "u8" | "u16" | "u32" | "u64" | "f32" | "f64"); _ }, [ a ], []) ->
      scalar a   (* i32(3) *)
    | A.BinOp (a, _, b) -> scalar a && scalar b
    | A.UnaryOp (_, a) -> scalar a
    | _ -> false in
  match s.s with
  | A.AnnAssign ({ desc = A.Name n; _ }, { desc = A.Name "Final"; _ }, Some v, _) when scalar v -> Some (n, v)
  | _ -> None

let rec expr_names acc (e : A.expr) =
  match e.desc with
  | A.Name n -> n :: acc
  | A.Attribute (x, _) | A.UnaryOp (_, x) -> expr_names acc x
  | A.BinOp (a, _, b) -> expr_names (expr_names acc a) b
  | A.Call (f, xs, _) -> List.fold_left expr_names (expr_names acc f) xs
  | _ -> acc

(* A type alias of the module [body] at statement [s]: its name and the type it names, as mypy
   reads one. `Name: TypeAlias = T` is one whatever T is; an unannotated `Name = T` is one when T
   reads as a type by its spelling: a subscript of a typing form (list[int], Literal["a"],
   Callable[[int], None], Optional[Ship]) or of a generic class of [body], a union (Ship | None)
   of such types, None and names of the builtin types and of classes and aliases of [body], or
   such a name alone (`Vec = tuple[float, float]`, `Target = Ship`). Anything else stays a
   module variable. [imported]: whether a name an import binds is another module's class or
   alias (the loader knows: Front.imported_aliases). *)
let type_alias ?(imported = fun (_ : string) -> false) (body : A.stmt list) (s : A.stmt) : (string * A.expr) option =
  let classes = lazy (List.filter_map (fun (st : A.stmt) -> match st.s with A.ClassDef c -> Some c | _ -> None) body) in
  let generic n = List.exists (fun (c : A.classdef) -> c.cname = n && c.ctype_params <> []) (Lazy.force classes) in
  let rec named ~aliases (v : A.expr) =
    match v.desc with
    | A.Name ("int" | "float" | "str" | "bool") -> true
    | A.Name n -> List.exists (fun (c : A.classdef) -> c.cname = n) (Lazy.force classes) || List.mem n aliases || imported n
    | _ -> form ~aliases v
  and form ~aliases (v : A.expr) =
    match v.desc with
    | A.Subscript ({ desc = A.Name n; _ }, _) ->
      List.mem n [ "Literal"; "list"; "tuple"; "dict"; "set"; "frozenset"; "type"; "Callable"; "Iterator"; "Generator";
                   "Coroutine"; "Optional"; "Union"; "Annotated" ] || generic n
    | A.BinOp _ ->
      let rec leaves (x : A.expr) = match x.desc with A.BinOp (a, A.BitOr, b) -> leaves a @ leaves b | _ -> [ x ] in
      let ls = leaves v in
      List.length ls > 1 && List.for_all (fun (x : A.expr) ->
          match x.desc with
          | A.Constant A.None_ -> true
          | A.Name _ -> named ~aliases x
          | _ -> form ~aliases x) ls
    | _ -> false in
  (* the aliases before [s], which a bare name may name *)
  let rec before acc = function
    | [] -> acc
    | (st : A.stmt) :: _ when st == s -> acc
    | (st : A.stmt) :: rest -> (
      match st.s with
      | A.AnnAssign ({ desc = A.Name n; _ }, { desc = A.Name "TypeAlias"; _ }, Some _, _) -> before (n :: acc) rest
      | A.Assign ([ { desc = A.Name n; _ } ], v) when named ~aliases:acc v -> before (n :: acc) rest
      | _ -> before acc rest) in
  (* a name annotated as a variable at the top (`t: type[Ship]`, dynamic code's `t: Any = None`)
     is a variable: assigning it a class later is no alias *)
  let declared n = List.exists (fun (st : A.stmt) ->
      match st.s with
      | A.AnnAssign ({ desc = A.Name m; _ }, ann, _, _) -> m = n && (match ann.desc with A.Name "TypeAlias" -> false | _ -> true)
      | _ -> false) body in
  match s.s with
  | A.AnnAssign ({ desc = A.Name n; _ }, { desc = A.Name "TypeAlias"; _ }, Some v, _) -> Some (n, v)
  | A.Assign ([ { desc = A.Name n; _ } ], ({ desc = A.Name _ | A.Subscript _ | A.BinOp _; _ } as v)) when named ~aliases:(before [] body) v && not (declared n) -> Some (n, v)
  | _ -> None

(* The module whose top the questions below are about (Check and the loader set it), the names
   its imports bind to other modules' variables ([module_foreign]: `from m import X`, and "m.X"
   for m.X), and the names its top binds as variables, found once per module: those assigned
   other than as a constant, and the Finals whose value names one or another module's
   (`Y: Final = X + 1` with a variable X). *)
let module_body : A.stmt list ref = ref []
let no_foreign : (string, unit) Hashtbl.t = Hashtbl.create 1
let module_foreign : (string, unit) Hashtbl.t ref = ref no_foreign
let var_cache : ((A.stmt list * (string, unit) Hashtbl.t) * (string, unit) Hashtbl.t) list ref = ref []

(* Whether a constant expression holds an operation that always raises: a division or modulo
   by an int or float that is zero, or a shift by a negative int (literals, signs, + - * of
   them and the names of the module's `Final` constants of them, [module_body]). Such a value
   raises when it runs, as in CPython: a `Final` of it is a
   variable the initialisation computes, and a def's default of it is evaluated where the def
   runs (Check.init_statements). [shadowed]: the names a class body around binds itself, which
   a method's default reads instead of the module's. *)
let always_raises ?(shadowed = fun (_ : string) -> false) (e : A.expr) =
  let rec int_value depth (e : A.expr) =
    if depth > 8 then None
    else match e.desc with
      | A.Constant (A.Int s) -> Int64.of_string_opt s
      | A.Constant (A.Bool b) -> Some (if b then 1L else 0L)
      | A.UnaryOp (A.USub, a) -> Option.map Int64.neg (int_value depth a)
      | A.UnaryOp (A.UAdd, a) -> int_value depth a
      | A.BinOp (a, ((A.Add | A.Sub | A.Mult) as op), b) -> (
        match (int_value depth a, int_value depth b) with
        | Some x, Some y -> Some ((match op with A.Add -> Int64.add | A.Sub -> Int64.sub | _ -> Int64.mul) x y)
        | _ -> None)
      | A.Name n when shadowed n -> None   (* a class body's own name, not the module's *)
      | A.Name n ->
        List.find_map (fun (s : A.stmt) ->
            match s.s with
            | A.AnnAssign ({ desc = A.Name m; _ }, { desc = A.Name "Final"; _ }, Some v, _) when m = n -> int_value (depth + 1) v
            | _ -> None) !module_body
      | _ -> None in
  let rec zero_float (e : A.expr) =
    match e.desc with
    | A.Constant (A.Float (f, _)) -> f = 0.0
    | A.UnaryOp ((A.USub | A.UAdd), a) -> zero_float a
    | _ -> false in
  exists_expr (fun (x : A.expr) ->
      match x.desc with
      | A.BinOp (_, (A.Div | A.FloorDiv | A.Mod), b) -> zero_float b || int_value 0 b = Some 0L
      | A.BinOp (_, (A.LShift | A.RShift), b) -> (match int_value 0 b with Some n -> Int64.compare n 0L < 0 | None -> false)
      | _ -> false) e

let module_var_names () =
  match List.find_opt (fun ((b, f), _) -> b == !module_body && f == !module_foreign) !var_cache with
  | Some (_, t) -> t
  | None ->
    let t = Hashtbl.create 16 in
    let finals = ref [] in
    List.iter (fun (s : A.stmt) ->
        match (final_scalar s, s.s) with
        | Some (n, v), _ when always_raises v -> Hashtbl.replace t n ()   (* computed, and raises, at run time *)
        | Some f, _ -> finals := f :: !finals
        | None, _ when type_alias !module_body s <> None -> ()
        | None, A.AnnAssign ({ desc = A.Name n; _ }, _, Some _, _) -> Hashtbl.replace t n ()
        | None, A.Assign (ts, _) -> List.iter (fun x -> List.iter (fun n -> Hashtbl.replace t n ()) (target_names x)) ts
        | None, (A.AugAssign (x, _, _) | A.For (x, _, _, _)) -> List.iter (fun n -> Hashtbl.replace t n ()) (target_names x)
        | _ -> ()) !module_body;
    if !any_walrus then
      List.iter (fun s -> List.iter (fun n -> Hashtbl.replace t n ()) (List.concat_map walrus_in (stmt_exprs s))) !module_body;
    let changed = ref true in
    while !changed do
      changed := false;
      List.iter (fun (n, v) ->
          if (not (Hashtbl.mem t n)) && List.exists (fun x -> Hashtbl.mem t x || Hashtbl.mem !module_foreign x) (expr_names [] v) then begin
            Hashtbl.replace t n ();
            changed := true
          end) !finals
    done;
    var_cache := ((!module_body, !module_foreign), t) :: !var_cache;
    t

(* Whether the module's top binds [n] by `n: Final = ...` (a variable all the same when its value
   is not a constant of literals, names and operators: a call, a list). *)
let final_value n =
  List.find_map (fun (s : A.stmt) ->
      match s.s with
      | A.AnnAssign ({ desc = A.Name m; _ }, { desc = A.Name "Final" | A.Subscript ({ desc = A.Name "Final"; _ }, _); _ }, Some v, _) when m = n -> Some v
      | _ -> None) !module_body

let with_module_body ?(foreign = no_foreign) body f =
  let saved = !module_body and saved_foreign = !module_foreign in
  module_body := body;
  module_foreign := foreign;
  Fun.protect ~finally:(fun () -> module_body := saved; module_foreign := saved_foreign) f

(* A module constant: `NAME: Final = value` of literals, names and operators on them (folded,
   a constexpr in C++), when no name in it is a module variable of the module ([module_body]). *)
let is_module_constant (s : A.stmt) =
  match final_scalar s with
  | Some (n, _) -> not (Hashtbl.mem (module_var_names ()) n)
  | None -> false

(* A module variable: a name a top-level assignment binds that is not a constant, a type
   alias (type_alias) or __all__ (its value is computed when the module is initialised). *)
let is_module_var (s : A.stmt) =
  (match s.s with
   | A.AnnAssign ({ desc = A.Name _; _ }, _, Some _, _) -> true
   | A.Assign ([ { desc = A.Name "__all__"; _ } ], _) -> false
   | A.Assign ([ { desc = A.Name _; _ } ], _) -> true
   | _ -> false)
  && (not (is_module_constant s))
  && type_alias !module_body s = None

(* Where code of a module names what its top binds by a def, a class or an import: for each
   scope (a top-level statement, a def's body, a lambda's body: the module's C++ name and the
   line and column the scope starts at), the names used directly in it, each with the line of
   the top-level statement that binds it, whether that is an import, and where it is used. The
   loader records them (it knows which names a local hides); Check.check_init_order rejects a
   use the module's top runs before the binding (CPython raises NameError there). *)
type top_use = { tu_name : string; tu_line : int; tu_import : bool }

let top_uses : (string * int * int, top_use list) Hashtbl.t = Hashtbl.create 64

(* The scope of what a top-level def statement runs where it is (its decorators and defaults),
   apart from its body's, which starts at the same place. *)
let def_time (loc : A.loc) = { loc with col = -1 - loc.col }

let uses_in_scope cname (loc : A.loc) = Option.value (Hashtbl.find_opt top_uses (cname, loc.line, loc.col)) ~default:[]

(* `if __name__ == "__main__":` with any body (the main guard is the one that only calls a
   function, is_main_guard): its body. *)
let main_block (s : A.stmt) =
  match s.s with
  | A.If ({ desc = A.Compare ({ desc = A.Name "__name__"; _ }, [ A.Eq ], [ { desc = A.Constant (A.Str "__main__"); _ } ]); _ }, body, []) ->
    Some body
  | _ -> None

(* A statement of a module's top that runs when the module is initialised and binds no
   definition: an expression, a compound statement, an assignment to anything but a single
   name (`a, b = ...`, `x += 1`, `TABLE[0] = v`, `obj.f = v`), a del of an item or a slice. Not a docstring (the first
   statement, a string). *)
let is_module_statement ~first (s : A.stmt) =
  match s.s with
  | A.Expr { desc = A.Constant (A.Str _); _ } when first -> false
  | A.Expr { desc = A.Call ({ desc = A.Name n; _ }, _, _); _ } when n = "$import" -> false
  | A.Expr _ | A.For _ | A.While _ | A.With _ | A.Try _ | A.Match _ | A.AugAssign _ | A.Assert _ | A.Raise _ | A.Pass -> true
  | A.If _ -> true
  | A.Assign ([ { desc = A.Name _; _ } ], _) -> false
  | A.Assign _ -> true
  | A.AnnAssign ({ desc = A.Name _; _ }, _, _, _) -> false
  | A.AnnAssign _ -> true
  | A.Delete ts -> List.for_all (fun (t : A.expr) -> match t.desc with A.Name _ -> false | _ -> true) ts
  | _ -> false

(* The statement the loader leaves where a module's top imports one of the program's modules:
   `$import("cname")`, which becomes a call of that module's initialisation. *)
let import_marker = "$import"

let marker_module (s : A.stmt) =
  match s.s with
  | A.Expr { desc = A.Call ({ desc = A.Name n; _ }, [ { desc = A.Constant (A.Str c); _ } ], []); _ } when n = import_marker -> Some c
  | _ -> None

(* `if __name__ == "__main__": main()`: the function it calls. *)
let is_main_guard (s : A.stmt) =
  match s.s with
  | A.If ({ desc = A.Compare ({ desc = A.Name "__name__"; _ }, [ A.Eq ], [ { desc = A.Constant (A.Str "__main__"); _ } ]); _ },
          [ { s = A.Expr { desc = A.Call ({ desc = A.Name main; _ }, [], []); _ }; _ } ], []) -> Some main
  | _ -> None

(* The main guard of a module (the last one, when it has several), with its place. *)
let main_guard (body : A.stmt list) =
  List.fold_left (fun acc (s : A.stmt) -> match is_main_guard s with Some m -> Some (m, s.sloc) | None -> acc) None body

(* -- set displays of constants ---------------------------------------------------------- *)

(* Ints of any size in decimal text, for the constants below: a sign, then digits in base 10^6 from
   the lowest. *)
module Dec = struct
  let base = 1_000_000
  let digits s =
    let neg = s <> "" && s.[0] = '-' in
    let s = if neg then String.sub s 1 (String.length s - 1) else s in
    let rec cut n = if n <= 0 then [] else let k = Stdlib.min 6 n in int_of_string ("0u" ^ String.sub s (n - k) k) :: cut (n - k) in
    (neg, cut (String.length s))
  let text (neg, ds) =
    let rec top = function 0 :: r -> top r | r -> r in
    match top (List.rev ds) with
    | [] -> "0"
    | d :: r -> (if neg then "-" else "") ^ string_of_int d ^ String.concat "" (List.map (Printf.sprintf "%06d") r)
  let rec carry c = function
    | [] -> if c = 0 then [] else (c mod base) :: carry (c / base) []
    | d :: r -> let t = d + c in (t mod base) :: carry (t / base) r
  let rec plus a b = match (a, b) with x :: a, y :: b -> (x + y) :: plus a b | r, [] | [], r -> r
  (* a - b of magnitudes, a >= b *)
  let minus a b =
    let rec go c a b = match (a, b) with
      | [], _ -> []
      | x :: a, b ->
        let y, b = match b with y :: b -> (y, b) | [] -> (0, []) in
        let t = x - y - c in if t < 0 then (t + base) :: go 1 a b else t :: go 0 a b in
    go 0 a b
  let less a b =
    let a = text (false, a) and b = text (false, b) in
    (String.length a, a) < (String.length b, b)
  let add a b =
    let na, a = digits a and nb, b = digits b in
    text (if na = nb then (na, carry 0 (plus a b)) else if less a b then (nb, minus b a) else (na, minus a b))
  let mul a b =
    let na, a = digits a and nb, b = digits b in
    let rec go = function [] -> [] | x :: r -> carry 0 (plus (List.map (fun y -> x * y) b) (0 :: go r)) in
    text (na <> nb, go a)
  let neg a = if a = "0" then a else if a.[0] = '-' then String.sub a 1 (String.length a - 1) else "-" ^ a
end

(* A constant element's value, as CPython's folding gives it; [Other]: one it folds and this does
   not (`2**70 % 7`), told from the others by how it is written *)
type const =
  | CInt of int64
  | CBig of string  (** an int past 64 bits, in decimal *)
  | CFloat of float
  | CBool of bool
  | CStr of string
  | CBytes of string
  | CTuple of const list
  | Other of string

(* The constant with its type: 1, True and 1.0 are three, and so are 0.0 and -0.0 *)
let rec const_text = function
  | CInt v -> "int " ^ Int64.to_string v
  | CBig s -> "int " ^ s
  | CFloat f -> Printf.sprintf "float %h" f
  | CBool b -> Printf.sprintf "bool %b" b
  | CStr s -> Printf.sprintf "str %S" s
  | CBytes s -> Printf.sprintf "bytes %S" s
  | CTuple xs -> "(" ^ String.concat ", " (List.map const_text xs) ^ ")"
  | Other s -> s

(* The same text for constants that are equal: 1 == 1.0 == True *)
let rec equal_text = function
  | CBool b -> equal_text (CInt (if b then 1L else 0L))
  | CFloat f when Float.is_integer f && Float.abs f < 0x1p63 -> equal_text (CInt (Int64.of_float f))
  | CTuple xs -> "(" ^ String.concat ", " (List.map equal_text xs) ^ ")"
  | c -> const_text c

(* The value of an element CPython keeps as a constant; None for any other, and for an operation it
   does not fold (one that raises, `~True`, "%s" % 1, a result past the folding's limits) *)
let rec const_value (e : A.expr) : const option =
  let bits v =
    let rec go n v = if v = 0L then n else go (n + 1) (Int64.shift_right_logical v 1) in
    go 0 (Int64.abs v) in
  let min = Int64.min_int in
  let int_text = function CInt v -> Some (Int64.to_string v) | CBig s -> Some s | _ -> None in
  let of_text s = match Int64.of_string_opt s with Some v -> CInt v | None -> CBig s in
  let rec power v n = if n = 0 then "1" else Dec.mul v (power v (n - 1)) in
  (* a str's characters *)
  let chars s =
    let n = String.length s in
    let rec go i = if i >= n then [] else begin
        let j = ref (i + 1) in
        while !j < n && Char.code s.[!j] land 0xc0 = 0x80 do incr j done;
        String.sub s i (!j - i) :: go !j
      end in
    go 0 in
  let points s = List.length (chars s) in
  (* n times something of [size] items, of at most [limit] in all *)
  let times n size limit = if size = 0 then Some 0 else if n < 0L || n > Int64.of_int (limit / size) then None else Some (Int64.to_int n) in
  let repeat s n = String.concat "" (List.init n (fun _ -> s)) in
  let size t =   (* the bits of an int in decimal *)
    let rec go k p = if Dec.less (snd (Dec.digits t)) (snd (Dec.digits p)) then k else go (k + 1) (Dec.mul p "2") in
    go 0 "1" in
  match e.desc with
  | A.Constant (A.Int s) -> Some (match Int64.of_string_opt s with Some v -> CInt v | None -> CBig s)
  | A.Constant (A.Float (f, _)) -> Some (CFloat f)
  | A.JoinedStr parts ->   (* f"a": without a value in it *)
    let texts = List.filter_map (fun (p : A.expr) -> match p.desc with A.Constant (A.Str s) -> Some s | _ -> None) parts in
    if List.length texts = List.length parts then Some (CStr (String.concat "" texts)) else None
  | A.Constant (A.Imag f) -> Some (Other (Printf.sprintf "complex %h" f))
  | A.Constant (A.Str s) -> Some (CStr s)
  | A.Constant (A.Bytes s) -> Some (CBytes s)
  | A.Constant (A.Bool b) -> Some (CBool b)
  | A.Constant A.None_ -> Some (Other "None")
  | A.Constant A.Ellipsis -> Some (Other "...")
  | A.UnaryOp (A.Not, a) when (match a.desc with A.Constant _ | A.UnaryOp (A.Not, _) -> false | _ -> true) ->
    None   (* (`not` of a constant as written alone is folded) *)
  | A.UnaryOp (op, a) ->
    Option.bind (const_value a) (fun v ->
        match (op, v) with
        | A.Invert, CBool _ -> None
        | A.Not, CInt v -> Some (CBool (v = 0L))
        | A.Not, CFloat f -> Some (CBool (f = 0.0))
        | A.Not, CBool b -> Some (CBool (not b))
        | A.Not, (CStr s | CBytes s) -> Some (CBool (s = ""))
        | (A.USub | A.UAdd), CBool b ->
          let v = if b then 1L else 0L in
          Some (CInt (if op = A.USub then Int64.neg v else v))
        | A.USub, (CInt _ | CBig _) -> Some (of_text (Dec.neg (Option.get (int_text v))))
        | A.UAdd, CBig _ -> Some v
        | A.Not, CBig _ -> Some (CBool false)
        | A.Invert, CBig s -> Some (of_text (Dec.add (Dec.neg s) "-1"))
        | A.USub, CFloat f -> Some (CFloat (-.f))
        | A.UAdd, (CInt _ | CFloat _) -> Some v
        | A.Invert, CInt v -> Some (CInt (Int64.lognot v))
        | _ -> Some (Other (Printf.sprintf "(%s %s)" (match op with A.USub -> "-" | A.UAdd -> "+" | A.Invert -> "~" | A.Not -> "not") (const_text v))))
  | A.BinOp (a, op, b) -> (
    match (const_value a, const_value b) with
    | Some x, Some y ->
      let other = Some (Other (Printf.sprintf "(%s %d %s)" (const_text x) (Hashtbl.hash op) (const_text y))) in
      let int = function CBool b -> CInt (if b then 1L else 0L) | c -> c in
      let float = function CInt v -> Some (Int64.to_float v) | CBig s -> Some (float_of_string s) | CFloat f -> Some f | _ -> None in
      let exact = function CInt v -> let f = Int64.to_float v in f < 0x1p63 && Int64.of_float f = v | CBig _ -> false | _ -> true in
      let floats x y =
        match (op, float x, float y) with
        | A.Div, Some _, Some w when w <> 0.0 && int_text x <> None && int_text y <> None && not (exact x && exact y) ->
          other   (* (of two ints: rounded once) *)
        | (A.Div | A.FloorDiv | A.Mod), _, Some 0.0 -> None
        | A.Pow, Some 0.0, Some w when w < 0.0 -> None
        | A.Add, Some v, Some w -> Some (CFloat (v +. w))
        | A.Sub, Some v, Some w -> Some (CFloat (v -. w))
        | A.Mult, Some v, Some w -> Some (CFloat (v *. w))
        | A.Div, Some v, Some w -> Some (CFloat (v /. w))
        | (A.FloorDiv | A.Mod), Some v, Some w ->   (* (float_divmod of floatobject.c) *)
          let m = Float.rem v w in
          let q = (v -. m) /. w in
          let m, q = if m = 0.0 then (Float.copy_sign 0.0 w, q) else if (w < 0.0) <> (m < 0.0) then (m +. w, q -. 1.0) else (m, q) in
          if op = A.Mod then Some (CFloat m)
          else if q = 0.0 then Some (CFloat (Float.copy_sign 0.0 (v /. w)))
          else let f = Float.floor q in Some (CFloat (if q -. f > 0.5 then f +. 1.0 else f))
        | A.Pow, Some v, Some w when v > 0.0 || Float.is_integer w -> Some (CFloat (Float.pow v w))
        | _ -> other in
      (match (x, op, y) with
       | CBool v, A.BitOr, CBool w -> Some (CBool (v || w))
       | CBool v, A.BitAnd, CBool w -> Some (CBool (v && w))
       | CBool v, A.BitXor, CBool w -> Some (CBool (v <> w))
       | _ ->
       match (int x, op, int y) with
       | (CInt _ | CBig _ as v), (A.Add | A.Sub | A.Mult), (CInt _ | CBig _ as w) ->
         let v = Option.get (int_text v) and w = Option.get (int_text w) in
         if op = A.Mult && v <> "0" && w <> "0" && size v + size w > 128 then None
         else Some (of_text (match op with A.Add -> Dec.add v w | A.Sub -> Dec.add v (Dec.neg w) | _ -> Dec.mul v w))
       | (CInt _ | CBig _), (A.FloorDiv | A.Mod), CInt 0L -> None
       | CInt v, (A.FloorDiv | A.Mod), CInt w when not (v = min && w = -1L) ->
         let q = Int64.div v w and r = Int64.rem v w in
         let down = r <> 0L && (r < 0L) <> (w < 0L) in
         Some (CInt (if op = A.Mod then (if down then Int64.add r w else r) else if down then Int64.pred q else q))
       | CInt v, A.BitOr, CInt w -> Some (CInt (Int64.logor v w))
       | CInt v, A.BitAnd, CInt w -> Some (CInt (Int64.logand v w))
       | CInt v, A.BitXor, CInt w -> Some (CInt (Int64.logxor v w))
       (* (the limits: safe_multiply, safe_lshift and safe_power of CPython's Python/flowgraph.c) *)
       | (CInt _ | CBig _), (A.LShift | A.RShift), CInt w when w < 0L -> None
       | CBig v, A.LShift, CInt w ->
         if w > 128L || size v + Int64.to_int w > 128 then None else Some (of_text (Dec.mul v (power "2" (Int64.to_int w))))
       | CBig v, A.Pow, CInt w when w >= 0L ->
         if w > 128L || size v * Int64.to_int w > 128 then None else Some (of_text (power v (Int64.to_int w)))
       | CInt v, A.RShift, CInt w -> Some (CInt (Int64.shift_right v (if w > 63L then 63 else Int64.to_int w)))
       | CInt v, A.LShift, CInt w ->
         if v <> 0L && w <> 0L && (w > 128L || bits v > 128 - Int64.to_int w) then None
         else if v = 0L then Some (CInt 0L)
         else Some (of_text (Dec.mul (Int64.to_string v) (power "2" (Int64.to_int w))))
       | CInt v, A.Pow, CInt w when w >= 0L ->
         if v <> 0L && w > 0L && (w > 128L || bits v * Int64.to_int w > 128) then None
         else if v = 0L then Some (CInt (if w = 0L then 1L else 0L))
         else Some (of_text (power (Int64.to_string v) (Int64.to_int w)))
       | (CStr _ | CBytes _), A.Mod, _ -> None
       | CStr v, A.Add, CStr w -> Some (CStr (v ^ w))
       | CBytes v, A.Add, CBytes w -> Some (CBytes (v ^ w))
       | CTuple v, A.Add, CTuple w -> Some (CTuple (v @ w))
       (* (the limits: safe_multiply's) *)
       | CStr s, A.Mult, CInt n | CInt n, A.Mult, CStr s -> Option.map (fun n -> CStr (repeat s n)) (times n (points s) 4096)
       | CBytes s, A.Mult, CInt n | CInt n, A.Mult, CBytes s -> Option.map (fun n -> CBytes (repeat s n)) (times n (String.length s) 4096)
       | CTuple xs, A.Mult, CInt n | CInt n, A.Mult, CTuple xs ->
         (* (256 items, and 1024 with those of the tuples in it: check_complexity) *)
         let rec room left = function CTuple xs -> List.fold_left (fun left x -> if left < 0 then left else room left x) (left - List.length xs) xs | _ -> left in
         Option.bind (times n (List.length xs) 256) (fun n ->
             if n > 0 && room (1024 / n) (CTuple xs) < 0 then None else Some (CTuple (List.concat (List.init n (fun _ -> xs)))))
       | (CInt _ | CBig _), op, (CInt _ | CBig _ as y) when not (op = A.Div || (op = A.Pow && (match y with CInt w -> w < 0L | _ -> false))) ->
         (* (what is left of the ints: some past 64 bits) *)
         if op = A.MatMult || op = A.Pow || op = A.LShift then None else other
       | x, _, y -> floats x y)
    | _ -> None)
  | A.Subscript (a, { desc = A.Slice (lo, hi, step); _ }) -> (
    (* (a constant to CPython where its bounds are constants as written: not `-2`, an operation) *)
    let bound (e : A.expr option) = match e with
      | None | Some { desc = A.Constant A.None_; _ } -> Some None
      | Some { desc = A.Constant (A.Int s); _ } -> Some (Some (Option.value (Int64.of_string_opt s) ~default:Int64.max_int))
      | Some { desc = A.Constant (A.Bool b); _ } -> Some (Some (if b then 1L else 0L))
      | _ -> None in
    match (bound lo, bound hi, bound step) with
    | _, _, (None | Some (Some 0L)) | None, _, _ | _, None, _ -> None
    | Some lo, Some hi, Some step ->
      let cut n =   (* the places taken of [n] *)
        let at i default = match i with None -> default | Some i -> if i > Int64.of_int n then n else Int64.to_int i in
        let from = at lo 0 and upto = at hi n and step = Stdlib.max 1 (at step 1) in
        List.filter (fun k -> k >= from && k < upto && (k - from) mod step = 0) (List.init n Fun.id) in
      let taken xs = let ks = cut (List.length xs) in List.filteri (fun k _ -> List.mem k ks) xs in
      match const_value a with
      | Some (CStr s) -> Some (CStr (String.concat "" (taken (chars s))))
      | Some (CBytes s) -> Some (CBytes (String.of_seq (List.to_seq (taken (List.of_seq (String.to_seq s))))))
      | Some (CTuple xs) -> Some (CTuple (taken xs))
      | _ -> None)
  | A.Subscript (a, b) -> (
    let at i n =
      let len = Int64.of_int n in
      if i >= 0L && i < len then Some (Int64.to_int i) else if i < 0L && i >= Int64.neg len then Some (Int64.to_int i + n) else None in
    match (const_value a, Option.map (function CBool b -> CInt (if b then 1L else 0L) | c -> c) (const_value b)) with
    | Some (CTuple xs), Some (CInt i) -> Option.map (List.nth xs) (at i (List.length xs))
    | Some (CBytes s), Some (CInt i) -> Option.map (fun i -> CInt (Int64.of_int (Char.code s.[i]))) (at i (String.length s))
    | Some (CStr s), Some (CInt i) -> let cs = chars s in Option.map (fun i -> CStr (List.nth cs i)) (at i (List.length cs))
    | _ -> None)
  | A.Tuple xs ->
    let vs = List.filter_map const_value xs in
    if List.length vs = List.length xs then Some (CTuple vs) else None
  | _ -> None

(* A set display that CPython keeps as one frozenset constant: three to thirty elements, each a
   constant (a longer one's are added in turn: codegen.c's STACK_USE_GUIDELINE). Its key, what is
   left in it whatever the order, with those elements, and the ones equal to an element before
   them, which are not in it. *)
let constant_set (elts : A.expr list) : (string list * A.expr list * A.expr list) option =
  if List.length elts < 3 || List.length elts > 30 then None
  else
    let vs = List.map const_value elts in
    if List.mem None vs then None
    else begin
      let seen = Hashtbl.create 8 in
      let kept, dropped = List.partition (fun (_, v) ->
          let k = equal_text v in
          let is_new = not (Hashtbl.mem seen k) in
          Hashtbl.replace seen k ();
          is_new) (List.map2 (fun e v -> (e, Option.get v)) elts vs) in
      Some (List.sort compare (List.map (fun (_, v) -> const_text v) kept), List.map fst kept, List.map fst dropped)
    end

(* The elements, as first written, of each such constant of a module: equal ones are one object in
   all the code CPython compiles for it (its compiler's table of constants), so each prints in the
   order the first gives. First: a function's, a class's or a lambda's code is finished before
   the code around it. *)
let shared_sets (body : A.stmt list) : (string list, A.expr list) Hashtbl.t =
  let t = Hashtbl.create 8 in
  let note elts = match constant_set elts with
    | Some (k, kept, _) -> if not (Hashtbl.mem t k) then Hashtbl.replace t k kept
    | None -> () in
  (* a code unit: its own displays noted after those of the units in it *)
  let rec unit_ walk =
    let own = ref [] in
    let rec expr (e : A.expr) =
      match e.desc with
      | A.Lambda (a, b) ->
        List.iter expr (a.defaults @ List.filter_map Fun.id a.kw_defaults);
        unit_ (fun expr _ -> expr b)
      | A.GeneratorExp (_, g :: _) ->
        expr g.iter;
        unit_ (fun expr _ -> List.iter (fun x -> if x != g.iter then expr x) (children e))
      | A.Set elts -> List.iter expr elts; own := elts :: !own
      | _ -> List.iter expr (children e) in
    let rec stmt (s : A.stmt) =
      match s.s with
      | A.FunctionDef f ->
        List.iter expr (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults);
        unit_ (fun _ stmt -> List.iter stmt f.body)
      | A.ClassDef c ->
        List.iter expr (c.cdecorators @ c.bases);
        unit_ (fun _ stmt -> List.iter stmt c.cbody)
      | _ -> List.iter expr (stmt_exprs s); List.iter (List.iter stmt) (blocks s) in
    walk expr stmt;
    List.iter note (List.rev !own) in
  unit_ (fun _ stmt -> List.iter stmt body);
  t

(* `if TYPE_CHECKING:`: CPython does not run the block (TYPE_CHECKING is False at run time), so
   the checker reads it for types and the program does not emit it. *)
let type_checking_block (s : A.stmt) =
  match s.s with
  | A.If ({ desc = A.Name "TYPE_CHECKING"; _ }, body, []) -> Some body
  | _ -> None

(* A module's __all__: the elements of the list or tuple it is assigned. *)
let dunder_all (body : A.stmt list) =
  List.find_map (fun (s : A.stmt) ->
      match s.s with
      | A.Assign ([ { desc = A.Name "__all__"; _ } ], { desc = A.List xs | A.Tuple xs; _ }) -> Some xs
      | _ -> None) body

let docstring (body : A.stmt list) =
  match body with
  | { s = A.Expr { desc = A.Constant (A.Str s); _ }; _ } :: _ -> Some s
  | _ -> None

(* `super().__init__(args)` as a statement: its arguments. *)
let super_init (s : A.stmt) =
  match s.s with
  | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Call ({ desc = A.Name "super"; _ }, [], []); _ }, "__init__"); _ }, args, kws); _ } ->
    Some (args, kws)
  | _ -> None

let is_super_init s = super_init s <> None

(* What CPython runs when it imports the module, of every definition (reachable or not):
   module-level statements, class bodies, decorators, defaults. Only definitions, constants
   and pure values are allowed there: these ([cast n]: n(x) is a checked cast, as i32(3)). *)
(* float("inf"), float("-inf"), float("nan") (any case, "infinity" too): the value, which a module
   constant may be (math.inf, math.nan; a program's own INF: Final = float("inf")). *)
let float_special (e : A.expr) =
  match e.desc with
  | A.Call ({ desc = A.Name "float"; _ }, [ { desc = A.Constant (A.Str s); _ } ], []) -> (
    match String.lowercase_ascii (String.trim s) with
    | "inf" | "+inf" | "infinity" | "+infinity" -> Some Float.infinity
    | "-inf" | "-infinity" -> Some Float.neg_infinity
    | "nan" | "+nan" -> Some Float.nan
    | "-nan" -> Some (-.Float.nan)
    | _ -> None)
  | _ -> None

let rec pure_expr ~cast (e : A.expr) =
  let pure_expr = pure_expr ~cast in
  match e.desc with
  | A.Constant _ | A.Name _ -> true
  | A.BinOp (a, _, b) -> pure_expr a && pure_expr b
  | A.UnaryOp (_, a) -> pure_expr a
  | A.Call ({ desc = A.Name n; _ }, [ a ], []) when cast n -> pure_expr a   (* i32(3): checked *)
  | A.List xs | A.Tuple xs -> List.for_all pure_expr xs
  | A.Attribute (a, _) -> pure_expr a
  | A.Subscript (a, b) -> pure_expr a && pure_expr b
  | A.BoolOp (_, xs) -> List.for_all pure_expr xs
  | _ -> false

(* -- bodies ----------------------------------------------------------------------- *)

(* Whether a body yields (a generator's), not counting nested definitions. *)
let rec contains_yield (body : A.stmt list) =
  List.exists (fun (s : A.stmt) ->
      match s.s with
      | A.Expr { desc = A.Yield _ | A.YieldFrom _; _ } -> true
      | A.Assign (_, { desc = A.Yield _ | A.YieldFrom _; _ }) | A.AnnAssign (_, _, Some { desc = A.Yield _ | A.YieldFrom _; _ }, _) -> true
      | A.Return (Some { desc = A.YieldFrom _; _ }) -> true
      | _ -> List.exists contains_yield (blocks s)) body

(* A yield inside a try with a finally block, or inside a with: what dropping the generator unfinished
   leaves to run *)
let rec yield_in_cleanup (body : A.stmt list) =
  List.exists (fun (s : A.stmt) ->
      match s.s with
      | A.Try (b, hs, o, fin) ->
        (fin <> [] && List.exists contains_yield (b :: o :: List.map (fun (h : A.handler) -> h.hbody) hs))
        || List.exists yield_in_cleanup (blocks s)
      | A.With (_, b) -> contains_yield b
      | _ -> List.exists yield_in_cleanup (blocks s)) body

(* The value of the one `:=` of [n] in the expressions [es], none in a comprehension or a lambda. *)
let walrus_value n (es : A.expr list) =
  let rec find (e : A.expr) =
    match e.desc with
    | A.NamedExpr ({ desc = A.Name m; _ }, v) when m = n -> [ v ]
    | A.Lambda _ | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ -> []
    | _ -> List.concat_map find (children e) in
  if not !any_walrus then None else match List.concat_map find es with v :: _ -> Some v | [] -> None

(* Whether every read of [n] in [es] is in the value of its only `:=` there, not in a
   comprehension (`node := node.next`): each is then evaluated before n is bound again. *)
let reads_before_walrus n (es : A.expr list) =
  let bound = ref 0 and ok = ref true in
  let rec walk repeated in_value (e : A.expr) =
    match e.desc with
    | A.NamedExpr ({ desc = A.Name m; _ }, v) when m = n ->
      incr bound;
      if repeated then ok := false;
      walk repeated true v
    | A.Name m when m = n -> if not in_value then ok := false
    | A.Lambda _ | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ -> List.iter (walk true in_value) (children e)
    | _ -> List.iter (walk repeated in_value) (children e) in
  List.iter (walk false false) es;
  !ok && !bound = 1

(* The reads of names, by their places, that a `:=` evaluated later in the same expressions [es]
   (in the order CPython evaluates them) overtakes: `x + (x := 2)` has the old x as its left
   operand, so what reads x there must take it before the right one runs. A `:=` whose own value
   is still wanted when its name is bound again is one of them. An operand of `and` or `or` and
   the test of a conditional expression are done with when the next part runs; a comprehension
   when it ends (its conditions and elements are expressions of their own: Check.check_stmt). *)
let overtaken (es : A.expr list) : (A.loc * string) list =
  let found = ref [] in
  (* what an expression leaves read but not used yet, and the names it binds *)
  let rec seq parts =
    List.fold_left (fun (reads, bound) (r, b) ->
        List.iter (fun (l, n) -> if List.mem n b then found := (l, n) :: !found) reads;
        (reads @ r, bound @ b)) ([], []) parts
  and apart parts = (List.concat_map fst parts, List.concat_map snd parts)
  and go (e : A.expr) =
    if walrus_in e = [] then (reads [] e, [])
    else
      match e.desc with
      | A.NamedExpr ({ desc = A.Name n; _ }, v) -> let _, b = go v in ([ (e.loc, n) ], b @ [ n ])
      | A.BoolOp (_, xs) -> apart (List.map go xs)
      | A.IfExp (t, a, b) -> let _, bound = go t in apart [ ([], bound); go a; go b ]
      | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ -> ([], walrus_in e)
      | A.Dict (ks, vs) -> seq (List.concat (List.map2 (fun k v -> List.map go (Option.to_list k @ [ v ])) ks vs))
      | _ -> seq (List.map go (children e))
  and reads acc (e : A.expr) =
    match e.desc with
    | A.Name n -> (e.loc, n) :: acc
    | A.Lambda _ | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ -> acc
    | _ -> List.fold_left reads acc (children e) in
  if !any_walrus && List.exists (fun e -> walrus_in e <> []) es then ignore (seq (List.map go es));
  !found

(* The names a body assigns (targets, defs, loop and with variables, `:=` targets) or unbinds
   (`del n`), its blocks included. *)
let assigned_names (body : A.stmt list) =
  let names = Hashtbl.create 16 in
  let rec target (e : A.expr) =
    match e.desc with
    | A.Name n -> Hashtbl.replace names n ()
    | A.Tuple es | A.List es -> List.iter target es
    | A.Starred t -> target t
    | _ -> ()
  in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.Assign (ts, _) -> List.iter target ts
     | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) -> target t
     | A.FunctionDef f -> Hashtbl.replace names f.fname ()
     | A.For (t, _, _, _) -> target t
     | A.Delete ts -> List.iter target ts
     | A.With (items, _) -> List.iter (fun (it : A.withitem) -> Option.iter target it.optional_vars) items
     | A.Match (_, cases) ->
       List.iter (fun (c : A.match_case) -> List.iter (fun n -> Hashtbl.replace names n ()) (pattern_names c.pattern)) cases
     | _ -> ());
    if !any_walrus then List.iter (fun e -> List.iter (fun n -> Hashtbl.replace names n ()) (walrus_in e)) (own_exprs s);
    List.iter (List.iter stmt) (blocks s)
  in
  List.iter stmt body;
  names

(* The names that `del n` unbinds in a body, its blocks included *)
let rec deleted_names (body : A.stmt list) =
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.Delete ts -> List.concat_map target_names ts
      | _ -> List.concat_map deleted_names (blocks s)) body

(* A body without its statements that assign one name, `x = v`, `x: T = v` and `x += v` (their
   values stay): the names left in it are assigned in some other way. *)
let rec without_plain_assignments (body : A.stmt list) : A.stmt list =
  let block = without_plain_assignments in
  List.map (fun (s : A.stmt) ->
      match s.s with
      | A.Assign ([ { desc = A.Name _; _ } ], v) | A.AnnAssign ({ desc = A.Name _; _ }, _, Some v, _)
      | A.AugAssign ({ desc = A.Name _; _ }, _, v) -> { s with s = A.Expr v }
      | A.If (c, a, b) -> { s with s = A.If (c, block a, block b) }
      | A.While (c, a, b) -> { s with s = A.While (c, block a, block b) }
      | A.For (t, it, a, b) -> { s with s = A.For (t, it, block a, block b) }
      | A.With (items, a) -> { s with s = A.With (items, block a) }
      | A.Try (a, hs, b, f) ->
        { s with s = A.Try (block a, List.map (fun (h : A.handler) -> { h with hbody = block h.hbody }) hs, block b, block f) }
      | A.Match (x, cases) -> { s with s = A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = block c.mbody }) cases) }
      | _ -> s) body

(* The names an except clause binds with `as` in a function's own body (a nested def's or
   class's body is a scope of its own, as for assigned_names). *)
let handler_names (body : A.stmt list) =
  let names = Hashtbl.create 4 in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.Try (_, hs, _, _) ->
       List.iter (fun (h : A.handler) -> Option.iter (fun n -> Hashtbl.replace names n ()) h.hname) hs
     | _ -> ());
    List.iter (List.iter stmt) (blocks s)
  in
  List.iter stmt body;
  names

(* The field names a body assigns (self.x = ..., p.y += ...). *)
let rec assigned_fields (body : A.stmt list) =
  let rec target (e : A.expr) =
    match e.desc with A.Attribute (_, f) -> [ f ] | A.Tuple es | A.List es -> List.concat_map target es | A.Starred t -> target t | _ -> [] in
  List.concat_map (fun (s : A.stmt) ->
      let own = match s.s with
        | A.Assign (ts, _) -> List.concat_map target ts
        | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) | A.For (t, _, _, _) -> target t
        | _ -> [] in
      own @ List.concat_map assigned_fields (blocks s)) body

(* How often `:=` binds a name in an expression's own scope: one in a comprehension counts twice. *)
let rec walrus_count name (e : A.expr) =
  let sum = List.fold_left (fun a e -> a + walrus_count name e) 0 in
  if not !any_walrus then 0
  else
    match e.desc with
    | A.NamedExpr ({ desc = A.Name n; _ }, v) -> (if n = name then 1 else 0) + walrus_count name v
    | A.Lambda (a, _) -> sum (a.defaults @ List.filter_map Fun.id a.kw_defaults)
    | A.ListComp _ | A.SetComp _ | A.DictComp _ | A.GeneratorExp _ -> 2 * sum (children e)
    | _ -> sum (children e)

(* How often a name is assigned in a body: a loop counts twice. *)
let assignments (body : A.stmt list) name =
  let rec target (e : A.expr) =
    match e.desc with
    | A.Name n -> if n = name then 1 else 0
    | A.Tuple es | A.List es -> List.fold_left (fun a e -> a + target e) 0 es
    | A.Starred t -> target t
    | _ -> 0 in
  let rec stmt (s : A.stmt) =
    let inner () = List.fold_left (fun a b -> a + block b) 0 (blocks s) in
    let own = List.fold_left (fun a e -> a + walrus_count name e) 0 (own_exprs s) in
    (match s.s with
     | A.While _ -> own   (* its test runs again *)
     | _ -> 0)
    + own +
    match s.s with
    | A.Assign (ts, _) -> List.fold_left (fun a t -> a + target t) 0 ts
    | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) -> target t
    | A.FunctionDef f -> if f.fname = name then 1 else 0
    | A.For (t, _, _, _) -> 2 * (target t + inner ())
    | A.While _ -> 2 * inner ()
    | A.If _ -> inner ()
    | A.With (items, _) ->
      List.fold_left (fun a (it : A.withitem) -> a + match it.optional_vars with Some t -> target t | None -> 0) 0 items + inner ()
    | A.Try (_, hs, _, _) -> inner () + List.length (List.filter (fun (h : A.handler) -> h.hname = Some name) hs)
    | A.Match (_, cases) ->
      inner () + List.length (List.filter (fun (c : A.match_case) -> List.mem name (pattern_names c.pattern)) cases)
    | _ -> 0
  and block b = List.fold_left (fun a s -> a + stmt s) 0 b in
  block body

(* The statements binding a name (a loop counts once, unlike [assignments]): a nested function
   defined once, even in a loop, has one signature. *)
let binding_sites (body : A.stmt list) name =
  let rec target (e : A.expr) =
    match e.desc with
    | A.Name n -> if n = name then 1 else 0
    | A.Tuple es | A.List es -> List.fold_left (fun a e -> a + target e) 0 es
    | A.Starred t -> target t
    | _ -> 0 in
  let rec stmt (s : A.stmt) =
    let inner () = List.fold_left (fun a b -> a + block b) 0 (blocks s) in
    List.fold_left (fun a e -> a + walrus_count name e) 0 (own_exprs s) +
    match s.s with
    | A.Assign (ts, _) -> List.fold_left (fun a t -> a + target t) 0 ts
    | A.AnnAssign (t, _, _, _) | A.AugAssign (t, _, _) -> target t
    | A.FunctionDef f -> if f.fname = name then 1 else 0
    | A.For (t, _, _, _) -> target t + inner ()
    | A.With (items, _) ->
      List.fold_left (fun a (it : A.withitem) -> a + match it.optional_vars with Some t -> target t | None -> 0) 0 items + inner ()
    | A.Try (_, hs, _, _) -> inner () + List.length (List.filter (fun (h : A.handler) -> h.hname = Some name) hs)
    | A.Match (_, cases) ->
      inner () + List.length (List.filter (fun (c : A.match_case) -> List.mem name (pattern_names c.pattern)) cases)
    | _ -> inner ()
  and block b = List.fold_left (fun a s -> a + stmt s) 0 b in
  block body

(* Whether the statements of a function give [n] a hint and never a value *)
let only_declared (f : A.funcdef) n =
  let rec bare (s : A.stmt) = match s.s with
    | A.AnnAssign ({ desc = A.Name x; _ }, _, None, _) when x = n -> 1
    | A.FunctionDef _ | A.ClassDef _ -> 0
    | _ -> List.fold_left (List.fold_left (fun k s -> k + bare s)) 0 (blocks s) in
  let a = f.fargs in
  not (List.exists (fun (x : A.arg) -> x.name = n) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg))
  && binding_sites f.body n = List.fold_left (fun k s -> k + bare s) 0 f.body

(* The `global` statements of a function's body (not of a nested def's), with where each is. *)
let rec global_decls (body : A.stmt list) =
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.Global ns -> List.map (fun n -> (n, s.sloc)) ns
      | _ -> List.concat_map global_decls (blocks s)) body

(* A function body's use or assignment of [n] written before its `global n` at [gloc] (not in a
   nested def, class or lambda): CPython's SyntaxError, with its text. A use comes first, as in
   CPython's symtable (`n += 1` is a use). *)
let global_misuse ?(kind = "global") (body : A.stmt list) n (gloc : A.loc) =
  let before (l : A.loc) = (l.line, l.col) < (gloc.line, gloc.col) in
  let used = ref false and assigned = ref false in
  let rec expr (e : A.expr) =
    match e.desc with
    | A.Name m -> if m = n && before e.loc then used := true
    | A.Lambda (a, _) -> List.iter expr a.defaults
    | _ -> List.iter expr (children e) in
  let rec target (t : A.expr) =
    match t.desc with
    | A.Name m -> if m = n && before t.loc then assigned := true
    | A.Tuple es | A.List es -> List.iter target es
    | A.Starred a -> target a
    | _ -> expr t in
  let bind m (l : A.loc) = if m = n && before l then assigned := true in
  let rec stmt (s : A.stmt) =
    match s.s with
    | A.FunctionDef f -> bind f.fname s.sloc; List.iter expr f.decorators; List.iter expr f.fargs.defaults
    | A.ClassDef c -> bind c.cname s.sloc; List.iter expr c.bases; List.iter expr c.cdecorators
    | A.Assign (ts, v) -> expr v; List.iter target ts
    | A.AugAssign (t, _, v) -> expr t; expr v
    | A.AnnAssign (t, _, v, _) -> Option.iter expr v; target t
    | A.For (t, it, b, o) -> expr it; target t; List.iter stmt b; List.iter stmt o
    | A.With (items, b) ->
      List.iter (fun (it : A.withitem) -> expr it.context_expr; Option.iter target it.optional_vars) items; List.iter stmt b
    | A.Delete ts -> List.iter target ts
    | A.Import aliases ->
      List.iter (fun (a : A.alias) -> bind (Option.value a.asname ~default:(List.hd (String.split_on_char '.' a.aname))) s.sloc) aliases
    | A.ImportFrom (_, aliases, _) -> List.iter (fun (a : A.alias) -> bind (Option.value a.asname ~default:a.aname) s.sloc) aliases
    | A.Try (b, hs, o, f) ->
      List.iter stmt b;
      List.iter (fun (h : A.handler) -> Option.iter expr h.htype; Option.iter (fun m -> bind m h.hloc) h.hname; List.iter stmt h.hbody) hs;
      List.iter stmt o; List.iter stmt f
    | _ ->
      let own = match s.s with
        | A.Expr e -> [ e ]
        | A.Return v -> Option.to_list v
        | A.Raise (x, y) -> Option.to_list x @ Option.to_list y
        | A.If (c, _, _) | A.While (c, _, _) -> [ c ]
        | A.Assert (x, y) -> x :: Option.to_list y
        | A.Match (x, cases) -> x :: List.concat_map (fun (c : A.match_case) -> Option.to_list c.guard) cases
        | _ -> [] in
      List.iter expr own;
      List.iter (List.iter stmt) (blocks s) in
  List.iter stmt body;
  if !used then Some (Printf.sprintf "name '%s' is used prior to %s declaration" n kind)
  else if !assigned then Some (Printf.sprintf "name '%s' is assigned to before %s declaration" n kind)
  else None

(* The names some function of a module (a method, a nested def) declares `global`: the
   module variables a function may rebind. *)
let rec rebound_globals (body : A.stmt list) =
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f -> List.map fst (global_decls f.body) @ rebound_globals f.body
      | A.ClassDef c -> rebound_globals c.cbody
      | _ -> List.concat_map rebound_globals (blocks s)) body

(* The names a nested function's body declares nonlocal (not those of functions inside it). *)
let rec nonlocal_names (body : A.stmt list) =
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.Nonlocal ns -> ns
      | _ -> List.concat_map nonlocal_names (blocks s)) body

(* The names a function binds in its own body, as a scope that a `nonlocal` may refer to: its
   parameters, every name its body assigns and every `except ... as` name, less those it
   declares nonlocal or global. *)
let scope_bindings (f : A.funcdef) =
  let s = Hashtbl.create 8 in
  let add n = Hashtbl.replace s n () in
  List.iter (fun (a : A.arg) -> add a.name) f.fargs.posonlyargs;
  List.iter (fun (a : A.arg) -> add a.name) f.fargs.args;
  Option.iter (fun (a : A.arg) -> add a.name) f.fargs.vararg;
  List.iter (fun (a : A.arg) -> add a.name) f.fargs.kwonlyargs;
  Option.iter (fun (a : A.arg) -> add a.name) f.fargs.kwarg;
  Hashtbl.iter (fun n () -> add n) (assigned_names f.body);
  Hashtbl.iter (fun n () -> add n) (handler_names f.body);
  List.iter (fun n -> Hashtbl.remove s n) (nonlocal_names f.body);
  List.iter (fun (n, _) -> Hashtbl.remove s n) (global_decls f.body);
  s

(* The `nonlocal` names nested functions of [body] declare that belong to [body]'s own function
   scope. A name a function between binds (or declares nonlocal, so that it is the same outer
   binding) belongs to that function; a class body is not such a scope. *)
let nested_nonlocals (body : A.stmt list) =
  let rec walk (bound : (string, unit) Hashtbl.t) (body : A.stmt list) =
    List.concat_map (fun (s : A.stmt) ->
        match s.s with
        | A.FunctionDef f ->
          let here = List.filter (fun n -> not (Hashtbl.mem bound n)) (nonlocal_names f.body) in
          let inner = Hashtbl.copy bound in
          Hashtbl.iter (fun n () -> Hashtbl.replace inner n ()) (scope_bindings f);
          here @ walk inner f.body
        | A.ClassDef c -> walk bound c.cbody
        | _ -> List.concat_map (walk bound) (blocks s)) body in
  walk (Hashtbl.create 8) body

(* -- what definitions refer to (reachability) ------------------------------------- *)

(* The names an expression refers to, into [acc]: names, module.name chains (what an import
   names), and the names in string annotations. A comprehension's targets bind names rather
   than refer to them; a lambda's defaults are not looked at (they are rejected). *)
let rec names_in_expr acc (e : A.expr) =
  let go = names_in_expr acc in
  let gens = List.iter (fun (c : A.comprehension) -> go c.iter; List.iter go c.ifs) in
  match e.desc with
  | A.Name n -> Hashtbl.replace acc n ()
  | A.Constant (A.Str s) -> (
    (* a string may be a forward-referencing annotation; one that does not parse names nothing *)
    match parse_string_annotation e.loc s with
    | x -> go x
    | exception Diag.Error _ -> ())
  | A.Attribute (a, _) ->
    Option.iter (fun d -> Hashtbl.replace acc d ()) (dotted_name e);
    go a
  | A.ListComp (x, cs) | A.SetComp (x, cs) | A.GeneratorExp (x, cs) -> go x; gens cs
  | A.DictComp (k, v, cs) -> go k; go v; gens cs
  | A.Lambda (_, b) -> go b
  | _ -> List.iter go (children e)

(* The names a definition refers to, into [acc]: its annotations, defaults, decorators, bases
   and body. *)
let rec names_in_stmt acc (s : A.stmt) =
  let e = names_in_expr acc and b = List.iter (names_in_stmt acc) in
  let args (a : A.arguments) =
    List.iter (fun (x : A.arg) -> Option.iter e x.annotation) (a.posonlyargs @ a.args @ a.kwonlyargs);
    List.iter e a.defaults
  in
  match s.s with
  | A.FunctionDef f ->
    (* a type parameter's bound is a name the definition refers to: the class it names is
       reached, so it is declared, as any annotation's is (a class used only as a bound of an
       imported module's generic function or class was an unknown type) *)
    List.iter (fun (t : A.type_param) -> Option.iter e t.tbound) f.type_params;
    args f.fargs; Option.iter e f.returns; List.iter e f.decorators; b f.body
  | A.ClassDef c ->
    List.iter (fun (t : A.type_param) -> Option.iter e t.tbound) c.ctype_params;
    List.iter e c.bases; List.iter e c.cdecorators; b c.cbody
  | A.Return v -> Option.iter e v
  | A.Delete ts -> List.iter e ts
  | A.Assign (ts, v) -> List.iter e ts; e v
  | A.AugAssign (t, _, v) -> e t; e v
  | A.AnnAssign (t, a, v, _) -> e t; e a; Option.iter e v
  | A.For (t, it, x, y) -> e t; e it; b x; b y
  | A.While (t, x, y) | A.If (t, x, y) -> e t; b x; b y
  | A.With (items, x) ->
    List.iter (fun (it : A.withitem) -> e it.context_expr; Option.iter e it.optional_vars) items; b x
  | A.Raise (x, y) -> Option.iter e x; Option.iter e y
  | A.Try (x, hs, y, z) ->
    b x; List.iter (fun (h : A.handler) -> Option.iter e h.htype; b h.hbody) hs; b y; b z
  | A.Assert (x, y) -> e x; Option.iter e y
  | A.Expr x -> e x
  | A.Match (x, cases) ->
    e x;
    List.iter (fun (c : A.match_case) -> List.iter e (pattern_exprs c.pattern); Option.iter e c.guard; b c.mbody) cases
  | _ -> ()

(* `m.exit(...)` as a statement: m, which the checker resolves (the module sys, or an alias of
   it, makes it a raise of SystemExit, so the block ends there) *)
let exit_call_module (s : A.stmt) =
  match s.s with
  | A.Expr { desc = A.Call ({ desc = A.Attribute ({ desc = A.Name m; _ }, "exit"); _ }, _, _); _ } -> Some m
  | _ -> None

(* -- names imported for type checking only ------------------------------- *)

(* The names an import statement binds: `import a.b` binds a, `import a.b as c` c, `from m
   import x as y` y (`from m import *` binds names this does not know). *)
let import_names (s : A.stmt) =
  match s.s with
  | A.Import aliases ->
    List.map (fun (a : A.alias) ->
        match a.asname with Some n -> n | None -> List.hd (String.split_on_char '.' a.aname)) aliases
  | A.ImportFrom (_, aliases, _) ->
    List.filter_map (fun (a : A.alias) ->
        if a.aname = "*" then None else Some (Option.value a.asname ~default:a.aname)) aliases
  | _ -> []

(* The names a body binds by an import or a class, its blocks included (not a nested def's or
   class's body): what assigned_names leaves out. *)
let rec import_class_names (body : A.stmt list) =
  List.concat_map (fun (s : A.stmt) ->
      match s.s with
      | A.Import _ | A.ImportFrom _ -> import_names s
      | A.ClassDef c -> [ c.cname ]
      | _ -> List.concat_map import_class_names (blocks s)) body

(* The names a body binds in its own scope that assigned_names leaves out: imports, classes and
   `except ... as` names. *)
let other_bindings (body : A.stmt list) =
  import_class_names body @ Hashtbl.fold (fun n () acc -> n :: acc) (handler_names body) []

(* All the names a function binds in its own body: scope_bindings with those of its imports and classes *)
let own_names (f : A.funcdef) =
  let s = scope_bindings f in
  let others = List.map fst (global_decls f.body) @ nonlocal_names f.body in
  List.iter (fun n -> if not (List.mem n others) then Hashtbl.replace s n ()) (import_class_names f.body);
  s

(* The names that the lambdas and the comprehensions of a module bind, and those of its functions with [functions]:
   where one of them is the module's too, a name is not known by its text alone *)
let inner_names ~functions (body : A.stmt list) =
  let found = Hashtbl.create 32 in
  let add n = Hashtbl.replace found n () in
  let note (e : A.expr) =
    (match e.desc with
     | A.Lambda (a, _) -> List.iter (fun (x : A.arg) -> add x.name) (a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg)
     | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) ->
       List.iter (fun (g : A.comprehension) -> List.iter add (target_names g.target)) gs
     | _ -> ());
    false in
  let rec stmt (s : A.stmt) =
    List.iter (fun e -> ignore (exists_expr note e)) (own_exprs s);
    match s.s with
    | A.FunctionDef f ->
      if functions then Hashtbl.iter (fun n () -> add n) (own_names f);
      List.iter (fun e -> ignore (exists_expr note e)) (f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults);
      List.iter stmt f.body
    | A.ClassDef c -> List.iter (fun e -> ignore (exists_expr note e)) (c.bases @ c.cdecorators); List.iter stmt c.cbody
    | _ -> List.iter (List.iter stmt) (blocks s) in
  List.iter stmt body;
  found

(* The names a module's `if TYPE_CHECKING:` blocks import that nothing else at the module's
   level binds (an assignment, a def or class, another import, a function's `global`): CPython
   never binds them, as it does not run the blocks. *)
let type_only_names (body : A.stmt list) =
  let blocks_of = List.filter_map type_checking_block body in
  let rest = List.filter (fun s -> type_checking_block s = None) body in
  let bound = assigned_names rest in
  (* (an `except ... as` name is deleted when its clause ends: bound inside the clause only,
     which runtime_reads sees) *)
  List.iter (fun n -> Hashtbl.replace bound n ()) (import_class_names rest @ rebound_globals rest);
  let names = Hashtbl.create 8 in
  List.iter (fun block ->
      List.iter (fun (s : A.stmt) ->
          List.iter (fun n -> if not (Hashtbl.mem bound n) then Hashtbl.replace names n ()) (import_names s)) block)
    blocks_of;
  names

(* The reads of [names] in a module [body] that CPython evaluates when they run, with their
   places: every load of the name in an expression, but not in an annotation (3.14 evaluates
   annotations lazily, PEP 649/749; a string annotation is a constant), a type parameter's bound
   (lazy too) or an `if TYPE_CHECKING:` block, nor where a function, a lambda, a comprehension
   or a class body binds the name itself. *)
let runtime_reads (names : (string, unit) Hashtbl.t) (body : A.stmt list) : (string * A.loc) list =
  let found = ref [] in
  let add shadow n loc = if Hashtbl.mem names n && not (Hashtbl.mem shadow n) then found := (n, loc) :: !found in
  let with_names shadow ns =
    let s = Hashtbl.copy shadow in
    List.iter (fun n -> Hashtbl.replace s n ()) ns;
    s in
  let rec ex shadow (e : A.expr) =
    match e.desc with
    | A.Name n -> add shadow n e.loc
    | A.NamedExpr ({ desc = A.Name _; _ }, v) -> ex shadow v
    | A.Lambda (a, b) ->
      List.iter (ex shadow) a.defaults;
      List.iter (Option.iter (ex shadow)) a.kw_defaults;
      let params = List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs)
                   @ List.map (fun (x : A.arg) -> x.name) (Option.to_list a.vararg @ Option.to_list a.kwarg) in
      ex (with_names shadow params) b
    | A.ListComp (x, gs) | A.SetComp (x, gs) | A.GeneratorExp (x, gs) -> comp shadow [ x ] gs
    | A.DictComp (k, v, gs) -> comp shadow [ k; v ] gs
    | _ -> List.iter (ex shadow) (children e)
  and comp shadow xs gs =
    (* the first iterable runs in the enclosing scope; the targets bind the rest's names *)
    (match gs with g :: _ -> ex shadow g.iter | [] -> ());
    let inner = with_names shadow (List.concat_map (fun (g : A.comprehension) -> target_names g.target) gs) in
    List.iteri (fun i (g : A.comprehension) ->
        if i > 0 then ex inner g.iter;
        target inner g.target;
        List.iter (ex inner) g.ifs) gs;
    List.iter (ex inner) xs
  and target shadow (t : A.expr) =
    (* a target binds a name; what it subscripts or whose attribute it sets is read *)
    match t.desc with
    | A.Name _ -> ()
    | A.Tuple ts | A.List ts -> List.iter (target shadow) ts
    | A.Starred t -> target shadow t
    | _ -> ex shadow t in
  let rec st shadow (s : A.stmt) =
    let e = ex shadow and b = List.iter (st shadow) in
    match s.s with
    | _ when type_checking_block s <> None -> ()
    | A.FunctionDef f ->
      List.iter e f.decorators;
      List.iter e f.fargs.defaults;
      List.iter (Option.iter e) f.fargs.kw_defaults;
      let own = Hashtbl.fold (fun n () acc -> n :: acc) (scope_bindings f) [] @ other_bindings f.body in
      List.iter (st (with_names shadow own)) f.body
    | A.ClassDef c ->
      List.iter e c.cdecorators;
      List.iter e c.bases;
      List.iter (fun (k : A.keyword) -> e k.value) c.keywords;
      (* a name the class body binds is its own there (not in its methods: left as its own,
         which only misses reads) *)
      let own = Hashtbl.fold (fun n () acc -> n :: acc) (assigned_names c.cbody) [] @ other_bindings c.cbody in
      List.iter (st (with_names shadow own)) c.cbody
    | A.Return v -> Option.iter e v
    | A.Delete _ -> ()
    | A.Assign (ts, v) -> e v; List.iter (target shadow) ts
    | A.AugAssign (t, _, v) -> target shadow t; e v
    | A.AnnAssign (t, _, v, _) -> Option.iter e v; target shadow t
    | A.For (t, it, x, y) -> e it; target shadow t; b x; b y
    | A.While (t, x, y) | A.If (t, x, y) -> e t; b x; b y
    | A.With (items, x) ->
      List.iter (fun (it : A.withitem) -> e it.context_expr; Option.iter (target shadow) it.optional_vars) items; b x
    | A.Raise (x, y) -> Option.iter e x; Option.iter e y
    | A.Try (x, hs, y, z) ->
      b x;
      List.iter (fun (h : A.handler) ->
          Option.iter e h.htype;
          List.iter (st (with_names shadow (Option.to_list h.hname))) h.hbody) hs;
      b y; b z
    | A.Assert (x, y) -> e x; Option.iter e y
    | A.Expr x -> e x
    | A.Match (x, cases) ->
      e x;
      List.iter (fun (c : A.match_case) ->
          let inner = with_names shadow (pattern_names c.pattern) in
          List.iter e (pattern_exprs c.pattern); Option.iter (ex inner) c.guard; List.iter (st inner) c.mbody) cases
    | A.Import _ | A.ImportFrom _ | A.Global _ | A.Nonlocal _ | A.Pass | A.Break | A.Continue -> () in
  List.iter (st (Hashtbl.create 1)) body;
  List.rev !found
