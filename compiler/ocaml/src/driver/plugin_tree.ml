(* SPDX-License-Identifier: MIT *)
(* A module as the checks of a project's own are given it (docs/design/plugins.md): the syntax tree of its source with the
   types that were found (Semantic.Types_at), as JSON. cpython-compat/snakehead/plugin.py reads it, and says what each node
   means; a change of what is written here is one of that file, and of [version].

   The nodes are one list, a node after those that it holds, which it names by their numbers: neither side goes as deep as
   the program's expressions are nested. *)

open Syntax.Ast
module T = Semantic.Types_at

type json = Yojson.Safe.t

let version = 1

let hex s = String.concat "" (List.map (fun c -> Printf.sprintf "%02x" (Char.code c)) (List.of_seq (String.to_seq s)))
let str s : json = if String.is_valid_utf_8 s then `String s else `Assoc [ ("hex", `String (hex s)) ]
let text s : json = `String s
let maybe f = function Some x -> f x | None -> `Null

let binop = function
  | Add -> "+" | Sub -> "-" | Mult -> "*" | MatMult -> "@" | Div -> "/" | Mod -> "%" | Pow -> "**" | LShift -> "<<" | RShift -> ">>"
  | BitOr -> "|" | BitXor -> "^" | BitAnd -> "&" | FloorDiv -> "//"
let unaryop = function Invert -> "~" | Not -> "not" | UAdd -> "+" | USub -> "-"
let cmpop = function
  | Eq -> "==" | NotEq -> "!=" | Lt -> "<" | LtE -> "<=" | Gt -> ">" | GtE -> ">=" | Is -> "is" | IsNot -> "is not" | In -> "in" | NotIn -> "not in"

(* What is known of a file's places, the copies of a function taken together *)
type known = {
  types : (loc, string list) Hashtbl.t;  (** the types of an expression, the first copy's first *)
  callees : (loc, string list) Hashtbl.t;
  functions : (int * int, (string * string) list * string) Hashtbl.t;  (** the parameters' types and the result's, by the def's place *)
}

let type_name (t : Hir.ty) = if Semantic.Implicit.mentions_placeholder t then None else Some (Syntax.Diag.show_names (Hir.ty_name t))

let add_once table k x =
  let had = Option.value (Hashtbl.find_opt table k) ~default:[] in
  if not (List.mem x had) then Hashtbl.replace table k (had @ [ x ])

let known (p : Hir.program) file =
  let k = { types = Hashtbl.create 256; callees = Hashtbl.create 64; functions = Hashtbl.create 64 } in
  (* (in the order of the places, a function's copies after it: a table has none) *)
  let each table f =
    List.iter (fun (l, x) -> f (written l) x)
      (List.sort (fun ((a : loc), _) ((b : loc), _) -> compare a b) (Hashtbl.fold (fun (d, l) x acc -> if d = file then (l, x) :: acc else acc) table [])) in
  each T.types (fun l t -> Option.iter (add_once k.types l) (type_name t));
  each T.callees (add_once k.callees);
  let signature m (l : loc) (s : Hir.signature) =
    if Hashtbl.find_opt Hir.mod_files m = Some file then begin
      let l = written l in
      let types = (List.filter_map (fun (x : Hir.param) -> Option.map (fun t -> (x.pname, t)) (type_name x.pty)) s.params, Option.value (type_name s.ret) ~default:"") in
      let join (ps, r) (qs, s) =
        let both a b = if a = b || b = "" then a else if a = "" then b else if List.mem b (String.split_on_char '|' a |> List.map String.trim) then a else a ^ " | " ^ b in
        (List.map (fun (n, t) -> (n, match List.assoc_opt n qs with Some u -> both t u | None -> t)) ps
         @ List.filter (fun (n, _) -> not (List.mem_assoc n ps)) qs, both r s) in
      Hashtbl.replace k.functions (l.line, l.col) (match Hashtbl.find_opt k.functions (l.line, l.col) with Some had -> join had types | None -> types)
    end in
  List.iter (fun (f : Hir.func) -> signature f.fmod f.floc_ f.fsig) (Hir.program_funcs p);
  List.iter (fun (m : Hir.meth) -> signature m.mcls.cmod m.mloc m.msig) (Hir.program_meths p);
  k

(* What the names that a scope binds stand for, where that is what an import alone gives them: `import a.b as c`,
   `from a import b`. None: anything else, or one of several things *)
let scope ?(parameters = []) (body : stmt list) =
  let names : (string, string option) Hashtbl.t = Hashtbl.create 16 in
  let bind n what = Hashtbl.replace names n (match Hashtbl.find_opt names n with Some had when had <> what -> None | _ -> what) in
  let rec imports (b : stmt list) =
    List.iter (fun (s : stmt) ->
        match s.s with
        | Import als ->
          List.iter (fun (a : alias) ->
              match a.asname with
              | Some n -> bind n (Some a.aname)
              | None -> let first = List.hd (String.split_on_char '.' a.aname) in bind first (Some first)) als
        | ImportFrom (Some m, als, 0) -> List.iter (fun (a : alias) -> bind (Option.value a.asname ~default:a.aname) (Some (m ^ "." ^ a.aname))) als
        | ImportFrom (_, als, _) -> List.iter (fun (a : alias) -> bind (Option.value a.asname ~default:a.aname) None) als
        | ClassDef c -> bind c.cname None
        | FunctionDef _ -> ()
        | _ -> List.iter imports (Syntax.Ast_walk.blocks s)) b in
  imports body;
  let module W = Syntax.Ast_walk in
  let outer = List.map fst (W.global_decls body) @ W.nonlocal_names body in
  let bound table = Hashtbl.fold (fun n () acc -> n :: acc) table [] in
  List.iter (fun n -> if not (List.mem n outer) then bind n None) (parameters @ bound (W.assigned_names body) @ bound (W.handler_names body));
  names

let parameter_names (a : arguments) =
  List.map (fun (x : arg) -> x.name) (a.posonlyargs @ a.args @ Option.to_list a.vararg @ a.kwonlyargs @ Option.to_list a.kwarg)

(* The built-in types whose methods have a name: a value's type, without its items' *)
let method_owner t =
  let t = match String.index_opt t '[' with Some i -> String.sub t 0 i | None -> t in
  if List.mem t [ "str"; "bytes"; "bytearray"; "list"; "dict"; "set"; "frozenset"; "tuple"; "int"; "float"; "bool" ] then Some t else None

(* [own]: the Python names of the program's own modules, whose definitions are known by where they stand *)
let module_ (p : Hir.program) ~own ~file ~name ~off (m : Hir.module_) : json =
  let k = known p file in
  let tree = Syntax.Parse.module_ m.source in
  (* the scopes around what is written, the innermost first (not a class's: a name of its body is looked for around it) *)
  let scopes = ref [ scope tree.body ] in
  let inside table f = let was = !scopes in scopes := table :: was; let x = f () in scopes := was; x in
  (* the class whose body it is directly in *)
  let of_class = ref None in
  let nodes = ref [] and count = ref 0 in
  (* (what has no place of its own, a part of an f-string, has that of what it is in) *)
  let here = ref no_loc in
  let node (l : loc) kind fields : json =
    let l = if l = no_loc then !here else l in
    nodes := `Assoc (("k", `String kind) :: ("at", `List [ `Int l.line; `Int l.col; `Int l.end_line; `Int l.end_col ]) :: fields) :: !nodes;
    incr count;
    `Int (!count - 1) in
  let within (l : loc) f =
    let was = !here in
    if l <> no_loc then here := l;
    let x = f () in
    here := was; x in
  let list f xs : json = `List (List.map f xs) in
  let type_at l = match Hashtbl.find_opt k.types l with Some (_ :: _ as ts) -> Some (String.concat " | " ts) | _ -> None in
  let constant_type = function
    | Int _ -> Some "int" | Float _ -> Some "float" | Str _ -> Some "str" | Bytes _ -> Some "bytes" | Bool _ -> Some "bool" | None_ -> Some "None"
    | Imag _ -> Some "complex" | Ellipsis -> None in
  (* (a condition is checked as one, its parts by themselves, and a constant's type is no question) *)
  let rec type_of (e : expr) =
    match type_at e.loc, e.desc with
    (* (its own, whatever it is made into, or compared with in a pattern) *)
    | _, Constant c -> constant_type c
    | _, JoinedStr _ -> Some "str"
    | Some t, _ -> Some t
    | None, (Compare _ | UnaryOp (Not, _)) -> if List.for_all (fun x -> type_of x <> None) (Syntax.Ast_walk.children e) then Some "bool" else None
    | None, BoolOp (_, x :: xs) -> let t = type_of x in if List.for_all (fun y -> type_of y = t) xs then t else None
    | _ -> None in
  let rec dotted (e : expr) = match e.desc with
    | Name n -> Option.join (List.find_map (fun t -> Hashtbl.find_opt t n) !scopes)
    | Attribute (v, a) -> Option.map (fun v -> v ^ "." ^ a) (dotted v)
    | _ -> None in
  let callee (e : expr) (f : expr) =
    let found = match Hashtbl.find_opt k.callees e.loc with Some [ n ] -> Some n | _ -> None in
    let of_program = match found with
      | Some n -> List.exists (fun m -> String.starts_with ~prefix:(m ^ ".") n) own
      | None -> false in
    let private_ n = List.exists (fun part -> part <> "__main__" && String.starts_with ~prefix:"_" part && not (String.ends_with ~suffix:"__" part)) (String.split_on_char '.' n) || String.contains n '$' in
    if of_program then (if private_ (Option.get found) && String.contains (Option.get found) '$' then None else found)
    else
      match dotted f, f.desc with
      | Some n, _ -> Some n
      (* (what nothing binds is a built-in, as the program passed; `from m import *` binds more than it says) *)
      | None, Name n when not (List.exists (fun t -> Hashtbl.mem t n || Hashtbl.mem t "*") !scopes) -> Some n
      | None, Attribute (v, a) when Option.is_some (Option.bind (type_at v.loc) method_owner) -> Some (Option.get (Option.bind (type_at v.loc) method_owner) ^ "." ^ a)
      (* (a name that only stdlib/ has is none of CPython's) *)
      | None, _ -> Option.bind found (fun n -> if private_ n then None else Some n) in
  let named (gs : comprehension list) =
    let table = Hashtbl.create 4 in
    List.iter (fun (g : comprehension) -> List.iter (fun n -> Hashtbl.replace table n None) (Syntax.Ast_walk.target_names g.target)) gs;
    table in
  let rec expr (e : expr) : json =
    within e.loc @@ fun () ->
    let made kind fields = node e.loc kind (fields @ [ ("type", maybe text (type_of e)) ]) in
    (* (the parts first: a node comes after what it holds) *)
    match e.desc with
    | BoolOp (op, xs) -> let xs = list expr xs in made "BoolOp" [ ("op", text (match op with And -> "and" | Or -> "or")); ("values", xs) ]
    | NamedExpr (t, v) -> let t = expr t in let v = expr v in made "NamedExpr" [ ("target", t); ("value", v) ]
    | BinOp (a, op, b) -> let a = expr a in let b = expr b in made "BinOp" [ ("left", a); ("op", text (binop op)); ("right", b) ]
    | UnaryOp (op, x) -> let x = expr x in made "UnaryOp" [ ("op", text (unaryop op)); ("operand", x) ]
    | Lambda (a, b) -> let names = scope ~parameters:(parameter_names a) [] in let a = parameters None a in let b = inside names (fun () -> expr b) in made "Lambda" [ ("parameters", a); ("body", b) ]
    | IfExp (c, a, b) -> let c = expr c in let a = expr a in let b = expr b in made "IfExp" [ ("test", c); ("body", a); ("orelse", b) ]
    | Dict (ks, vs) -> let ks = list (maybe expr) ks in let vs = list expr vs in made "Dict" [ ("keys", ks); ("values", vs) ]
    | Set xs -> let xs = list expr xs in made "Set" [ ("elts", xs) ]
    | List xs -> let xs = list expr xs in made "List" [ ("elts", xs) ]
    | Tuple xs -> let xs = list expr xs in made "Tuple" [ ("elts", xs) ]
    | ListComp (x, gs) -> comprehension made "ListComp" x gs
    | SetComp (x, gs) -> comprehension made "SetComp" x gs
    | GeneratorExp (x, gs) -> comprehension made "GeneratorExp" x gs
    | DictComp (key, v, gs) ->
      let key, v = inside (named gs) (fun () -> let key = expr key in (key, expr v)) in let gs = generators gs in made "DictComp" [ ("key", key); ("value", v); ("generators", gs) ]
    | Yield x -> let x = maybe expr x in made "Yield" [ ("value", x) ]
    | YieldFrom x -> let x = expr x in made "YieldFrom" [ ("value", x) ]
    | Await x -> let x = expr x in made "Await" [ ("value", x) ]
    | Compare (a, [ op ], [ b ]) -> let a = expr a in let b = expr b in made "Compare" [ ("left", a); ("op", text (cmpop op)); ("right", b) ]
    | Compare (a, ops, xs) -> let xs = list expr (a :: xs) in made "Chain" [ ("operands", xs); ("ops", list (fun o -> text (cmpop o)) ops) ]
    | Call (f, xs, kws) ->
      let c = callee e f in
      let f = expr f in let xs = list expr xs in let kws = list keyword kws in
      made "Call" [ ("func", f); ("args", xs); ("keywords", kws); ("callee", maybe text c) ]
    | JoinedStr xs -> let xs = list expr xs in made "JoinedStr" [ ("values", xs) ]
    | FormattedValue (x, c, spec) ->
      let x = expr x in let spec = maybe expr spec in
      made "FormattedValue" [ ("value", x); ("conversion", text (if c > 0 then String.make 1 (Char.chr c) else "")); ("format_spec", spec) ]
    | Constant c -> constant made c
    | Attribute (v, a) -> let v = expr v in made "Attribute" [ ("value", v); ("attr", text a) ]
    | Subscript (v, i) -> let v = expr v in let i = expr i in made "Subscript" [ ("value", v); ("slice", i) ]
    | Slice (a, b, c) -> let a = maybe expr a in let b = maybe expr b in let c = maybe expr c in made "Slice" [ ("lower", a); ("upper", b); ("step", c) ]
    | Starred x -> let x = expr x in made "Starred" [ ("value", x) ]
    | Name n -> made "Name" [ ("id", text n) ]
  and constant made c =
    let (kind, value) : string * json = match c with
      | Int s -> ("int", text s)
      | Float (f, _) -> ("float", text (Printf.sprintf "%.17g" f))
      | Imag f -> ("complex", text (Printf.sprintf "%.17g" f))
      | Str s -> ("str", str s)
      | Bytes s -> ("bytes", text (hex s))
      | Bool b -> ("bool", `Bool b)
      | None_ -> ("None", `Null)
      | Ellipsis -> ("...", `Null) in
    made "Constant" [ ("kind", text kind); ("value", value) ]
  and comprehension made kind x gs = let x = inside (named gs) (fun () -> expr x) in let gs = generators gs in made kind [ ("elt", x); ("generators", gs) ]
  and generators gs = inside (named gs) (fun () -> list generator gs)
  and generator (g : comprehension) =
    let t = expr g.target in let i = expr g.iter in let ifs = list expr g.ifs in
    let last = match List.rev g.ifs with x :: _ -> x.loc | [] -> g.iter.loc in
    node (span g.target.loc last) "Comprehension" [ ("target", t); ("iter", i); ("ifs", ifs) ]
  and keyword (w : keyword) = let v = expr w.value in node w.kloc "Keyword" [ ("arg", maybe text w.arg); ("value", v) ]
  and parameters types (a : arguments) : json =
    let one kind (x : arg) default =
      let h = maybe expr x.annotation in
      let d = maybe expr default in
      node x.aloc "Parameter" [ ("name", text x.name); ("kind", text kind); ("annotation", h); ("default", d);
                                ("type", maybe text (Option.bind types (List.assoc_opt x.name))) ] in
    let positional = List.map (fun x -> ("positional", x)) a.posonlyargs @ List.map (fun x -> ("any", x)) a.args in
    let without = List.length positional - List.length a.defaults in
    let first = List.mapi (fun i (kind, x) -> one kind x (if i < without then None else List.nth_opt a.defaults (i - without))) positional in
    let rest = List.map (fun x -> one "*" x None) (Option.to_list a.vararg) in
    let named = List.map2 (one "keyword") a.kwonlyargs a.kw_defaults in
    let last = List.map (fun x -> one "**" x None) (Option.to_list a.kwarg) in
    `List (first @ rest @ named @ last) in
  let in_class c f = let was = !of_class in of_class := c; let x = f () in of_class := was; x in
  let rec stmt (s : stmt) : json =
    within s.sloc @@ fun () ->
    let made kind fields = node s.sloc kind fields in
    match s.s with
    | FunctionDef f ->
      let types, ret = match Hashtbl.find_opt k.functions (s.sloc.line, s.sloc.col) with Some (ps, r) -> (Some ps, if r = "" then None else Some r) | None -> (None, None) in
      (* (what a method's self is, its class says) *)
      let types = match types, !of_class, f.fargs.posonlyargs @ f.fargs.args with
        | Some ps, Some c, first :: _ when f.decorators = [] && not (List.mem_assoc first.name ps) -> Some ((first.name, c) :: ps)
        | _ -> types in
      let decorators = list expr f.decorators in let ps = parameters types f.fargs in let returns = maybe expr f.returns in
      let body = in_class None (fun () -> inside (scope ~parameters:(parameter_names f.fargs) f.body) (fun () -> list stmt f.body)) in
      made "FunctionDef" [ ("decorators", decorators); ("name", text f.fname); ("parameters", ps); ("returns", returns); ("returns_type", maybe text ret);
                           ("body", body); ("is_async", `Bool f.is_async) ]
    | ClassDef c ->
      let decorators = list expr c.cdecorators in let bases = list expr c.bases in let kws = list keyword c.keywords in let body = in_class (Some c.cname) (fun () -> list stmt c.cbody) in
      made "ClassDef" [ ("decorators", decorators); ("name", text c.cname); ("bases", bases); ("keywords", kws); ("body", body) ]
    | Return x -> let x = maybe expr x in made "Return" [ ("value", x) ]
    | Delete xs -> let xs = list expr xs in made "Delete" [ ("targets", xs) ]
    | Assign (ts, v) -> let ts = list expr ts in let v = expr v in made "Assign" [ ("targets", ts); ("value", v) ]
    | AugAssign (t, op, v) -> let t = expr t in let v = expr v in made "AugAssign" [ ("target", t); ("op", text (binop op)); ("value", v) ]
    | AnnAssign (t, h, Some v, _) when h.loc = type_statement -> let t = expr t in let v = expr v in made "TypeAlias" [ ("name", t); ("value", v) ]
    | AnnAssign (t, h, v, _) -> let t = expr t in let h = expr h in let v = maybe expr v in made "AnnAssign" [ ("target", t); ("annotation", h); ("value", v) ]
    | For (t, i, b, o) -> let t = expr t in let i = expr i in let b = list stmt b in let o = list stmt o in made "For" [ ("target", t); ("iter", i); ("body", b); ("orelse", o) ]
    | While (c, b, o) -> let c = expr c in let b = list stmt b in let o = list stmt o in made "While" [ ("test", c); ("body", b); ("orelse", o) ]
    | If (c, b, o) -> let c = expr c in let b = list stmt b in let o = list stmt o in made "If" [ ("test", c); ("body", b); ("orelse", o) ]
    | With (items, b) ->
      let item (w : withitem) =
        let c = expr w.context_expr in let v = maybe expr w.optional_vars in
        node (match w.optional_vars with Some v -> span w.context_expr.loc v.loc | None -> w.context_expr.loc) "WithItem" [ ("context_expr", c); ("optional_vars", v) ] in
      let items = list item items in let b = list stmt b in made "With" [ ("items", items); ("body", b) ]
    | Raise (x, c) -> let x = maybe expr x in let c = maybe expr c in made "Raise" [ ("exc", x); ("cause", c) ]
    | Try (b, hs, o, f) ->
      let handler (h : handler) = let t = maybe expr h.htype in let b = list stmt h.hbody in node h.hloc "ExceptHandler" [ ("exception", t); ("name", maybe text h.hname); ("body", b) ] in
      let b = list stmt b in let hs = list handler hs in let o = list stmt o in let f = list stmt f in
      made "Try" [ ("body", b); ("handlers", hs); ("orelse", o); ("finalbody", f) ]
    | Assert (c, m) -> let c = expr c in let m = maybe expr m in made "Assert" [ ("test", c); ("msg", m) ]
    | Import als -> let als = list alias als in made "Import" [ ("names", als) ]
    | ImportFrom (m, als, level) -> let als = list alias als in made "ImportFrom" [ ("module", maybe text m); ("names", als); ("level", `Int level) ]
    | Global ns -> made "Global" [ ("names", list text ns) ]
    | Nonlocal ns -> made "Nonlocal" [ ("names", list text ns) ]
    | Expr x -> let x = expr x in made "ExprStatement" [ ("value", x) ]
    | Pass -> made "Pass" []
    | Break -> made "Break" []
    | Continue -> made "Continue" []
    | Match (x, cases) ->
      let case (c : match_case) =
        let p = pattern c.pattern in let g = maybe expr c.guard in let b = list stmt c.mbody in
        let last = match List.rev c.mbody with s :: _ -> s.sloc | [] -> c.pattern.ploc in
        node (span c.pattern.ploc last) "MatchCase" [ ("pattern", p); ("guard", g); ("body", b) ] in
      let x = expr x in let cases = list case cases in made "Match" [ ("subject", x); ("cases", cases) ]
  and alias (a : alias) = node a.alias_loc "Alias" [ ("name", text a.aname); ("asname", maybe text a.asname) ]
  and pattern (p : pattern) : json =
    within p.ploc @@ fun () ->
    let made kind fields = node p.ploc kind fields in
    match p.p with
    | MatchValue v -> let v = expr v in made "MatchValue" [ ("value", v) ]
    | MatchSingleton c -> let v = constant (fun kind fields -> node p.ploc kind (fields @ [ ("type", maybe text (constant_type c)) ])) c in made "MatchValue" [ ("value", v) ]
    | MatchSequence ps -> let ps = list pattern ps in made "MatchSequence" [ ("patterns", ps) ]
    | MatchMapping (ks, ps, rest) -> let ks = list expr ks in let ps = list pattern ps in made "MatchMapping" [ ("keys", ks); ("patterns", ps); ("rest", maybe text rest) ]
    | MatchClass (c, ps, attrs, named) ->
      let c = expr c in let ps = list pattern ps in let named = list pattern named in
      made "MatchClass" [ ("cls", c); ("patterns", ps); ("kwd_attrs", list text attrs); ("kwd_patterns", named) ]
    | MatchStar n -> made "MatchStar" [ ("name", maybe text n) ]
    | MatchAs (q, n) -> let q = maybe pattern q in made "MatchAs" [ ("pattern", q); ("name", maybe text n) ]
    | MatchOr ps -> let ps = list pattern ps in made "MatchOr" [ ("patterns", ps) ] in
  let body = list stmt tree.body in
  `Assoc [ ("name", text name); ("path", text file); ("source", str m.source); ("off", list text off); ("nodes", `List (List.rev !nodes)); ("body", body) ]
