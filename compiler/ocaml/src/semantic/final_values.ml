(* SPDX-License-Identifier: MIT *)
(* The value of `X: Final = ...` in typed code, computed here where it is one of constants (docs/design/language-modes-plan.md, 8.4):

       WIDTH: Final = len("name") * 2        -->     WIDTH: Final = 8
       WIDE: Final = WIDTH > 6               -->     WIDE: Final = True

   A name whose value is a literal is a constant of the program, put where it is read (Decl.declare_constants), and a branch on it is none. What
   Decl folds already (numbers, and strs joined by +) is left to it.

   Computed: numbers, bools, strs, bytes and tuples of them, by arithmetic, comparisons, and, or, not, an index, a slice and len(). Anything
   that raises, that is past CPython's limits for such a value (Walk.const_value), or of which only the run knows the type is as it was.
   Not with ints that wrap, whose arithmetic the run has. *)
module S = Syntax.Ast
module SW = Syntax.Ast_walk
module A = H1.Tree
module W = H1.Walk

let rec kind = function
  | W.CInt _ | W.CBig _ -> "int" | W.CFloat _ -> "float" | W.CBool _ -> "bool" | W.CStr _ -> "str" | W.CBytes _ -> "bytes"
  | W.CTuple vs -> "(" ^ String.concat "," (List.map kind vs) ^ ")"
  | W.Other _ -> "?"
let rec known = function W.Other _ -> false | W.CFloat f -> Float.is_finite f | W.CTuple vs -> List.for_all known vs | _ -> true

let truth = function
  | W.CInt v -> v <> 0L | W.CBig _ -> true | W.CFloat f -> f <> 0.0 | W.CBool b -> b | W.CStr s | W.CBytes s -> s <> "" | W.CTuple vs -> vs <> []
  | W.Other _ -> raise Exit

