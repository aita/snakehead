(* SPDX-License-Identifier: MIT *)
(* snakehead repl, the host's side (docs/design/microcontroller.md, sections 8 and 9.2): reads what
   is typed, compiles each chunk against all that is still defined, and sends the device an image
   of what it does not have yet.

   What was typed is kept as cells, a top-level statement each, not as a text: a statement that
   ran is done with, and leaves the names of its variables; a definition stays, since later chunks
   are checked against it and since it may have to be compiled again. A name bound anew (`def f` a
   second time, `f = 5` after `def f`, an import over a variable) means the new thing in every
   function, as in CPython, where a function looks its globals up when it runs. The code on the
   device names a function or a class directly, so the host compiles the cells that mention the
   name again, and the device puts that code in the place of the earlier (vm.cpp, relink).

   A definition replaced is not gone either: `h = f` before the second `def f` keeps the first, an
   object keeps its class. Each definition of a name has its number, by which the device knows it
   (Vmgen.Chunk.device_names); in the program that is checked the last is `f` and an earlier one `f$1`,
   there only where something still needs it. A type named by an earlier cell (a base class, an
   annotation) stays the class it was, because the objects made then are laid out by it. *)
module A = Syntax.Ast
module W = Syntax.Ast_walk
module Diag = Syntax.Diag

(* -- reading a chunk ---------------------------------------------------------------- *)

(* What a text typed so far is: [Open], more lines belong to its last statement whatever they are
   (a bracket or a triple-quoted string not closed, a line that ends with a backslash); [Colon],
   its last line ends with a colon, so that a block follows; [Whole]. *)
type extent = Open | Colon | Whole

