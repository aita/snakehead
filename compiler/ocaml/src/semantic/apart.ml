(* SPDX-License-Identifier: MIT *)
(* What one name of a class holds or takes of two kinds, apart (docs/design/flow-types.md, 12), for dynamic code whose types are looked for.

   - [__getitem__] and [__setitem__] that ask `isinstance(i, tuple)` of their index: `m[x, y]` an item and `m[i]` a row. The method
     is for one of the two and a copy for the other, each without the test, and an index whose kind is known calls the one
     for it. So each has types of its own, where one method would take and give anything.
   - A field that the objects of a class and those of one below it hold with values of other types (an array, a list of
     arrays), each set by its own class's code: two fields.

   Both are found from the sets of the first load's solving (Flow.values: what the object and the index of each place are), and
   made in the trees of the next loads, before any type is looked for; the solver then runs again, on the program so
   written. A set is an upper bound, so what is done here is what every run does. Where one place of a name is
   not sure (an object or an index of either kind, or of any), all of it stays as it is written. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk
module O = Syntax.Overloads
open Flow

let off = ref (Sys.getenv_opt "SNAKEHEAD_APART" = Some "0")

let copy_no = A.first_constant_copy + 40   (* (above those of a function for its calls' constants, Const_params) *)
let copy_of n = O.variant copy_no n
let index_methods = [ "__getitem__"; "__setitem__" ]
let is_copy n = List.exists (fun m -> n = copy_of m) index_methods

(* What an index method becomes: the test's answer in the def as it is, None where the def goes; and in the copy, if there is one *)
type method_ = { own : bool option; copy : bool option }

(* Lifetime of these: one program. By the file as errors name it, and the place in it *)
let methods : (string * A.loc, method_) Hashtbl.t = Hashtbl.create 4
let calls : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 16
let fields : (string * A.loc, string) Hashtbl.t = Hashtbl.create 16
let decided = ref false
let barred = ref false   (* (while a program is loaded that has to stay as it is: Class_consts.Together) *)
let forget () = Hashtbl.reset methods; Hashtbl.reset calls; Hashtbl.reset fields
let reset () = forget (); decided := false
let any () = Hashtbl.length methods + Hashtbl.length fields > 0

(* `isinstance(p, tuple)` *)
let asks p (e : A.expr) = match e.desc with
  | A.Call ({ desc = A.Name "isinstance"; _ }, [ { desc = A.Name n; _ }; { desc = A.Name "tuple"; _ } ], []) -> n = p
  | _ -> false

let rec inside (e : A.expr) = e :: List.concat_map inside (W.children e)
let rec exprs (s : A.stmt) =
  List.concat_map inside (W.own_exprs s @ (match s.s with
      | A.Delete ts -> ts
      | A.FunctionDef f -> f.decorators @ f.fargs.defaults @ List.filter_map Fun.id f.fargs.kw_defaults
      | A.ClassDef c -> c.cdecorators @ c.bases
      | A.Match (x, cases) -> x :: List.concat_map (fun (c : A.match_case) -> W.pattern_exprs c.pattern @ Option.to_list c.guard) cases
      | _ -> []))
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

let module_ ~file (m : A.module_) : A.module_ =
  let here t = Hashtbl.fold (fun (f, _) _ any -> any || f = file) t false in
  if not (here methods || here calls || here fields) then m
  else begin
    let called (o : A.expr) n (loc : A.loc) xs = A.mk (A.Call (A.mk (A.Attribute (o, copy_of n)) { loc with end_line = o.loc.end_line; end_col = o.loc.end_col + 1 }, xs, [])) loc in
    let marked (e : A.expr) = Hashtbl.mem calls (file, e.loc) in
    let expr (e : A.expr) = match e.desc with
      | A.Attribute (o, _) when Hashtbl.mem fields (file, e.loc) -> { e with desc = A.Attribute (o, Hashtbl.find fields (file, e.loc)) }
      | _ -> e in
    (* (an index read; one that is stored to is the statement's) *)
    let rec reads (e : A.expr) =
      Syntax.Ctxmgr.map_expr (fun (e : A.expr) -> match e.desc with A.Subscript (o, i) when marked e -> called o "__getitem__" e.loc [ i ] | _ -> e) e
    and target (t : A.expr) = match t.desc with
      | A.Subscript (o, i) -> { t with desc = A.Subscript (reads o, reads i) }
      | A.Attribute (o, n) -> { t with desc = A.Attribute (reads o, n) }
      | A.Tuple ts -> { t with desc = A.Tuple (List.map target ts) }
      | A.List ts -> { t with desc = A.List (List.map target ts) }
      | A.Starred x -> { t with desc = A.Starred (target x) }
      | _ -> t in
    let count = ref 0 in
    let temp loc = incr count; A.mk (A.Name (Names.hidden (Printf.sprintf "put%d" !count))) loc in
    let simple (e : A.expr) = match e.desc with A.Name _ | A.Constant _ -> true | _ -> false in
    let store (s : A.stmt) (t : A.expr) v = match t.desc with
      | A.Subscript (o, i) when marked t -> { s with s = A.Expr (called (reads o) "__setitem__" t.loc [ reads i; v ]) }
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
      | A.Subscript (o, i) when not (simple v && simple o && simple i) ->
        let x = temp v.loc in
        [ { s with s = A.Assign ([ x ], v) }; store s t x ]
      | _ -> [ store s t v ] in
    let rec block b = List.concat_map stmt b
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
        let f = { f with body = block f.body } in
        (match Hashtbl.find_opt methods (file, s.sloc) with
         | None -> [ { s with s = A.FunctionDef f } ]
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
      | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = block c.cbody } } ]
      | A.If _ | A.While _ | A.Try _ | A.Match _ ->
        (* (the expressions of the statement itself: its blocks have had theirs) *)
        let s = W.map_blocks block s in
        [ (match s.s with
              | A.If (c, a, b) -> { s with s = A.If (reads c, a, b) }
              | A.While (c, a, b) -> { s with s = A.While (reads c, a, b) }
              | A.Match (x, cases) -> { s with s = A.Match (reads x, List.map (fun (c : A.match_case) -> { c with guard = Option.map reads c.guard }) cases) }
              | _ -> s) ]
      | _ -> [ Syntax.Ctxmgr.map_stmt (fun (e : A.expr) -> match e.desc with A.Subscript (o, i) when marked e -> called o "__getitem__" e.loc [ i ] | _ -> e) s ] in
    { A.body = block (List.map (Syntax.Ctxmgr.map_stmt expr) m.body) }
  end

(* -- what to put apart -- *)

(* What a set says of an index: whether it may be a tuple, and whether it may be another built-in value; None: not sure *)
let kinds = function
  | Top -> None
  | Of s ->
    if S.for_all (function Tup _ | Int | Bool | Float | Str | Bytes | None_ -> true | _ -> false) s
    then Some (S.exists (function Tup _ -> true | _ -> false) s, S.exists (function Tup _ -> false | _ -> true) s)
    else None

exception Unsure

(* What a field's value is, as far as two fields differ: objects of two classes meet in a class above both *)
let type_of_atom = function
  | Obj _ -> "object"
  | Fn _ | Bound _ | Bound_cls _ | Cls _ | Iter _ | Exc _ | Not_impl -> raise Unsure
  | Arr floats -> if floats then "array of floats" else "array of ints"
  | a -> type_name a

let decide (units : unit_in list) =
  let st = Option.get !plain_state in
  let own = List.filter (fun (u : unit_in) -> not u.std) units in
  let file_of = Hashtbl.create 8 in
  List.iter (fun (u : unit_in) -> Hashtbl.replace file_of u.cname u.display) own;
  let value (u : unit_in) (e : A.expr) = Hashtbl.find_opt st.values (u.cname, e.loc) in
  let held k = match Hashtbl.find_opt st.places k with Some p -> p.v | None -> none in
  let mro c = st.classes.(c).mro in
  let related c d = List.mem c (mro d) || List.mem d (mro c) in
  let every = List.concat_map (fun (u : unit_in) -> List.map (fun s -> (u, s)) (stmts u.ast.body)) own in
  let every_expr = List.concat_map (fun (u, s) -> List.map (fun e -> (u, e)) (exprs s)) every in
  (* the classes with those that they are related to, all the way *)
  let family cs =
    let rec grow acc = let more = List.filter (fun c -> not (List.mem c acc) && List.exists (related c) acc) cs in if more = [] then acc else grow (more @ acc) in
    let rec go = function [] -> [] | c :: _ as left -> let f = grow [ c ] in f :: go (List.filter (fun c -> not (List.mem c f)) left) in
    go cs in
  let usable c = let k = st.classes.(c) in not (k.opaque || k.outside || k.enum || k.cu.std) && k.top in

  (* the methods of an index *)
  let index name =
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
              && not (List.exists (fun n -> Const_params.bound_inside d.body n) [ p.name; "isinstance"; "tuple" ]) then Some p.name else None
         | _ -> None)
      | _ -> None in
    let param id = match st.fns.(id).body with
      | Def d -> (match params d.fargs with _ :: (p : A.arg) :: _ -> kinds (held (Var (id, p.name))) | _ -> None)
      | _ -> None in
    let one family =
      let tests, plain_ = List.partition (fun c -> let id = Hashtbl.find of_class c in id >= 0 && with_test id <> None) family in
      if tests <> [] then
        try
          if not (List.for_all usable family) || List.exists (fun c -> Hashtbl.find of_class c < 0) family then raise Unsure;
          let kinds_of c = match param (Hashtbl.find of_class c) with Some k -> k | None -> raise Unsure in
          let any f cs = List.exists (fun c -> f (kinds_of c)) cs in
          (* the kind of the def under the method's own name: that of the methods without the test, else a tuple *)
          let pair = match any fst plain_, any snd plain_ with
            | true, true -> raise Unsure
            | true, false -> true | false, true -> false
            | false, false -> any fst tests in
          let copied c = let t, o = kinds_of c in if pair then o else t in
          let made = List.exists copied tests in
          (* (an object without an __iter__ is gone through by ints, which no place of an index says) *)
          if made && (List.exists (fun (_, (e : A.expr)) -> match e.desc with A.Attribute (_, n) -> n = name | _ -> false) every_expr
                      || Hashtbl.mem st.by_name name
                      || pair && Hashtbl.fold (fun c () any -> any || List.exists (fun d -> List.mem d (mro c)) family) st.gone_through false) then raise Unsure;
          (* the class whose def an object's index calls *)
          let target c = List.find_opt (fun d -> Hashtbl.mem of_class d) (mro c) in
          let found = ref [] in
          let site (u : unit_in) (e : A.expr) ~movable =
            match e.desc with
            | A.Subscript (o, i) ->
              (match value u o with
               | None | Some Top -> ()   (* (never run; or of what is nowhere among such places: the methods' sets hold anything else) *)
               | Some (Of s) ->
                 let ours = function Obj (c, _) -> (match target c with Some d -> List.mem d family | None -> false) | _ -> false in
                 if made && S.exists ours s then
                   match Option.bind (value u i) kinds with
                   | Some (true, false) when pair -> ()
                   | Some (false, true) when not pair -> ()
                   | Some (false, false) -> ()
                   | Some (a, b) when a <> b && movable
                                      && S.for_all (function Obj (c, _) as x -> ours x && (match target c with Some d -> List.mem d tests && copied d | None -> false) | _ -> false) s ->
                     found := (Hashtbl.find file_of u.cname, e.loc) :: !found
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
    List.filter_map one (family (Hashtbl.fold (fun c _ l -> c :: l) of_class [])) in

  (* the fields *)
  let field () =
    let by_name = Hashtbl.create 32 in
    Hashtbl.iter (fun k _ -> match k with
        | Field (c, _, f) when not (List.mem c (Option.value (Hashtbl.find_opt by_name f) ~default:[])) ->
          Hashtbl.replace by_name f (c :: Option.value (Hashtbl.find_opt by_name f) ~default:[])
        | _ -> ()) st.places;
    let shape c f = match held (Field (c, 0, f)) with
      | Top -> raise Unsure
      | Of s -> List.sort_uniq compare (List.map type_of_atom (S.elements (S.remove None_ s))) in
    let one f cs =
      let cs = List.filter (fun c -> held (Field (c, 0, f)) <> none) cs in
      let differs fam = match fam with c :: rest -> List.exists (fun d -> shape d f <> shape c f) rest | [] -> false in
      List.iter (fun fam ->
          try
            if List.compare_length_with fam 1 > 0 && differs fam then begin
              if not (List.for_all usable fam) || Hashtbl.mem st.by_name f || Hashtbl.mem st.lib_reads f || Hashtbl.mem st.lib_stores f || Hashtbl.mem st.wild_read f
                 || Hashtbl.mem st.wild_stored f || Hashtbl.mem st.deleted f || held (Wild f) <> none
                 || Hashtbl.find_all st.methods_named f <> [] || Hashtbl.fold (fun k (p : place) any -> any || (match k with Cattr (_, n) -> n = f && p.v <> none | _ -> false)) st.places false
                 || List.exists (fun c -> shape c f = []) fam then raise Unsure;
              let top = match List.filter (fun c -> List.for_all (fun d -> List.mem c (mro d)) fam) fam with [ c ] -> shape c f | _ -> raise Unsure in
              let shapes = List.filter (( <> ) top) (List.sort_uniq compare (List.map (fun c -> shape c f) fam)) in
              let name s = if s = top then None else
                  Some (Names.hidden (Printf.sprintf "own%d_%s" (Option.get (List.find_index (( = ) s) shapes)) f)) in
              let found = List.filter_map (fun ((u : unit_in), (e : A.expr)) -> match e.desc with
                  | A.Attribute (o, n) when n = f ->
                    (match value u o with
                     | None -> None
                     | Some Top -> raise Unsure
                     | Some (Of s) ->
                       let names = List.sort_uniq compare (List.map (function
                           | Obj (c, _) when List.mem c fam -> name (shape c f)
                           | Obj (c, _) when List.exists (related c) fam -> raise Unsure
                           | _ -> None) (S.elements s)) in
                       (match names with
                        | [] | [ None ] -> None
                        | [ Some n ] -> Some ((Hashtbl.find file_of u.cname, e.loc), n)
                        | _ -> raise Unsure))
                  | _ -> None) every_expr in
              List.iter (fun (k, n) -> Hashtbl.replace Syntax.Diag.shown_names n f; Hashtbl.replace fields k n) found
            end
          with Unsure -> ()) (family cs) in
    Hashtbl.iter (fun f cs -> try one f cs with Unsure -> ()) by_name in
  List.iter (fun n -> List.iter (fun (ms, sites) ->
      List.iter (fun (k, m) -> Hashtbl.replace methods k m) ms;
      List.iter (fun k -> Hashtbl.replace calls k ()) sites) (index n)) index_methods;
  (* (pickle writes a field's name) *)
  if not (List.exists (fun (u : unit_in) -> List.mem u.py [ "pickle"; "_dyn_pickle"; "copyreg" ]) units) then field ()

(* After the first solving: whether the program is to be loaded again, with something apart *)
let found (units : unit_in list) =
  (not (!off || !barred || !decided || !Const_params.off || not convert || Sys.getenv_opt "SNAKEHEAD_FLOW_SHOW" <> None)) && begin
    decided := true;
    if !solved && !plain_state <> None then decide units;
    if !Dynamic.why then begin
      Hashtbl.iter (fun (f, (l : A.loc)) m -> prerr_endline (Printf.sprintf "apart: %s:%d: %s" f l.line
                                                               (String.concat " and " (List.filter_map (function (what, Some t) -> Some (what ^ (if t then " for tuples" else " for the others")) | (_, None) -> None)
                                                                                         [ ("the def", m.own); ("a copy", m.copy) ])))) methods;
      Hashtbl.iter (fun (f, (l : A.loc)) n -> prerr_endline (Printf.sprintf "apart: %s:%d:%d: the field %s" f l.line (l.col + 1) n)) fields
    end;
    Hashtbl.length methods + Hashtbl.length fields > 0
  end
