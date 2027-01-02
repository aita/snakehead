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
module C = Syntax.Ctxmgr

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
   stored at; or why it does not. Each with the field's name, which may be another than the parameter's (`self._x = x`) *)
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
          | A.Attribute ({ desc = A.Name (o, _); _ }, x), A.Name (p, _) when o = self.name && not (String.starts_with ~prefix:"__" x) -> Some (p, (x, s.sloc))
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
      if List.mem None stores then Error "its __init__ does more than copy its parameters into fields"
      else begin
        let stores = List.filter_map Fun.id stores in
        let names = List.map (fun (p : A.arg) -> p.name) params in
        let fields = List.map (fun (_, (x, _)) -> x) stores in
        if List.sort compare (List.map fst stores) <> List.sort compare names || List.length (List.sort_uniq compare fields) < List.length fields then Error "its __init__ does not store each parameter once"
        else if List.exists (fun (p : A.arg) -> p.annotation = None) params then Error "a parameter of its __init__ has no type"
        else begin
          let constant (d : A.expr) = match d.desc with
            | A.Constant (A.Int _ | A.Float _ | A.Bool _) | A.UnaryOp (A.USub, { desc = A.Constant (A.Int _ | A.Float _); _ }) -> true
            | _ -> false in
          if not (List.for_all constant a.defaults) then Error "a default of its __init__ is no number"
          else begin
            let n = List.length params and k = List.length a.defaults in
            Ok (List.mapi (fun i (p : A.arg) ->
                let field, at = List.assoc p.name stores in
                (field, Option.get p.annotation, (if i >= n - k then Some (List.nth a.defaults (i - (n - k))) else None), at)) params)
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

let shape ?(based = false) (c : A.classdef) =
  if (c.bases <> [] && not based) || c.keywords <> [] then Error ("it has a base", None)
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

(* -- a base of methods alone, and generic code of it -------------------------------------------- *)

(* `class V(Ordered)`, where Ordered has methods alone and V overrides each: nothing of a V is its base's, so V is held by value too,
   as a class without a base, as long as no object of it is used as an Ordered. Two places of a program name the base where V may
   come all the same, and are written for V:

   - a parameter of a method that overrides the base's (`other: Ordered`) is a V, and `isinstance(other, V)` of it is true;
   - generic code whose type parameter has the bound (`class Tree[K: Ordered, T]`, `def least[K: Ordered](...)`) has a copy for V, in which
     that parameter is V. The copy's name is the written one with a number (Made.written_name), and a call or an annotation of
     the arguments V names it.

   The second check finds what is left: a V where an Ordered is asked for is its error, and the program is then checked without these. *)

(* A generic class or function of the program: its module, its name, its place *)
type template = string * string * A.loc

(* What is given for the parameters that are fixed in a copy: a class's name, by the parameter *)
type fixed = (string * string) list

(* A type argument at a bounded parameter: a class held by value, a type parameter of the code around it, or anything else *)
type given = Its of string | Outer of string | Other

type plan = {
  names : (string * string) list;  (** the classes held by value: module and name *)
  based : ((string * string) * string) list;  (** those of them with a base, and its name *)
  copies : ((template * fixed) * int) list;  (** the copies, each with its number *)
  params : (template * string list) list;  (** the type parameters of each template that a copy may fix *)
  sites : (string * A.loc, template * (string * given) list) Hashtbl.t;  (** the calls that make or call one: the arguments at those parameters *)
}
let nothing = { names = []; based = []; copies = []; params = []; sites = Hashtbl.create 1 }

(* What the program is being checked with. Lifetime: one load (Front) *)
let current = ref nothing

let first_number = 9001
let copy_name (n : string) k = Printf.sprintf "%s$%d" n (first_number + k)

(* The definitions that a module has more of with it *)
let added cname = List.filter_map (fun (((m, n, _), _), k) -> if m = cname then Some (copy_name n k) else None) !current.copies

(* A name as an annotation writes it, quoted or not *)
let rec written_type (e : A.hint) = match e.desc with
  | S.Name n -> Some n
  | S.Constant (S.Str t) -> (match SW.parse_string_annotation e.loc t with
      | { desc = S.Constant (S.Str _); _ } -> None
      | e -> written_type e
      | exception Syntax.Diag.Error _ -> None)
  | _ -> None

let all_params (f : A.funcdef) = f.fargs.posonlyargs @ f.fargs.args @ f.fargs.kwonlyargs

(* The parameters of a method of [c] that are written as the class's base *)
let of_base base (f : A.funcdef) =
  List.filter_map (fun (a : A.arg) -> if Option.bind a.annotation written_type = Some base then Some a.name else None) (all_params f)

let is_test (e : A.expr) = match e.desc with
  | A.Call ({ desc = A.Name ("isinstance", _); _ }, [ { desc = A.Name (x, _); _ }; { desc = A.Name (c, _); _ } ], []) -> Some (x, c)
  | _ -> None

(* The methods of a class with the base [base], for the class itself *)
let for_itself (c : A.classdef) base =
  let meth (s : A.stmt) = match s.s with
    | A.FunctionDef f ->
      let its = of_base base f in
      let arg (a : A.arg) = if List.mem a.name its then { a with annotation = Some (S.mk (S.Name c.cname) a.aloc) } else a in
      let a = f.fargs in
      let test (e : A.expr) = match is_test e with
        | Some (x, k) when List.mem x its && k = c.cname -> { e with desc = A.Constant (A.Bool true) }
        | _ -> e in
      { s with s = A.FunctionDef { f with fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; kwonlyargs = List.map arg a.kwonlyargs };
                                          body = List.map (W.map_stmt test) f.body } }
    | _ -> s in
  { c with bases = []; cbody = List.map meth c.cbody }

(* The class as the frozen dataclass: its fields where __init__ stores them, its other methods as they are *)
let rewritten (s : A.stmt) (c : A.classdef) fields =
  let flag name = { A.arg = Some name; value = A.mk (A.Constant (A.Bool false)) s.sloc; kloc = s.sloc } in
  let decorator = A.mk (A.Call (A.mk (A.Name ("dataclass", A.Made)) s.sloc, [],
                                { (flag "frozen") with value = A.mk (A.Constant (A.Bool true)) s.sloc } :: List.map flag [ "eq"; "repr"; "match_args" ])) s.sloc in
  let field (n, ann, default, l) = { A.s = A.AnnAssign (A.mk (A.Name (n, A.Made)) l, ann, default, true); sloc = l } in
  let doc, rest = List.partition is_docstring c.cbody in
  let methods = List.filter (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> f.fname <> "__init__" | _ -> false) rest in
  { s with s = A.ClassDef { c with cdecorators = [ decorator ]; cbody = doc @ List.map field fields @ methods } }

(* Every annotation in [s] by [ann], and every expression by [expr] *)
let rec map_types ann expr (s : A.stmt) : A.stmt =
  let arg (a : A.arg) = { a with annotation = Option.map ann a.annotation } in
  let rec go (s : A.stmt) =
    let b = List.map go in
    match s.s with
    | A.FunctionDef f ->
      let a = f.fargs in
      { s with s = A.FunctionDef { f with body = b f.body; returns = Option.map ann f.returns;
                                          fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                                                           kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } } }
    | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = b c.cbody } }
    | A.AnnAssign (t, a, v, simple) -> { s with s = A.AnnAssign (t, ann a, v, simple) }
    | _ -> W.map_blocks b s in
  go (W.map_stmt expr s)

