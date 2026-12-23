(* SPDX-License-Identifier: MIT *)
(* Operands that a later `:=` of the same expression changes: `x + (x := 2)` reads the old x.

   The lowerings and the analyses take a local that no function shares as one that an operand can
   read at any point of its expression, which an assignment expression would make untrue. The checker
   takes the reads a later `:=` overtakes into temporaries (Narrow.held_read). This pass, run once
   after it and before the analyses, does the same on the HIR for operands the source does not show
   as reads of the name (what the checker made of a form), gives an assignment expression of a
   variable that something else may write (a module variable, a closure's cell) a temporary, and makes
   sure that none of them runs twice ([once]). A temporary is a local like any other (a root of the
   collector where its type needs one). A program without `:=` is not walked at all. *)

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
   (here, or Check.check_walrus's), not a comprehension's *)
let reads_as_local (v : var) =
  written v || List.exists (fun what -> String.starts_with ~prefix:(Names.hidden what) v.vname) [ "held"; "bound_value"; "walrus" ]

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

let rec expr (x : expr) : expr =
  if comp_blocks x = [] then x
  else
    let x = Guards.map_children expr block x in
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
    let xs = List.map expr xs in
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

let program (p : program) =
  let seen = ref [] in   (* a function may be found in two of the lists *)
  if !Syntax.Ast_walk.any_walrus then
    List.iter (fun (m : module_) ->
        enter_mod m.mod_name;
        let func (f : func) = if not (List.memq f !seen) then (seen := f :: !seen; f.body <- body f.body) in
        List.iter (function
            | IFunc f -> func f
            | IClass c -> List.iter (fun (me : meth) -> me.mbody <- body me.mbody) c.methods
            | IConst _ -> ()
            | IEnum en ->
              List.iter (fun (_, f) -> func f) en.emethods;
              Option.iter func en.estr;
              Option.iter func en.erepr) m.items;
        Option.iter func m.main;
        List.iter (fun (f, _) -> func f) m.closures;
        List.iter (fun (f, _) -> func f) m.method_closures) p.modules
