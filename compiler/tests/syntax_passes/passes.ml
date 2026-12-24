(* SPDX-License-Identifier: MIT *)
(* Writes programs' syntax trees, and what the passes over the tree that run right after the parse make of
   them, for tests/syntax_passes_test.py: the port (selfhost/print_passes.py) reads the first and must write
   the second. The form of a tree: selfhost/ast_text.py; before it a line, `dynamic` or `static`: whether the
   program is dynamic code.

       passes LIST       LIST: lines of `SOURCE TREE OUTPUT`

   A source that does not parse gives neither file. A pass that finds an error leaves the tree as it was
   for the next. *)

open Syntax
open Ast

let b = Buffer.create 65536
let w s = Buffer.add_string b s; Buffer.add_char b ' '
let num n = w (string_of_int n)
let list f xs = num (List.length xs); List.iter f xs
let opt f = function None -> w "-" | Some x -> w "+"; f x
let loc (l : loc) = num l.line; num l.col; num l.end_line; num l.end_col
let hex s = String.concat "" (List.map (fun c -> Printf.sprintf "%02x" (Char.code c)) (List.of_seq (String.to_seq s)))

let binop : binop -> string = function
  | Add -> "Add" | Sub -> "Sub" | Mult -> "Mult" | MatMult -> "MatMult" | Div -> "Div" | Mod -> "Mod" | Pow -> "Pow"
  | LShift -> "LShift" | RShift -> "RShift" | BitOr -> "BitOr" | BitXor -> "BitXor" | BitAnd -> "BitAnd" | FloorDiv -> "FloorDiv"
let unaryop = function Invert -> "Invert" | Not -> "Not" | UAdd -> "UAdd" | USub -> "USub"
let cmpop = function
  | Eq -> "Eq" | NotEq -> "NotEq" | Lt -> "Lt" | LtE -> "LtE" | Gt -> "Gt" | GtE -> "GtE" | Is -> "Is" | IsNot -> "IsNot"
  | In -> "In" | NotIn -> "NotIn"

let constant c =
  let kind, text = match c with
    | Int s -> ("int", s) | Float (_, s) -> ("float", s) | Imag f -> ("imag", Printf.sprintf "%.17e" f)
    | Str s -> ("str", s) | Bytes s -> ("bytes", s) | Bool x -> ("bool", if x then "1" else "0")
    | None_ -> ("None", "") | Ellipsis -> ("ellipsis", "") in
  w kind; w ("h" ^ hex text)

let rec expr (e : expr) =
  loc e.loc;
  match e.desc with
  | BoolOp (o, xs) -> w "BoolOp"; w (match o with And -> "And" | Or -> "Or"); list expr xs
  | NamedExpr (x, y) -> w "NamedExpr"; expr x; expr y
  | BinOp (x, o, y) -> w "BinOp"; w (binop o); expr x; expr y
  | UnaryOp (o, x) -> w "UnaryOp"; w (unaryop o); expr x
  | Lambda (a, x) -> w "Lambda"; arguments a; expr x
  | IfExp (x, y, z) -> w "IfExp"; expr x; expr y; expr z
  | Dict (ks, vs) -> w "Dict"; list (opt expr) ks; list expr vs
  | Set xs -> w "Set"; list expr xs
  | ListComp (x, gs) -> w "ListComp"; expr x; list comp gs
  | SetComp (x, gs) -> w "SetComp"; expr x; list comp gs
  | DictComp (x, y, gs) -> w "DictComp"; expr x; expr y; list comp gs
  | GeneratorExp (x, gs) -> w "GeneratorExp"; expr x; list comp gs
  | Yield x -> w "Yield"; opt expr x
  | YieldFrom x -> w "YieldFrom"; expr x
  | Await x -> w "Await"; expr x
  | Compare (x, os, xs) -> w "Compare"; expr x; list (fun o -> w (cmpop o)) os; list expr xs
  | Call (f, xs, ks) -> w "Call"; expr f; list expr xs; list keyword ks
  | FormattedValue (x, c, s) -> w "FormattedValue"; num c; expr x; opt expr s
  | JoinedStr xs -> w "JoinedStr"; list expr xs
  | Constant c -> w "Constant"; constant c
  | Attribute (x, n) -> w "Attribute"; w n; expr x
  | Subscript (x, y) -> w "Subscript"; expr x; expr y
  | Starred x -> w "Starred"; expr x
  | Name n -> w "Name"; w n
  | List xs -> w "List"; list expr xs
  | Tuple xs -> w "Tuple"; list expr xs
  | Slice (x, y, z) -> w "Slice"; opt expr x; opt expr y; opt expr z