let extent (s : string) =
  let exception Unfinished in
  let exception Broken in   (* an error whatever follows: the parser says which *)
  let n = String.length s in
  let i = ref 0 and last = ref ' ' in
  let at k c = !i + k < n && s.[!i + k] = c in
  let ident c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' || Char.code c >= 128 in
  (* a string, from its quote *)
  let rec str ~formatted =
    let q = s.[!i] in
    let triple = at 1 q && at 2 q in
    i := !i + (if triple then 3 else 1);
    let closed = ref false in
    while not !closed do
      if !i >= n then raise (if triple then Unfinished else Broken)
      else if s.[!i] = '\\' then (if !i + 1 >= n then raise Unfinished; i := !i + 2)
      else if s.[!i] = q && (not triple || (at 1 q && at 2 q)) then (i := !i + (if triple then 3 else 1); closed := true)
      else if s.[!i] = '\n' && not triple then raise Broken
      else if formatted && s.[!i] = '{' then (if at 1 '{' then i := !i + 2 else (incr i; field ()))
      else incr i
    done
  (* an f-string's field, after its brace: code, then a format, which may hold fields *)
  and field () =
    code ~in_field:true;
    if !i < n && s.[!i] = ':' then begin
      incr i;
      while !i < n && s.[!i] <> '}' do
        if s.[!i] = '{' then (incr i; field ()) else if s.[!i] = '\n' then raise Broken else incr i
      done
    end;
    if !i >= n then raise Unfinished;
    incr i
  and code ~in_field =
    let depth = ref 0 and stop = ref false in
    while not !stop do
      if !i >= n then (if !depth > 0 || in_field then raise Unfinished; stop := true)
      else match s.[!i] with
        | '#' -> while !i < n && s.[!i] <> '\n' do incr i done
        | '\'' | '"' ->
          (* its prefix: the letters just before it *)
          let j = ref !i in
          while !j > 0 && ident s.[!j - 1] do decr j done;
          let prefix = String.lowercase_ascii (String.sub s !j (!i - !j)) in
          str ~formatted:(List.mem prefix [ "f"; "rf"; "fr" ]);
          last := '"'
        | '\\' when !i + 1 >= n -> raise Unfinished
        | '\\' -> i := !i + 2
        | '(' | '[' | '{' as c -> incr depth; last := c; incr i
        | (':' | '}') when in_field && !depth = 0 -> stop := true
        | ')' | ']' | '}' as c -> if !depth = 0 then raise Broken; decr depth; last := c; incr i
        | ' ' | '\t' | '\r' | '\n' | '\012' -> incr i
        | c -> last := c; incr i
    done in
  match code ~in_field:false with
  | () -> if !last = ':' then Colon else Whole
  | exception Unfinished -> Open
  | exception Broken -> Whole

(* The first word of a compound statement: it goes on until an empty line, as CPython's does, even
   where its body is on the line (`if x: f()`, which an `else:` may follow). *)
let compound line =
  let t = String.trim line in
  let n = String.length t in
  let rec word i = if i < n && ((t.[i] >= 'a' && t.[i] <= 'z') || (t.[i] >= '0' && t.[i] <= '9') || t.[i] = '_') then word (i + 1) else i in
  t <> "" && (t.[0] = '@' || List.mem (String.sub t 0 (word 0)) [ "if"; "while"; "for"; "try"; "with"; "def"; "class"; "async" ])

(* A chunk as typed: a statement's lines. None at the end of the input. *)
let read_chunk () =
  let read p = print_string p; flush stdout; In_channel.input_line stdin in
  let text lines = String.concat "\n" (List.rev lines) in
  (* the lines that finish the statement [lines] (the last first) leaves open *)
  let rec finish lines =
    if extent (text lines) <> Open then lines
    else match read "... " with None -> lines | Some l -> finish (l :: lines) in
  let rec block lines =
    match read "... " with
    | None -> lines
    | Some l when String.trim l = "" -> lines
    | Some l -> block (finish (l :: lines)) in
  match read ">>> " with
  | None -> None
  | Some first when String.trim first = "" -> Some ""
  | Some first ->
    let lines = finish [ first ] in
    Some (text (if compound first || extent (text lines) = Colon then block lines else lines))

(* -- the session -------------------------------------------------------------------- *)

type kind =
  | Def   (** a function *)
  | Class
  | Import   (** an import statement, of the names still bound by it *)
  | Typed_var   (** `x: T = v`: x keeps its type *)
  | Code
      (** a statement that ran: with a lambda or a generator in it, whose code may have to be
          compiled again; with --typed also one that assigns, which gives its variables their types *)

type cell = {
  kind : kind;
  name : string;   (* what it defines ("": Import, Code) *)
  number : int;    (* which definition of the name it is *)
  numbers : (string * int) list;   (* every name's number when it was typed, its own included *)
  stmt : A.stmt;
  first : int; last : int;   (* its chunk's lines in the session's text *)
  stubs : (A.loc * string) list;
      (* its functions that do not check any more against what was bound since (f takes another
         argument now): each raises the error when it is called, as CPython's would *)
}

type state = {
  cells : cell list;   (* as typed *)
  numbers : (string * int) list;   (* each name bound so far: how often it was bound anew *)
  vars : string list;   (* the variables that hold anything (dynamic code's), which are Anys *)
}

let number numbers n = Option.value (List.assoc_opt n numbers) ~default:0

(* a cell another definition of its name replaced *)
let replaced (st : state) c = c.name <> "" && c.number <> number st.numbers c.name
let tree_name (st : state) c = if replaced st c then Printf.sprintf "%s$%d" c.name c.number else c.name
let import_name (a : A.alias) = match a.asname with Some n -> n | None -> List.hd (String.split_on_char '.' a.aname)

(* The names a statement reads of its module: a function's own variables and parameters are not
   (a name too many is only a cell compiled again for nothing). *)
let module_names (s : A.stmt) =
  let rec free (s : A.stmt) =
    let acc = Hashtbl.create 16 in
    (match s.s with
     | A.FunctionDef f ->
       let a = f.fargs in
       W.names_in_stmt acc { s with s = A.FunctionDef { f with body = [] } };
       List.iter (Option.iter (W.names_in_expr acc)) a.kw_defaults;
       let inner = Hashtbl.create 16 in
       List.iter (fun b -> Hashtbl.iter (Hashtbl.replace inner) (free b)) f.body;
       let own = Hashtbl.copy (W.assigned_names f.body) in
       List.iter (fun (x : A.arg) -> Hashtbl.replace own x.name ())
         (a.posonlyargs @ a.args @ a.kwonlyargs @ Option.to_list a.vararg @ Option.to_list a.kwarg);
       let rec globals (s : A.stmt) =
         (match s.s with A.Global ns -> List.iter (fun n -> Hashtbl.replace inner n (); Hashtbl.remove own n) ns | _ -> ());
         List.iter (List.iter globals) (W.blocks s) in
       List.iter globals f.body;
       Hashtbl.iter (fun n () -> if not (Hashtbl.mem own n) then Hashtbl.replace acc n ()) inner
     | A.ClassDef c ->
       W.names_in_stmt acc { s with s = A.ClassDef { c with cbody = [] } };
       List.iter (fun b -> Hashtbl.iter (Hashtbl.replace acc) (free b)) c.cbody
     | _ ->
       W.names_in_stmt acc s;
       List.iter (List.iter (fun b -> Hashtbl.iter (Hashtbl.replace acc) (free b))) (W.blocks s));
    acc in
  free s

(* Whether a statement makes function values or generators that outlive it *)
let keeps_code (s : A.stmt) =
  let rec e (x : A.expr) = (match x.desc with A.Lambda _ | A.GeneratorExp _ -> true | _ -> false) || List.exists e (W.children x) in
  let rec stmt (s : A.stmt) =
    (match s.s with A.FunctionDef _ | A.ClassDef _ -> true | _ -> false)
    || List.exists e (W.stmt_exprs s) || List.exists (List.exists stmt) (W.blocks s) in
  stmt s

(* -- the tree that is checked --------------------------------------------------------- *)

(* [s] with the types it names renamed by [f]: its bases, its annotations *)
let rec map_types f (s : A.stmt) : A.stmt =
  let ty = Syntax.Ctxmgr.map_expr (fun (e : A.expr) ->
      match e.desc with
      | A.Name n -> { e with desc = A.Name (f n) }
      | A.Constant (A.Str t) -> (
        (* a class named before it is defined, "Node" *)
        match W.parse_string_annotation e.loc t with
        | exception Diag.Error _ -> e
        | x ->
          let changed = ref false in
          let x = Syntax.Ctxmgr.map_expr (fun (y : A.expr) -> match y.desc with
              | A.Name n when f n <> n -> changed := true; { y with desc = A.Name (f n) }
              | _ -> y) x in
          if !changed then x else e)
      | _ -> e) in
  let b = List.map (map_types f) in
  let params = List.map (fun (p : A.type_param) -> { p with tbound = Option.map ty p.tbound }) in
  let arg (a : A.arg) = { a with annotation = Option.map ty a.annotation } in
  let desc = match s.s with
    | A.FunctionDef d ->
      let a = d.fargs in
      A.FunctionDef { d with body = b d.body; returns = Option.map ty d.returns; type_params = params d.type_params;
                             fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                                              kwonlyargs = List.map arg a.kwonlyargs; kwarg = Option.map arg a.kwarg } }
    | A.ClassDef c -> A.ClassDef { c with bases = List.map ty c.bases; cbody = b c.cbody; ctype_params = params c.ctype_params }
    | A.AnnAssign (t, a, v, simple) -> A.AnnAssign (t, ty a, v, simple)
    | A.For (t, it, x, y) -> A.For (t, it, b x, b y)
    | A.While (c, x, y) -> A.While (c, b x, b y)
    | A.If (c, x, y) -> A.If (c, b x, b y)
    | A.With (items, x) -> A.With (items, b x)
    | A.Try (x, hs, y, z) -> A.Try (b x, List.map (fun (h : A.handler) -> { h with hbody = b h.hbody }) hs, b y, b z)
    | A.Match (x, cases) -> A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = b c.mbody }) cases)
    | d -> d in
  { s with s = desc }

let mk = A.mk

(* The chunk's statements as the prompt means them. A str on its own is a value to show, where the
   checker takes it for a comment: made the f-string without fields, which it does not. *)
let rec as_typed (s : A.stmt) : A.stmt =
  let b = List.map as_typed in
  let desc = match s.s with
    | A.Expr ({ desc = A.Constant (A.Str _); _ } as e) -> A.Expr { e with desc = A.JoinedStr [ e ] }
    | A.For (t, it, x, y) -> A.For (t, it, b x, b y)
    | A.While (c, x, y) -> A.While (c, b x, b y)
    (* (`if __name__ == "__main__":` holds here, where a program's is taken for its start) *)
    | A.If (c, x, y) when W.main_block s <> None || W.is_main_guard s <> None -> A.If ({ c with desc = A.Constant (A.Bool true) }, b x, b y)
    | A.If (c, x, y) -> A.If (c, b x, b y)
    | A.With (items, x) -> A.With (items, b x)
    | A.Try (x, hs, y, z) -> A.Try (b x, List.map (fun (h : A.handler) -> { h with hbody = b h.hbody }) hs, b y, b z)
    | A.Match (x, cases) -> A.Match (x, List.map (fun (c : A.match_case) -> { c with mbody = b c.mbody }) cases)
    | d -> d in
  { s with s = desc }

(* the functions at [stubs]' places raise what the checker said of them *)
let rec stubbed stubs (s : A.stmt) : A.stmt =
  let b = List.map (stubbed stubs) in
  match s.s with
  | A.FunctionDef f -> (
    match List.assoc_opt s.sloc stubs with
    | Some msg ->
      let l = s.sloc in
      let error = mk (A.Call (mk (A.Name "TypeError") l, [ mk (A.Constant (A.Str msg)) l ], [])) l in
      { s with s = A.FunctionDef { f with body = [ { A.s = A.Raise (Some error, None); sloc = l } ] } }
    | None -> { s with s = A.FunctionDef { f with body = b f.body } })
  | A.ClassDef c -> { s with s = A.ClassDef { c with cbody = b c.cbody } }
  | A.If (c, x, y) -> { s with s = A.If (c, b x, b y) }
  | _ -> s

(* The innermost function of [s] that has [line] in it: its place *)
let rec function_at line (s : A.stmt) =
  if line < s.sloc.line || line > s.sloc.end_line then None
  else
    let within = List.find_map (function_at line) in
    match s.s with
    | A.FunctionDef f -> Some (Option.value (within f.body) ~default:s.sloc)
    | A.ClassDef c -> within c.cbody
    | _ -> within (List.concat (W.blocks s))

(* A cell's statement as the program has it now; None: nothing of it is left (an import whose
   names are all bound to something else). *)
let cell_stmt (st : state) c =
  let s = stubbed c.stubs c.stmt in
  (* [n] as it was when the cell was typed *)
  let then_ kinds n =
    match List.assoc_opt n c.numbers with
    | Some k when k <> number st.numbers n
               && List.exists (fun d -> List.mem d.kind kinds && d.name = n && d.number = k) st.cells -> Printf.sprintf "%s$%d" n k
    | _ -> n in
  let s =
    if st.numbers = c.numbers then s
    (* a statement that is here for its variables' types alone: they are of what it called then *)
    else if c.kind = Code && not (keeps_code s) then
      Syntax.Ctxmgr.map_stmt (fun e -> match e.desc with
          | A.Name n -> { e with desc = A.Name (then_ [ Def; Class ] n) }
          | _ -> e) s
    (* else the classes it names as types: those of its time *)
    else map_types (then_ [ Class ]) s in
  let name = tree_name st c in
  let still (a : A.alias) = a.aname = "*" || number c.numbers (import_name a) = number st.numbers (import_name a) in
  match s.s with
  | A.FunctionDef f -> Some { s with s = A.FunctionDef { f with fname = name } }
  | A.ClassDef k -> Some { s with s = A.ClassDef { k with cname = name } }
  | A.AnnAssign (t, a, v, simple) when c.kind = Typed_var -> Some { s with s = A.AnnAssign ({ t with desc = A.Name name }, a, v, simple) }
  | A.Import names -> (match List.filter still names with [] -> None | names -> Some { s with s = A.Import names })
  | A.ImportFrom (m, names, level) -> (match List.filter still names with [] -> None | names -> Some { s with s = A.ImportFrom (m, names, level) })
  | _ -> Some s

(* The names in a statement, its functions' own and its types' too *)
let names_in (s : A.stmt) =
  let acc = Hashtbl.create 16 in
  W.names_in_stmt acc s;
  (match s.s with A.FunctionDef f -> List.iter (Option.iter (W.names_in_expr acc)) f.fargs.kw_defaults | _ -> ());
  acc

(* -- a chunk's place in the session ----------------------------------------------------- *)

type plan = {
  after : state;            (* the session once the chunk has run *)
  own : cell list;          (* the chunk's cells that stay *)
  body : A.stmt list;       (* what it runs *)
  redo : cell list;         (* the earlier cells to compile again *)
}

(* The highest number the device has of each name: that of a definition that raised is not used again,
   though the name keeps its earlier one *)
let used_numbers : (string, int) Hashtbl.t = Hashtbl.create 16
let used n = Option.value (Hashtbl.find_opt used_numbers n) ~default:0

(* What the chunk [stmts], at the lines [first] to [last], binds and what that changes.
   [retype]: variables whose declared type a plain assignment ends (`x = "s"` after `x: int = 5`),
   for a chunk that does not check with the types they have. *)
let plan ~dynamic ~retype (st : state) (stmts : A.stmt list) ~first ~last =
  let current n = List.find_opt (fun c -> c.name = n && not (replaced st c)) st.cells in
  let imported n =
    List.concat_map (fun c -> match c.stmt.s with
        | A.Import names -> List.filter_map (fun (a : A.alias) ->
            if import_name a <> n || number c.numbers n <> number st.numbers n then None
            else if a.asname = None then Some (None, n) else Some (None, a.aname)) names
        | A.ImportFrom (m, names, level) -> List.filter_map (fun (a : A.alias) ->
            if import_name a <> n || number c.numbers n <> number st.numbers n then None
            else Some (Some (m, level), a.aname)) names
        | _ -> []) st.cells in
  let numbers = ref st.numbers and changed = ref [] in
  let bind n = numbers := (n, 1 + max (number !numbers n) (used n)) :: List.remove_assoc n !numbers; if not (List.mem n !changed) then changed := n :: !changed in
  let same_import n what = number st.numbers n > 0 && List.mem what (imported n) in
  let vars = if dynamic then Semantic.Dynamic.to_declare ~params:[] stmts else [] in
  List.iter (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f -> bind f.fname
      | A.ClassDef c -> bind c.cname
      | A.Import names -> List.iter (fun (a : A.alias) ->
          let n = import_name a in
          if not (same_import n (None, if a.asname = None then n else a.aname)) then bind n) names
      | A.ImportFrom (m, names, level) -> List.iter (fun (a : A.alias) ->
          if a.aname <> "*" && not (same_import (import_name a) (Some (m, level), a.aname)) then bind (import_name a)) names
      | A.AnnAssign ({ desc = A.Name n; _ }, ann, Some _, _) ->
        let strip = Syntax.Ctxmgr.map_expr (fun e -> { e with loc = A.no_loc }) in
        (match current n with
         | Some { stmt = { s = A.AnnAssign (_, before, _, _); _ }; _ } when strip before = strip ann -> ()
         | _ -> bind n)
      | _ -> ()) stmts;
  List.iter (fun n ->
      if not (List.mem n st.vars) then
        match current n with
        | Some { kind = Typed_var; _ } when not (List.mem n retype) -> ()
        | _ -> bind n) vars;
  let numbers = !numbers and changed = !changed in
  let cell kind name stmt = { kind; name; number = number numbers name; numbers; stmt; first; last; stubs = [] } in
  (* the chunk's own statements: what they evaluate before they bind (a base, a decorator, a
     default, the right side of `f = cache(f)`) means the definition before *)
  let before n = match current n with
    | Some c when List.mem n changed && (c.kind = Def || c.kind = Class) -> Some (Printf.sprintf "%s$%d" c.name c.number)
    | _ -> None in
  let old n e = match before n with
    | Some o -> Syntax.Ctxmgr.map_expr (fun (x : A.expr) -> if x.desc = A.Name n then { x with desc = A.Name o } else x) e
    | None -> e in
  let prelude = List.filter_map (fun n ->
      match before n with
      | Some o when List.exists (fun (s : A.stmt) ->
          let read = Hashtbl.create 8 in
          (match s.s with A.Assign ([ { desc = A.Name _; _ } ], v) -> W.names_in_expr read v | _ -> W.names_in_stmt read s);
          Hashtbl.mem read n) stmts ->
        let l = (List.hd stmts).sloc in
        Some { A.s = A.Assign ([ mk (A.Name n) l ], mk (A.Name o) l); sloc = l }
      | _ -> None) vars in
  let stmts = List.map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f ->
        let o = old f.fname in
        { s with s = A.FunctionDef { f with decorators = List.map o f.decorators;
                                            fargs = { f.fargs with defaults = List.map o f.fargs.defaults; kw_defaults = List.map (Option.map o) f.fargs.kw_defaults } } }
      | A.ClassDef c -> { s with s = A.ClassDef { c with bases = List.map (old c.cname) c.bases; cdecorators = List.map (old c.cname) c.cdecorators } }
      | _ -> s) stmts in
  let own = List.filter_map (fun (s : A.stmt) ->
      match s.s with
      | A.FunctionDef f -> Some (cell Def f.fname s)
      | A.ClassDef c -> Some (cell Class c.cname s)
      | A.Import _ | A.ImportFrom _ -> Some (cell Import "" s)
      | A.AnnAssign ({ desc = A.Name n; _ }, _, Some _, _) -> Some (cell Typed_var n s)
      | _ -> if keeps_code s || (not dynamic && Hashtbl.length (W.assigned_names [ s ]) > 0) then Some (cell Code "" s) else None) stmts in
  (* a cell typed again as it was (the same import, `x: int = 6`) goes in the earlier one's place *)
  let imports (s : A.stmt) =
    let names = List.map (fun (a : A.alias) -> (a.aname, a.asname)) in
    match s.s with
    | A.Import ns -> Some (None, names ns)
    | A.ImportFrom (m, ns, level) -> Some (Some (m, level), names ns)
    | _ -> None in
  let again c =
    match c.kind with
    | Import -> List.exists (fun d -> d.kind = Import && imports d.stmt = imports c.stmt) own
    | Typed_var -> List.exists (fun d -> d.name = c.name && d.number = c.number) own
    | Def | Class | Code -> false in
  let cells = List.filter (fun c -> not (again c)) st.cells in
  let after = { cells = cells @ own; numbers;
                vars = List.filter (fun n -> not (List.exists (fun c -> c.name = n && c.number = number numbers n) own)
                                             && not (List.mem n changed && not (List.mem n vars))) st.vars
                       @ List.filter (fun n -> not (List.mem n st.vars) && List.mem n changed) vars } in
  (* a cell is compiled again where it mentions a name bound anew; where it is generic, so are
     those that mention it, whose code names its instances *)
  let rec closure names redo =
    let more = List.filter (fun c ->
        c.kind <> Import && c.kind <> Typed_var && (c.kind <> Code || keeps_code c.stmt) && not (List.memq c redo)
        && (let reads = module_names c.stmt in List.exists (Hashtbl.mem reads) names)) cells in
    if more = [] then redo
    else
      let generic = List.filter_map (fun c -> match c.stmt.s with
          | A.FunctionDef { type_params = _ :: _; _ } | A.ClassDef { ctype_params = _ :: _; _ } -> Some c.name
          | _ -> None) more in
      (* (typed code may leave out a result's type, which then depends on what is called) *)
      closure (if dynamic then generic else List.map (fun c -> c.name) more) (redo @ more) in
  { after; own; body = prelude @ stmts; redo = closure changed [] }

(* The program to check: what is still defined, then the chunk. *)
let program ~dynamic (p : plan) =
  let st = p.after in
  let earlier = List.filter (fun c -> not (List.memq c p.own)) st.cells in
  let redone c = List.exists (fun d -> d.first = c.first && d.stmt == c.stmt) p.redo in
  let shown = List.filter_map (fun c -> Option.map (fun s -> (c, s)) (cell_stmt st c)) earlier in
  let always (c, _) = redone c || (not (replaced st c) && (c.kind <> Code || not dynamic)) in
  (* and the replaced definitions that those name, and theirs *)
  let rec add wanted stmts =
    let named = List.map names_in stmts in
    let more = List.filter (fun ((c, _) as x) ->
        replaced st c && not (List.memq x wanted) && List.exists (fun names -> Hashtbl.mem names (tree_name st c)) named) shown in
    if more = [] then wanted else add (wanted @ more) (List.map snd more) in
  let first = List.filter always shown in
  let wanted = add first (p.body @ List.map snd first) in
  (* (a statement before them all, so that a str typed first is no docstring) *)
  { A.body = { A.s = A.Pass; sloc = A.no_loc } :: List.map snd (List.filter (fun x -> List.memq x wanted) shown) @ p.body }

(* -- the device ----------------------------------------------------------------------- *)

let send (dev_out, dev_in) image =
  output_string dev_in "SHRP";
  let n = String.length image in
  output_string dev_in (String.init 4 (fun i -> Char.chr ((n lsr (8 * i)) land 0xff)));
  output_string dev_in image;
  flush dev_in;
  (* the device's output, shown as it comes, until its end mark: "\x1e", the status and a newline *)
  let buf = Bytes.create 4096 in
  let rec wait mark =
    match In_channel.input dev_out buf 0 (Bytes.length buf) with
    | 0 -> prerr_endline "repl: the device closed the connection"; exit 1
    | n ->
      let got = Bytes.sub_string buf 0 n in
      let shown, mark = match mark, String.index_opt got '\x1e' with
        | Some m, _ -> ("", Some (m ^ got))
        | None, Some i -> (String.sub got 0 i, Some (String.sub got i (n - i)))
        | None, None -> (got, None) in
      print_string shown;
      flush stdout;
      match mark with
      | Some m when String.contains m '\n' -> int_of_string_opt (String.trim (String.sub m 1 (String.index m '\n' - 1)))
      | _ -> wait mark in
  wait None

let run ~project ~device:cmd ~dynamic () =
  (* a name for the program's file, in a directory of its own (no file is written) *)
  let dir = Filename.concat (Filename.get_temp_dir_name ()) (Printf.sprintf "snakehead-repl-%d" (Unix.getpid ())) in
  let file = Filename.concat dir "repl.py" in
  (* dynamic code (docs/design/microcontroller.md, 9.8) unless --typed *)
  if dynamic then Semantic.Dynamic.forced := [ file ];
  Semantic.Class_consts.open_ended := true;
  let device = Unix.open_process cmd in
  set_binary_mode_out (snd device) true;
  let text = Buffer.create 4096 and lines = ref 0 in   (* all that was typed: a line's number is its own for good *)
  let starts = ref [] in   (* the chunks' first lines, the last first *)
  let own_line l = match List.find_opt (fun s -> s <= l) !starts with Some s -> l - s + 1 | None -> l in
  let state = ref { cells = []; numbers = []; vars = [] } and chunks = ref 0 in
  let place (l : A.loc) = if l = A.no_loc then l else { l with A.line = own_line l.line; end_line = own_line l.end_line } in
  let complain (l : A.loc) msg =
    (* (an error in another module is at that module's file) *)
    let own = !Diag.file = "" || !Diag.file = file || !Diag.file = "repl.py" in
    prerr_endline (Vmgen.Chunk.written_name (if own then Diag.format ~file:"<stdin>" (place l) msg else Diag.format ~file:!Diag.file l msg)) in
  let made = Hashtbl.create 64 in   (* the types of the device's variables and fields, by its names *)
  let compile (p : plan) ~first ~last =
    Hashtbl.reset Vmgen.Chunk.device_names;
    List.iter (fun (n, k) -> if k > 1 then Hashtbl.replace Vmgen.Chunk.device_names n (Printf.sprintf "%s$%d" n k);
                (* (the first definition is the plain name there, whatever the tree calls it) *)
                Hashtbl.replace Vmgen.Chunk.device_names (n ^ "$1") n) p.after.numbers;
    Semantic.Dynamic.known := p.after.vars;
    Semantic.Front.given := Some (file, (Buffer.contents text, program ~dynamic p));
    Diag.warning_view := (fun w ->
        if w.wloc.line >= first && w.wloc.line <= last then Some { w with wfile = "<stdin>"; wloc = place w.wloc } else None);
    Diag.file := "";
    let program = Semantic.Front.load_program ~project file in
    let within cells (l : A.loc) = List.exists (fun c -> l.line >= c.first && l.line <= c.last) cells in
    incr chunks;
    let rec values (s : A.stmt) =
      match s.s with
      | A.Expr _ -> [ s.sloc ]
      | A.FunctionDef _ | A.ClassDef _ -> []
      | _ -> List.concat_map (List.concat_map values) (W.blocks s) in
    let values = List.concat_map values p.body in
    Repl_chunk.compile_chunk program ~fresh:(fun l -> l.line >= first && l.line <= last) ~again:(within p.redo) ~shows:(fun l -> List.mem l values) ~line:own_line ~chunk:!chunks in
  (* the chunk compiled, an earlier function that no longer checks against it made one that raises
     the error when it is called. Error: what is wrong with the chunk itself, and where. *)
  let rec attempt (p : plan) ~first ~last =
    let failed (l : A.loc) msg =
      let here c = l.line >= c.first && l.line <= c.last in
      match List.find_opt (fun c -> here c && not (List.memq c p.own)) p.after.cells with
      | Some c when !Diag.file = "" || !Diag.file = file || !Diag.file = "repl.py" -> (
        match function_at l.line c.stmt with
        | Some at when not (List.mem_assoc at c.stubs) ->
          let c' = { c with stubs = (at, Vmgen.Chunk.written_name msg) :: c.stubs } in
          let swap = List.map (fun d -> if d == c then c' else d) in
          let redo = if List.memq c p.redo then swap p.redo else c' :: p.redo in
          attempt { p with after = { p.after with cells = swap p.after.cells }; redo } ~first ~last
        | _ -> Error (l, msg))
      | _ -> Error (l, msg) in
    match compile p ~first ~last with
    | exception Diag.Error (l, msg) -> failed l msg
    | exception Vmgen.Unsupported (l, msg) -> failed l ("not supported by the VM yet: " ^ msg)
    | image, links, types ->
      (* a variable or a field made before, whose type the program would now have another of (typed
         code: `x = f()`, and f typed again with another result): its word on the device is what it
         was *)
      match List.find_opt (fun (n, t) -> match Hashtbl.find_opt made n with Some before -> before <> t | None -> false) types with
      | Some (n, t) ->
        let name = String.sub n (String.index n '.' + 1) (String.length n - String.index n '.' - 1) in
        Error (List.hd (List.map (fun (s : A.stmt) -> s.sloc) p.body @ [ A.no_loc ]),
               Printf.sprintf "%s, which has a value already, would be a %s here and no longer a %s: use another name, or start again" name t (Hashtbl.find made n))
      | None -> Ok (p, (image, links, types)) in
  let deliver (image, links, types) =
    let status = send device image in
    if status <> Some 3 then begin
      List.iter (fun l -> Hashtbl.replace Vmgen.Chunk.on_device l ()) links;
      List.iter (fun (n, t) -> Hashtbl.replace made n t) types
    end;
    status in
  let chunk_run (stmts : A.stmt list) ~first ~last =
    let before = !state in
    (* (what is compiled again is checked as it was typed) *)
    let make retype =
      let p = plan ~dynamic ~retype before stmts ~first ~last in
      let fresh = List.map (fun c -> (c, { c with stubs = [] })) p.redo in
      let swap = List.map (fun c -> match List.assq_opt c fresh with Some d -> d | None -> c) in
      { p with after = { p.after with cells = swap p.after.cells }; redo = List.map snd fresh } in
    let typed_vars = List.filter (fun n -> List.exists (fun c -> c.kind = Typed_var && c.name = n && not (replaced before c)) before.cells)
        (if dynamic then Semantic.Dynamic.to_declare ~params:[] stmts else []) in
    let result = match attempt (make []) ~first ~last with
      | Error e when typed_vars <> [] -> (match attempt (make typed_vars) ~first ~last with Error _ -> Error e | ok -> ok)
      | r -> r in
    match result with
    | Error (l, msg) -> complain l msg
    | Ok (p, image) ->
      let status = deliver image in
      if status <> Some 3 then List.iter (fun (n, k) -> Hashtbl.replace used_numbers n (max k (used n))) p.after.numbers;
      match status with
      | Some 0 -> state := p.after
      | Some 1 ->
        (* it raised: an assignment, an import, a def (its default, its decorator) or a class (its body)
           alone has bound nothing *)
        let bound_nothing = match stmts with
          | [ { s = A.Assign ([ { desc = A.Name _; _ } ], _) | A.AnnAssign ({ desc = A.Name _; _ }, _, _, _) | A.Import _ | A.ImportFrom _
                 | A.FunctionDef _ | A.ClassDef _; _ } ] -> true
          | _ -> false in
        if not bound_nothing || p.after.numbers = before.numbers then state := p.after
        else if p.redo <> [] then begin
          (* what was compiled for the new meaning goes back to the earlier one *)
          let old = List.filter (fun c -> List.exists (fun d -> d.stmt == c.stmt) p.redo) before.cells in
          match attempt { after = before; own = []; body = []; redo = old } ~first ~last with
          | Ok (p, image) -> ignore (deliver image); state := p.after
          | Error (l, msg) -> complain l msg
        end
      | _ -> () in
  print_endline "Snakehead REPL (the register VM; an empty line ends a block, Ctrl-D quits)";
  let rec loop () =
    match read_chunk () with
    | None -> print_newline ()
    | Some "" -> loop ()
    | Some chunk ->
      let first = !lines + 1 in
      let count = List.length (String.split_on_char '\n' chunk) in
      let last = first + count - 1 in
      starts := first :: !starts;
      (* parsed at its lines of the session's text *)
      Diag.file := "";
      (match Syntax.Parse.module_ (String.make !lines '\n' ^ chunk ^ "\n") with
       | exception Diag.Error (l, msg) -> complain l msg
       | { A.body = [] } -> ()
       | { A.body } -> 
         Buffer.add_string text chunk;
         Buffer.add_char text '\n';
         lines := last;
         chunk_run (List.map as_typed body) ~first ~last);
      flush stderr;
      loop () in
  loop ();
  close_out (snd device);
  (* a board's serial line has no end of input: the device stops when it is told to *)
  (try Unix.kill (Unix.process_pid device) Sys.sigterm with Unix.Unix_error _ -> ());
  ignore (Unix.close_process device);
  exit 0
