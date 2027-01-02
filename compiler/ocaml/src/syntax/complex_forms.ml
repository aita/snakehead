(* SPDX-License-Identifier: MIT *)
(* complex, which is a class of stdlib/snakehead_complex.py: a module that has a complex literal, or names the built-in,
   imports it.

       2j                 _snk_imaginary(2.0), a function
       complex(x)         _snk_make_complex(x), a function (a string's text, a complex number as it is)
       complex(x, y)      _snk_complex_pair(x, y), one of two numbers
       complex            the class, elsewhere (a hint, isinstance())

   And the powers whose result is no complex number: x ** y where x is a square, a sum of squares, an abs()... or y a
   whole number. Another one of floats is a complex number for a negative x: dynamic code's own power asks it, for which
   the module imports complex too; one in typed code stays C's, a nan. *)

module A = Ast
module W = Ast_walk

let module_name = "snakehead_complex"
let literal_name = "_snk_imaginary"
let maker = "_snk_make_complex"
let of_two = "_snk_complex_pair"

(* The powers that are floats where their operands are, by file and place; and dynamic code's others. Lifetime: one program
   (Front.load_program). *)
let real_powers : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 16
let open_powers : (string * A.loc, unit) Hashtbl.t = Hashtbl.create 16
(* The other function's places ([both]): within Ast.constant_copies_apart, as either function may be written again for what its calls pass. [place]:
   that of a power as the tables have it, in whichever of these copies it is read *)
let copy = A.constant_copies_apart - 2
let in_copy (l : A.loc) =
  let k = l.col / A.copy_columns mod A.loop_copies in
  (if k < A.first_constant_copy then k else (k - A.first_constant_copy) mod A.constant_copies_apart) = copy
let place l = if in_copy l then A.copied copy (A.written l) else A.written l

(* A float as a literal *)
let text f = let s = Printf.sprintf "%.17g" f in if String.exists (fun c -> c = '.' || c = 'e' || c = 'n') s then s else s ^ ".0"

let rec whole (e : A.expr) = match e.desc with
  | A.Constant (A.Int _ | A.Bool _) -> true
  | A.Constant (A.Float (f, _)) -> Float.is_integer f
  | A.UnaryOp ((A.USub | A.UAdd), x) -> whole x
  | _ -> false

(* Whether e is a number that is not negative, or a nan: [given] the values that a variable of the function gets, where they are known *)
let not_negative (given : string -> A.expr list option) (e : A.expr) =
  let rec go seen (e : A.expr) = match e.desc with
    | A.Constant (A.Int _ | A.Float _ | A.Bool _) -> true
    | A.BinOp ({ desc = A.Name x; _ }, A.Mult, { desc = A.Name y; _ }) when x = y -> true
    | A.BinOp (_, A.Pow, { desc = A.Constant (A.Int n); _ }) -> (match int_of_string_opt n with Some n -> n mod 2 = 0 | None -> false)
    | A.BinOp (x, (A.Add | A.Mult | A.Div | A.FloorDiv | A.Mod | A.Pow), y) -> go seen x && go seen y
    | A.UnaryOp (A.UAdd, x) -> go seen x
    | A.Call ({ desc = A.Name ("abs" | "len"); _ }, [ _ ], []) -> true
    | A.Call ({ desc = A.Name ("float" | "int" | "round"); _ }, [ x ], []) -> go seen x
    | A.Call ({ desc = A.Name "max"; _ }, (_ :: _ :: _ as xs), []) -> List.exists (fun (x : A.expr) -> match x.desc with A.Constant _ -> go seen x | _ -> false) xs
    | A.Call ({ desc = A.Name "min"; _ }, (_ :: _ :: _ as xs), []) -> List.for_all (go seen) xs
    | A.Call ({ desc = A.Attribute ({ desc = A.Name "math"; _ }, ("sqrt" | "exp" | "hypot" | "fabs" | "dist" | "cosh" | "exp2")); _ }, _, _) -> true
    | A.Call ({ desc = A.Name ("sqrt" | "hypot" | "fabs"); _ }, _, _) -> true
    | A.IfExp (_, x, y) -> go seen x && go seen y
    | A.Name x when List.mem x seen -> true
    | A.Name x -> (match given x with Some (_ :: _ as vs) -> List.for_all (go (x :: seen)) vs | _ -> false)
    | _ -> false in
  go [] e

(* The values that each variable of a scope is assigned; None of one that something else binds *)
let values_of (params : string list) (body : A.stmt list) =
  let given : (string, A.expr) Hashtbl.t = Hashtbl.create 16 and others = Hashtbl.create 16 in
  let other n = Hashtbl.replace others n () in
  List.iter other params;
  let rec target (t : A.expr) (v : A.expr option) = match t.desc, v with
    | A.Name n, Some v -> Hashtbl.add given n v
    | (A.Tuple xs | A.List xs), Some { desc = A.Tuple vs | A.List vs; _ } when List.length xs = List.length vs ->
      List.iter2 (fun x v -> target x (Some v)) xs vs
    | _ -> List.iter other (W.target_names t) in
  let rec shared (s : A.stmt) = match s.s with
    | A.Nonlocal ns -> List.iter other ns
    | A.FunctionDef f -> List.iter shared f.body
    | A.ClassDef c -> List.iter shared c.cbody
    | _ -> List.iter (List.iter shared) (W.blocks s) in
  let rec stmt (s : A.stmt) =
    List.iter (fun e -> List.iter other (W.walrus_in e)) (W.own_exprs s);
    (match s.s with
     | A.Assign (ts, v) -> List.iter (fun t -> target t (Some v)) ts
     | A.AnnAssign (t, _, v, _) -> if v <> None then target t v
     | A.AugAssign (t, op, v) -> target t (Some { v with desc = A.BinOp (t, op, v) })
     | A.For (t, _, _, _) -> target t None
     | A.With (items, _) -> List.iter (fun (i : A.withitem) -> Option.iter (fun t -> target t None) i.optional_vars) items
     | A.Delete ts -> List.iter (fun t -> target t None) ts
     | A.Global ns | A.Nonlocal ns -> List.iter other ns
     | A.FunctionDef f -> other f.fname; List.iter shared f.body
     | A.ClassDef c -> other c.cname; List.iter shared c.cbody
     | A.Import als | A.ImportFrom (_, als, _) -> List.iter (fun (a : A.alias) -> other (Option.value a.asname ~default:a.aname)) als
     | A.Try (_, hs, _, _) -> List.iter (fun (h : A.handler) -> Option.iter other h.hname) hs
     | A.Match (_, cases) -> List.iter (fun (c : A.match_case) -> List.iter other (W.pattern_names c.pattern)) cases
     | _ -> ());
    match s.s with A.FunctionDef _ | A.ClassDef _ -> () | _ -> List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt body;
  fun n -> if Hashtbl.mem others n then None else match Hashtbl.find_all given n with [] -> None | vs -> Some vs

(* Notes the powers of a module that are floats, and says whether another one is there, or pow() *)
let note_powers ~dynamic (body : A.stmt list) =
  let open_ = ref false in
  let scope params (body : A.stmt list) =
    let given = lazy (values_of params body) in
    let rec stmt (s : A.stmt) =
      let power loc x y =
        if whole y || not_negative (fun n -> (Lazy.force given) n) x then Hashtbl.replace real_powers (!Diag.file, loc) ()
        else begin
          open_ := true;
          if dynamic then Hashtbl.replace open_powers (!Diag.file, loc) ()
        end in
      List.iter (fun e -> ignore (W.exists_expr (fun (e : A.expr) ->
          (match e.desc with
           | A.BinOp (x, A.Pow, y) -> power e.loc x y
           | A.Name "pow" | A.Attribute (_, ("pow" | "__pow__" | "ipow")) -> open_ := true
           | _ -> ()); false) e)) (W.own_exprs s);
      (match s.s with
       | A.AugAssign (x, A.Pow, y) -> power s.sloc x y
       | A.ImportFrom (Some "operator", _, _) -> open_ := true
       | _ -> ());
      match s.s with A.FunctionDef _ | A.ClassDef _ -> () | _ -> List.iter (List.iter stmt) (W.blocks s) in
    List.iter stmt body in
  let rec defs (s : A.stmt) = match s.s with
    | A.FunctionDef f ->
      let a = f.fargs in
      scope (List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg)) f.body;
      List.iter defs f.body
    | A.ClassDef c -> scope [] c.cbody; List.iter defs c.cbody
    | _ -> List.iter (List.iter defs) (W.blocks s) in
  scope [] body;
  List.iter defs body;
  !open_

(* -- a loop with such a power, first as one of floats --------------------------------------

   The result of a power that may be a complex number is an Any, and so is what is computed of it. A function that only
   computes, with such a power in a loop, is written twice:

       def total(xs, p):                      def _snk_real_total(xs, p):
           try:                                   s = 0.0
               return _snk_real_total(xs, p)      for x in xs:
           except Exception:                          s += x ** p if x >= 0.0 else _snk_not_real(x)
               pass                               return s
           s = 0.0
           for x in xs: s += x ** p
           return s

   the other one's powers floats, and it raises where one is none. As it changes nothing but its own variables, the function
   itself then runs from its start, as it does after any other exception, which it raises again. What runs code of the
   program's, or holds an Any, is no such function: Semantic.Real_loops takes the first try away again. *)

let real_prefix = "_snk_real_"
let is_real = String.starts_with ~prefix:real_prefix
let not_real = "_snk_not_real"

let computes = [ "abs"; "len"; "range"; "min"; "max"; "sum"; "float"; "int"; "enumerate"; "zip"; "reversed"; "round"; "divmod" ]

let real_loop ~binds (f : A.funcdef) =
  let a = f.fargs in
  let params = List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args) in
  let own = Hashtbl.create 16 in
  List.iter (fun n -> Hashtbl.replace own n ()) params;
  Hashtbl.iter (fun n () -> Hashtbl.replace own n ()) (W.assigned_names f.body);
  let rec pure (e : A.expr) = match e.desc with
    | A.Name _ | A.Constant (A.Int _ | A.Float _ | A.Bool _ | A.None_) -> true
    | A.BinOp _ | A.UnaryOp _ | A.BoolOp _ | A.Compare _ | A.IfExp _ | A.Subscript _ | A.Tuple _ -> List.for_all pure (W.children e)
    | A.Call ({ desc = A.Name n; _ }, xs, []) -> List.mem n computes && not (Hashtbl.mem own n || binds n) && List.for_all pure xs
    | A.Call ({ desc = A.Attribute ({ desc = A.Name "math"; _ }, _); _ }, xs, []) -> not (Hashtbl.mem own "math") && List.for_all pure xs
    | _ -> false in
  let rec local (t : A.expr) = match t.desc with A.Name _ -> true | A.Tuple xs -> List.for_all local xs | _ -> false in
  let found = ref false in
  let open_ (e : A.expr) = match e.desc with
    | A.BinOp (_, A.Pow, _) -> Hashtbl.mem open_powers (!Diag.file, e.loc) | _ -> false in
  let rec stmt ~loop (s : A.stmt) =
    if loop && (List.exists (W.exists_expr open_) (W.own_exprs s) || (match s.s with A.AugAssign (_, A.Pow, _) -> Hashtbl.mem open_powers (!Diag.file, s.sloc) | _ -> false)) then
      found := true;
    match s.s with
    | A.Assign (ts, v) -> List.for_all local ts && pure v
    | A.AugAssign ({ desc = A.Name _; _ }, _, v) | A.Return (Some v) -> pure v
    | A.AnnAssign (t, _, v, _) -> local t && Option.fold ~none:true ~some:pure v
    | A.For (t, it, b, o) -> local t && pure it && List.for_all (stmt ~loop:true) b && List.for_all (stmt ~loop) o
    | A.While (c, b, o) -> pure c && List.for_all (stmt ~loop:true) b && List.for_all (stmt ~loop) o
    | A.If (c, b, o) -> pure c && List.for_all (stmt ~loop) b && List.for_all (stmt ~loop) o
    | A.Pass | A.Break | A.Continue | A.Expr { desc = A.Constant _; _ } -> true
    | _ -> false in
  f.decorators = [] && f.type_params = [] && not f.is_async && a.vararg = None && a.kwarg = None && a.kwonlyargs = []
  && List.for_all (stmt ~loop:false) f.body && !found

(* The two functions of [f] *)
let both (s : A.stmt) (f : A.funcdef) =
  let name = real_prefix ^ f.fname in
  let at = s.sloc in
  let e desc = A.mk desc at in
  let a = f.fargs in
  let params = List.map (fun (x : A.arg) -> x.name) (a.posonlyargs @ a.args) in
  let count = ref 0 in
  let power loc (x : A.expr) y =
    let far = A.copied copy loc in
    let mk d = A.mk d far in
    Hashtbl.replace real_powers (!Diag.file, far) ();
    let base, first = match x.desc with
      | A.Name _ -> (x, x)
      | _ ->
        incr count;
        W.any_walrus := true;
        let t = mk (A.Name (Printf.sprintf "_snk_base_%d" !count)) in
        (t, mk (A.NamedExpr (t, x))) in
    A.IfExp (mk (A.Compare (first, [ A.GtE ], [ mk (A.Constant (A.Float (0.0, "0.0"))) ])), mk (A.BinOp (base, A.Pow, y)), mk (A.Call (mk (A.Name not_real), [ base ], []))) in
  let expr (e : A.expr) = match e.desc with
    | A.BinOp (x, A.Pow, y) when Hashtbl.mem open_powers (!Diag.file, A.written e.loc) -> { e with desc = power (A.written e.loc) x y }
    | _ -> e in
  let rec stmt (s : A.stmt) = match s.s with
    | A.AugAssign (t, A.Pow, v) when Hashtbl.mem open_powers (!Diag.file, A.written s.sloc) -> { s with s = A.Assign ([ t ], A.mk (power (A.written s.sloc) t v) s.sloc) }
    | _ -> W.map_blocks (List.map stmt) s in
  let body = List.map (fun s -> stmt (Ctxmgr.map_stmt expr s)) (Decorate.copy_body copy f.body) in
  let bare = { a with posonlyargs = []; defaults = []; args = List.map (fun (x : A.arg) -> { x with A.annotation = None; aloc = A.copied copy x.aloc }) (a.posonlyargs @ a.args) } in
  let first = { A.sloc = at; s = A.Try ([ { A.sloc = at; s = A.Return (Some (e (A.Call (e (A.Name name), List.map (fun p -> e (A.Name p)) params, [])))) } ],
                                       [ { A.htype = Some (e (A.Name "Exception")); hname = None; hbody = [ { A.sloc = at; s = A.Pass } ]; hloc = at } ], [], []) } in
  let doc, rest = match f.body with
    | ({ A.s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as d) :: rest -> ([ d ], rest) | b -> ([], b) in
  [ { A.sloc = A.copied copy at; s = A.FunctionDef { f with fname = name; fargs = bare; body; returns = None } };
    { s with s = A.FunctionDef { f with body = doc @ (first :: rest) } } ]

(* [loaded]: a module that is loaded while the program runs, whose image has no module of its own but the package's
   (Syntax.Loaded): a power there is a complex number where the program that loads it has them, and an error that says so elsewhere *)
let module_ ~dynamic ?(loaded = false) (m : A.module_) : A.module_ =
  let powers = note_powers ~dynamic m.body && not loaded in
  let own = Implicit_import.binds "complex" m.body in
  let literal = ref false and made = ref false and paired = ref false in
  let expr (e : A.expr) = match e.desc with
    | A.Constant (A.Imag f) ->
      literal := true;
      { e with desc = A.Call (A.mk (A.Name literal_name) e.loc, [ A.mk (A.Constant (A.Float (f, text f))) e.loc ], []) }
    | A.Call (({ desc = A.Name "map"; _ } as m), (({ desc = A.Name "complex"; _ } as f) :: rest), kws) when not own ->
      made := true;
      { e with desc = A.Call (m, { f with desc = A.Name maker } :: rest, kws) }
    | A.Call (({ desc = A.Name "complex"; _ } as f), args, kws) when not own ->
      (* (a call that is none of either, complex(1, real=2), is dynamic code's make() to refuse) *)
      let named = List.map (fun (k : A.keyword) -> k.arg) kws and starred = List.exists (fun (a : A.expr) -> match a.desc with A.Starred _ -> true | _ -> false) args in
      let two = not starred && (match args, named with
          | [ _; _ ], [] | [ _ ], [ Some "imag" ] | [], ([ Some "imag" ] | [ Some "real"; Some "imag" ] | [ Some "imag"; Some "real" ]) -> true | _ -> false) in
      if two then paired := true else made := true;
      { e with desc = A.Call ({ f with desc = A.Name (if two then of_two else maker) }, args, kws) }
    | _ -> e in
  let body = List.map (Ctxmgr.map_stmt expr) m.body in
  let twice = ref false in
  let count n = List.length (List.filter (fun s -> W.def_name s = Some n) body) in
  let body = if not (dynamic && powers) then body else List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef f when count f.fname = 1 && real_loop ~binds:(fun n -> Implicit_import.binds n m.body) f -> twice := true; both s f
      | _ -> [ s ]) body in
  (* (made: the hint that inference may write) *)
  let named = not own && (Implicit_import.(reads "complex" body || annotates "complex" body) || ((!made || !paired) && not dynamic)) in
  let add used ?as_ name body = if used then Implicit_import.add ~m:module_name ?as_ name body else body in
  (* (dynamic code's maker is also what gives the runtimes 0j: Twins) *)
  let body = add (!made || (dynamic && (powers || !literal || named))) ~as_:maker "make" body in
  let body = add !paired ~as_:of_two "pair" body in
  let body = add !twice ~as_:not_real "not_real" body in
  { A.body = add named "complex" (add !literal ~as_:literal_name "imaginary" body) }