let resolve (fixed : fixed) = function Its c -> Some c | Outer p -> List.assoc_opt p fixed | Other -> None

let rewrite (plan : plan) (u : unit_) : A.module_ =
  let mine = List.filter (fun (((m, _, _), _), _) -> m = u.cname) plan.copies in
  (* a statement of the module, in code whose type parameters are [fixed] *)
  let within (fixed : fixed) (s : A.stmt) =
    if mine = [] then s
    else begin
      let number t f = List.assoc_opt (t, f) mine in
      let template n = List.find_opt (fun (((_, k, _) as t : template), _) -> k = n && List.exists (fun ((c, _), _) -> c = t) mine) plan.params in
      let call (e : A.expr) = match e.desc with
        | A.Call (({ desc = A.Name (n, _); _ } as g), args, kws) -> (
          match Hashtbl.find_opt plan.sites (u.cname, A.written e.loc) with
          | Some (((_, k, _) as t), given) when k = n -> (
            let f = List.filter_map (fun (p, a) -> Option.map (fun c -> (p, c)) (resolve fixed a)) given in
            match number t f with
            | Some i -> { e with desc = A.Call ({ g with desc = A.Name (copy_name n i, A.Made) }, args, kws) }
            | None -> e)
          | _ -> e)
        | _ -> e in
      let defs = Hashtbl.create 4 in
      List.iter (fun (s : A.stmt) -> match s.s with A.ClassDef c when c.ctype_params <> [] -> Hashtbl.replace defs (c.cname, s.sloc) c.ctype_params | _ -> ()) u.ast.body;
      let rec part (e : A.hint) = match e.desc with
        | S.Name n -> (match List.assoc_opt n fixed with Some c -> { e with desc = S.Name c } | None -> e)
        | S.Constant (S.Str t) -> (
          match SW.parse_string_annotation e.loc t with
          | p ->
            let changed = ref false in
            let q = C.map_expr (fun x -> let y = part x in if y != x then changed := true; y) p in
            if !changed then { q with loc = e.loc } else e
          | exception Syntax.Diag.Error _ -> e)
        | S.Subscript (({ desc = S.Name n; _ } as g), args) -> (
          match template n with
          | Some (((_, _, l) as t), can) when Hashtbl.mem defs (n, l) ->
            let ps = Hashtbl.find defs (n, l) in
            let xs = match args.desc with S.Tuple xs -> xs | _ -> [ args ] in
            if List.length xs <> List.length ps then e
            else begin
              let its (p : A.type_param) x =
                if not (List.mem p.tname can) then None
                else match written_type x with Some c when List.mem_assoc (u.cname, c) plan.based -> Some (p.tname, c) | _ -> None in
              let given = List.map2 (fun p x -> (its p x, x)) ps xs in
              let f = List.filter_map fst given in
              match if f = [] then None else number t f with
              | None -> e
              | Some i ->
                let g = { g with desc = S.Name (copy_name n i) } in
                match List.filter_map (fun (f, x) -> if f = None then Some x else None) given with
                | [] -> { g with loc = e.loc }
                | [ x ] -> { e with desc = S.Subscript (g, x) }
                | xs -> { e with desc = S.Subscript (g, { args with desc = S.Tuple xs }) }
            end
          | _ -> e)
        | _ -> e in
      map_types (C.map_expr part) (fun e -> match e.desc with A.Subscript ({ desc = A.Name (n, _); _ }, _) when template n <> None ->
          (* (a type where a value stands: read as one, and written back where it has changed) *)
          let was = A.as_hint e in
          let t = C.map_expr part was in
          if t = was then e else H1.Lower.of_syntax t
                                                          | _ -> call e) s
    end in
  let copies_of (s : A.stmt) n =
    List.filter_map (fun ((((_, k, l) : template), fixed), i) ->
        if k <> n || l <> s.sloc then None
        else begin
          let left ps = List.filter (fun (p : A.type_param) -> not (List.mem_assoc p.tname fixed)) ps in
          incr Syntax.Decorate.copies;
          let name = copy_name n i in
          let s = match s.s with
            | A.ClassDef c -> { s with s = A.ClassDef { c with cname = name; ctype_params = left c.ctype_params } }
            | A.FunctionDef f -> { s with s = A.FunctionDef { f with fname = name; type_params = left f.type_params } }
            | _ -> s in
          Some (fixed, List.hd (W.copy_body !Syntax.Decorate.copies [ within fixed s ]))
        end) mine in
  let value (s : A.stmt) = match s.s with
    | A.ClassDef c when List.mem (u.cname, c.cname) plan.names -> (
      let base = List.assoc_opt (u.cname, c.cname) plan.based in
      let c = match base with Some b -> for_itself c b | None -> c in
      match shape c with Ok fields -> rewritten s c fields | Error _ -> s)
    | _ -> s in
  (* each copy after its template and the classes it is for, whichever comes last *)
  let waiting = ref [] in
  let body = List.concat_map (fun (s : A.stmt) ->
      let name = match s.s with A.ClassDef c -> Some c.cname | A.FunctionDef f -> Some f.fname | _ -> None in
      let made = match name with Some n when mine <> [] -> copies_of s n | _ -> [] in
      let s = value (within [] s) in
      let still = List.map (fun (fixed, c) -> (List.sort_uniq compare (List.map snd fixed), c)) made @ !waiting in
      waiting := still;
      (* (a class after it in the module that it is for: until then no code can have made one) *)
      let later = List.concat_map (fun (x : A.stmt) -> match x.s with A.ClassDef c when compare (x.sloc.line, x.sloc.col) (s.sloc.line, s.sloc.col) > 0 -> [ c.cname ] | _ -> []) u.ast.body in
      let ready, wait = if still = [] then ([], []) else List.partition (fun (cs, _) -> not (List.exists (fun c -> List.mem c later) cs)) still in
      waiting := wait;
      s :: List.rev_map snd ready) u.ast.body in
  { A.body = body }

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