and comp (c : comprehension) = expr c.target; expr c.iter; list expr c.ifs
and keyword (k : keyword) = loc k.kloc; opt w k.arg; expr k.value
and arg (a : arg) = loc a.aloc; w a.name; opt expr a.annotation

and arguments (a : arguments) =
  list arg a.posonlyargs; list arg a.args; opt arg a.vararg; list arg a.kwonlyargs; list (opt expr) a.kw_defaults;
  opt arg a.kwarg; list expr a.defaults

let rec pattern (p : pattern) =
  loc p.ploc;
  match p.p with
  | MatchValue e -> w "MatchValue"; expr e
  | MatchSingleton c -> w "MatchSingleton"; constant c
  | MatchSequence ps -> w "MatchSequence"; list pattern ps
  | MatchMapping (ks, ps, r) -> w "MatchMapping"; list expr ks; list pattern ps; opt w r
  | MatchClass (c, ps, ns, kps) -> w "MatchClass"; expr c; list pattern ps; list w ns; list pattern kps
  | MatchStar n -> w "MatchStar"; opt w n
  | MatchAs (q, n) -> w "MatchAs"; opt pattern q; opt w n
  | MatchOr ps -> w "MatchOr"; list pattern ps

let type_param (t : type_param) = loc t.tloc; w t.tname; opt expr t.tbound
let alias (a : alias) = loc a.alias_loc; w a.aname; opt w a.asname

let rec stmt (s : stmt) =
  w "\n"; loc s.sloc;
  let block = list stmt in
  match s.s with
  | FunctionDef f ->
    w "FunctionDef"; w f.fname; num (Bool.to_int f.is_async); list expr f.decorators; list type_param f.type_params;
    arguments f.fargs; opt expr f.returns; block f.body
  | ClassDef c ->
    w "ClassDef"; w c.cname; list expr c.cdecorators; list type_param c.ctype_params; list expr c.bases;
    list keyword c.keywords; block c.cbody
  | Return v -> w "Return"; opt expr v
  | Delete ts -> w "Delete"; list expr ts
  | Assign (ts, v) -> w "Assign"; list expr ts; expr v
  | AugAssign (t, o, v) -> w "AugAssign"; w (binop o); expr t; expr v
  | AnnAssign (t, a, v, simple) -> w "AnnAssign"; num (Bool.to_int simple); expr t; expr a; opt expr v
  | For (t, it, x, y) -> w "For"; expr t; expr it; block x; block y
  | While (c, x, y) -> w "While"; expr c; block x; block y
  | If (c, x, y) -> w "If"; expr c; block x; block y
  | With (items, x) -> w "With"; list (fun (i : withitem) -> expr i.context_expr; opt expr i.optional_vars) items; block x
  | Raise (x, y) -> w "Raise"; opt expr x; opt expr y
  | Try (x, hs, y, z) ->
    w "Try"; block x; list (fun (h : handler) -> loc h.hloc; opt expr h.htype; opt w h.hname; block h.hbody) hs; block y; block z
  | Assert (x, m) -> w "Assert"; expr x; opt expr m
  | Import ns -> w "Import"; list alias ns
  | ImportFrom (m, ns, level) -> w "ImportFrom"; num level; opt w m; list alias ns
  | Global ns -> w "Global"; list w ns
  | Nonlocal ns -> w "Nonlocal"; list w ns
  | Expr x -> w "Expr"; expr x
  | Pass -> w "Pass" | Break -> w "Break" | Continue -> w "Continue"
  | Match (x, cs) ->
    w "Match"; expr x; list (fun (c : match_case) -> pattern c.pattern; opt expr c.guard; block c.mbody) cs

