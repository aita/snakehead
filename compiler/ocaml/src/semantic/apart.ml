(* SPDX-License-Identifier: MIT *)
(* What one name of a class holds or takes of two kinds, apart (docs/design/flow-types.md, 12), for dynamic code whose types are looked for.

   - [__getitem__] and [__setitem__] that ask `isinstance(i, tuple)` of their index: `m[x, y]` an item and `m[i]` a row. The method
     is for one of the two and a copy for the other, each without the test, and an index whose kind is known calls the one
     for it. So each has types of its own, where one method would take and give anything.
   - A field that the objects of a class and those of one below it hold with values of other types (an array, a list of
     arrays), each set by its own class's code: two fields.

   Both are found from the sets of the first load's solving (Flow_base.values: what the object and the index of each place are), and
   made in the trees of the next loads, before any type is looked for; the solver then runs again, on the program so
   written. A set is an upper bound, so what is done here is what every run does. Where one place of a name is
   not sure (an object or an index of either kind, or of any), all of it stays as it is written. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk
module O = Syntax.Overloads
open Flow_base
open Flow_places
open Flow_names
open Flow_solve
open Flow

let off = ref (Sys.getenv_opt "SNAKEHEAD_APART" = Some "0")

let copy_no = A.first_constant_copy + 40   (* (above those of a function for its calls' constants, Const_params) *)
let copy_of n = O.variant copy_no n
let index_methods = [ "__getitem__"; "__setitem__" ]
let is_copy n = List.exists (fun m -> n = copy_of m) index_methods

(* The variables that hold what is stored until its place is known: at a module's top too, where `import *` leaves them *)
let temps = Names.hidden "put"
let is_temp n = String.starts_with ~prefix:temps n

(* What an index method becomes: the test's answer in the def as it is, None where the def goes; and in the copy, if there is one *)
type method_ = { own : bool option; copy : bool option }

(* Lifetime of these: one program. By the file as errors name it, and the place in it *)
let methods : (string * A.loc, method_) Hashtbl.t = Hashtbl.create 4
let calls : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 16
let fields : (string * A.loc, string) Hashtbl.t = Hashtbl.create 16
let decided = ref false
let barred = ref false   (* (while a program is loaded that has to stay as it is: Class_consts.Together) *)
(* The places of an index whose object turned out to have no known type, as the program with something apart was loaded: the
   classes that such a place is of stay as they are written, and the others are put apart all the same. Lifetime: the loads
   of one program, each inside the one that failed (Front.load_program) *)
let refused : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 4
let failed : (string * A.loc) option ref = ref None   (* the last of them that a load met *)
let fails file loc = failed := Some (file, A.written_there loc); raise Class_consts.Together
let retries = 3   (* (each is a load from the start) *)
(* The defs that the solver came to from nowhere (idle_defs) *)
let idle : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 8
let forget () = Hashtbl.reset methods; Hashtbl.reset calls; Hashtbl.reset fields; Hashtbl.reset idle
let reset () = forget (); decided := false
let any () = Hashtbl.length methods + Hashtbl.length fields + Hashtbl.length idle > 0

(* `isinstance(p, tuple)` *)
let asks p (e : A.expr) = match e.desc with
  | A.Call ({ desc = A.Name "isinstance"; _ }, [ { desc = A.Name n; _ }; { desc = A.Name "tuple"; _ } ], []) -> n = p
  | _ -> false

let rec inside (e : A.expr) = e :: List.concat_map inside (W.children e)
(* What a statement itself evaluates, all of it: those of its blocks and of a def's or class's body are the statements' there *)
let evaluated (s : A.stmt) = W.own_exprs s @ (match s.s with
    | A.Delete ts -> ts
    | A.FunctionDef f -> f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults
    | A.ClassDef c -> c.cdecorators @ c.bases @ List.map (fun (k : A.keyword) -> k.value) c.keywords
    | A.Try (_, hs, _, _) -> List.filter_map (fun (h : A.handler) -> h.htype) hs
    | _ -> [])
let exprs s = List.concat_map inside (evaluated s)
let rec stmts (b : A.stmt list) = List.concat_map (fun (s : A.stmt) -> s :: (match s.s with
    | A.FunctionDef f -> stmts f.body
    | A.ClassDef c -> stmts c.cbody
    | _ -> List.concat_map stmts (W.blocks s))) b

(* -- in the trees -- *)

(* A body in which the test has the answer [yes] *)
let answered p yes (body : A.stmt list) =
  let const (e : A.expr) = match e.desc with A.Constant (A.Bool b) -> Some b | _ -> None in
  let expr (e : A.expr) =
    if asks p e then { e with desc = A.Constant (A.Bool yes) }
    else match e.desc with
      | A.UnaryOp (A.Not, x) when const x <> None && x.loc <> A.no_loc -> { e with desc = A.Constant (A.Bool (const x = Some false)) }
      | A.IfExp (c, a, b) when const c <> None -> if const c = Some true then a else b
      | _ -> e in
  (* (only what the test decides: an `if True` of the program's own stays) *)
  let tested (e : A.expr) = List.exists (asks p) (inside e) in
  (* (what stands after a branch that is always taken and leaves does not run) *)
  let leaves b = match List.rev b with { A.s = A.Return _ | A.Raise _ | A.Break | A.Continue; _ } :: _ -> true | _ -> false in
  let rec block = function
    | [] -> []
    | s :: rest -> let b = stmt s in if leaves b then b else b @ block rest
  and stmt (s : A.stmt) = match s.s with
    | A.If (c, a, b) when tested c ->
      (match const (Syntax.Ctxmgr.map_expr expr c) with
       | Some true -> block a
       | Some false -> block b
       | None -> [ W.map_blocks block s ])
    | _ -> [ W.map_blocks block s ] in
  match List.map (Syntax.Ctxmgr.map_stmt expr) (block body) with
  | [] -> [ { A.s = A.Pass; sloc = (List.hd body).sloc } ]
  | b -> b

(* Whether a body without what the test takes out is still what it was, but for that: what CPython reads off the whole text
   of a function (which names are its own, whether it is a generator) must not have stood there alone *)
let same_scope p yes (body : A.stmt list) =
  let mentioned b =
    let names = Hashtbl.create 16 in
    let expr e = List.iter (fun (e : A.expr) -> match e.desc with A.Name n -> Hashtbl.replace names n () | _ -> ()) (inside e) in
    let args (a : A.arguments) = List.iter (fun (x : A.arg) -> Option.iter expr x.annotation) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg) in
    List.iter (fun (s : A.stmt) ->
        List.iter expr (evaluated s);
        match s.s with
        | A.AnnAssign (_, a, _, _) -> expr a
        | A.FunctionDef f -> args f.fargs; Option.iter expr f.returns
        | _ -> ()) (stmts b);
    names in
  let left = answered p yes body in
  (* (the names of its own scope: one that a lambda in it has too is another) *)
  let was = binds body and bound = binds left and read = mentioned left in
  let holds p e = List.exists p (inside e) in
  List.for_all (fun (s : A.stmt) -> match s.s with
      | A.Global _ | A.Nonlocal _ -> false
      (* (a test in a def or class within: that one has a scope to keep as well) *)
      | A.FunctionDef { body = b; _ } | A.ClassDef { cbody = b; _ } when List.exists (fun s -> List.exists (asks p) (exprs s)) (stmts b) -> false
      | _ -> not (List.exists (fun (e : A.expr) -> match e.desc with
          | A.Lambda _ -> holds (asks p) e && holds (fun (e : A.expr) -> match e.desc with A.NamedExpr _ -> true | _ -> false) e
          | _ -> false) (exprs s))
             && not (List.exists (fun (e : A.expr) -> match e.desc with A.Yield _ | A.YieldFrom _ | A.Await _ -> true | _ -> false) (exprs s))) (stmts body)
  && Hashtbl.fold (fun n () ok -> ok && not (Hashtbl.mem was n && not (Hashtbl.mem bound n))) read true

(* What a def that no call reaches is: one that raises, with its text and its parameters *)
let never_called (f : A.funcdef) =
  let raises (s : A.stmt) = { s with s = A.Raise (Some (A.mk (A.Name "NotImplementedError") s.sloc), None) } in
  match f.body with
  | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as text) :: s :: _ -> { f with body = [ text; raises s ] }
  | s :: _ -> { f with body = [ raises s ] }
  | [] -> f

let module_ ~file (m : A.module_) : A.module_ =
  let here t = Hashtbl.fold (fun (f, _) _ any -> any || f = file) t false in
  if not (here methods || here calls || here fields || here idle) then m
  else begin
    let called (o : A.expr) n (loc : A.loc) xs = A.mk (A.Call (A.mk (A.Attribute (o, copy_of n)) { loc with end_line = o.loc.end_line; end_col = o.loc.end_col + 1 }, xs, [])) loc in
    let marked (e : A.expr) = Hashtbl.mem calls (file, e.loc) in
    (* (each place that was decided on has to be met: a method without its copy, or the reverse, is another program) *)
    let met = Hashtbl.create 16 in
    let meet loc = Hashtbl.replace met loc () in
    let expr (e : A.expr) = match e.desc with
      | A.Attribute (o, _) when Hashtbl.mem fields (file, e.loc) -> meet e.loc; { e with desc = A.Attribute (o, Hashtbl.find fields (file, e.loc)) }
      | _ -> e in
    (* (an index read; one that is stored to is the statement's) *)
    let read (e : A.expr) = match e.desc with A.Subscript (o, i) when marked e -> meet e.loc; called o "__getitem__" e.loc [ i ] | _ -> e in
    let reads = Syntax.Ctxmgr.map_expr read in
    let rec target (t : A.expr) = match t.desc with
      | A.Subscript (o, i) -> { t with desc = A.Subscript (reads o, reads i) }
      | A.Attribute (o, n) -> { t with desc = A.Attribute (reads o, n) }
      | A.Tuple ts -> { t with desc = A.Tuple (List.map target ts) }
      | A.List ts -> { t with desc = A.List (List.map target ts) }
      | A.Starred x -> { t with desc = A.Starred (target x) }
      | _ -> t in
    let count = ref 0 in
    let temp loc = incr count; A.mk (A.Name (temps ^ string_of_int !count)) loc in
    let store (s : A.stmt) (t : A.expr) v = match t.desc with
      | A.Subscript (o, i) when marked t -> meet t.loc; { s with s = A.Expr (called (reads o) "__setitem__" t.loc [ reads i; v ]) }
      | _ -> { s with s = A.Assign ([ target t ], v) } in
    let assigned (s : A.stmt) (t : A.expr) v =
      match t.desc with
      | A.Tuple ts | A.List ts ->
        (* (the values first, all of them, and then each place in order) *)
        let temps = List.map (fun (x : A.expr) -> temp x.loc) ts in
        let first = match v.A.desc with
          | A.Tuple vs when List.compare_lengths vs ts = 0 && List.for_all (fun (x : A.expr) -> match x.desc with A.Starred _ -> false | _ -> true) vs ->
            List.map2 (fun x v -> { s with A.s = A.Assign ([ x ], v) }) temps vs
          | _ -> [ { s with s = A.Assign ([ { t with desc = A.Tuple temps } ], v) } ] in
        first @ List.map2 (store s) ts temps
      (* (the value first, whose error is the first too) *)
      | A.Subscript _ when (match v.A.desc with A.Constant _ -> false | _ -> true) ->
        let x = temp v.loc in
        [ { s with s = A.Assign ([ x ], v) }; store s t x ]
      | _ -> [ store s t v ] in
    let rec block b = List.concat_map stmt b
    (* (a temporary of a class's body would be an attribute of the class) *)
    and in_class b = List.concat_map (fun (s : A.stmt) -> match s.s with
        | A.FunctionDef _ | A.ClassDef _ -> stmt s
        | _ when W.blocks s <> [] -> [ W.map_blocks in_class s ]
        | A.Assign (ts, v) -> [ { s with s = A.Assign (List.map target ts, reads v) } ]
        | _ -> stmt s) b
    and stmt (s : A.stmt) : A.stmt list =
      let one = function A.Assign ([ t ], _) -> (match t.A.desc with
          | A.Tuple ts | A.List ts -> List.exists marked ts
          | _ -> marked t) | _ -> false in
      match s.s with
      | A.Assign ([ t ], v) when one s.s -> assigned s t (reads v)
      | A.Assign (ts, v) -> [ { s with s = A.Assign (List.map target ts, reads v) } ]
      | A.AugAssign (t, o, v) -> [ { s with s = A.AugAssign (target t, o, reads v) } ]
      | A.AnnAssign (t, a, v, x) -> [ { s with s = A.AnnAssign (target t, a, Option.map reads v, x) } ]
      | A.For (t, it, a, b) -> [ { s with s = A.For (target t, reads it, block a, block b) } ]
      | A.With (its, b) -> [ { s with s = A.With (List.map (fun (w : A.withitem) -> { A.context_expr = reads w.context_expr; optional_vars = Option.map target w.optional_vars }) its, block b) } ]
      | A.Delete ts -> [ { s with s = A.Delete (List.map target ts) } ]
      | A.FunctionDef f ->
        let f = { f with body = block f.body; fargs = Syntax.Ctxmgr.map_args read f.fargs; decorators = List.map reads f.decorators } in
        if Hashtbl.mem methods (file, s.sloc) then meet s.sloc;
        (match Hashtbl.find_opt methods (file, s.sloc) with
         | None -> [ { s with s = A.FunctionDef (if Hashtbl.mem idle (file, s.sloc) then never_called f else f) } ]
         | Some m ->
           let p = (List.nth (f.fargs.posonlyargs @ f.fargs.args) 1).name in
           let own = match m.own with Some yes -> [ { s with s = A.FunctionDef { f with body = answered p yes f.body } } ] | None -> [] in
           let copy = match m.copy with
             | Some yes ->
               let name = copy_of f.fname in
               Hashtbl.replace Syntax.Diag.shown_names name f.fname;
               Syntax.Ctxmgr.name_source ~file name s.sloc.line f.fname;
               Syntax.Decorate.copy_body copy_no [ { s with s = A.FunctionDef { f with fname = name; body = answered p yes f.body } } ]
             | None -> [] in
           own @ copy)
      | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = in_class c.cbody; bases = List.map reads c.bases; cdecorators = List.map reads c.cdecorators;
                                                      keywords = List.map (fun (k : A.keyword) -> { k with value = reads k.value }) c.keywords } } ]
      | A.If _ | A.While _ | A.Try _ | A.Match _ ->
        (* (the expressions of the statement itself: its blocks have had theirs) *)
        let s = W.map_blocks block s in
        [ (match s.s with
              | A.If (c, a, b) -> { s with s = A.If (reads c, a, b) }
              | A.While (c, a, b) -> { s with s = A.While (reads c, a, b) }
              | A.Try (b, hs, o, f) -> { s with s = A.Try (b, List.map (fun (h : A.handler) -> { h with htype = Option.map reads h.htype }) hs, o, f) }
              | A.Match (x, cases) -> { s with s = A.Match (reads x, List.map (fun (c : A.match_case) -> { c with guard = Option.map reads c.guard }) cases) }
              | _ -> s) ]
      | _ -> [ Syntax.Ctxmgr.map_stmt read s ] in
    let body = block (List.map (Syntax.Ctxmgr.map_stmt expr) m.body) in
    let all t = Hashtbl.iter (fun (f, loc) _ -> if f = file && not (Hashtbl.mem met loc) then begin
        if !Dynamic.why then prerr_endline (Printf.sprintf "apart: %s:%d:%d: not found again" file loc.A.line (loc.col + 1));
        raise Class_consts.Together end) t in
    all methods; all calls; all fields;
    { A.body = body }
  end

(* -- what to put apart -- *)

(* What a set says of an index: whether it may be a tuple, and whether it may be another built-in value; None: not sure *)
let kinds = function
  | Top -> None
  | Of s ->
    if S.for_all (function Tup _ | Tups _ | Int | Bool | Float | Str | Bytes | None_ -> true | _ -> false) s
    then Some (S.exists (function Tup _ | Tups _ -> true | _ -> false) s, S.exists (function Tup _ | Tups _ -> false | _ -> true) s)
    else None

exception Unsure

(* What a field's value is, as far as two fields differ: objects of two classes meet in a class above both *)
let type_of_atom = function
  | Obj _ -> "object"
  | Fn _ | Bound _ | Bound_cls _ | Cls _ | Iter _ | Exc _ | Not_impl | Std _ | Meth _ -> raise Unsure
  | Arr floats -> if floats then "array of floats" else "array of ints"
  | a -> type_name a

(* What the objects and the lists of a program are, as the flow of types says *)
type deciding = {
  units : Flow_base.unit_in list;  (** the program's modules *)
  st : Flow_base.state;  (** the first solving, without the objects apart *)
  file_of : (string, string) Hashtbl.t;  (** each module's file, as errors name it *)
  every : (Flow_base.unit_in * Flow.A.stmt) list;  (** every statement of the program's own modules *)
  every_expr : (Flow_base.unit_in * Flow.A.expr) list;  (** every expression *)
  run : (string * Flow.A.loc, unit) Hashtbl.t;  (** the places of code that runs, as far as the solving says *)
  texts : string list;  (** the texts of the program's strs *)
  attributes : (string, unit) Hashtbl.t;  (** the attributes that it asks for, by their names *)
  bound : (string, string -> bool) Hashtbl.t;  (** what was found of a built-in name *)
}

(* What an expression holds *)
let value (deciding : deciding) (u : unit_in) (e : A.expr) = Hashtbl.find_opt deciding.st.values (u.cname, e.loc)

(* What a place holds *)
let held (deciding : deciding) k = match Hashtbl.find_opt deciding.st.places k with Some p -> p.v | None -> none

(* The classes above, the class first *)
let mro (deciding : deciding) c = deciding.st.classes.(c).mro

(* Whether one class is above the other *)
let related (deciding : deciding) c d = List.mem c (mro deciding d) || List.mem d (mro deciding c)

(* Whether the code of an expression without a set runs: then the solving passed it over, and nothing is sure of it *)
let missed (deciding : deciding) (u : unit_in) (e : A.expr) =
  let { run; _ } = deciding in
  let m = Hashtbl.mem run (u.cname, e.loc) in
  if m && !Dynamic.why then prerr_endline (Printf.sprintf "apart: %s:%d:%d: nothing is known here" u.display e.loc.line (e.loc.col + 1));
  m

(* Whether [n] is the built-in all through the module: no name of its own, no other module's, nothing stored over it *)
let builtin (deciding : deciding) (u : unit_in) n =
  let { texts; attributes; bound; _ } = deciding in
  let inside = match Hashtbl.find_opt bound u.cname with Some f -> f | None -> let f = Const_params.bound_inside u.ast.body in Hashtbl.replace bound u.cname f; f in
  not (inside n) && global u n 0 = Builtin n && not (Hashtbl.mem attributes n) && not (List.mem n texts)

(* the classes with those that they are related to, all the way *)
let family (deciding : deciding) cs =
  let rec grow acc = let more = List.filter (fun c -> not (List.mem c acc) && List.exists (related deciding c) acc) cs in if more = [] then acc else grow (more @ acc) in
  let rec go = function [] -> [] | c :: _ as left -> let f = grow [ c ] in f :: go (List.filter (fun c -> not (List.mem c f)) left) in
  go cs

(* Whether a class is one whose objects can be told apart *)
let usable (deciding : deciding) c = let k = deciding.st.classes.(c) in not (k.opaque || k.outside || k.enum || k.cu.std) && k.top

(* the methods of an index *)
let index (deciding : deciding) name =
  let { units; st; file_of; every; every_expr; run; texts; attributes; _ } = deciding in
  let of_class = Hashtbl.create 8 in   (* class -> its def's function *)
  for c = 0 to st.ncls - 1 do
    match Hashtbl.find_all st.classes.(c).methods name with
    | [] -> ()
    | [ id ] -> Hashtbl.replace of_class c id
    | id :: _ -> Hashtbl.replace of_class c (-1 - id)
  done;
  let with_test id = match st.fns.(id).body with
    | Def d when st.fns.(id).kind = Plain && d.decorators = [] && d.returns = None ->
      (match d.fargs with
       | { posonlyargs = []; args = _ :: p :: more; vararg = None; kwonlyargs = []; kwarg = None; defaults = []; _ }
         when List.length more = (if name = "__setitem__" then 1 else 0) && p.annotation = None ->
         if List.exists (asks p.name) (List.concat_map exprs (stmts d.body))
            && not (Const_params.bound_inside d.body p.name) && List.for_all (builtin deciding st.fns.(id).u) [ "isinstance"; "tuple" ]
            && same_scope p.name true d.body && same_scope p.name false d.body then Some p.name else None
       | _ -> None)
    | _ -> None in
  (* (a class that names it in another way than by a def of its own body) *)
  let assigns c = Hashtbl.mem (binds (List.filter (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> f.fname <> name | _ -> true) st.classes.(c).cdef.cbody)) name in
  let param id = match st.fns.(id).body with
    | Def d -> (match params d.fargs with _ :: (p : A.arg) :: _ -> kinds (held deciding (Var (id, p.name))) | _ -> None)
    | _ -> None in
  let one family =
    let tests, plain_ = List.partition (fun c -> let id = Hashtbl.find of_class c in id >= 0 && with_test id <> None) family in
    if tests <> [] then
      try
        if not (List.for_all (usable deciding) family) || List.exists (fun c -> Hashtbl.find of_class c < 0) family then raise Unsure;
        let kinds_of c = match param (Hashtbl.find of_class c) with Some k -> k | None -> raise Unsure in
        let any f cs = List.exists (fun c -> f (kinds_of c)) cs in
        (* the kind of the def under the method's own name: that of the methods without the test (one that nothing calls says it by
           taking its index apart, `(x, y) = i`), else a tuple *)
        let unpacks c = match st.fns.(Hashtbl.find of_class c).body with
          | Def { fargs = { args = _ :: p :: _; _ }; body; _ } -> List.exists (fun (s : A.stmt) -> match s.s with
              | A.Assign ([ { desc = A.Tuple _ | A.List _; _ } ], { desc = A.Name n; _ }) -> n = p.name
              | _ -> false) body
          | _ -> false in
        let pair = match any fst plain_, any snd plain_ with
          | true, true -> raise Unsure
          | true, false -> true | false, true -> false
          | false, false -> any fst tests || List.exists unpacks plain_ in
        let copied c = let t, o = kinds_of c in if pair then o else t in
        let made = List.exists copied tests in
        (* (an object without an __iter__ is gone through by ints, which no place of an index says) *)
        if made && (Hashtbl.mem attributes name || Hashtbl.mem st.by_name name || List.mem name texts
                    || List.exists (fun (_, (e : A.expr)) -> e.desc = A.Name name) every_expr
                    || List.exists (fun c -> List.exists assigns (mro deciding c)) family
                    (* (a temporary holds what is stored, for longer) *)
                    || name = "__setitem__" && (Hashtbl.mem st.methods_named "__del__" || List.exists (fun (u : unit_in) -> List.mem u.py [ "weakref"; "gc" ]) units)
                    || pair && Hashtbl.fold (fun c () any -> any || List.exists (fun d -> List.mem d (mro deciding c)) family) st.gone_through false) then raise Unsure;
        (* the class whose def an object's index calls *)
        let target c = List.find_opt (fun d -> Hashtbl.mem of_class d) (mro deciding c) in
        let found = ref [] in
        let site (u : unit_in) (e : A.expr) ~movable =
          match e.desc with
          | A.Subscript (o, i) ->
            (match value deciding u o with
             | None -> if made && missed deciding u o then raise Unsure
             | Some Top -> ()   (* (of what is nowhere among such places: the methods' sets hold anything else) *)
             | Some (Of s) ->
               let ours = function Obj (c, _) -> (match target c with Some d -> List.mem d family | None -> false) | _ -> false in
               if made && S.exists ours s then
                 match Option.bind (value deciding u i) kinds with
                 | Some (true, false) when pair -> ()
                 | Some (false, true) when not pair -> ()
                 | Some (false, false) -> ()
                 | None when Hashtbl.find_opt st.values (u.cname, i.loc) = None && not (Hashtbl.mem run (u.cname, i.loc)) -> ()
                 | Some (a, b) when a <> b && movable
                                    && S.for_all (function Obj (c, _) as x -> ours x && (match target c with Some d -> List.mem d tests && copied d | None -> false) | _ -> false) s ->
                   let place = (Hashtbl.find file_of u.cname, e.loc) in
                   if Hashtbl.mem refused place then raise Unsure;
                   found := place :: !found
                 | _ -> raise Unsure)
          | _ -> () in
        List.iter (fun (u, (s : A.stmt)) ->
            (* what the statement stores to *)
            let rec stored (t : A.expr) = match t.desc with
              | A.Subscript _ -> [ t ]
              | A.Tuple ts | A.List ts -> List.concat_map stored ts
              | A.Starred x -> stored x
              | _ -> [] in
            let direct = match s.s with
              | A.Assign ([ ({ desc = A.Tuple ts | A.List ts; _ }) ], _) when not (List.exists (fun (t : A.expr) -> match t.desc with A.Starred _ -> true | _ -> false) ts) -> ts
              | A.Assign ([ t ], _) -> [ t ]
              | _ -> [] in
            let stores = match s.s with
              | A.Assign (ts, _) -> List.concat_map stored ts
              | A.AnnAssign (t, _, _, _) | A.For (t, _, _, _) -> stored t
              | A.With (its, _) -> List.concat_map (fun (w : A.withitem) -> List.concat_map stored (Option.to_list w.optional_vars)) its
              | _ -> [] in
            let both = match s.s with A.AugAssign (t, _, _) -> [ t ] | _ -> [] and gone = match s.s with A.Delete ts -> List.concat_map stored ts | _ -> [] in
            let all = exprs s in
            let in_comps = List.concat_map (fun (e : A.expr) -> match e.desc with
                | A.ListComp (_, gs) | A.SetComp (_, gs) | A.GeneratorExp (_, gs) | A.DictComp (_, _, gs) -> List.concat_map (fun (g : A.comprehension) -> stored g.target) gs
                | _ -> []) all in
            List.iter (fun e -> site u e ~movable:false) (both @ (if name = "__setitem__" then in_comps else []));
            if name = "__setitem__" then List.iter (fun e -> site u e ~movable:(List.memq e direct)) stores
            else List.iter (fun e -> if not (List.memq e stores || List.memq e both || List.memq e gone || List.memq e in_comps) then site u e ~movable:true) all) every;
        Some (List.map (fun c ->
            let f = st.fns.(Hashtbl.find of_class c) in
            let t, o = kinds_of c in
            let has = if pair then t else o in
            ((Hashtbl.find file_of f.u.cname, f.loc),
             { own = (if has || plain_ = [] || not made then Some pair else None); copy = (if copied c then Some (not pair) else None) })) tests,
              !found)
      with Unsure -> None
    else None in
  List.filter_map one (family deciding (Hashtbl.fold (fun c _ l -> c :: l) of_class []))

(* the fields *)
let field (deciding : deciding) () =
  let { st; file_of; every; every_expr; texts; attributes; _ } = deciding in
  let hinted = Hashtbl.create 8 and patterns = Hashtbl.create 8 in
  let rec pattern (p : A.pattern) = match p.p with
    | A.MatchClass (_, ps, ns, qs) -> List.iter (fun n -> Hashtbl.replace patterns n ()) ns; List.iter pattern (ps @ qs)
    | A.MatchSequence ps | A.MatchOr ps | A.MatchMapping (_, ps, _) -> List.iter pattern ps
    | A.MatchAs (Some q, _) -> pattern q
    | _ -> () in
  List.iter (fun (_, (s : A.stmt)) -> match s.s with
      | A.ClassDef c -> List.iter (fun (s : A.stmt) -> match s.s with A.AnnAssign ({ desc = A.Name n; _ }, _, _, _) -> Hashtbl.replace hinted n () | _ -> ()) (stmts c.cbody)
      | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> pattern c.pattern) cases
      | _ -> ()) every;
  (* (a text may name a field: `"{0.data}"`, `"data"` of __slots__, __match_args__ or attrgetter) *)
  let word n t =
    let k = String.length n and l = String.length t in
    let part i = i >= 0 && i < l && (match t.[i] with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | c -> Char.code c >= 128) in
    let rec at i = i + k <= l && (String.sub t i k = n && not (part (i - 1)) && not (part (i + k)) || at (i + 1)) in
    at 0 in
  let written n = Hashtbl.mem patterns n || Hashtbl.mem hinted n || st.all_index || Hashtbl.mem attributes "Formatter" || List.exists (word n) texts in
  let by_name = Hashtbl.create 32 in
  Hashtbl.iter (fun k _ -> match k with
      | Field (c, _, f) when not (List.mem c (Option.value (Hashtbl.find_opt by_name f) ~default:[])) ->
        Hashtbl.replace by_name f (c :: Option.value (Hashtbl.find_opt by_name f) ~default:[])
      | _ -> ()) st.places;
  (* Whether each object of a class has the field before anything can read it: its `__init__` sets it by a statement of its own,
     and hands the object to nothing before that. An error for one without it would say the new name *)
  let set_first c f =
    not (Hashtbl.mem attributes "__new__" || Hashtbl.mem st.methods_named "__new__") &&
    match List.find_map (fun d -> match Hashtbl.find_all st.classes.(d).methods "__init__" with [] -> None | l -> Some l) (mro deciding c) with
    | Some [ id ] -> (match st.fns.(id).body with
        | Def d when d.decorators = [] ->
          let self = self_name st.fns.(id) in
          let rec quiet (e : A.expr) = match e.desc with
            | A.Name n -> n <> self && n <> "super"
            | A.Attribute ({ desc = A.Name n; _ }, x) when n = self -> x <> f && not (Hashtbl.mem st.methods_named x)
            | _ -> List.for_all quiet (W.children e) in
          let rec go = function
            | [] -> false
            | (s : A.stmt) :: rest -> match s.s with
              | A.Assign ([ { desc = A.Attribute ({ desc = A.Name n; _ }, x); _ } ], v) when n = self && x = f -> quiet v
              | A.Return _ -> false
              | _ -> List.for_all (fun (s : A.stmt) -> (match s.s with A.Return _ | A.FunctionDef _ | A.ClassDef _ -> false | _ -> true)
                                                       && List.for_all quiet (evaluated s)) (stmts [ s ]) && go rest in
          go d.body
        | _ -> false)
    | _ -> false in
  let shape c f = match held deciding (Field (c, 0, f)) with
    | Top -> raise Unsure
    | Of s -> List.sort_uniq compare (List.map type_of_atom (S.elements (S.remove None_ s))) in
  let one f cs =
    let cs = List.filter (fun c -> held deciding (Field (c, 0, f)) <> none) cs in
    let differs fam = match fam with c :: rest -> List.exists (fun d -> shape d f <> shape c f) rest | [] -> false in
    List.iter (fun fam ->
        try
          if List.compare_length_with fam 1 > 0 && differs fam then begin
            if not (List.for_all (usable deciding) fam) || Hashtbl.mem st.by_name f || Hashtbl.mem st.wild_read f
               (* (a standard module that names the attribute does it of the objects that it is given) *)
               || (Hashtbl.mem st.lib_reads f || Hashtbl.mem st.lib_stores f) && List.exists (fun c -> Hashtbl.mem st.left c || Hashtbl.mem st.strange c) fam
               || Hashtbl.mem st.wild_stored f || Hashtbl.mem st.deleted f || held deciding (Wild f) <> none || written f
               || Hashtbl.find_all st.methods_named f <> [] || Hashtbl.fold (fun k (p : place) any -> any || (match k with Cattr (_, n) -> n = f && p.v <> none | _ -> false)) st.places false
               || List.exists (fun c -> shape c f = [] || st.classes.(c).made && not (set_first c f)) fam then raise Unsure;
            let top = match List.filter (fun c -> List.for_all (fun d -> List.mem c (mro deciding d)) fam) fam with [ c ] -> shape c f | _ -> raise Unsure in
            let shapes = List.filter (( <> ) top) (List.sort_uniq compare (List.map (fun c -> shape c f) fam)) in
            let name s = if s = top then None else
                Some (Names.hidden (Printf.sprintf "own%d_%s" (Option.get (List.find_index (( = ) s) shapes)) f)) in
            let found = List.filter_map (fun ((u : unit_in), (e : A.expr)) -> match e.desc with
                | A.Attribute (o, n) when n = f ->
                  (match value deciding u o with
                   | None -> if missed deciding u o then raise Unsure else None
                   | Some Top -> raise Unsure
                   | Some (Of s) ->
                     let names = List.sort_uniq compare (List.map (function
                         | Obj (c, _) when List.mem c fam -> name (shape c f)
                         | Obj (c, _) when List.exists (related deciding c) fam -> raise Unsure
                         | _ -> None) (S.elements s)) in
                     (match names with
                      | [] | [ None ] -> None
                      | [ Some n ] -> Some ((Hashtbl.find file_of u.cname, e.loc), n)
                      | _ -> raise Unsure))
                | _ -> None) every_expr in
            List.iter (fun (k, n) -> Hashtbl.replace Syntax.Diag.shown_names n f; Hashtbl.replace fields k n) found
          end
        with Unsure -> ()) (family deciding cs) in
  Hashtbl.iter (fun f cs -> try one f cs with Unsure -> ()) by_name

let decide (units : unit_in list) =
  let st = Option.get !plain_state in
  let own = List.filter (fun (u : unit_in) -> not u.std) units in
  let file_of = Hashtbl.create 8 in
  List.iter (fun (u : unit_in) -> Hashtbl.replace file_of u.cname u.display) own;
  let every = List.concat_map (fun (u : unit_in) -> List.map (fun s -> (u, s)) (stmts u.ast.body)) own in
  let every_expr = List.concat_map (fun (u, s) -> List.map (fun e -> (u, e)) (exprs s)) every in
  (* The places of code that runs, as far as the solving says: one there without a set is one that it passed over, and so not sure *)
  let run = Hashtbl.create 256 in
  let reached =
    let t = Hashtbl.create 64 in
    for id = 0 to st.nfns - 1 do let f = st.fns.(id) in if f.reached then Hashtbl.replace t (f.u.cname, f.loc) () done;
    fun (u : unit_in) loc -> Hashtbl.mem t (u.cname, loc) in
  let rec runs u (e : A.expr) =
    Hashtbl.replace run (u.cname, e.loc) ();
    match e.desc with
    | A.Lambda (a, b) -> List.iter (runs u) (a.defaults @ List.filter_map Fun.id a.kw_defaults); if reached u e.loc then runs u b
    | _ -> List.iter (runs u) (W.children e) in
  let rec run_stmt u (s : A.stmt) =
    List.iter (runs u) (evaluated s);
    match s.s with
    | A.FunctionDef f -> if reached u s.sloc then List.iter (run_stmt u) f.body
    | A.ClassDef c -> List.iter (run_stmt u) c.cbody
    | _ -> List.iter (List.iter (run_stmt u)) (W.blocks s) in
  List.iter (fun (u : unit_in) -> List.iter (run_stmt u) u.ast.body) own;
  let texts = List.filter_map (fun (_, (e : A.expr)) -> match e.desc with A.Constant (A.Str t) -> Some t | _ -> None)
      (List.concat_map (fun (u, (s : A.stmt)) -> match s.s with A.Expr { desc = A.Constant _; _ } -> [] | _ -> List.map (fun e -> (u, e)) (exprs s)) every) in
  let attributes = Hashtbl.create 64 in
  List.iter (fun (_, (e : A.expr)) -> match e.desc with A.Attribute (_, n) -> Hashtbl.replace attributes n () | _ -> ()) every_expr;
  let bound = Hashtbl.create 8 in
  let deciding = { units; st; file_of; every; every_expr; run; texts; attributes; bound } in
  List.iter (fun n -> List.iter (fun (ms, sites) ->
      List.iter (fun (k, m) -> Hashtbl.replace methods k m) ms;
      List.iter (fun k -> Hashtbl.replace calls k ()) sites) (index deciding n)) index_methods;
  (* (pickle writes a field's name) *)
  if not (List.exists (fun (u : unit_in) -> List.mem u.py [ "pickle"; "_dyn_pickle"; "copyreg" ]) units) then field deciding ()

(* The functions and methods of dynamic code that no call reaches by the sets, though the program says their names (`g.setup(data)` of another
   class, or behind a test that lets nothing through: `if data is not None: self.setup(data)` where no call gives any data). Unreached goes
   by the names alone. Such a body is checked as one that anything may call, and what it stores then decides types: a parameter that no call gives a value is an Any,
   and so is all that it is stored to. Only those that store into an attribute or an item: another does nothing to a type that is worth a load *)
let idle_defs (states : state list) =
  let reached = Hashtbl.create 64 in
  (* (a def's copies, for a constant or for a type, are made of its body as it is after this pass: a call of one is a call of it) *)
  let written = A.in_class_copy in
  List.iter (fun st -> for id = 0 to st.nfns - 1 do
                let f = st.fns.(id) in
                if f.reached || f.opened || f.as_value then Hashtbl.replace reached (f.u.cname, written f.loc) () done) states;
  let rec stores (t : A.expr) = match t.desc with
    | A.Attribute _ | A.Subscript _ -> true
    | A.Tuple ts | A.List ts -> List.exists stores ts
    | A.Starred x -> stores x
    | _ -> false in
  (* (one whose hints are all there says what it stores, called or not, and is typed code's: tests/marker_test.py) *)
  let hinted f (d : A.funcdef) =
    let own = d.fargs.posonlyargs @ d.fargs.args in
    let own = if f.cls <> None then (match own with _ :: r -> r | [] -> []) else own in
    d.returns <> None && List.for_all (fun (a : A.arg) -> a.annotation <> None) (own @ d.fargs.kwonlyargs @ Option.to_list d.fargs.vararg @ Option.to_list d.fargs.kwarg) in
  let st = List.hd states in
  for id = 0 to st.nfns - 1 do
    let f = st.fns.(id) in
    match f.body with
    | Def d when not (hinted f d) && not (Hashtbl.mem reached (f.u.cname, written f.loc) || f.ext || f.u.std || f.gen || f.is_async) && of_dynamic_code f.u
                 && f.kind = Plain && d.decorators = [] && not (special f.name || List.mem f.name Unreached.called_by_runtime)
                 && (match f.parent with None -> true | Some p -> (match st.fns.(p).body with Module _ -> true | _ -> false))
                 && (match f.cls with Some c -> let k = st.classes.(c) in k.top && not (k.opaque || k.outside || k.enum) | None -> true)
                 && not (Hashtbl.mem methods (f.u.display, f.loc)) ->
      let body = stmts d.body in
      (* (of a class with copies, each for some of the places that make its objects, any: it may call what has copies for the others) *)
      if (match f.cls with Some c -> Class_copies.has_copies f.u.display st.classes.(c).cloc | None -> false) || List.exists (fun (s : A.stmt) -> match s.s with
          | A.Assign (ts, _) -> List.exists stores ts
          | A.AugAssign (t, _, _) | A.AnnAssign (t, _, Some _, _) | A.For (t, _, _, _) -> stores t
          | _ -> false) body
         && not (List.exists (fun (s : A.stmt) -> match s.s with A.Global _ | A.Nonlocal _ -> true | _ -> false) body) then
        Hashtbl.replace idle (f.u.display, f.loc) ()
    | _ -> ()
  done

(* After the first solving: whether the program is to be loaded again, with something apart *)
let found (units : unit_in list) =
  (not (!off || !barred || !decided || !Const_params.off || not convert || Sys.getenv_opt "SNAKEHEAD_FLOW_SHOW" <> None)) && begin
    decided := true;
    if !solved && !plain_state <> None then begin
      decide units;
      idle_defs (Option.to_list !plain_state @ Option.to_list !full_state)
    end;
    if !Dynamic.why then begin
      Hashtbl.iter (fun (f, (l : A.loc)) m -> prerr_endline (Printf.sprintf "apart: %s:%d: %s" f l.line
                                                               (String.concat " and " (List.filter_map (function (what, Some t) -> Some (what ^ (if t then " for tuples" else " for the others")) | (_, None) -> None)
                                                                                         [ ("the def", m.own); ("a copy", m.copy) ])))) methods;
      Hashtbl.iter (fun (f, (l : A.loc)) n -> prerr_endline (Printf.sprintf "apart: %s:%d:%d: the field %s" f l.line (l.col + 1) n)) fields;
      Hashtbl.iter (fun (f, (l : A.loc)) () -> prerr_endline (Printf.sprintf "apart: %s:%d: no call comes to it" f l.line)) idle
    end;
    any ()
  end