(* Every expression of [s], but a class's bases; annotations are none *)
let used_in p (s : A.stmt) =
  let found = ref false in
  let see (e : A.expr) = if p e then found := true; e in
  let rec bare (s : A.stmt) = match s.s with
    | A.ClassDef c -> { s with s = A.ClassDef { c with bases = []; cbody = List.map bare c.cbody } }
    | _ -> s in
  ignore (W.map_stmt see (bare s)); !found

(* Whether a field has another name than its parameter, which a call may give by it *)
let renames (c : A.classdef) fields = match init_of c with
  | Some f -> List.map (fun (a : A.arg) -> a.name) (List.tl f.fargs.args) <> List.map (fun (n, _, _, _) -> n) fields
  | None -> false
let called_by_keyword n (e : A.expr) = match e.desc with
  | A.Call ({ desc = A.Name (m, _) | A.Attribute (_, m); _ }, _, kws) -> m = n && kws <> []
  | _ -> false

let is_named n (e : A.expr) = match e.desc with A.Name (m, _) | A.Attribute (_, m) -> m = n | _ -> false
(* The same of a hint *)
let names_type n (e : A.hint) = match e.desc with S.Name m | S.Attribute (_, m) -> m = n | _ -> false

(* What a body binds, asked of its syntax *)
let bound_inside body = Const_params.bound_inside (H1.Lower.back_block body)

(* The classes of methods alone that others derive from, named nowhere but as a base and in annotations, and in their module only *)
let method_bases (p : program) (units : unit_ list) =
  List.filter (fun (b : cls) ->
      b.subclasses <> [] && b.base = None && b.tparams = [] && b.fields = [] && b.classvars = [] && b.moved = [] && b.ckind = CKPlain && not b.dataclass && not b.cbuiltin
      && b.chost = None && not (Stdmods.is_std_module b.cmod)
      && List.exists (fun (u : unit_) ->
          u.cname = b.cmod && List.exists (fun (s : A.stmt) -> match s.s with
              | A.ClassDef c when c.cname = b.cname ->
                c.cdecorators = [] && c.keywords = [] && c.bases = []
                && List.for_all (fun (s : A.stmt) -> match s.s with
                    | A.FunctionDef f -> f.decorators = [] && f.type_params = [] && f.fname <> "__init__" && not (List.mem f.fname refused_methods)
                    | A.Pass -> true
                    | _ -> is_docstring s) c.cbody
              | _ -> false) u.ast.body) units
      && List.for_all (fun (u : unit_) ->
          List.for_all (fun (s : A.stmt) -> match s.s with
              | A.ImportFrom (_, names, _) -> List.for_all (fun (a : A.alias) -> a.aname <> b.cname) names
              | _ -> not (used_in (is_named b.cname) s)) u.ast.body) units) (program_classes p)

(* Whether [k] has a method of its own for each of its base's *)
let overrides_all (k : cls) (b : cls) =
  List.for_all (fun (m : meth) -> List.exists (fun (n : meth) -> n.mname = m.mname) k.methods) b.methods

(* ... that they do not reach the base by super(), and bind again none of the parameters that will be the class itself *)
let only_as_itself (c : A.classdef) base =
  List.for_all (fun (s : A.stmt) -> not (used_in (is_named "super") s) && match s.s with
      | A.FunctionDef f ->
        let bound = bound_inside f.body in
        not (bound "isinstance") && not (bound c.cname) && not (List.exists bound (of_base base f))
      | _ -> true) c.cbody

(* A class that generic code is given to and that cannot be copied for it: why, and where *)
exception Not_copied of (string * string) * string * (string * A.loc) option

(* The copies of generic code that the classes [its] need, by what is given for its bounded parameters; or a class for which one cannot be made *)
let copies_needed ~(units : unit_ list) ~single ~tparams ~base_of ~uses its =
  let class_of m n = List.find_opt (fun ((((k : string), c), _) : (string * string) * (cls * string)) -> k = m && c = n) its in
  let bound (t : template) p = Option.bind (Option.bind (Hashtbl.find_opt tparams t) (List.find_opt (fun (q : A.type_param) -> q.tname = p))) (fun (q : A.type_param) -> Option.bind q.tbound written_type) in
  let made = Hashtbl.create 8 and count = ref 0 and params = Hashtbl.create 8 in
  let by_owner = Hashtbl.create 8 in
  Hashtbl.iter (fun (o, t, given) at -> Hashtbl.add by_owner o (t, given, at)) uses;
  let plain_def ((m, n, l) : template) =
    let name = List.exists (fun (u : unit_) ->
        u.cname = m
        && List.length (List.filter (fun (s : A.stmt) -> match s.s with A.ClassDef c -> c.cname = n | A.FunctionDef f -> f.fname = n | _ -> false) u.ast.body) = 1
        && List.exists (fun (s : A.stmt) -> s.sloc = l && match s.s with
            | A.ClassDef c -> c.bases = [] && c.keywords = [] && c.cdecorators = []
                              && not (List.exists (fun (t : A.stmt) -> t != s && match t.s with A.ClassDef d -> List.exists (SW.exists_expr (names_type n)) d.bases | _ -> false) u.ast.body)
            | A.FunctionDef f -> f.decorators = [] && not f.is_async
            | _ -> false) u.ast.body) units in
    name in
  let rec from owner (fixed : fixed) =
    List.iter (fun (((m, _, _) as t : template), given, at) ->
        let f = List.filter_map (fun (p, a) -> Option.map (fun c -> (p, c)) (resolve fixed a)) given in
        let f = List.filter (fun (_, c) -> class_of m c <> None) f in
        if f <> [] && not (Hashtbl.mem made (t, f)) then begin
          let k = fst (Option.get (class_of m (snd (List.hd f)))) in
          let no why = raise (Not_copied (k, why, Some at)) in
          List.iter (fun (p, c) -> if bound t p <> Hashtbl.find_opt base_of (m, c) then no "it is given for a type parameter of another bound than its base") f;
          (match Hashtbl.find_opt single t with Some (why, at) -> raise (Not_copied (k, "generic code that it is given to cannot be copied: " ^ why, at)) | None -> ());
          if not (plain_def t) then no "generic code that it is given to cannot be copied";
          if !count >= 100 then no "too much generic code would be copied";
          Hashtbl.replace made (t, f) !count; incr count;
          List.iter (fun (p, _) ->
              let ps = Option.value (Hashtbl.find_opt params t) ~default:[] in
              if not (List.mem p ps) then Hashtbl.replace params t (p :: ps)) f;
          from (Some t) f
        end) (Hashtbl.find_all by_owner owner) in
  match
    (* (a call in another module than the class's does not name its copy) *)
    Hashtbl.iter (fun (o, (m, _, _), given) ((at, _) as l) -> List.iter (function
        | _, Its c when List.mem_assoc (at, c) its && (m <> at || (match o with Some (om, _, _) -> om <> at | None -> false)) ->
          raise (Not_copied ((at, c), "it is given to generic code of another module", Some l))
        | _ -> ()) given) uses;
    Hashtbl.iter (fun (o, _, _) _ -> from o []) uses
  with
  | () -> Ok (List.of_seq (Hashtbl.to_seq made), List.of_seq (Hashtbl.to_seq params))
  | exception Not_copied (k, why, at) -> Error (k, why, at)

let choose ?(based = true) (p : program) (units : unit_ list) : plan =
  report := [];
  let base_of : (string * string, string) Hashtbl.t = Hashtbl.create 8 in
  let bases = if based then method_bases p units else [] in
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
                let base = match k.base with
                  | Some b when List.memq b bases && overrides_all k b && only_as_itself c b.cname -> Some b.cname
                  | _ -> None in
                Option.iter (Hashtbl.replace base_of (key k)) base;
                match shape ~based:(base <> None) c with
                | Error (why, at) -> say (key k) s.sloc (Object (why, Option.map (fun l -> (u.cname, l)) at))
                | Ok fields when renames c fields && List.exists (fun (u : unit_) -> List.exists (used_in (called_by_keyword c.cname)) u.ast.body) units ->
                  say (key k) s.sloc (Object ("its __init__ is called by a parameter's name, and the field has another", None))
                | Ok _ when k.subclasses <> [] -> say (key k) s.sloc (Object ("it has a subclass", None))
                | Ok _ -> Hashtbl.replace live (key k) (k, s.sloc))
            | _ -> ()) u.ast.body) units;
  let frozen = ref [] in
  let plan = ref nothing in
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
    let base (c : cls) = if is_live c then Hashtbl.find_opt base_of (key c) else None in

    (* Generic code. A type parameter that some code uses in a way that is not on the list is spoiled, and with it what is given for it, wherever *)
    let walked : template list =
      List.concat_map (fun (m : module_) -> List.filter_map (function
          | IClass c when c.tparams <> [] && not c.cbuiltin && c.chost = None && c.ckind = CKPlain -> Some (m.mod_name, c.cname, c.cloc)
          | IFunc f when f.fast.type_params <> [] && f.extern = None -> Some (m.mod_name, f.name, f.floc_)
          | _ -> None) m.items) p.modules in
    let known = Hashtbl.create 16 in
    List.iter (fun t -> Hashtbl.replace known t ()) walked;
    let tparams : (template, A.type_param list) Hashtbl.t = Hashtbl.create 16 in
    let of_class (c : cls) : template = let c = generic_of c in (c.cmod, c.cname, c.cloc) in
    let of_func (f : func) : template = (f.fmod, f.name, f.floc_) in
    (* the templates around, innermost first, each with its parameters; a method's own are its own template *)
    let scope : (template * A.type_param list) list ref = ref [] in
    let within_scope xs f = let was = !scope in scope := xs @ was; Fun.protect ~finally:(fun () -> scope := was) f in
    let owner n = List.find_map (fun (t, ps) -> if List.exists (fun (p : A.type_param) -> p.tname = n) ps then Some (t, n) else None) !scope in
    (* what a type parameter asks of its argument: nothing, or a class by its name; "" for a Protocol, constraints or another bound *)
    let asks (p : A.type_param) = match p.tbound with
      | None -> if Hashtbl.mem protocol_tvars p.tname then Some "" else None
      | Some b -> Some (Option.value (written_type b) ~default:"") in
    let asked n = Option.bind (List.find_map (fun (_, ps) -> List.find_opt (fun (p : A.type_param) -> p.tname = n) ps) !scope) asks in
    let spoiled : (template * string, string * (string * A.loc) option) Hashtbl.t = Hashtbl.create 8 in
    let spoil at why n = match owner n with
      | Some k -> if not (Hashtbl.mem spoiled k) then Hashtbl.replace spoiled k (why, at)
      | None -> () in
    let into_class : (template * string, cls) Hashtbl.t = Hashtbl.create 8 and into_param : (template * string, template * string) Hashtbl.t = Hashtbl.create 8 in
    (* a template of which a copy would be told apart from it *)
    let single : (template, string * (string * A.loc) option) Hashtbl.t = Hashtbl.create 4 in
    let alone at why (c : cls) = let t = of_class c in if c.tparams <> [] || c.targs <> [] then Hashtbl.replace single t (why, at) in
    let uses : (template option * template * (string * given) list, string * A.loc) Hashtbl.t = Hashtbl.create 16 in
    let sites = Hashtbl.create 16 in
    (* (Hir.classes_in_ty, and what it leaves out) *)
    let rec named t = match t with
      | TArray t | TJob t | TCoro t | TType t -> named t
      | TGen (a, b, c) -> named a @ named b @ named c
      | TList t | TTupleOf t | TOptional t | TMaybe t | TIter t | TSet t | TFrozenSet t -> named t
      | TTuple ts | TUnion ts -> List.concat_map named ts
      | TDict (k, v) | TDictView (_, k, v) -> named k @ named v
      | TFunc (ps, r) -> List.concat_map named (r :: ps)
      | t -> classes_in_ty [] t in
    let rec params_in t = match t with
      | TVar n -> [ n ]
      | TArray t | TJob t | TCoro t | TType t | TList t | TTupleOf t | TOptional t | TMaybe t | TIter t | TSet t | TFrozenSet t -> params_in t
      | TGen (a, b, c) -> List.concat_map params_in [ a; b; c ]
      | TTuple ts | TUnion ts -> List.concat_map params_in ts
      | TDict (k, v) | TDictView (_, k, v) -> params_in k @ params_in v
      | TFunc (ps, r) -> List.concat_map params_in (r :: ps)
      | TClass c -> List.concat_map params_in c.targs
      | _ -> [] in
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
            (* (none of these is an object of a class below it that is held by value: as_base) *)
            if not (List.memq c bases) then List.iter go c.subclasses
          end
        end in
      List.iter go (named t);
      List.filter is_live !seen in
    let mentions t = within t <> [] || params_in t <> [] in
    let lose loc why t = List.iter (drop (here loc) why) (within t); List.iter (spoil (here loc) why) (params_in t) in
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
    (* the type arguments [ts] of [t], whose parameters are [ps]; [site]: of a call there *)
    let give ?site loc (t : template) (ps : A.type_param list) ts =
      if List.length ps = List.length ts then begin
        if not (Hashtbl.mem tparams t) then Hashtbl.replace tparams t ps;
        List.iter2 (fun (p : A.type_param) ty ->
            (* (a bound is met by the class it names, or by one with that base) *)
            (match asks p with
             | None -> ()
             | Some b ->
               let why = "it is given for a type parameter of another bound" in
               List.iter (fun c -> if not ((match ty with TClass k -> k == c | _ -> false) && (c.cname = b || base c = Some b)) then drop (here loc) why c) (within ty);
               List.iter (fun n -> if not (ty = TVar n && asked n = Some b && b <> "") then spoil (here loc) why n) (params_in ty));
            (* (it may be in a field there, or in a container) *)
            loosely loc ty; holds loc ty;
            List.iter (fun c -> if not (List.memq c (Hashtbl.find_all into_class (t, p.tname))) then Hashtbl.add into_class (t, p.tname) c) (within ty);
            List.iter (fun n -> Option.iter (fun k ->
                if k <> (t, p.tname) && not (List.mem k (Hashtbl.find_all into_param (t, p.tname))) then Hashtbl.add into_param (t, p.tname) k) (owner n)) (params_in ty)) ps ts;
        let given = List.concat (List.map2 (fun (p : A.type_param) ty ->
            if p.tbound = None then []
            else [ (p.tname, match ty with
              | TClass c when base c <> None && c.cmod = !cur_mod -> Its c.cname
              | TVar n when owner n <> None -> Outer n
              | _ -> Other) ]) ps ts) in
        if List.exists (fun (_, g) -> g <> Other) given then begin
          let around = Option.map fst (List.nth_opt (List.rev !scope) 0) in
          if not (Hashtbl.mem uses (around, t, given)) then Hashtbl.replace uses (around, t, given) (!cur_mod, loc);
          Option.iter (fun l -> Hashtbl.replace sites (!cur_mod, l) (t, given)) site
        end
      end in
    let rec instances loc t = match t with
      | TClass c ->
        if c.targs <> [] && not c.cself then give loc (of_class c) (generic_of c).tparams c.targs;
        List.iter (instances loc) c.targs
      | TArray t | TJob t | TCoro t | TType t | TList t | TTupleOf t | TOptional t | TMaybe t | TIter t | TSet t | TFrozenSet t -> instances loc t
      | TGen (a, b, c) -> List.iter (instances loc) [ a; b; c ]
      | TTuple ts | TUnion ts -> List.iter (instances loc) ts
      | TDict (k, v) | TDictView (_, k, v) -> instances loc k; instances loc v
      | TFunc (ps, r) -> List.iter (instances loc) (r :: ps)
      | _ -> () in
    (* a base that something is declared as (a call of a method on a value of a type parameter has its type too): an object of a class below it is one there *)
    let in_method_of_base = ref false in
    let as_base loc t =
      if bases <> [] && not !in_method_of_base then
        List.iter (fun b ->
            if List.memq b bases then
              List.iter (fun (c : cls) -> if base c <> None then drop (here loc) (Printf.sprintf "something has the type of its base %s" b.cname) c) b.subclasses) (named t) in

    let its_own = ref [] in
    let of_method (m : meth) : template = (m.mcls.cmod, m.mcls.cname ^ "." ^ m.mname, m.mloc) in
    List.iter (fun (m : module_) -> List.iter (function
        | IClass c when c.chost = None -> List.iter (fun me -> if me.mast.type_params <> [] then Hashtbl.replace known (of_method me) ()) c.methods
        | _ -> ()) m.items) p.modules;
    (* (the identity of an object that holds one tells nothing of it) *)
    let by_identity l (x : expr) = match x.ty with
      | TNone | TClass _ | TOptional (TClass _) when direct x.ty = None -> ()
      | t -> lose l "it is compared by identity, or in a container" t in
    let rec expr (x : expr) =
      let l = x.loc in
      holds_items l x.ty;
      instances l x.ty;
      let refuse why = List.iter (fun (y : expr) -> lose l why y.ty) (children x); lose l why x.ty in
      let text why (y : expr) =
        List.iter (alone (here l) why) (named y.ty); List.iter (spoil (here l) why) (params_in y.ty);
        List.iter (fun c -> if not (own_text c) then drop (here l) why c) (within ~stop:own_text y.ty) in
      (match x.e with
       | Local _ | Self | None_ | Int _ | BigInt _ | Float _ | Bool _ | Str _ | Bytes _ | EnumMember _ | Const _ -> ()
       | Field _ | IfExp _ | ListLit _ | TupleLit _ | Pack _ | IsNone _ | ToUnion _ | WidenUnion _ | UnionCast _ | UnionGet _ | IsInstance _
       | CallValue _ | Closure _ | Comp _ -> ()
       | NotNone (_, (Passed | Attr _)) -> ()
       | NotNone (_, (AttrStore _ | KeyOf | Raises _)) -> refuse "it is used in a way that needs an object"
       | BoundMethod (o, m) when m.mhost = None && (match o.ty with TClass c -> not (is_live c) && not c.cbuiltin | _ -> false) -> ()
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
          | _ when op = A.Is || op = A.IsNot -> by_identity l a; by_identity l b
          | _ -> refuse "it is compared by identity, or in a container")
       | Truth y -> (match y.ty with TList _ | TDict _ | TSet _ | TTuple _ | TTupleOf _ -> () | _ -> refuse "it is used as a condition")
       | Format ps -> List.iter (function FLit _ | FFixed _ -> () | FValue y -> text "its default text is shown" y) ps
       | Call (callee, xs, _) -> call l refuse text x callee xs
       | TypeRef t -> lose l "the class itself is a value" t
       | (InstanceOf ({ e = Local v; _ }, c) | NarrowedAs ({ e = Local v; _ }, c, _, _)) when List.mem v.vid !its_own && base c <> None -> ()
       | InstanceOf (_, c) | NarrowedAs (_, c, _, _) -> alone (here l) "it is asked for by its type" c; drop (here l) "it is asked for by its type" c; refuse "it is asked for by its type"
       | Chain _ | And _ | Or _ | Neg _ | Not _ | ToFloat _ | Widen _ | TypeOf _ | HasField _ | GenericRef _ | BoundMethod _ ->
         refuse "it is used in a way that needs an object");
      List.iter expr (children x);
      (match x.e with Comp (b, v) -> block b; var l v | _ -> ())

    and call l refuse text (x : expr) callee xs =
      match callee with
      | Func { extern = None; _ } | Method { mhost = None; _ } | Super { mhost = None; _ } -> ()
      | Ctor (c, _) when c.chost = None && (not c.cbuiltin) && (c.ckind = CKPlain || c.ckind = CKNamedTuple) && c.targs = [] && c.tparams = [] && not (subclass c Exceptions.base_exc) -> ()
      | Ctor (c, _) when Hashtbl.mem known (of_class c) ->
        (match x.ty with TClass k when k.targs <> [] -> give ~site:x.loc l (of_class c) (generic_of c).tparams k.targs | _ -> refuse "it is given to a class that may show its identity")
      | Generic (f, ts) when Hashtbl.mem known (of_func f) -> give ~site:x.loc l (of_func f) f.fast.type_params ts
      | GenericMethod (m, ts) when m.mhost = None && Hashtbl.mem known (of_method m) -> give l (of_method m) m.mast.type_params ts
      | Func _ | Method _ | Super _ -> refuse "a function of a host's takes it"
      | Ctor _ -> refuse "it is given to a class that may show its identity"
      | Generic (_, ts) | GenericMethod (_, ts) -> List.iter (lose l "a generic function takes it") ts; refuse "a generic function takes it"
      | Builtin { bk; info } -> (
        (match bk with
         | ClassObject c -> alone (here l) "the class itself is a value" c
         | AnyIs t | IsType t | AnyGet t | Narrow t | DynTo (t, _) | Hash t | Reflect (_, Some t) -> lose l "it is asked for by its type" t
         | _ -> ());
        let args = List.map (fun (y : expr) -> y.ty) xs in
        match (bk, info.bcall, args) with
        | _, CFunc "snakehead::same_object", _ -> List.iter (by_identity l) xs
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
      let whole why = function
        | TVar n | TOptional (TVar n) -> spoil (here l) why n
        | t -> Option.iter (drop (here l) why) (direct t) in
      let assigned (o : expr) = whole "a field is assigned outside __init__" o.ty in
      (match s.s with
       | Assign (v, _) -> var l v
       | SetField (o, _, _, _) | AugField (o, _, _, _, _) -> assigned o
       | SetIndex (o, i, _) | AugIndex (o, i, _, _) ->
         lose l "it is a key" i.ty;
         (match o.ty with TDict (k, _) -> lose l "it is a key" k | TList _ -> () | t -> lose l "it is indexed" t)
       | AugLocal (v, op, x) -> (match v.vty with TList _ when op = A.Add -> () | t -> lose l "an operator is used on it" t; lose l "an operator is used on it" x.ty)
       | Unpack (vs, x) -> List.iter (var l) vs; whole "it is unpacked" x.ty
       | ForList (v, x, _) -> var l v; whole "it is iterated" x.ty
       | ForIter (v, _, _) -> var l v
       | ForRange _ | ExprStmt _ | If _ | While _ | Break | Continue | Pass | Return _ | Try _ | SuperInit | BaseInit _ -> ()
       | Raise (x, _) -> Option.iter (fun (x : expr) -> lose l "it is raised" x.ty) x
       | With (m, _, _, _, _) -> lose l "it is a context manager" m.ty
       | Yield (_, v) | YieldFrom (_, v) -> Option.iter (var l) v
       | Await (x, _) -> lose l "it is awaited" x.ty);
      List.iter expr (stmt_exprs s);
      List.iter block (stmt_blocks s)

    and var l (v : var) =
      instances l v.vty; as_base l v.vty;
      if v.vglobal <> None || v.boxed then loosely l v.vty;
      if v.vglobal <> None then holds l v.vty else holds_items l v.vty in

    let signature l (g : signature) =
      holds l g.ret; instances l g.ret; as_base l g.ret;
      List.iter (fun q -> holds_items l q.pty; instances l q.pty; as_base l q.pty; Option.iter expr q.pdefault) g.params in
    let func (f : func) =
      within_scope (if f.fast.type_params = [] then [] else [ (of_func f, f.fast.type_params) ]) @@ fun () ->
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
              within_scope (if c.tparams = [] then [] else [ (of_class c, c.tparams) ]) @@ fun () ->
              let live_one = is_live c in
              Option.iter (fun b -> instances c.cloc (TClass b)) c.base;
              List.iter (fun (f : field) ->
                  if live_one && find_method c f.fname <> None then drop (here f.floc) "a method has the name of a field" c;
                  holds f.floc f.fty; instances f.floc f.fty; as_base f.floc f.fty; Option.iter expr f.fdefault; Option.iter expr f.fopts.ffactory_x) c.fields;
              List.iter (fun (me : meth) ->
                  within_scope (if me.mast.type_params = [] then [] else [ (of_method me, me.mast.type_params) ]) @@ fun () ->
                  in_method_of_base := List.memq c bases || (match c.base with Some b -> List.memq b bases | None -> false);
                  its_own := (match base c with
                      | Some b -> List.filter_map (fun q -> match q.pty with TClass k when k.cname = b -> Some q.pvar.vid | _ -> None) me.msig.params
                      | None -> []);
                  Fun.protect ~finally:(fun () -> in_method_of_base := false; its_own := []) @@ fun () ->
                  signature me.mloc me.msig;
                  (* (its own __init__ stores its fields: the shape says how) *)
                  if not (live_one && me.mname = "__init__") then block me.mbody) c.methods) m.items;
        List.iter (fun (f, (o : func)) ->
            within_scope (if o.fast.type_params = [] then [] else [ (of_func o, o.fast.type_params) ]) (fun () -> func f)) m.closures;
        List.iter (fun (f, (c : cls)) ->
            (* (which method it is in is not said: any of them that has type parameters) *)
            let own = List.filter_map (fun (me : meth) -> if me.mast.type_params = [] then None else Some me) (generic_of c).methods in
            within_scope (List.map (fun me -> (of_method me, me.mast.type_params)) own
                          @ if (generic_of c).tparams = [] then [] else [ (of_class c, (generic_of c).tparams) ]) (fun () -> func f)) m.method_closures) p.modules;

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
    (* what is given for a type parameter that is spoiled *)
    let rec spread = function
      | [] -> ()
      | k :: rest ->
        let why, at = Hashtbl.find spoiled k in
        List.iter (drop at why) (Hashtbl.find_all into_class k);
        let more = List.filter (fun k -> not (Hashtbl.mem spoiled k)) (Hashtbl.find_all into_param k) in
        List.iter (fun k -> Hashtbl.replace spoiled k (why, at)) more;
        spread (more @ rest) in
    spread (List.of_seq (Hashtbl.to_seq_keys spoiled));
    let copies = copies_needed ~units ~single ~tparams ~base_of ~uses in
    let rec settle () =
      let before = Hashtbl.length live in
      let its = Hashtbl.fold (fun k ((c : cls), _) acc -> match Hashtbl.find_opt base_of k with Some b -> (k, (c, b)) :: acc | None -> acc) live [] in
      (match copies its with
       | Ok (cs, params) -> plan := { !plan with copies = cs; params }
       | Error (k, why, at) -> drop at why (fst (List.assoc k its)));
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
    plan := { !plan with sites; based = Hashtbl.fold (fun k _ acc -> match Hashtbl.find_opt base_of k with Some b -> (k, b) :: acc | None -> acc) live [] };
    Hashtbl.iter (fun k (c, loc) -> say k loc (Value (fst (layout c)))) live
  end;
  let held = Hashtbl.fold (fun k ((c : cls), _) acc -> if List.memq c !frozen then acc else k :: acc) live [] in
  let against = List.concat_map (fun (u : unit_) ->
      List.filter_map (fun (s : A.stmt) -> match s.s with
          | A.ClassDef c when mine u && List.mem c.cname !forced && Result.is_ok (shape c) -> Some (u.cname, c.cname)
          | _ -> None) u.ast.body) units in
  { !plan with names = List.sort_uniq compare (against @ held) }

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