(* -1, 0 or 1; raises Exit where the two are not compared here *)
let rec order a b = match a, b with
  | W.CBool x, _ -> order (W.CInt (if x then 1L else 0L)) b
  | _, W.CBool y -> order a (W.CInt (if y then 1L else 0L))
  | W.CInt x, W.CInt y -> compare x y
  | W.CFloat x, W.CFloat y -> compare x y
  | W.CInt x, W.CFloat y when Int64.abs x < 0x10000000000000L && x <> Int64.min_int -> compare (Int64.to_float x) y
  | W.CFloat _, W.CInt _ -> - (order b a)
  (* (UTF-8's order is that of the characters) *)
  | W.CStr x, W.CStr y | W.CBytes x, W.CBytes y -> compare x y
  | W.CTuple xs, W.CTuple ys ->
    let rec go = function
      | [], [] -> 0 | [], _ -> -1 | _, [] -> 1
      | x :: xs, y :: ys -> match order x y with 0 -> go (xs, ys) | c -> c in
    go (xs, ys)
  | _ -> raise Exit

let length = function
  | W.CStr s -> let n = ref 0 in String.iter (fun c -> if Char.code c land 0xc0 <> 0x80 then incr n) s; !n
  | W.CBytes s -> String.length s
  | W.CTuple vs -> List.length vs
  | _ -> raise Exit

(* A value as the literal of it *)
let rec literal loc (v : W.const) : S.expr =
  let mk d = S.mk d loc in
  match v with
  | W.CInt n when n < 0L -> mk (S.UnaryOp (S.USub, mk (S.Constant (S.Int (let s = Int64.to_string n in String.sub s 1 (String.length s - 1))))))
  | W.CInt n -> mk (S.Constant (S.Int (Int64.to_string n)))
  | W.CBig s when s <> "" && s.[0] = '-' -> mk (S.UnaryOp (S.USub, mk (S.Constant (S.Int (String.sub s 1 (String.length s - 1))))))
  | W.CBig s -> mk (S.Constant (S.Int s))
  | W.CFloat f when Float.sign_bit f -> mk (S.UnaryOp (S.USub, literal loc (W.CFloat (-.f))))
  | W.CFloat f -> mk (S.Constant (S.Float (f, Syntax.Pygram.ty_float_repr f)))
  | W.CBool b -> mk (S.Constant (S.Bool b))
  | W.CStr s -> mk (S.Constant (S.Str s))
  | W.CBytes s -> mk (S.Constant (S.Bytes s))
  | W.CTuple vs -> mk (S.Tuple (List.map (literal loc) vs))
  | W.Other _ -> raise Exit

(* The value of [e], whose names are those of [env]; raises Exit where there is none *)
let rec value ~len env (e : S.expr) : W.const =
  let value = value ~len env in
  let lit x = literal e.loc (value x) in
  let whole e = match W.const_value (H1.Lower.of_syntax e) with Some v when known v -> v | _ -> raise Exit in
  let folded desc = whole { e with desc } in
  match e.desc with
  | S.Name n -> (match Hashtbl.find_opt env n with Some v -> v | None -> raise Exit)
  | S.Constant _ -> whole e
  | S.Tuple xs when not (List.exists (fun (x : S.expr) -> match x.desc with S.Starred _ -> true | _ -> false) xs) -> W.CTuple (List.map value xs)
  | S.UnaryOp (S.Not, a) -> W.CBool (not (truth (value a)))
  | S.UnaryOp (op, a) -> folded (S.UnaryOp (op, lit a))
  | S.BinOp (a, op, b) -> folded (S.BinOp (lit a, op, lit b))
  | S.Subscript (a, ({ desc = S.Slice _; _ } as i)) -> folded (S.Subscript (lit a, i))
  | S.Subscript (a, i) ->
    (match value a, value i with
     | W.CTuple vs, W.CInt n ->
       let len = List.length vs in
       let n = if Int64.abs n > 4096L then raise Exit else Int64.to_int n in
       (match List.nth_opt vs (if n < 0 then if n + len < 0 then raise Exit else n + len else n) with Some v -> v | None -> raise Exit)
     | a, i -> folded (S.Subscript (literal e.loc a, literal e.loc i)))
  | S.Call ({ desc = S.Name "len"; _ }, [ x ], []) when len -> W.CInt (Int64.of_int (length (value x)))
  (* (values of one type: what else the expression gives has that of both) *)
  | S.BoolOp (op, xs) ->
    let vs = List.map value xs in
    if List.length (List.sort_uniq compare (List.map kind vs)) > 1 then raise Exit;
    let rec go = function [] -> raise Exit | [ v ] -> v | v :: vs -> if truth v = (op = S.Or) then v else go vs in
    go vs
  | S.IfExp (t, a, b) ->
    let a = value a and b = value b in
    if kind a <> kind b then raise Exit;
    if truth (value t) then a else b
  | S.Compare (a, ops, bs) ->
    let one a op b = match op with
      | S.Eq -> order a b = 0 | S.NotEq -> order a b <> 0
      | S.Lt -> order a b < 0 | S.LtE -> order a b <= 0 | S.Gt -> order a b > 0 | S.GtE -> order a b >= 0
      | S.In | S.NotIn ->
        (match b with W.CTuple vs -> List.exists (fun v -> order a v = 0) vs = (op = S.In) | _ -> raise Exit)
      | S.Is | S.IsNot -> raise Exit in
    let rec go a = function
      | [] -> true
      | (op, b) :: rest -> let is = one a op b in let rest = go b rest in is && rest in
    W.CBool (go (value a) (List.combine ops (List.map value bs)))
  | _ -> raise Exit

let module_ (m : S.module_) : S.module_ =
  let is_final (s : S.stmt) = match s.s with S.AnnAssign ({ desc = S.Name _; _ }, { desc = S.Name "Final"; _ }, Some _, _) -> true | _ -> false in
  let rec any (s : S.stmt) = is_final s || (match s.s with S.ClassDef c -> List.exists any c.cbody | _ -> false) in
  if not !Syntax.Int_mode.bigint || not (List.exists any m.body) then m
  else begin
    let other = Hashtbl.create 16 in   (* (the names that a def, a class or an import binds too) *)
    let rec note (s : S.stmt) =
      (match s.s with
       | S.FunctionDef { fname = n; _ } | S.ClassDef { cname = n; _ } -> Hashtbl.replace other n ()
       | S.Import _ | S.ImportFrom _ -> List.iter (fun n -> Hashtbl.replace other n ()) (SW.import_names s)
       | _ -> ());
      match s.s with S.FunctionDef _ | S.ClassDef _ -> () | _ -> List.iter (List.iter note) (SW.blocks s) in
    List.iter note m.body;
    let names = SW.assigned_names m.body in
    let len = not (Hashtbl.mem other "len" || Hashtbl.mem names "len") in
    let star = List.exists (fun (s : S.stmt) -> match s.s with S.ImportFrom (_, [ { aname = "*"; _ } ], _) -> true | _ -> false) m.body in
    let len = len && not star in
    let rec block ~len env body = List.map (stmt ~len env) body
    and stmt ~len env (s : S.stmt) = match s.s with
      | S.AnnAssign (({ desc = S.Name n; _ } as t), a, Some e, simple) when is_final s && not (Hashtbl.mem other n) ->
        (match value ~len env e with
         | exception (Exit | Invalid_argument _) -> s
         | v ->
           Hashtbl.replace env n v;
           match v with
           (* (a tuple is an object of the program's still: what is read of it in another Final is a constant) *)
           | W.CTuple _ | W.Other _ | W.CBytes _ -> s
           | _ when SW.final_scalar s <> None && (match v with W.CStr _ -> false | _ -> true) -> s
           | _ -> { s with s = S.AnnAssign (t, a, Some (literal e.loc v), simple) })
      | S.ClassDef c when List.exists any c.cbody ->
        let env = Hashtbl.copy env in
        let own = SW.assigned_names c.cbody in
        Hashtbl.iter (fun n () -> Hashtbl.remove env n) own;
        { s with s = S.ClassDef { c with cbody = block ~len:(len && not (List.exists (fun s -> SW.def_name s = Some "len") c.cbody || Hashtbl.mem own "len")) env c.cbody } }
      | _ -> s in
    { S.body = block ~len (Hashtbl.create 16) m.body }
  end
