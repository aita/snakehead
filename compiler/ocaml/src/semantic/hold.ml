(* SPDX-License-Identifier: MIT *)
(* Operands that a later `:=` of the same expression changes: `x + (x := 2)` reads the old x.

   The lowerings and the analyses take a local that no function shares as one that an operand can
   read at any point of its expression, which an assignment expression would make untrue. The checker
   takes the reads a later `:=` overtakes into temporaries (Narrow.held_read). This pass, run once
   after it and before the analyses, does the same on the HIR for operands the source does not show
   as reads of the name (what the checker made of a form), gives an assignment expression of a
   variable that something else may write (a module variable, a closure's cell) a temporary, and makes
   sure that none of them runs twice ([once]). A temporary is a local like any other (a root of the
   collector where its type needs one).

   It does one thing more, where a call spreads a list into *args: `f( *xs, g(xs))`. CPython has the
   items of xs in the call's tuple before g runs; the C++ reads a list's items when it makes the
   tuple, after every argument has run. A list spread before an argument that may change it is
   taken into a tuple of its own where it stands ([spreads]).

   And an order of objects (`a < b`) that asks which of the two has its method called first
   (Check_comparisons.object_order_of) asks nothing where no class derives from a's: the classes are all known here.

   And a NotImplemented of a __eq__ keeps to where a comparison reads it ([declining]).

   A program with none of these is not walked at all. *)

open Hir

let temps = ref 0

let fresh what ty (loc : Syntax.Ast.loc) =
  incr temps;
  Context.new_var (Names.hidden (Printf.sprintf "%s%d_%d_%d" what loc.line loc.col !temps)) ty

let mk e ty loc = { e; ty; loc }
let mk_stmt = Guards.mk_stmt

(* a name of the program's, not one the checker made *)
let written (v : var) = not (String.starts_with ~prefix:(Names.hidden "") v.vname)

(* a Comp's variable that is the program's name, or a temporary an assignment expression made
   (here, or Check_names.check_walrus's), not a comprehension's *)
let reads_as_local (v : var) =
  written v || Names.holds_operand v.vname

module S = Set.Make (Int)

(* The locals the `:=`s in an expression bind (its comprehensions' own variables are among them:
   nothing outside reads those). *)
let bound (x : expr) =
  List.fold_left (List.fold_left (fold_stmt (fun acc (s : stmt) ->
      match s.s with Assign (v, _) -> S.add v.vid acc | _ -> acc))) S.empty (comp_blocks x)

(* Whether an expression's value depends on one of [vids] *)
let rec reads vids (x : expr) =
  match x.e with
  | Local v -> S.mem v.vid vids
  | Closure f -> List.exists (fun (v : var) -> (not v.boxed) && S.mem v.vid vids) f.captures
  | Comp (_, v) -> S.mem v.vid vids   (* its statements run where it stands *)
  | _ -> List.exists (reads vids) (children x)

let hold (x : expr) =
  (match x.ty with
   | TGen _ | TCoro _ | TNone ->
     Syntax.Diag.error x.loc "a later operand's assignment expression (:=) binds a name this %s is made from: not supported yet; assign the name in a statement of its own" (ty_name x.ty)
   | _ -> ());
  let t = fresh "held" x.ty x.loc in
  mk (Comp ([ mk_stmt (Assign (t, x)) x.loc ], t)) x.ty x.loc

(* The operands of [xs] (in the order they are evaluated) to hold: each that reads what a later
   one binds *)
let to_hold (xs : expr list) =
  if List.for_all (fun x -> comp_blocks x = []) xs then []
  else
    fst (List.fold_right (fun x (held, later) ->
        ((if (not (S.is_empty later)) && reads later x then x :: held else held), S.union (bound x) later)) xs ([], S.empty))

let held_in held x = if List.memq x held then hold x else x

(* Whether the checker made a *args of a spread list (Check_arguments.pack_args): then the walk looks for them *)
let any_spread = ref false

(* ... an f-string with a value whose text may run the program's code (Check_containers.fstring) *)
let any_text = ref false

(* The arguments [xs] of a call evaluated in [order], where one after a list spread into *args may
   change that list (its level is Heap: Levels.compute ran), as CPython 3.14 takes them:

   - f(a, *xs, g()), f( *xs, b), f(a, *xs, k=g()): the tuple is built as the arguments are evaluated,
     so the list's items are taken where it stands;
   - f( *xs, k=g()), the list the only positional argument: the list itself is passed on, and made a
     tuple by the call, after the keywords have run. Its *args moves to the end of the order.

   [before]: how many of [xs] are no argument of the source (a method's object) *)
let spreads ~before (xs : expr list) order =
  let is_list (x : expr) = match x.ty with TList _ -> true | _ -> false in
  let spreads_list (x : expr) = match x.e with Pack items -> List.exists (fun (y, spread) -> spread && is_list y) items | _ -> false in
  match if !any_spread then List.find_index spreads_list xs else None with
  | None -> (xs, order)
  | Some i ->
    let writes (x : expr) = Levels.expr_level x = Heap in
    let n = List.length xs in
    let first = List.filter (fun i -> i >= 0 && i < n) order in
    let order = first @ List.filter (fun i -> not (List.mem i first)) (List.init n Fun.id) in
    let rec after = function [] -> [] | j :: rest -> if i = j then rest else after rest in
    let after = after order in
    let later = List.exists (fun j -> writes (List.nth xs j)) after in
    let put k x = List.mapi (fun j y -> if j = k then x else y) in
    let pack = List.nth xs i in
    let items = match pack.e with Pack items -> items | _ -> [] in
    match items with
    | [ (y, true) ] when i = before ->
      if not later then (xs, order)
      else begin
        let order = List.filter (fun j -> j <> i) order @ [ i ] in
        match y.e with
        | Local v when v.vglobal = None && not v.boxed -> (xs, order)
        | _ ->
          (* the list's own expression is evaluated in its place: before the next argument *)
          let t = fresh "held" y.ty y.loc in
          let next = List.hd after in
          let z = List.nth xs next in
          let u = fresh "held" z.ty z.loc in
          let z = mk (Comp ([ mk_stmt (Assign (t, y)) y.loc; mk_stmt (Assign (u, z)) z.loc ], u)) z.ty z.loc in
          (put next z (put i { pack with e = Pack [ (mk (Local t) y.ty y.loc, true) ] } xs), order)
      end
    | _ ->
      let taken (y : expr) = hold { y with e = Pack [ (y, true) ]; ty = pack.ty } in
      let rec go = function
        | [] -> []
        | (y, spread) :: rest ->
          let changed = later || List.exists (fun (z, _) -> writes z) rest in
          ((if spread && is_list y && changed then taken y else y), spread) :: go rest in
      let pack = match go items with
        | [ (y, true) ] when equal_ty y.ty pack.ty -> y   (* the tuple of that list alone *)
        | items -> { pack with e = Pack items } in
      (put i pack xs, order)

(* Whether every expression is looked at, not only those with a `:=` inside *)
let whole () = !any_spread || !Dunders.any_reflected || !any_text

(* An f-string makes the text of each value before it reads the next, as CPython does: where a value's text
   runs code of the program's that may store, and what follows may read it, the text is a value of its own
   here (f"{x}"), which the lowering puts before. (The arguments of `%` and str.format(), all read
   first, are locals by then: Check_text.percent_format, str_format.) *)
let rec fixed (x : expr) = match x.e with
  | Int _ | BigInt _ | Str _ | Float _ | Bool _ | None_ | Const _ | Self | EnumMember _ -> true
  | Local v -> v.vglobal = None && not v.boxed
  | Widen y | ToFloat y -> fixed y
  | _ -> false

let text_of (y : expr) = mk (Format [ FValue y ]) TStr y.loc

(* Whether the text of an Any may store: the class of its object is any of the program's, or, where modules are
   loaded or typed at the prompt, one that is not seen here *)
let any_stores : bool option ref = ref None
let unseen_classes = ref false   (* (a program that loads modules, or a module that is loaded: Front) *)
let any_text_stores () = match !any_stores with
  | Some b -> b
  | None ->
    let method_stores (m : meth) = List.mem m.mname [ "__str__"; "__repr__"; "__format__" ] && Levels.callee_level (Method m) = Heap in
    let b = !Class_consts.open_ended || !unseen_classes || List.exists (fun (c : cls) -> not c.cbuiltin && List.exists method_stores c.methods) !all_classes in
    any_stores := Some b; b

let text_stores (y : expr) =
  y.ty <> TStr && Runtime_calls.runs_text y.ty && ((Types.mentions_any y.ty && any_text_stores ()) || Levels.expr_level (text_of y) = Heap)

(* Whether a store may change what the text of a value of this type says *)
let text_changes = function
  | TInt | TFloat | TBool | TStr | TNone | TBytes -> false
  | _ -> true

(* Whether an f-string's parts have such a value with one after it that may store *)
let changed_later (parts : fpart list) =
  let rec go = function
    | FValue y :: rest -> (text_changes y.ty && List.exists (function FValue z | FFixed (z, _) -> not (fixed z) | FLit _ -> false) rest) || go rest
    | _ :: rest -> go rest
    | [] -> false in
  go parts

(* The text is also held where a later value, or its text, stores: f"{xs} {o}" with an o.__str__ that appends to xs *)
let texts_in_order (parts : fpart list) =
  let rec go = function
    | FValue y :: rest when (List.exists (function FValue z | FFixed (z, _) -> not (fixed z) | FLit _ -> false) rest && text_stores y)
                         || (text_changes y.ty && List.exists (function FValue z -> text_stores z || Levels.expr_level (text_of z) = Heap | FFixed (z, _) -> Levels.expr_level z = Heap | FLit _ -> false) rest) ->
      FValue (text_of y) :: go rest
    | p :: rest -> p :: go rest
    | [] -> [] in
  go parts

(* print(a, b): every value is read before the first text is made. The runtime makes the texts of what it is given, all
   before it writes, and is given a module variable, a field or an item by its place: where a text may store, or write or raise,
   the values after it are held first, and what is before it is written by a call of its own. (Of texts made before
   the call, as a union's: Check.) *)
let values_first (x : expr) =
  match x.e with
  | Call (Builtin { bk = Print (stderr, sep_end); _ } as c, xs, order) ->
    let first = if sep_end then 2 else 0 in
    let rec placed (y : expr) = match y.e with
      | Local v -> v.vglobal <> None || v.boxed
      | Field _ | Index _ -> true
      | Widen y | NarrowedAs (y, _, _, _) -> placed y
      | _ -> false in
    let stores = Array.of_list (List.mapi (fun k y -> k >= first && text_stores y) xs) in
    let _, _, late = List.fold_left (fun (k, stored, late) y ->
        (k + 1, stored || stores.(k), late || (stores.(k) && k > first) || (stored && placed y))) (0, false, false) xs in
    if not late then x
    else begin
      let arr = Array.of_list xs and before = ref [] and last = ref None in
      let n = Array.length arr in
      let order = let given = List.filter (fun i -> i >= 0 && i < n) order in
        given @ List.filter (fun i -> not (List.mem i given)) (List.init n Fun.id) in
      let does s = before := mk_stmt s x.loc :: !before in
      List.iter (fun i ->
          let y = arr.(i) in
          (* (a local of dynamic code may not be there yet: its error comes before anything is written) *)
          if not (fixed y) || (match y.e with Local _ -> y.ty = TAny | _ -> false) then begin
            let t = fresh "held" y.ty y.loc in
            before := mk_stmt (Assign (t, y)) y.loc :: !before;   (* (at its own line, a traceback's) *)
            last := Some t;
            arr.(i) <- mk (Local t) y.ty y.loc
          end) order;
      let str s = mk (Str s) TStr x.loc in
      let sep = if sep_end then arr.(0) else str " " and end_ = if sep_end then arr.(1) else str "\n" in
      let write from until =   (* the values [from, until), each written with what follows it *)
        let items = Array.to_list (Array.sub arr from (until - from)) in
        if from = first && until = n then does (ExprStmt { x with e = Call (c, Array.to_list arr, order) })
        else does (ExprStmt (Builtins.call_builtin_ (Print (stderr, true)) TNone x.loc (sep :: (if until = n then end_ else sep) :: items)
                               (List.init (List.length items + 2) Fun.id))) in
      let from = ref first in
      for i = first + 1 to n - 1 do
        if stores.(i) then begin write !from i; from := i end
      done;
      write !from n;
      let t = match !last with Some t -> t | None -> let t = fresh "held" TBool x.loc in does (Assign (t, mk (Bool true) TBool x.loc)); t in
      { x with e = Comp (List.rev !before, t) }
    end
  | _ -> x

let asks_nothing (x : expr) =
  match x.e with
  | Call (Builtin { info = { bcall = CFunc f; _ }; _ }, { ty = TClass c; _ } :: _, _) -> f = Dunders.reflected_first && (generic_of c).subclasses = []
  | _ -> false

let rec expr (x : expr) : expr =
  let x = match x.e with IfExp (c, _, straight) when asks_nothing c -> straight | _ -> x in
  let x = if whole () then Guards.map_children expr block x else x in
  let x = match x.e with
    | Call (c, xs, order) ->
      let before = match c with Method _ | GenericMethod _ | Super _ -> 1 | _ -> 0 in
      let xs, order = spreads ~before xs order in
      { x with e = Call (c, xs, order) }
    | Format parts when !any_text -> { x with e = Format (texts_in_order parts) }
    | _ -> x in
  let x = if !any_text then values_first x else x in
  if comp_blocks x = [] then x
  else
    let x = if whole () then x else Guards.map_children expr block x in
    match x.e with
    | Comp (b, v) when written v && (v.boxed || v.vglobal <> None || v.vforward <> None) ->
      let t = fresh "bound_value" x.ty x.loc in
      { x with e = Comp (b @ [ mk_stmt (Assign (t, mk (Local v) x.ty x.loc)) x.loc ], t) }
    (* each operand's truth is taken before the next runs *)
    | Comp _ | And _ | Or _ | IfExp _ -> x
    | _ -> (
      match to_hold (evaluated x) with
      | [] -> x
      | held -> Guards.map_children (held_in held) Fun.id x)

and block (b : stmt list) = List.concat_map stmt b

and stmt (s : stmt) : stmt list =
  let one d = [ { s with s = d } ] in
  let opt = Option.map expr in
  match s.s with
  | Assign (v, x) -> one (Assign (v, expr x))
  | SetField (o, c, f, x) ->
    let o = expr o and x = expr x in
    let held = to_hold [ x; o ] in
    one (SetField (o, c, f, held_in held x))
  | SetIndex (l, i, x) ->
    let l = expr l and i = expr i and x = expr x in
    let held = to_hold [ x; l; i ] in
    one (SetIndex (held_in held l, i, held_in held x))
  | AugLocal (v, op, x) ->
    let x = expr x in
    if S.mem v.vid (bound x) then begin
      let t = fresh "held" v.vty s.sloc in
      let at d = mk_stmt d s.sloc in
      (* (in this order: placement goes by the statements' ids) *)
      let first = { s with s = Assign (t, mk (Local v) v.vty s.sloc) } in
      let second = at (AugLocal (t, op, x)) in
      [ first; second; at (Assign (v, mk (Local t) v.vty s.sloc)) ]
    end
    else one (AugLocal (v, op, x))
  | AugField (o, c, f, op, x) ->
    let o = expr o and x = expr x in
    let held = to_hold [ o; x ] in
    one (AugField (held_in held o, c, f, op, x))
  | AugIndex (l, i, op, x) ->
    let l = expr l and i = expr i and x = expr x in
    let held = to_hold [ l; i; x ] in
    one (AugIndex (held_in held l, held_in held i, op, x))
  | Unpack (vs, x) -> one (Unpack (vs, expr x))
  | ExprStmt x -> one (ExprStmt (expr x))
  | If (c, a, b) -> one (If (expr c, block a, block b))
  | While (c, b) -> one (While (expr c, block b))
  | ForRange (v, a, z, step, b) ->
    let a = expr a and z = expr z in
    one (ForRange (v, held_in (to_hold [ a; z ]) a, z, step, block b))
  | ForList (v, x, b) -> one (ForList (v, expr x, block b))
  | ForIter (v, x, b) -> one (ForIter (v, expr x, block b))
  | Return x -> one (Return (opt x))
  | Raise (x, v) -> one (Raise (opt x, v))
  | Try (b, hs, o, f) ->
    one (Try (block b, List.map (fun (h : handler) -> { h with hbody = block h.hbody }) hs, block o, block f))
  | With (m, v, enter, exit, b) -> one (With (expr m, v, enter, exit, block b))
  | Yield (x, v) -> one (Yield (expr x, v))
  | YieldFrom (x, v) -> one (YieldFrom (expr x, v))
  | Await (x, v) -> one (Await (expr x, v))
  | BaseInit (m, xs, order) ->
    let xs, order = spreads ~before:0 (List.map expr xs) order in
    let held = to_hold (stmt_operands { s with s = BaseInit (m, xs, order) }) in
    one (BaseInit (m, List.map (held_in held) xs, order))
  | Break | Continue | Pass | SuperInit -> [ s ]

(* An assignment expression, or a read held for a later one (Narrow.held_read), in two places of
   what the statement became would run twice, the second time too late: an error, not a wrong
   value. Two are the same by their place in the source: a form may check an operand twice. *)
let once (b : stmt list) =
  let seen = Hashtbl.create 8 in
  let rec within in_comp (s : stmt) =
    (match s.s with
     | Assign (v, _) when in_comp ->
       let bound = Hashtbl.mem Narrow.walrus_ends s.id in
       let read = match Hashtbl.find_opt Narrow.held_reads s.id with Some (_, v) -> Some v.vname | None -> None in
       if bound || read <> None then begin
         let key = (s.sloc, bound) in
         if Hashtbl.mem seen key then
           Syntax.Diag.error s.sloc "%s is not supported here yet with the assignment expression (:=) of %s in the same statement: what is around it reads it more than once; assign %s in a statement before this one"
             (if bound then "this" else "this read") (Option.value read ~default:v.vname) (Option.value read ~default:v.vname);
         Hashtbl.replace seen key ()
       end
     | _ -> ());
    List.iter (List.iter (within in_comp)) (stmt_blocks s);
    List.iter (List.iter (within true)) (List.concat_map comp_blocks (stmt_exprs s)) in
  List.iter (within false) b

let body b = once b; block b

(* The body of a constrained generic function: its instances' bodies one after the other, each after its
   parameters' assignments (Check_bodies.monomorphise), with their very statements: the analyses mark by them what the
   lowering of an instance asks. A pass that changes an instance makes it again of [gs], the instances'
   parameters and bodies. *)
let of_instances ~at (params : param list) (gs : (param list * stmt list) list) =
  List.concat_map (fun (ps, b) ->
      List.map2 (fun (p : param) (q : param) -> mk_stmt (Assign (q.pvar, mk (Local p.pvar) p.pty at)) at) params ps @ b) gs

(* The mark of a __eq__'s NotImplemented (Dunders.decline) is read by the comparison that called the method:
   an answer of super().__eq__ that may be one is returned at once or dropped, never a value; a
   finally clause that runs after it has the mark put aside, whatever it calls or raises; and a with
   statement, whose __exit__ would run after it, is not left with one. *)
let declining (me : meth option) (b : stmt list) =
  let declines_here = match me with Some m -> Dunders.body_declines m | None -> false in
  let undeclined (x : expr) = match x.e with
    | Call (Builtin { info = { bcall = CFunc f; _ }; _ }, [ { e = Call (Super k, _, _); _ } as y ], _) when f = Dunders.undeclined && Dunders.body_declines k -> Some (k, y)
    | _ -> None in
  let used (x : expr) =
    match undeclined x with
    | Some (k, y) ->
      Syntax.Diag.error y.loc "super().%s() may give NotImplemented, which is supported only where a %s returns it at once: write `return super().%s(other)`, or test here what %s.%s declines"
        k.mname k.mname k.mname k.mcls.cname k.mname
    | None -> () in
  let mark (x : expr) = match[@warning "-4"] x.e with
    | Call (Builtin { bk = Dyn "builtin:declined"; _ }, _, _) -> true
    | Call (Builtin { info = { bcall = CFunc f; _ }; _ }, _, _) -> f = Dunders.decline
    | Call (Super k, _, _) -> Dunders.body_declines k
    | _ -> false in
  let answers = List.exists (exists_stmt (fun (s : stmt) -> match s.s with Return (Some x) -> exists_expr mark x | _ -> false)) in
  let rt name ty loc xs = Builtin_facts.(call_rt (runtime ~allocates:nothing (CFunc name)) ty loc xs) in
  let rec stmt (s : stmt) =
    (match s.s with
     | ExprStmt x when undeclined x <> None -> ()
     | With (_, _, _, _, b) when declines_here && answers b ->
       Syntax.Diag.error s.sloc "a NotImplemented returned inside a with statement is not supported yet: its __exit__ runs before the comparison sees it (return it after the with)"
     | _ -> List.iter (iter_expr used) (stmt_exprs s));
    List.iter (List.iter (fun s -> ignore (stmt s))) (List.concat_map comp_blocks (stmt_exprs s));
    match s.s with
    | Try (b, hs, o, (_ :: _ as f)) when declines_here && (answers b || answers o || List.exists (fun (h : handler) -> answers h.hbody) hs) ->
      let kept = fresh "declined" TBool s.sloc in
      (* (in this order: placement goes by the statements' ids) *)
      let first = mk_stmt (Assign (kept, rt Dunders.put_aside TBool s.sloc [])) s.sloc in
      let last = mk_stmt (ExprStmt (rt Dunders.put_back TBool s.sloc [ mk (Local kept) TBool s.sloc ])) s.sloc in
      let f = (first :: block f) @ [ last ] in
      { s with s = Try (block b, List.map (fun (h : handler) -> { h with hbody = block h.hbody }) hs, block o, f) }
    | If (c, a, b) -> { s with s = If (c, block a, block b) }
    | While (c, b) -> { s with s = While (c, block b) }
    | ForRange (v, a, z, step, b) -> { s with s = ForRange (v, a, z, step, block b) }
    | ForList (v, x, b) -> { s with s = ForList (v, x, block b) }
    | ForIter (v, x, b) -> { s with s = ForIter (v, x, block b) }
    | With (m, v, enter, exit, b) -> { s with s = With (m, v, enter, exit, block b) }
    | Try (b, hs, o, f) -> { s with s = Try (block b, List.map (fun (h : handler) -> { h with hbody = block h.hbody }) hs, block o, block f) }
    | _ -> s
  and block b = List.map stmt b in
  block b

let program (p : program) =
  let holds = !Syntax.Ast_walk.any_walrus || whole () and declines = !Dunders.any_decline in
  let body ?me b =
    let b = if holds then body b else b in
    if declines then declining me b else b in
  let seen = Hashtbl.create 64 in   (* a function may be found in two of the lists *)
  any_stores := None;
  if !any_spread || !any_text then Levels.compute p;
  if holds || declines then
    List.iter (fun (m : module_) ->
        enter_mod m.mod_name;
        let func (f : func) = let key = func_key f in if not (List.memq f (Hashtbl.find_all seen key)) then begin
          Hashtbl.add seen key f;
          if f.mono = [] then f.body <- body f.body
          else begin
            List.iter (fun (_, (g : func)) -> g.body <- body g.body) f.mono;
            f.body <- of_instances ~at:f.floc_ f.fsig.params (List.map (fun (_, (g : func)) -> (g.fsig.params, g.body)) f.mono)
          end
        end in
        let meth (me : meth) =
          if me.mmono = [] then me.mbody <- body ~me me.mbody
          else begin
            List.iter (fun (_, (g : meth)) -> g.mbody <- body ~me:g g.mbody) me.mmono;
            me.mbody <- of_instances ~at:me.mloc me.msig.params (List.map (fun (_, (g : meth)) -> (g.msig.params, g.mbody)) me.mmono)
          end in
        List.iter (function
            | IFunc f -> func f
            | IClass c -> List.iter meth c.methods
            | IConst _ -> ()
            | IEnum en ->
              List.iter (fun (_, f) -> func f) en.emethods;
              Option.iter func en.estr;
              Option.iter func en.erepr) m.items;
        Option.iter func m.main;
        List.iter (fun (f, _) -> func f) m.closures;
        List.iter (fun (f, _) -> func f) m.method_closures) p.modules