(* the tree, without the blank at its end *)
let tree (m : module_) = Buffer.clear b; list stmt m.body; Buffer.sub b 0 (Buffer.length b - 1)

let dynamic = ref false

let passes = [
  ("cpython_warnings", (fun m -> Cpython_warnings.check m; m), false);
  ("walrus", (fun m -> Walrus.check m; m), false);
  ("suspend", Suspend.module_, true);
  ("ctxmgr", Ctxmgr.module_, true);
  ("threads", Threads.module_, true);
  ("decorate", (fun m -> Decorate.module_ ~dynamic:!dynamic m), true);
  ("mangle", Mangle.module_, true);
  ("dynamic", (fun m -> Semantic.Dynamic.module_ m), true) ]   (* (of every program, as if it said it is dynamic code) *)

(* what Ctxmgr and Decorate keep of a module for later passes *)
let facts () =
  let places what t = Hashtbl.fold (fun (_, (l : loc)) () acc -> Printf.sprintf "%s %d %d %d %d\n" what l.line l.col l.end_line l.end_col :: acc) t [] in
  let names = Hashtbl.fold (fun (_, made, line) name acc -> Printf.sprintf "source_name %s %d %s\n" made line name :: acc) Ctxmgr.source_names [] in
  let all = places "generated" Ctxmgr.generated @ places "passes_on" Ctxmgr.passes_on @ names
            @ Hashtbl.fold (fun n () acc -> Printf.sprintf "left_out %s\n" n :: acc) Decorate.left_out [] in
  String.concat "" (List.sort compare all)

let write path s = Out_channel.with_open_bin path (fun oc -> output_string oc s)

let () =
  Diag.file := "prog.py";   (* (the port is told the same: a method's def is named by it) *)
  let seconds = Array.make (List.length passes) 0. and programs = ref 0 in
  In_channel.with_open_bin Sys.argv.(1) In_channel.input_all |> String.split_on_char '\n'
  |> List.iter (fun job -> match String.split_on_char ' ' job with
      | [ path; parsed; out ] -> (
        let src = Parse.read_file path in
        match Parse.module_ src with
        | exception Diag.Error _ -> ()
        | m ->
          incr programs;
          dynamic := Semantic.Dynamic.is_dynamic_source src;
          write parsed ((if !dynamic then "dynamic\n" else "static\n") ^ tree m);
          let o = Buffer.create 65536 in
          let last = ref m in
          Hashtbl.reset Ctxmgr.generated;
          Hashtbl.reset Ctxmgr.passes_on;
          Hashtbl.reset Ctxmgr.source_names;
          Hashtbl.reset Decorate.left_out;
          List.iteri (fun i (name, pass, changes) ->
              let start = Unix.gettimeofday () in
              match pass !last with
              | m ->
                seconds.(i) <- seconds.(i) +. Unix.gettimeofday () -. start;
                if changes then (last := m; Printf.bprintf o "== %s %s\n" name (tree m));
                if name = "ctxmgr" || name = "decorate" then Buffer.add_string o (facts ())
              | exception Diag.Error (l, msg) ->
                (* (a := after the error has not been seen: what asks for them asks the tree) *)
                Ast_walk.any_walrus := true;
                Printf.bprintf o "== %s error %d %d %d %d %s\n" name l.line l.col l.end_line l.end_col msg) passes;
          write out (Buffer.contents o))
      | _ -> ());
  Printf.printf "%d programs; %s\n" !programs
    (String.concat ", " (List.mapi (fun i (name, _, _) -> Printf.sprintf "%s %.3f s" name seconds.(i)) passes))
