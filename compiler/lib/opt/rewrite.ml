(* SPDX-License-Identifier: MIT *)
(* What the rewrites of the HIR (docs/design/hir-opt.md) are written with: a rewrite, its report,
   the maps over a body, a local's mentions in one, and the fresh statement ids of a changed one. *)

open Hir

(* A candidate a rewrite met: what it is, its place, and the first precondition that failed (None:
   it was rewritten). *)
type verdict = { rule : string; at : loc; what : string; refused : string option }

(* The rewriting of one body by one rewrite. *)
type ctx = {
  rule_ : string;
  mutable changed : bool;
  mutable verdicts : verdict list;  (** the last met first *)
}

(* A named rewrite. [body] gives a body rewritten, and says in the context whether it changed it. *)
type t = { name : string; body : ctx -> stmt list -> stmt list }

(* The precondition of a candidate that does not hold, as the report says it. *)
exception Refused of string

let refuse fmt = Printf.ksprintf (fun why -> raise (Refused why)) fmt

(* The candidate [what] at [at]: what [f] makes of it, or [keep] where it refuses. *)
let candidate cx ~at ~what ~keep f =
  let note refused = cx.verdicts <- { rule = cx.rule_; at; what; refused } :: cx.verdicts in
  match f () with
  | x -> cx.changed <- true; note None; x
  | exception Refused why -> note (Some why); keep

(* -- maps ------------------------------------------------------------------------- *)

let map_children = Semantic.Guards.map_children

(* A statement with its own expressions replaced by [f]'s and its blocks by [b]'s. *)
let map_stmt (f : expr -> expr) (b : stmt list -> stmt list) (s : stmt) : stmt =
  let sdesc = match s.s with
    | Assign (v, x) -> Assign (v, f x)
    | SetField (o, c, fl, x) -> let o = f o in SetField (o, c, fl, f x)
    | SetIndex (l, i, x) -> let l = f l in let i = f i in SetIndex (l, i, f x)
    | AugLocal (v, op, x) -> AugLocal (v, op, f x)
    | AugField (o, c, fl, op, x) -> let o = f o in AugField (o, c, fl, op, f x)
    | AugIndex (l, i, op, x) -> let l = f l in let i = f i in AugIndex (l, i, op, f x)
    | Unpack (vs, x) -> Unpack (vs, f x)
    | ExprStmt x -> ExprStmt (f x)
    | If (c, x, y) -> let c = f c in let x = b x in If (c, x, b y)
    | While (c, x) -> let c = f c in While (c, b x)
    | ForRange (v, lo, hi, step, x) -> let lo = f lo in let hi = f hi in ForRange (v, lo, hi, step, b x)
    | ForList (v, l, x) -> let l = f l in ForList (v, l, b x)
    | ForIter (v, g, x) -> let g = f g in ForIter (v, g, b x)
    | Return x -> Return (Option.map f x)
    | Raise (x, v) -> Raise (Option.map f x, v)
    | Try (x, hs, o, fin) ->
      let x = b x in
      let hs = List.map (fun h -> { h with hbody = b h.hbody }) hs in
      let o = b o in
      Try (x, hs, o, b fin)
    | With (m, v, enter, exit, x) -> let m = f m in With (m, v, enter, exit, b x)
    | Yield (x, v) -> Yield (f x, v)
    | YieldFrom (x, v) -> YieldFrom (f x, v)
    | Await (x, v) -> Await (f x, v)
    | BaseInit (m, xs, order) -> BaseInit (m, List.map f xs, order)
    | Break | Continue | Pass | SuperInit -> s.s
  in
  { s with s = sdesc }

(* A statement in the place of [s]: its source place; its id is given at the end (renumber). *)
let stmt_at (at : loc) s = { s; id = 0; sloc = at }

(* -- mentions --------------------------------------------------------------------- *)

(* The locals a statement writes itself (not in its blocks or expressions). *)
let written (s : stmt) =
  match s.s with
  | Assign (v, _) | AugLocal (v, _, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> [ v ]
  | Unpack (vs, _) -> vs
  | With (_, v, _, _, _) | Yield (_, v) | YieldFrom (_, v) | Await (_, v) | Raise (_, v) -> Option.to_list v
  | Try (_, hs, _, _) -> List.concat_map (fun h -> Option.to_list h.hvar @ Option.to_list h.hunbind) hs
  | SetField _ | SetIndex _ | AugField _ | AugIndex _ | ExprStmt _ | If _ | While _ | Return _ | Break | Continue | Pass
  | SuperInit | BaseInit _ -> []

(* Every expression in a block, those inside others, a comprehension's statements and nested blocks
   included. *)
let iter_exprs f (b : stmt list) = List.iter (iter_stmt (fun s -> List.iter (iter_expr f) (stmt_exprs s))) b

(* How often a block names local [v]: written, read, given by a comprehension, captured. *)
let mentions (v : var) (b : stmt list) =
  let n = ref 0 in
  let is (w : var) = if w.vid = v.vid then incr n in
  List.iter (iter_stmt (fun s -> List.iter is (written s))) b;
  iter_exprs (fun x -> match x.e with
      | Local w -> is w
      | Comp (_, w) -> is w
      | Closure f -> List.iter is f.captures
      | _ -> ()) b;
  !n

let mentions_expr v (x : expr) = mentions v [ stmt_at x.loc (ExprStmt x) ]

let writes (v : var) (b : stmt list) =
  List.exists (exists_stmt (fun s -> List.exists (fun (w : var) -> w.vid = v.vid) (written s))) b

(* A local only its function's own statements read and write. *)
let plain (v : var) = (not v.boxed) && v.vglobal = None && v.vforward = None && not v.vmaybe

(* -- new names and ids -------------------------------------------------------------- *)

(* A hidden local for what the rewrite of hidden local [of_] needs, which has its place. *)
let hidden role ~(of_ : var) ty =
  let base = if Semantic.Names.is_hidden of_.vname then String.sub of_.vname 1 (String.length of_.vname - 1) else of_.vname in
  Semantic.Context.new_var (Semantic.Names.hidden (role ^ "_" ^ base)) ty

(* The body with fresh ids, in the order of the source: the placement of the declarations takes the
   smallest id of a block's statements as the first. [places]: the module's table of them. *)
let renumber (places : (int, loc) Hashtbl.t) (body : stmt list) =
  let rec stmt (s : stmt) =
    let id = fresh_id () in
    Hashtbl.replace places id s.sloc;
    { (map_stmt expr block s) with id }
  and block b = List.map stmt b
  and expr x = map_children expr block x in
  block body

(* Whether an expression makes a float or a text of an int whose size nothing shows: an OverflowError
   past a double's range, a ValueError past 4300 digits, which the raise sets do not have.
   [texts]: whether texts count. *)
let converts_int ~texts (x : expr) =
  let constant (y : expr) = Semantic.Types.const_value y <> None in
  let rec holds_int = function
    | TStr | TFloat | TBool | TNone | TFixed _ | TEnum _ -> false
    | TInt -> true
    | TTuple ts | TUnion ts -> List.exists holds_int ts
    | _ -> true in
  let text (y : expr) = texts && holds_int y.ty && not (constant y) in
  let found = ref false in
  iter_exprs (fun (x : expr) -> match x.e with
      | ToFloat y when y.ty = TInt && not (constant y) -> found := true
      | Arith (Syntax.Ast.Div, a, b) when a.ty = TInt || b.ty = TInt -> found := true
      | Call (Builtin { bk = StrOf | ReprOf; _ }, ys, _) when List.exists text ys -> found := true
      | Format ps when List.exists (function FValue y -> text y | FFixed (y, _) -> y.ty = TInt | FLit _ -> false) ps -> found := true
      | _ -> ()) [ stmt_at x.loc (ExprStmt x) ];
  !found

(* An expression whose evaluation does nothing but give its value. [texts] false: or raise the
   ValueError of an int's text, for a caller to whom one such error is as another. *)
let quiet ?(texts = true) (x : expr) =
  Semantic.Levels.expr_level x = Pure && Semantic.Effects.expr_raises x = [] && (not (Semantic.Effects.expr_fails x)) && not (converts_int ~texts x)
