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

module Unix = Host_unix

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

(* Whether Enter ends a text typed in the editor, as CPython's does: a whole statement of one line
   (`if x: f()` too, which the lines of a pipe go on after), or one whose last line closed what was
   open; a compound statement of several lines, or several statements, at an empty line. *)
let finished text =
  let lines = String.split_on_char '\n' text in
  let last = List.nth lines (List.length lines - 1) in
  let rec open_until_the_end sofar = function
    | [] | [ _ ] -> true
    | l :: rest -> let sofar = if sofar = "" then l else sofar ^ "\n" ^ l in extent sofar = Open && open_until_the_end sofar rest in
  match extent text with
  | Open -> false
  | Colon | Whole when String.trim last = "" -> true
  | Colon -> false
  | Whole ->
    if List.length lines = 1 then not (String.starts_with ~prefix:"@" (String.trim text))
    else open_until_the_end "" lines && not (compound (List.hd lines))

(* A chunk as lines are typed, or come from a pipe: a statement's. None at the end of the input. *)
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
          compiled again; with --mode=snakehead also one that assigns, which gives its variables their types *)

type cell = {
  kind : kind;
  name : string;   (* what it defines ("": Import, Code) *)
  number : int;    (* which definition of the name it is *)
  numbers : (string * int) list;   (* every name's number when it was typed, its own included *)
  stmt : A.stmt;
  first : int; last : int;   (* its chunk's lines in the session's text *)
  reads : (string, unit) Hashtbl.t Lazy.t;   (* the names it reads of its module (module_names) *)
  names : (string, unit) Hashtbl.t Lazy.t;   (* all the names in it (names_in) *)
  stubs : (A.loc * string) list;
      (* its functions that do not check any more against what was bound since (f takes another
         argument now): each raises the error when it is called, as CPython's would *)
}

type state = {
  cells : cell list;   (* as typed *)
  numbers : (string * int) list;   (* each name bound so far: how often it was bound anew *)
  vars : string list;   (* the variables that hold anything (dynamic code's), which are Anys *)
  loose : string list;
      (* those of them that may not be bound: the statement that would bind it may not have come to it
         (`if c: x = 1`, `global x` in a function). A read tests it, and raises NameError. *)
}

let number numbers n = Option.value (List.assoc_opt n numbers) ~default:0

(* a cell another definition of its name replaced *)
let replaced (st : state) c = c.name <> "" && c.number <> number st.numbers c.name
let tree_name (st : state) c = if replaced st c then Printf.sprintf "%s$%d" c.name c.number else c.name
let import_name (a : A.alias) = match a.asname with Some n -> n | None -> List.hd (String.split_on_char '.' a.aname)

(* All the names in a statement, its functions' own, its types' and those in strings that are types *)
let names_in (s : A.stmt) =
  let acc = Hashtbl.create 16 in
  W.names_in_stmt acc s;
  (* (which leaves out what the checker refuses elsewhere: a lambda's defaults) *)
  ignore (Syntax.Ctxmgr.map_stmt (fun e -> (match e.desc with A.Name n -> Hashtbl.replace acc n () | _ -> ()); e) s);
  let rec globals (s : A.stmt) =
    (match s.s with
     | A.Global ns | A.Nonlocal ns -> List.iter (fun n -> Hashtbl.replace acc n ()) ns
     | A.FunctionDef f -> List.iter globals f.body
     | A.ClassDef c -> List.iter globals c.cbody
     | _ -> ());
    List.iter (List.iter globals) (W.blocks s) in
  globals s;
  acc

(* The names a statement reads of its module: a function's own variables and parameters are not
   (a name too many is only a cell compiled again for nothing). *)
let module_names (s : A.stmt) =
  let add acc s = Hashtbl.iter (Hashtbl.replace acc) (names_in s) in
  let rec free (s : A.stmt) =
    let acc = Hashtbl.create 16 in
    (match s.s with
     | A.FunctionDef f ->
       let a = f.fargs in
       add acc { s with s = A.FunctionDef { f with body = [] } };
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
       add acc { s with s = A.ClassDef { c with cbody = [] } };
       List.iter (fun b -> Hashtbl.iter (Hashtbl.replace acc) (free b)) c.cbody
     | _ ->
       add acc s;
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

(* The numbers of the functions made in blocks, by line: above any definition's of the session *)
let block_functions = 1_000_000

(* The chunk's statements as the prompt means them. [bound]: whether the session binds a name. `exit()`
   and `quit()` leave, as CPython's do; the names alone say so. A str on its own is a value to show, where the
   checker takes it for a comment: made the f-string without fields, which it does not. *)
let rec as_typed ~bound (s : A.stmt) : A.stmt =
  (* (a function made in a block is a value given to a variable, as every def is in CPython) *)
  let b = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef f ->
        let hidden = Printf.sprintf "%s$%d" f.fname (block_functions + s.sloc.line) in
        [ { s with s = A.FunctionDef { f with fname = hidden } };
          { s with s = A.Assign ([ mk (A.Name f.fname) s.sloc ], mk (A.Name hidden) s.sloc) } ]
      | _ -> [ as_typed ~bound s ]) in
  let leaves n = (n = "exit" || n = "quit") && not (bound n) in
  let desc = match s.s with
    | A.Expr ({ desc = A.Call ({ desc = A.Name n; _ } as f, args, []); _ } as e) when leaves n && List.length args < 2 ->
      A.Raise (Some { e with desc = A.Call ({ f with desc = A.Name "SystemExit" }, args, []) }, None)
    | A.Expr ({ desc = A.Name n; _ } as e) when leaves n ->
      let text = Printf.sprintf "Use %s() or %s to exit" n (if Sys.win32 then "Ctrl-Z plus Return" else "Ctrl-D (i.e. EOF)") in
      A.Expr { e with desc = A.Call (mk (A.Name "print") e.loc, [ mk (A.Constant (A.Str text)) e.loc ], []) }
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

(* A statement whose values are not shown: its expression statements at columns that say so (as a
   copy's are, Ast.copied, whose place in the file is taken from them alike) *)
let hidden_column = 10 * A.copy_columns
let rec no_values (s : A.stmt) : A.stmt =
  let b = List.map no_values in
  match s.s with
  | A.Expr _ -> { s with sloc = { s.sloc with col = s.sloc.col + hidden_column } }
  | A.For (t, it, x, y) -> { s with s = A.For (t, it, b x, b y) }
  | A.While (c, x, y) -> { s with s = A.While (c, b x, b y) }
  | A.If (c, x, y) -> { s with s = A.If (c, b x, b y) }
  | A.With (items, x) -> { s with s = A.With (items, b x) }
  | A.Try (x, hs, y, z) -> { s with s = A.Try (b x, List.map (fun (h : A.handler) -> { h with hbody = b h.hbody }) hs, b y, b z) }
  | _ -> s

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
let cell_stmt ~dynamic (st : state) c =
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
  (* a statement kept for the functions it made: what it assigned is not bound again by it, and may be
     a def or a class now *)
  | A.Assign (ts, v) when c.kind = Code && dynamic ->
    let taken n = not (List.mem n st.vars)   (* (deleted since) *)
                  || List.exists (fun d -> (d.name = n || (d.kind = Import && List.mem n (W.import_names d.stmt))) && not (replaced st d)) st.cells in
    let rec target (t : A.expr) = match t.desc with
      | A.Name n when taken n -> { t with desc = A.Name ("_was_" ^ n) }
      | A.Tuple xs -> { t with desc = A.Tuple (List.map target xs) }
      | A.List xs -> { t with desc = A.List (List.map target xs) }
      | A.Starred x -> { t with desc = A.Starred (target x) }
      | _ -> t in
    Some { s with s = A.Assign (List.map target ts, v) }
  | _ -> Some s

(* -- a chunk's place in the session ----------------------------------------------------- *)

type plan = {
  after : state;            (* the session once the chunk has run *)
  own : cell list;          (* the chunk's cells that stay *)
  body : A.stmt list;       (* what it runs *)
  redo : cell list;         (* the earlier cells to compile again *)
  loose_here : string list; (* the variables that may not be bound where the chunk's code reads them *)
  reloads : A.stmt list;    (* imports of modules loaded again, before all: the first import of a module runs its top *)
}

(* The highest number the device has of each name: that of a definition that raised is not used again,
   though the name keeps its earlier one *)
let used_numbers : (string, int) Hashtbl.t = Hashtbl.create 16
let used n = Option.value (Hashtbl.find_opt used_numbers n) ~default:0

(* The statements without `del x` of a name at the top, which `plan` does itself: it gives a name no value *)
let without_dels stmts =
  List.filter (fun (s : A.stmt) -> match s.s with
      | A.Delete ts -> List.exists (fun (t : A.expr) -> match t.desc with A.Name _ -> false | _ -> true) ts
      | _ -> true) stmts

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
  (* (a `del x` at the top is none of these: below) *)
  let vars = if dynamic then Semantic.Dynamic.to_declare ~params:[] (without_dels stmts) else [] in
  (* a function's `global x` of a name nothing binds yet: a variable, bound once the function has run *)
  let rec globals (s : A.stmt) =
    (match s.s with A.Global ns -> ns | A.FunctionDef f -> List.concat_map globals f.body | A.ClassDef c -> List.concat_map globals c.cbody
                  | _ -> List.concat_map (List.concat_map globals) (W.blocks s)) in
  let is_bound n = List.mem n st.vars || List.mem n vars || current n <> None || (number st.numbers n > 0 && imported n <> []) in
  let promised = if dynamic then List.sort_uniq compare (List.filter (fun n -> not (is_bound n)) (List.concat_map globals stmts)) else [] in
  let vars = vars @ promised in
  (* `del x`: the name is not bound any more; the variable lets go of its value *)
  let deleted = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.Delete ts when dynamic -> List.filter_map (fun (t : A.expr) -> match t.desc with A.Name n when is_bound n -> Some n | _ -> None) ts
      | _ -> []) stmts in
  let stmts = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.Delete ts when dynamic ->
        List.filter_map (fun (t : A.expr) ->
            let at desc = Some { s with s = desc } in
            match t.desc with
            | A.Name n when List.mem n st.vars ->
              at (A.Assign ([ { t with desc = A.Name (Printf.sprintf "%s$%d" n (number st.numbers n)) } ], mk (A.Constant A.None_) t.loc))
            | A.Name n when is_bound n -> None
            | A.Name _ -> at (A.Expr t)   (* (its NameError) *)
            (* (`del d[k]`: in a block, since the checker takes none at a module's top) *)
            | _ -> at (A.If (mk (A.Constant (A.Bool true)) t.loc, [ { s with s = A.Delete [ t ] } ], []))) ts
      | _ -> [ s ]) stmts in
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
  List.iter bind deleted;
  let numbers = !numbers and changed = !changed in
  let cell kind name stmt = { kind; name; number = number numbers name; numbers; stmt; first; last; stubs = [];
                              reads = lazy (module_names stmt); names = lazy (names_in stmt) } in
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
  let fresh = List.filter (fun n -> not (List.mem n st.vars) && List.mem n changed) vars in
  (* the variables the chunk binds for certain, if it ends *)
  let sure = List.concat_map (fun (s : A.stmt) -> match s.s with
      | A.Assign (ts, _) -> List.concat_map W.target_names ts
      | A.With (items, _) -> List.concat_map (fun (i : A.withitem) -> match i.optional_vars with Some t -> W.target_names t | None -> []) items
      | _ -> []) stmts in
  (* a loop's variables are bound where its body reads them *)
  let looped = match stmts with
    | [ { s = A.For (t, it, _, _); _ } ] ->
      let read = Hashtbl.create 8 in
      W.names_in_expr read it;
      List.filter (fun n -> not (Hashtbl.mem read n)) (W.target_names t)
    | _ -> [] in
  (* one assignment binds or raises; else a new variable starts as not bound *)
  let single = match stmts with [ { s = A.Assign ([ { desc = A.Name _; _ } ], _); _ } ] -> true | _ -> false in
  let unbound_first = if single || not dynamic then [] else List.filter (fun n -> before n = None) fresh in
  let start = List.map (fun n ->
      let l = (List.hd stmts).sloc in
      { A.s = A.Assign ([ mk (A.Name n) l ], mk (A.Name Semantic.Dynamic.unbound_name) l); sloc = l }) unbound_first in
  let after = { cells = cells @ own; numbers;
                vars = List.filter (fun n -> not (List.exists (fun c -> c.name = n && c.number = number numbers n) own)
                                             && not (List.mem n changed && not (List.mem n vars))) st.vars
                       @ fresh;
                loose = List.filter (fun n -> not (List.mem n sure || List.mem n deleted)) (st.loose @ fresh) } in
  (* a cell is compiled again where it mentions a name bound anew; where it is generic, so are
     those that mention it, whose code names its instances *)
  let rec closure names redo =
    let more = List.filter (fun c ->
        c.kind <> Import && c.kind <> Typed_var && (c.kind <> Code || keeps_code c.stmt) && not (List.memq c redo)
        && List.exists (Hashtbl.mem (Lazy.force c.reads)) names) cells in
    if more = [] then redo
    else
      let generic = List.filter_map (fun c -> match c.stmt.s with
          | A.FunctionDef { type_params = _ :: _; _ } | A.ClassDef { ctype_params = _ :: _; _ } -> Some c.name
          | _ -> None) more in
      (* (typed code may leave out a result's type, which then depends on what is called) *)
      closure (if dynamic then generic else List.map (fun c -> c.name) more) (redo @ more) in
  { after; own; body = start @ prelude @ stmts; redo = closure changed [];
    loose_here = List.filter (fun n -> not (List.mem n looped)) (st.loose @ unbound_first); reloads = [] }

(* The program to check: the chunk, and what it needs of what is still defined: the cells it names,
   those they name and so on, and the classes derived from a class among them, on which it depends
   how the class's methods are called. So a line costs what it uses, not what the session holds.
   Also the variables among those names, which the program declares. [whole]: all of it. *)
let program ~dynamic ~whole (p : plan) =
  let st = p.after in
  let earlier = List.filter (fun c -> not (List.memq c p.own)) st.cells in
  let redone c = List.exists (fun d -> d.first = c.first && d.stmt == c.stmt) p.redo in
  let by_name = Hashtbl.create 64 in   (* the cells that define or import a name of the program's *)
  let derived = Hashtbl.create 16 in   (* and the classes with a base of a name *)
  List.iter (fun c ->
      match c.stmt.s with
      | A.Import names | A.ImportFrom (_, names, _) -> List.iter (fun (a : A.alias) -> Hashtbl.add by_name (import_name a) c) names
      | _ ->
        if c.name <> "" then Hashtbl.add by_name (tree_name st c) c
        else if not dynamic then Hashtbl.iter (fun n () -> Hashtbl.add by_name n c) (W.assigned_names [ c.stmt ]);
        match c.stmt.s with
        | A.ClassDef k ->
          List.iter (fun (b : A.expr) ->
              let acc = Hashtbl.create 4 in
              W.names_in_expr acc b;
              Hashtbl.iter (fun n () -> Hashtbl.add derived n c) acc) k.bases
        | _ -> ()) earlier;
  let wanted = ref [] and seen = Hashtbl.create 64 in
  let rec want c =
    if not (List.exists (fun (d, _) -> d == c) !wanted) then
      Option.iter (fun s ->
          wanted := (c, s) :: !wanted;
          (* (as the program has it: an earlier definition as `f$1`) *)
          need (if s == c.stmt then Lazy.force c.names else names_in s);
          if c.kind = Class then List.iter want (Hashtbl.find_all derived c.name)) (cell_stmt ~dynamic st c)
  and need names =
    Hashtbl.iter (fun n () ->
        if not (Hashtbl.mem seen n) then begin
          Hashtbl.replace seen n ();
          List.iter want (Hashtbl.find_all by_name n)
        end) names in
  let always c = match c.stmt.s with
    | A.ImportFrom (_, [ { A.aname = "*"; _ } ], _) -> true
    | _ -> whole && not (replaced st c) && (c.kind <> Code || not dynamic) in
  List.iter (fun c -> if redone c || always c then want c) earlier;
  List.iter (fun s -> need (names_in s)) (p.body @ p.reloads);
  let shown = List.filter_map (fun c -> Option.map snd (List.find_opt (fun (d, _) -> d == c) !wanted)) earlier in
  (* (a statement before them all, so that a str typed first is no docstring) *)
  ({ A.body = { A.s = A.Pass; sloc = A.no_loc } :: p.reloads @ shown @ p.body },
   if whole then st.vars else List.filter (Hashtbl.mem seen) st.vars)

(* -- the device ----------------------------------------------------------------------- *)

type device = {
  dev_out : Unix.file_descr;
  dev_in : Unix.file_descr;
  dev_pid : int;
  mutable features : string list;   (* what it says it does beside running images *)
}

type outcome = Done | Raised | Stopped | Refused | Exit of int | Other

(* An image sent and run: how it ended, what it wrote and what it answered (Dynamic.answer_name);
   [quiet]: what it writes is given back and not shown. *)
let send ?(quiet = false) d image =
  let n = String.length image in
  let all = "SHRP" ^ String.init 4 (fun i -> Char.chr ((n lsr (8 * i)) land 0xff)) ^ image in
  let rec write i =
    if i < String.length all then
      match Unix.write_substring d.dev_in all i (String.length all - i) with
      | k -> write (i + k)
      | exception Unix.Unix_error (Unix.EINTR, _, _) -> write i
      | exception Unix.Unix_error (e, _, _) -> raise (Sys_error (Unix.error_message e)) in
  write 0;
  (* the device's output, shown as it comes, until its end mark: "\x1e", the status and a newline. A
     program's own "\x1e" comes twice from a device that says `escaped`; an answer is between "\x1eA" and "\x1eZ" *)
  let escaped = List.mem "escaped" d.features in
  let buf = Bytes.create 4096 and kept = Buffer.create 64 and answer = Buffer.create 64 in
  let mark = Buffer.create 8 and answering = ref false and status = ref None in
  let show = Buffer.create 4096 in
  let plain c = Buffer.add_char (if !answering then answer else if quiet then kept else show) c in
  let byte c =
    if !status <> None then ()
    else if Buffer.length mark = 0 then (if c = '\x1e' then Buffer.add_char mark c else plain c)
    else if Buffer.length mark = 1 && escaped && (c = '\x1e' || c = 'A' || c = 'Z') then begin
      Buffer.clear mark;
      if c = '\x1e' then plain c else answering := c = 'A'
    end
    else if c = '\n' then status := Some (String.trim (Buffer.sub mark 1 (Buffer.length mark - 1)))
    else Buffer.add_char mark c in
  let rec wait () =
    match Unix.read d.dev_out buf 0 (Bytes.length buf) with
    | exception Unix.Unix_error (Unix.EINTR, _, _) -> wait ()
    | exception Unix.Unix_error (e, _, _) -> raise (Sys_error (Unix.error_message e))
    | 0 -> prerr_endline "repl: the device closed the connection"; exit 1
    | n ->
      for i = 0 to n - 1 do byte (Bytes.get buf i) done;
      if Buffer.length show > 0 then begin print_string (Buffer.contents show); Buffer.clear show; flush stdout end;
      match !status with Some s -> s | None -> wait () in
  let status = wait () in
  let outcome = match String.split_on_char ' ' status with
    | [ "0" ] -> Done
    | [ "1" ] -> Raised
    | [ "2" ] -> Stopped
    | [ "3" ] -> Refused
    | [ "4"; code ] -> Exit (Option.value (int_of_string_opt code) ~default:1)
    | _ -> Other in
  (outcome, Buffer.contents kept, Buffer.contents answer)

(* What the device does (docs/design/repl.md, 2): the question is an image of length 0, which a
   device from before it refuses. A board's greeting may come before the answer. *)
let ask_features d =
  match send ~quiet:true d "" with
  | Done, answer, _ ->
    List.iter (fun line ->
        match String.split_on_char ' ' (String.trim line) with
        | "features:" :: fs -> d.features <- fs
        | _ -> ()) (String.split_on_char '\n' answer)
  | _ -> ()

(* -- Ctrl-C ----------------------------------------------------------------------------- *)

exception Interrupted

let on_ctrl_c f = try ignore (Unix.signal Unix.sigint f) with Invalid_argument _ | Sys_error _ -> ()

(* [f] reads what is typed: Ctrl-C drops it *)
let reading f =
  on_ctrl_c (Unix.Signal_handle (fun _ -> raise Interrupted));
  Fun.protect ~finally:(fun () -> on_ctrl_c Unix.Signal_ignore) f

(* [f] waits for the device, which Ctrl-C reaches by itself where it is on this machine. *)
let running d f =
  if not (List.mem "signal" d.features) then begin
    let asked = ref false in
    on_ctrl_c (Unix.Signal_handle (fun _ ->
        if !asked then exit 130;
        asked := true;
        prerr_endline "\nrepl: this device cannot be interrupted; Ctrl-C again leaves the REPL"))
  end;
  Fun.protect ~finally:(fun () -> on_ctrl_c Unix.Signal_ignore) f

(* -- the loop ---------------------------------------------------------------------------- *)

(* A chunk as typed, for its errors and tracebacks *)
type typed = { from : int;   (* its first line in the session's text *)
               name : string;   (* "<stdin>-3" *)
               text : string }

(* The modules that [body] names in its imports, with the packages they are in *)
let prompt_imports body =
  let rec within n = n :: (match String.rindex_opt n '.' with Some i -> within (String.sub n 0 i) | None -> []) in
  let rec stmt (s : A.stmt) = match s.s with
    | A.Import names -> List.concat_map (fun (a : A.alias) -> within a.aname) names
    | A.ImportFrom (Some m, names, 0) -> within m @ List.map (fun (a : A.alias) -> m ^ "." ^ a.aname) names
    | A.FunctionDef f -> List.concat_map stmt f.body
    | A.ClassDef c -> List.concat_map stmt c.cbody
    | _ -> List.concat_map (List.concat_map stmt) (W.blocks s) in
  List.sort_uniq compare (List.concat_map stmt body)

(* A session at the prompt: the device that runs its chunks, and all that was typed. *)
type session = {
  project : Semantic.Project.t;  (** snakehead.toml's, and the command's options *)
  dynamic : bool;  (** whether what is typed is dynamic code *)
  file : string;  (** the name of the session's file, of which there is none *)
  dev_pid : int;  (** its process *)
  dev_out : Unix.file_descr;  (** what it writes *)
  dev_in : Unix.file_descr;  (** what it reads *)
  device : device;  (** the shvm that runs the chunks *)
  text : Buffer.t;  (** all that was typed *)
  lines : int ref;  (** how many lines: a line's number is its own for good *)
  chunks : typed list ref;  (** the last first *)
  state : state ref;  (** what is defined now *)
  sent : int ref;  (** how many chunks the device was given *)
  shown : bool ref;  (** whether `_` has a value: one was shown *)
  module_files : (string, string * string) Hashtbl.t;  (** the modules met, by the compiler's names: the file, Python's name *)
  interfaces : (string, int * A.module_ * A.module_) Hashtbl.t;  (** a module's tree without the bodies the device has (Interface): made again as it gets more *)
  loaded : (string, string * A.module_) Hashtbl.t;  (** the modules' files as they were when they were first imported: the device has their code *)
  loads : (string, int) Hashtbl.t;  (** how often each was loaded: a name of the device is not used twice, a failed %reload's neither *)
  made : (string, string) Hashtbl.t;  (** the types of the device's variables and fields, by its names *)
  written : (int, A.stmt) Hashtbl.t;  (** the definitions as they were typed, by their lines, for help(): the cells leave out hints *)
  count : int ref;  (** the texts typed *)
  history_file : string option;  (** where what is typed is kept for the next session *)
}

(* [f] from the root of the file system *)
let absolute f = if Filename.is_relative f then Filename.concat (Sys.getcwd ()) f else f

(* The chunk with the line [l] *)
let chunk_at (session : session) l = List.find_opt (fun c -> c.from <= l) !(session.chunks)

(* Whether the error being shown is in the text typed *)
let own_error (session : session) () = !Diag.file = "" || !Diag.file = session.file || !Diag.file = "<stdin>.py"

(* An error found before the chunk runs, as CPython shows a SyntaxError: its place, the line and
   the part of it that is meant *)
let complain (session : session) ?(kind = "error") (l : A.loc) msg =
  let msg = Vmgen.Chunk.written_name msg in
  let kind, msg = match msg with
    | "unexpected indent" -> ("IndentationError", msg)
    | _ -> (kind, msg) in
  if not (own_error session ()) then prerr_endline (Diag.format ~file:!Diag.file l msg)
  else begin
    let l = A.written l in
    (match chunk_at session l.line with
     | Some c when l.line > 0 ->
       let line = l.line - c.from + 1 in
       Printf.eprintf "  File \"%s\", line %d\n" c.name line;
       (match List.nth_opt (String.split_on_char '\n' c.text) (line - 1) with
        | Some code when String.trim code <> "" ->
          let rec indent i = if i < String.length code && (code.[i] = ' ' || code.[i] = '\t') then indent (i + 1) else i in
          let skip = indent 0 in
          let until = min (String.length code) (if l.end_line = l.line && l.end_col > l.col then l.end_col else l.col + 1) in
          let width a b = if a >= b || a >= String.length code then max 0 (b - a) else Term.width (String.sub code a (min b (String.length code) - a)) in
          Printf.eprintf "    %s\n    %s%s\n" (String.trim code)
            (String.make (width skip (max skip l.col)) ' ') (String.make (max 1 (width (max skip l.col) until)) '^')
        | _ -> ())
     | _ -> ());
    Printf.eprintf "%s: %s\n" kind msg
  end

(* A module's source and tree: without the bodies that the device has, where it has the module *)
let known_module (session : session) path (src, (tree : A.module_)) =
  let { module_files; interfaces; _ } = session in
  match Hashtbl.fold (fun c (p, _) acc -> if p = path then Some c else acc) module_files None with
  | None -> (src, tree)
  | Some md ->
    let have = Hashtbl.length Vmgen.Chunk.on_device in
    match Hashtbl.find_opt interfaces path with
    | Some (n, t, known) when n = have && t == tree -> (src, known)
    | _ ->
      let link n = Vmgen.Chunk.device_module md ^ "." ^ n in
      let known = { A.body = Interface.of_module ~on_device:(fun n -> Hashtbl.mem Vmgen.Chunk.on_device (link n)) tree.body } in
      Hashtbl.replace interfaces path (have, tree, known);
      (src, known)

(* The source and the tree of the module in the file [path], read once. [whole]: with the bodies that the device has *)
let module_as_loaded (session : session) ~whole path =
  let { loaded; _ } = session in
  match Hashtbl.find_opt loaded path with
  | Some m when whole -> Some m
  | Some m -> Some (known_module session path m)
  | None ->
    Diag.file := path;
    let src = Syntax.Parse.read_file path in
    let m = (src, Syntax.Parse.module_ src) in
    Hashtbl.replace loaded path m;
    Some m

(* Whether the device has a value for `_` *)
let has_last (session : session) (st : state) = session.dynamic && !(session.shown) && List.mem "shown" session.device.features
  && not (List.mem "_" st.vars || List.exists (fun (c : cell) -> not (replaced st c) && (c.name = "_" || (c.kind = Import && List.mem "_" (W.import_names c.stmt)))) st.cells)

(* The image of a plan: its chunk, the lines [first] to [last], and what it compiles again; with the places of its links and the types that it gives *)
let compile_with (session : session) ~whole (p : plan) ~first ~last =
  let { project; dynamic; file; device; text; chunks; sent; module_files; _ } = session in
  Hashtbl.reset Vmgen.Chunk.device_names;
  List.iter (fun (n, k) -> if k > 1 then Hashtbl.replace Vmgen.Chunk.device_names n (Printf.sprintf "%s$%d" n k);
              (* (the first definition is the plain name there, whatever the tree calls it) *)
              Hashtbl.replace Vmgen.Chunk.device_names (n ^ "$1") n) p.after.numbers;
  let last_shown = has_last session p.after in
  if last_shown then Hashtbl.replace Vmgen.Chunk.device_names "_" "$last";
  let in_chunk (l : A.loc) = l.line >= first && l.line <= last in
  Vmgen.maybe_undefined := (fun n l -> (n = "_" && last_shown) || List.mem n (if in_chunk l then p.loose_here else p.after.loose));
  Semantic.Dynamic.late := [];
  let tree, vars = program ~dynamic ~whole p in
  Semantic.Dynamic.known := (if last_shown then "_" :: vars else vars);
  Semantic.Dynamic.at_prompt := (if dynamic then prompt_imports tree.body else []);
  let given = (Buffer.contents text, tree) in
  Semantic.Front_units.given := (fun path -> if path = file then Some given else module_as_loaded session ~whole path);
  (* (what differs from CPython is of interest in a program, and what always raises is about to) *)
  Diag.warning_view := (fun _ -> None);
  Diag.file := "";
  let program = Semantic.Front.load_program ~project file in
  (* (the chunk's: none before it could import the module) *)
  if !Syntax.Threads.on then
    Diag.error (match p.body @ List.map (fun (c : cell) -> c.stmt) p.own with s :: _ -> s.sloc | [] -> A.no_loc)
      "import of threading: the prompt has no threads yet (snakehead run has)";
  if dynamic then Hashtbl.iter (fun md path -> if path <> file && not (Hashtbl.mem Semantic.Dynamic.session_modes path) then
      Hashtbl.replace Semantic.Dynamic.session_modes path (Semantic.Types.dialect_of md)) Hir.mod_files;
  Hashtbl.iter (fun md path -> Hashtbl.replace module_files md (path, Option.value (Hashtbl.find_opt Hir.mod_pynames md) ~default:md)) Hir.mod_files;
  let within cells (l : A.loc) = List.exists (fun c -> l.line >= c.first && l.line <= c.last) cells in
  incr sent;
  let rec values (s : A.stmt) =
    match s.s with
    | A.Expr _ -> if s.sloc.col >= hidden_column then [] else [ s.sloc ]
    | A.FunctionDef _ | A.ClassDef _ -> []
    | _ -> List.concat_map (List.concat_map values) (W.blocks s) in
  let values = List.concat_map values p.body in
  let place l = if l >= Semantic.Module_values.first_line then ("<stdin>", 1) else match chunk_at session l with Some c -> (c.name, l - c.from + 1) | None -> ("<stdin>", l) in
  let sources = if List.mem "lines" device.features then
      let used = List.filter_map (chunk_at session) (first :: List.map (fun c -> c.first) p.redo) in
      List.filter_map (fun c -> if List.memq c used then Some (c.name, c.text) else None) !chunks
    else [] in
  Repl_chunk.compile_chunk program ~fresh:in_chunk ~again:(within p.redo) ~shows:(fun l -> List.mem l values) ~place ~lines:sources ~first ~chunk:!sent

(* What the chunk does not name is not in the program ([program]), and of the modules the bodies the
   device has are not (Interface). Where that is seen to matter, all is: a name the session binds is
   met as one that nothing does; an error; a class laid out as the device's is not. *)
let differs (session : session) (n, t) = match Hashtbl.find_opt session.made n with Some before -> before <> t | None -> false

(* compile_with, and once more with the whole trees of the modules where a body that was left out may be asked for *)
let compile (session : session) (p : plan) ~first ~last =
  let bound n = List.mem n p.after.vars || List.exists (fun (c : cell) -> c.name = n && not (replaced p.after c)) p.after.cells in
  match compile_with session ~whole:false p ~first ~last with
  | exception (Diag.Error _ | Vmgen.Unsupported _) -> compile_with session ~whole:true p ~first ~last
  | _ when List.exists bound !Semantic.Dynamic.late -> compile_with session ~whole:true p ~first ~last
  | _, _, types when List.exists (differs session) types -> compile_with session ~whole:true p ~first ~last
  | compiled -> compiled

(* the chunk compiled, an earlier function that no longer checks against it made one that raises
   the error when it is called. Error: what is wrong with the chunk itself, and where. *)
let rec attempt (session : session) (p : plan) ~first ~last =
  let { made; _ } = session in
  let failed (l : A.loc) msg =
    let here c = l.line >= c.first && l.line <= c.last in
    match List.find_opt (fun c -> here c && not (List.memq c p.own)) p.after.cells with
    | Some c when own_error session () -> (
      match function_at l.line c.stmt with
      | Some at when not (List.mem_assoc at c.stubs) ->
        let c' = { c with stubs = (at, Vmgen.Chunk.written_name msg) :: c.stubs } in
        let swap = List.map (fun d -> if d == c then c' else d) in
        let redo = if List.memq c p.redo then swap p.redo else c' :: p.redo in
        attempt session { p with after = { p.after with cells = swap p.after.cells }; redo } ~first ~last
      | _ -> Error (l, msg))
    | _ -> Error (l, msg) in
  match compile session p ~first ~last with
  | exception Diag.Error (l, msg) -> failed l msg
  | exception Vmgen.Unsupported (l, msg) -> failed l ("not supported by the VM yet: " ^ msg)
  | image, links, types ->
    (* a variable or a field made before, whose type the program would now have another of (typed
       code: `x = f()`, and f typed again with another result): its word on the device is what it
       was *)
    match List.find_opt (differs session) types with
    | Some (n, t) ->
      let name = String.sub n (String.index n '.' + 1) (String.length n - String.index n '.' - 1) in
      Error (List.hd (List.map (fun (s : A.stmt) -> s.sloc) p.body @ [ A.no_loc ]),
             Printf.sprintf "%s, which has a value already, would be a %s here and no longer a %s: use another name, or start again" name t (Hashtbl.find made n))
    | None -> Ok (p, (image, links, types))

(* An image sent to the device and run: how it ended, and what it answered *)
let deliver (session : session) ?quiet (image, links, types) =
  let { device; made; _ } = session in
  let outcome, written, answer = running device (fun () -> send ?quiet device image) in
  if outcome <> Refused then begin
    List.iter (fun l -> Hashtbl.replace Vmgen.Chunk.on_device l ()) links;
    List.iter (fun (n, t) -> Hashtbl.replace made n t) types
  end;
  (outcome, if List.mem "escaped" device.features then answer else written)

(* The end of the session: the device is told, and waited for *)
let leave (session : session) code =
  let { dev_pid; dev_out; dev_in; _ } = session in
  Unix.close dev_in;
  (* a board's serial line has no end of input: the device stops when it is told to *)
  (* (Windows knows the one signal that ends a process at once) *)
  (try Unix.kill dev_pid (if Sys.win32 then Unix.sigkill else Unix.sigterm) with Unix.Unix_error _ | Invalid_argument _ -> ());
  (try Unix.close dev_out; ignore (Driver.Toolchain.waitpid dev_pid) with Unix.Unix_error _ | Sys_error _ -> ());
  exit code

(* One chunk; whether it ended without an error. [refused]: what an error of the checker's does
   (shown); [exits]: whether a SystemExit ends the session. *)
let chunk_run (session : session) ?(refused = fun l msg -> complain session l msg; false) ?(exits = true) (stmts : A.stmt list) ~first ~last =
  let { dynamic; state; shown; written; _ } = session in
  let before = !state in
  let stmts =
    if not dynamic then stmts
    else begin
      List.iter (fun (s : A.stmt) -> match s.s with A.FunctionDef _ | A.ClassDef _ -> Hashtbl.replace written s.sloc.line s | _ -> ()) stmts;
      Semantic.Dynamic.erase_hints ~vars:(fun n -> List.mem n before.vars) stmts
    end in
  (* (what is compiled again is checked as it was typed) *)
  let make retype =
    let p = plan ~dynamic ~retype before stmts ~first ~last in
    let fresh = List.map (fun c -> (c, { c with stubs = [] })) p.redo in
    let swap = List.map (fun c -> match List.assq_opt c fresh with Some d -> d | None -> c) in
    { p with after = { p.after with cells = swap p.after.cells }; redo = List.map snd fresh } in
  let typed_vars = List.filter (fun n -> List.exists (fun c -> c.kind = Typed_var && c.name = n && not (replaced before c)) before.cells)
      (if dynamic then Semantic.Dynamic.to_declare ~params:[] (without_dels stmts) else []) in
  let result = match attempt session (make []) ~first ~last with
    | Error e when typed_vars <> [] -> (match attempt session (make typed_vars) ~first ~last with Error _ -> Error e | ok -> ok)
    | r -> r in
  match result with
  | Error (l, msg) -> refused l msg
  | Ok (p, image) ->
    let outcome = fst (deliver session image) in
    if outcome <> Refused then List.iter (fun (n, k) -> Hashtbl.replace used_numbers n (max k (used n))) p.after.numbers;
    match outcome with
    | Done ->
      if List.exists (fun (s : A.stmt) -> match s.s with A.Expr _ -> true | _ -> W.blocks s <> []) p.body then shown := true;
      state := p.after;
      true
    | Raised ->
      (* it raised: an assignment, an import, a def (its default, its decorator) or a class (its body)
         alone has bound nothing *)
      let bound_nothing = match stmts with
        | [ { s = A.Assign ([ { desc = A.Name _; _ } ], _) | A.AnnAssign ({ desc = A.Name _; _ }, _, _, _) | A.Import _ | A.ImportFrom _
               | A.FunctionDef _ | A.ClassDef _; _ } ] -> true
        | _ -> false in
      (* (else a variable the chunk was to bind may not be) *)
      (if not bound_nothing then state := { p.after with loose = List.sort_uniq compare (p.after.loose @ p.loose_here) }
      else if p.after.numbers = before.numbers then state := p.after
      else if p.redo <> [] then begin
        (* what was compiled for the new meaning goes back to the earlier one *)
        let old = List.filter (fun c -> List.exists (fun d -> d.stmt == c.stmt) p.redo) before.cells in
        match attempt session { after = before; own = []; body = []; redo = old; loose_here = []; reloads = [] } ~first ~last with
        | Ok (p, image) -> ignore (deliver session image); state := p.after
        | Error (l, msg) -> complain session l msg
      end);
      false
    | Exit code -> if exits then leave session (code land 0xff); state := p.after; false
    | Stopped | Refused | Other -> false

(* What the prompt itself asks of the device: the lines of the str [make] gives of the expression
   [text]'s value, which is evaluated once. In a chunk of its own that leaves no trace in the session.
   What the program writes meanwhile is shown ([quiet]: is not), as is the traceback of what it
   raises ([quiet]: that is no answer). *)
let ask (session : session) ~quiet text make =
  let { dynamic; device; lines; state; _ } = session in
  let line = !lines + 1 in
  let l = { A.line; col = 0; end_line = line; end_col = 0 } in
  let answers = List.mem "escaped" device.features in
  match Syntax.Parse.expr_of_string text 0 (String.length text) line 0 with
  | exception Diag.Error _ -> `None
  | e ->
    match make l e with
    | None -> `None
    | Some e ->
      let st s = { A.s; sloc = l } in
      let give = mk (A.Name (if answers then Semantic.Dynamic.answer_name else "print")) l in
      let ask = st (A.Expr (mk (A.Call (give, [ e ], [])) l)) in
      let ask = if quiet then st (A.Try ([ ask ], [ { A.htype = None; hname = None; hbody = [ st A.Pass ]; hloc = l } ], [], [])) else ask in
      match attempt session (plan ~dynamic ~retype:[] !state [ ask ] ~first:line ~last:line) ~first:line ~last:line with
      | Error _ -> `None
      | Ok (_, image) ->
        match deliver session ~quiet:(quiet || not answers) image with
        | Done, answer -> `Lines (String.split_on_char '\n' answer)
        | Exit code, _ when not quiet -> leave session (code land 0xff)
        | _ -> if quiet then `None else `Raised

(* f(args) and "\n".join(xs), at the place [l] *)
let call l f args = mk (A.Call (f, args, [])) l

let join l xs = call l (mk (A.Attribute (mk (A.Constant (A.Str "\n")) l, "join")) l) [ xs ]

(* the module the names `a.b` are; None: a value *)
let module_of (session : session) base =
  let { state; _ } = session in
  let st = !state in
  let first, rest = match String.split_on_char '.' base with f :: r -> (f, r) | [] -> ("", []) in
  let bound (c : cell) n = number c.numbers n = number st.numbers n in
  List.find_map (fun (c : cell) -> match c.stmt.s with
      | A.Import names -> List.find_map (fun (a : A.alias) ->
          if import_name a = first && bound c first then
            Some (String.concat "." ((match a.asname with Some _ -> a.aname | None -> first) :: rest)) else None) names
      | A.ImportFrom (Some m, names, 0) -> List.find_map (fun (a : A.alias) ->
          let sub = String.concat "." (m :: a.aname :: rest) in
          if import_name a = first && bound c first && Complete.module_file sub <> None then Some sub else None) names
      | _ -> None) st.cells

(* the members of the value `a.b` is, by the device: found without running code of the program's (a
   property, which may take for ever or change something) *)
let members (session : session) text =
  let { device; _ } = session in
  let rec peek l (e : A.expr) = match e.desc with
    | A.Name _ | A.Constant _ -> Some e
    | A.Attribute (b, _) when (match Option.bind (W.dotted_name b) (module_of session) with Some _ -> true | None -> false) -> Some e
    | A.Attribute (b, n) -> Option.map (fun b -> call l (mk (A.Name Semantic.Dynamic.peek_name) l) [ b; mk (A.Constant (A.Str n)) l ]) (peek l b)
    | _ -> None in
  if not (List.mem "escaped" device.features) then []
  else match ask session ~quiet:true text (fun l e -> Option.map (fun e -> join l (call l (mk (A.Name Semantic.Dynamic.members_name) l) [ e ])) (peek l e)) with
    | `Lines ls -> List.filter (( <> ) "") ls
    | `None | `Raised -> []

(* The names that the session has, with what the device alone knows of left out *)
let session_names (session : session) () =
  let { state; _ } = session in
  let st = !state in
  let of_cell (c : cell) =
    match c.kind with
    | Def | Class -> if replaced st c then [] else [ c.name ^ "(" ]
    | Typed_var -> if replaced st c then [] else [ c.name ]
    | Import -> List.filter (fun n -> number c.numbers n = number st.numbers n) (W.import_names c.stmt)
    | Code -> [] in
  st.vars @ List.concat_map of_cell st.cells

(* dir(), vars(), globals() and locals() of the prompt, and dir() of a module, are made of the names the
   host knows; a variable that may not be bound is asked about where they run *)
let session_built_ins (session : session) (stmts : A.stmt list) =
  let { state; _ } = session in
  let st = !state in
  let bound n = number st.numbers n > 0 in
  let value n = List.mem n st.vars || List.exists (fun (c : cell) -> c.name = n && not (replaced st c) && match c.stmt.s with
      | A.FunctionDef f -> f.type_params = []
      | A.ClassDef k -> k.ctype_params = [] && not (Semantic.Dynamic.is_enum k)
      | _ -> true) st.cells in
  let names () = List.sort_uniq compare (List.map (fun n -> List.hd (String.split_on_char '(' n)) (session_names session ())) in
  (* [make n] for each name, [add]ed up; [none] for one not bound when it runs *)
  let each l names ~make ~none ~add =
    let one n =
      if not (List.mem n st.loose) then make n
      else mk (A.IfExp (call l (mk (A.Name Semantic.Dynamic.bound_name) l) [ mk (A.Name n) { l with A.line = -1 } ], make n, none)) l in
    match List.map one names with [] -> none | x :: rest -> List.fold_left (fun a b -> mk (A.BinOp (a, add, b)) l) x rest in
  let str l s = mk (A.Constant (A.Str s)) l in
  let expr (e : A.expr) =
    let l = e.loc in
    match e.desc with
    | A.Call ({ desc = A.Name "dir"; _ }, [], []) when not (bound "dir") ->
      each l (names ()) ~make:(fun n -> mk (A.List [ str l n ]) l) ~none:(mk (A.List []) l) ~add:A.Add
    | A.Call ({ desc = A.Name ("vars" | "globals" | "locals" as f); _ }, [], []) when not (bound f) ->
      each l (List.filter value (names ())) ~make:(fun n -> mk (A.Dict ([ Some (str l n) ], [ mk (A.Name n) l ])) l) ~none:(mk (A.Dict ([], [])) l) ~add:A.BitOr
    | A.Call ({ desc = A.Name "dir"; _ }, [ m ], []) when not (bound "dir") -> (
      match Option.bind (W.dotted_name m) (module_of session) with
      | Some m ->
        let names = List.sort_uniq compare (List.map (fun n -> List.hd (String.split_on_char '(' n)) (Complete.module_names m)) in
        mk (A.List (List.map (str l) names)) l
      | None -> e)
    | _ -> e in
  List.map (fun (s : A.stmt) -> match s.s with
      | A.FunctionDef _ | A.ClassDef _ -> s
      | _ -> Syntax.Ctxmgr.map_stmt expr s) stmts

(* help(x), by what the host knows of x: a definition of the session's or of a module's file. Of a
   value the device says its type, and of a function its name. *)
let help (session : session) (args : A.expr list) =
  let { text; state; written; _ } = session in
  let show lines = print_endline (String.concat "\n" lines); print_newline () in
  let st = !state in
  let own = lazy (Help.source ~module_:"__main__" (Buffer.contents text)) in
  let in_session path =
    List.find_map (fun (c : cell) ->
        if (c.kind = Def || c.kind = Class) && c.name = List.hd path && not (replaced st c) then Help.of_definition (Lazy.force own) ~path (Option.value (Hashtbl.find_opt written c.stmt.sloc.line) ~default:c.stmt) else None) st.cells in
  let in_module m path =
    match Complete.module_file m, Complete.module_body m with
    | Some f, Some body ->
      let src = Help.source ~module_:(if m = !Semantic.Front_units.main_module then "__main__" else m) (Syntax.Parse.read_file f) in
      if path = [] then Some (Help.of_module src body)
      else Option.bind (Help.definition (List.hd path) body) (Help.of_definition src ~path)
    | _ -> None in
  (* a name with its module's before it: the longest that is one *)
  let rec split_module front = function
    | [] -> None
    | last :: rest ->
      let m = String.concat "." (List.rev (last :: rest)) in
      match module_of session m with
      | Some m when Complete.module_file m <> None -> Some (m, front)
      | _ -> split_module (last :: front) rest in
  let imported n =
    List.find_map (fun (c : cell) -> match c.stmt.s with
        | A.ImportFrom (Some m, names, 0) when number c.numbers n = number st.numbers n ->
          List.find_map (fun (a : A.alias) -> if import_name a = n then Some (m, a.aname) else None) names
        | _ -> None) st.cells in
  let named path =
    match split_module [] (List.rev path) with
    | Some (m, rest) -> in_module m rest
    | None ->
      match in_session path with
      | Some _ as found -> found
      | None -> Option.bind (imported (List.hd path)) (fun (m, x) -> in_module m (x :: List.tl path)) in
  let of_value (e : A.expr) =
    let src = Lazy.force own in
    let text = Help.text src e.loc in
    (* its type's name, and its own if it has one: asked together, since the text is evaluated for it *)
    let names l e =
      let v = mk (A.Name "_value") l and str s = mk (A.Constant (A.Str s)) l in
      let arg = { A.posonlyargs = [ { A.name = "_value"; annotation = None; aloc = l } ]; args = []; vararg = None; kwonlyargs = [];
                  kw_defaults = []; kwarg = None; defaults = [] } in
      let type_name = mk (A.Attribute (call l (mk (A.Name "type") l) [ v ], "__name__")) l in
      let own = call l (mk (A.Name "getattr") l) [ v; str "__qualname__"; str "" ] in
      Some (call l (mk (A.Lambda ({ arg with posonlyargs = []; args = arg.posonlyargs }, join l (mk (A.List [ type_name; own ]) l))) l) [ e ]) in
    match ask session ~quiet:false text names with
    | `Raised -> Some []   (* (its traceback is shown) *)
    | `None -> None
    | `Lines (("function" | "method" | "builtin_function_or_method") :: q :: _) ->
      (match named (String.split_on_char '.' q) with Some h -> Some h | None -> Some (Help.of_builtin q))
    | `Lines (t :: _) -> (
      match named [ t ] with
      | Some (_ :: rest) -> Some (Printf.sprintf "Help on %s object:" t :: rest)
      | _ -> Some (Help.of_builtin t))
    | `Lines [] -> None in
  let found = match args with
    | [] -> Some Help.usage
    | [ { desc = A.Constant (A.Str s); _ } ] when Complete.module_file s <> None -> in_module s []
    | [ e ] -> (
      match Option.map (String.split_on_char '.') (W.dotted_name e) with
      | Some path -> (
        match named path with
        | Some _ as h -> h
        | None ->
          match path with
          | [ n ] when number st.numbers n = 0 && List.mem n Complete.builtins -> Some (Help.of_builtin n)
          | _ -> of_value e)
      | None -> of_value e)
    | _ -> None in
  match found with
  | Some [] -> true
  | Some lines -> show lines; true
  | None -> false

(* Whether the session has a definition of [n] *)
let bound (session : session) n = number !(session.state).numbers n > 0

(* a text put into the session's: its lines there *)
let add_text (session : session) name chunk =
  let { text; lines; chunks; _ } = session in
  let first = !lines + 1 in
  let last = first + List.length (String.split_on_char '\n' chunk) - 1 in
  chunks := { from = first; name; text = chunk } :: !chunks;
  Buffer.add_string text chunk;
  Buffer.add_char text '\n';
  lines := last;
  (first, last)

(* %reload m: the module's file read again, its code new on the device under a name of its own
   (Vmgen.Chunk.device_modules), so that what was made of the earlier stays as it is, and its top run. So are
   the program's modules that import it, whose code names its functions. The session's functions
   that mention it are compiled again. What is laid out by a class of the module (a class derived from
   one, a variable of its type) cannot follow: it is not defined any more. *)
let reload (session : session) m =
  let { state; module_files; loaded; loads; count; _ } = session in
  let std f = Semantic.Stdmods.in_dir f in
  match Complete.module_file m with
  | None -> prerr_endline (Printf.sprintf "%%reload: there is no module %s" m)
  | Some f when std f -> prerr_endline (Printf.sprintf "%%reload: %s is a standard module" m)
  | Some f when not (Hashtbl.mem loaded f) -> prerr_endline (Printf.sprintf "%%reload: %s is not imported" m)
  | Some f ->
    let before = Hashtbl.copy loaded and names_before = Hashtbl.copy Vmgen.Chunk.device_modules in
    (* the modules by their files, with what each imports *)
    let own = Hashtbl.fold (fun f (_, (tree : A.module_)) acc -> if std f then acc else (f, tree.body) :: acc) loaded [] in
    let rec imports (s : A.stmt) =
      (match s.s with
       | A.Import names -> List.map (fun (a : A.alias) -> a.aname) names
       | A.ImportFrom (Some m, names, 0) -> m :: List.map (fun (a : A.alias) -> m ^ "." ^ a.aname) names
       | A.ImportFrom (_, names, _) -> List.map (fun (a : A.alias) -> a.aname) names   (* (relative: by its last name) *)
       | A.FunctionDef d -> List.concat_map imports d.body
       | _ -> List.concat_map (List.concat_map imports) (W.blocks s)) in
    let stem f = Filename.remove_extension (Filename.basename f) in
    let rec grow again =
      let more = List.filter_map (fun (g, body) ->
          if List.mem g again then None
          else if List.exists (fun n -> List.exists (fun a -> Complete.module_file n = Some a || stem a = n) again) (List.concat_map imports body) then Some g
          else None) own in
      if more = [] then again else grow (more @ again) in
    let again = grow [ f ] in
    let st = !state in
    let before_it = st in
    let of_again (c : cell) = match c.stmt.s with
      | A.Import names -> List.filter_map (fun (a : A.alias) ->
          if List.exists (fun f -> Complete.module_file a.aname = Some f) again then Some (import_name a) else None) names
      | A.ImportFrom (Some m, names, 0) ->
        List.filter_map (fun (a : A.alias) ->
            let from n = match Complete.module_file n with Some f -> List.mem f again | None -> false in
            if from m || from (m ^ "." ^ a.aname) then Some (import_name a) else None) names
      | _ -> [] in
    let names = List.concat_map (fun (c : cell) -> List.filter (fun n -> number c.numbers n = number st.numbers n) (of_again c)) st.cells in
    (* what is laid out by the module's classes, and by those of the session that are *)
    let types (c : cell) = let acc = Hashtbl.create 8 in ignore (map_types (fun n -> Hashtbl.replace acc n (); n) c.stmt); acc in
    let rec laid_out names =
      let more = List.filter (fun (c : cell) -> (c.kind = Class || c.kind = Typed_var) && not (replaced st c) && not (List.mem c.name names)
                                                && (let t = types c in List.exists (Hashtbl.mem t) names)) st.cells in
      if more = [] then [] else more @ laid_out (names @ List.map (fun (c : cell) -> c.name) more) in
    let gone = laid_out names in
    let numbers = List.map (fun (n, k) -> if List.exists (fun (c : cell) -> c.name = n) gone then (n, k + 1) else (n, k)) st.numbers in
    let changed = names @ List.map (fun (c : cell) -> c.name) gone in
    let cells = List.filter (fun c -> not (List.memq c gone)) st.cells in
    let redo = List.filter (fun (c : cell) ->
        (c.kind = Def || c.kind = Class || (c.kind = Code && keeps_code c.stmt)) && List.exists (Hashtbl.mem (Lazy.force c.reads)) changed) cells in
    let fresh = List.map (fun c -> (c, { c with stubs = [] })) redo in
    let after = { st with numbers; cells = List.map (fun c -> match List.assq_opt c fresh with Some d -> d | None -> c) cells } in
    let modules = List.filter_map (fun f ->
        Hashtbl.remove loaded f;
        match Hashtbl.fold (fun c (path, py) acc -> if path = f then Some (c, py) else acc) module_files None with
        | None -> None
        | Some (md, py) ->
          let renew md =
            let k = 1 + Option.value (Hashtbl.find_opt loads md) ~default:1 in
            Hashtbl.replace loads md k;
            Hashtbl.replace Vmgen.Chunk.device_modules md (Printf.sprintf "%s$%d" md k) in
          renew md;
          (* (and what dynamic code has of its Enums) *)
          let twin = Semantic.Enum_twins.twin_cname md in
          if Hashtbl.mem module_files twin then renew twin;
          Some py) again in
    let first, last = add_text session (Printf.sprintf "<stdin>-%d" !count) ("import " ^ m) in
    incr count;
    let l = { A.line = first; col = 0; end_line = last; end_col = 7 + String.length m } in
    let import n = { A.s = A.Import [ { A.aname = n; asname = Some "$reloaded"; alias_loc = l } ]; sloc = l } in
    let plan = { after; own = []; body = []; redo = List.map snd fresh; loose_here = []; reloads = import m :: List.map import (List.filter (( <> ) m) modules) } in
    Repl_chunk.forget_values ();
    let back () =
      Repl_chunk.forget_values ();
      Hashtbl.reset loaded; Hashtbl.iter (Hashtbl.replace loaded) before;
      Hashtbl.reset Vmgen.Chunk.device_modules; Hashtbl.iter (Hashtbl.replace Vmgen.Chunk.device_modules) names_before in
    match attempt session plan ~first ~last with
    | Error (l, msg) -> back (); complain session l msg   (* (the loaded one is as it was) *)
    | Ok (p, image) ->
      match fst (deliver session image) with
      | Done ->
        state := p.after;
        List.iter (fun (c : cell) ->
            Printf.printf "%s is of a class of %s as it was before: it is not defined any more\n" c.name m) gone
      | Exit code -> leave session (code land 0xff)
      | Raised | Stopped | Refused | Other ->
        (* its top raised: the module as it was, for the functions compiled again too *)
        back ();
        if redo <> [] then
          match attempt session { after = before_it; own = []; body = []; redo; loose_here = []; reloads = [] } ~first ~last with
          | Ok (_, image) -> ignore (deliver session image)
          | Error (l, msg) -> complain session l msg

(* What was typed: a command of the prompt's (help(), %reload), or a chunk to run. [all]: with more statements than one, all are run *)
let typed_chunk (session : session) ~all chunk =
  let { dynamic; device; module_files; count; _ } = session in
  let first, last = add_text session (Printf.sprintf "<stdin>-%d" !count) chunk in
  incr count;
  (* `%reload m`; importlib.reload(m) is the same *)
  let words = String.split_on_char ' ' (String.trim chunk) |> List.filter (( <> ) "") in
  let reloaded = match words with
    | [ "%reload"; m ] -> Some m
    | [ w ] when String.starts_with ~prefix:"importlib.reload(" w && w.[String.length w - 1] = ')' ->
      let m = String.sub w 17 (String.length w - 18) in
      if Complete.identifier (String.map (fun c -> if c = '.' then '_' else c) m) then Some (Option.value (module_of session m) ~default:m) else None
    | _ -> None in
  (* `%mode`: the prompt's; `%mode m`: an imported module's *)
  let mode_of m = match Complete.module_file m with
    | None -> Printf.sprintf "%%mode: there is no module %s" m
    | Some f ->
      match Hashtbl.fold (fun md (path, _) found -> if path = f then Some md else found) module_files None with
      | None -> Printf.sprintf "%%mode: %s is not imported" m
      | Some _ when Semantic.Stdmods.in_dir f -> Printf.sprintf "%s: of the standard library" m
      | Some md -> Printf.sprintf "%s: %s" m (Syntax.Dialect.name (Option.value (Hashtbl.find_opt Semantic.Dynamic.session_modes f) ~default:(Semantic.Types.dialect_of md))) in
  match reloaded with
  | _ when words = [ "%mode" ] -> print_endline (if dynamic then "python" else "snakehead")
  | _ when (match words with [ "%mode"; _ ] -> true | _ -> false) -> let m = List.nth words 1 in print_endline (mode_of (Option.value (module_of session m) ~default:m))
  | Some m -> reload session m
  | None when words = [ "import"; "importlib" ] && Complete.module_file "importlib" = None -> ()
  | None ->
  (* parsed at its lines of the session's text *)
  Diag.file := "";
  match Syntax.Parse.module_ (String.make (first - 1) '\n' ^ chunk ^ "\n") with
  | exception Diag.Error (l, msg) ->
    (* (an indent before all else is found at the text's start) *)
    let l = if l.line < first then { l with line = first; end_line = first; end_col = l.col } else l in
    complain session ~kind:"SyntaxError" l msg
  | { A.body } ->
    match Semantic.Front_scopes.strip_future body with
    | exception Diag.Error (l, msg) -> complain session ~kind:"SyntaxError" l msg
    | []  -> ()
    (* (a device that does not tell a SystemExit from another end of a chunk) *)
    | [ { s = A.Expr { desc = A.Call ({ desc = A.Name ("exit" | "quit" as n); _ }, [], []); _ }; _ } ]
      when not (bound session n) && not (List.mem "exit" device.features) -> leave session 0
    | _ ->
      (* a statement at a time (those of one line together), since one may bind a name again that
         an earlier one bound; the first that raises is the last. [all]: every value is shown, as
         at a pipe; else the last statement's, as CPython's editor shows a pasted block's. *)
      let rec go first = function
        | [] -> ()
        | (s : A.stmt) :: _ as stmts ->
          let rec line_end last = function
            | (t : A.stmt) :: rest when t.sloc.line <= last -> let ts, rest, last = line_end (max last t.sloc.end_line) rest in (t :: ts, rest, last)
            | rest -> ([], rest, last) in
          let group, rest, stop = line_end s.sloc.end_line stmts in
          let hush = if all then Fun.id else List.mapi (fun i s -> if rest = [] && i = List.length group - 1 then s else no_values s) in
          let ran = match group with
            | [ { s = A.Expr { desc = A.Call ({ desc = A.Name "help"; _ }, args, []); _ }; _ } as s ] when dynamic && not (bound session "help") ->
              (* (what there is no help of: its own error, if it is one to evaluate it) *)
              help session args || chunk_run session (List.map (fun a -> no_values { s with s = A.Expr a }) args) ~first ~last
            | _ ->
              try chunk_run session (hush (List.map (as_typed ~bound:(bound session)) (if dynamic then session_built_ins session group else group))) ~first ~last:(if rest = [] then last else stop)
              with Diag.Error (l, msg) -> complain session l msg; false in   (* (found before there is a program to check) *)
          if ran then go (stop + 1) rest in
      go first body

(* A program run before the first prompt, its names the session's. One of dynamic code (it says so, or a
   function of it has no hints) is as if typed: its statements are cells. They go to the device many
   at a time, up to one that binds again a name of a definition; a part that does not check goes a
   statement at a time, so that what comes before the error has run, as in CPython. *)
let run_statements (session : session) name src (body : A.stmt list) =
  let { lines; _ } = session in
  let shift = !lines in
  ignore (add_text session name src);
  (* (parsed again at its lines of the session's text) *)
  let body = if shift = 0 then body else (Syntax.Parse.module_ (String.make shift '\n' ^ src ^ "\n")).body in
  let body = Semantic.Front_scopes.strip_future body in
  let span (group : A.stmt list) =
    let first = List.fold_left (fun m (s : A.stmt) ->
        let decorators = match s.s with A.FunctionDef f -> f.decorators | A.ClassDef c -> c.cdecorators | _ -> [] in
        List.fold_left (fun m (d : A.expr) -> min m d.loc.line) (min m s.sloc.line) decorators) max_int group in
    (first, List.fold_left (fun m (s : A.stmt) -> max m s.sloc.end_line) 0 group) in
  let ready group = List.map (fun s -> no_values (as_typed ~bound:(bound session) s)) (session_built_ins session group) in
  let run ?refused group =
    let first, last = span group in
    chunk_run session ?refused ~exits:false (ready group) ~first ~last in
  let run_part group =
    let refused = ref false in
    run ~refused:(fun _ _ -> refused := true; false) group
    || (!refused && List.for_all (fun s -> run [ s ]) group) in
  let defines (s : A.stmt) = match s.s with
    | A.FunctionDef f -> [ f.fname ] | A.ClassDef c -> [ c.cname ] | A.Import _ | A.ImportFrom _ -> W.import_names s | _ -> [] in
  let rec go defined used group = function
    | [] -> group = [] || run_part (List.rev group)
    | (s : A.stmt) :: rest ->
      let mine = defines s in
      let assigned = Hashtbl.fold (fun n () acc -> n :: acc) (W.assigned_names [ s ]) [] in
      let same_line = match group with (g : A.stmt) :: _ -> g.sloc.end_line >= s.sloc.line | [] -> false in
      let again = List.exists (fun n -> List.mem n defined || List.mem n used) mine || List.exists (fun n -> List.mem n defined) assigned in
      if again && not same_line && group <> [] then run_part (List.rev group) && go [] [] [] (s :: rest)
      else
        let read = names_in s in
        go (mine @ defined) (assigned @ (match s.s with A.FunctionDef _ | A.ClassDef _ -> [] | _ -> Hashtbl.fold (fun n () acc -> n :: acc) read []) @ used)
          (s :: group) rest in
  ignore (go [] [] [] body)

(* One with hints is typed code: a module of its own, checked as its author wrote it, which runs as
   __main__ and whose public names the session imports. *)
let run_module (session : session) path src (body : A.stmt list) =
  let { loaded; _ } = session in
  let m = Filename.remove_extension (Filename.basename path) in
  let runs (s : A.stmt) = match W.main_block s with
    | Some block -> { s with s = A.If (mk (A.Constant (A.Bool true)) s.sloc, block, []) }
    | None -> s in
  (* (by the path the loader finds it at: on Windows, not the one the command line gives) *)
  Hashtbl.replace loaded (Option.value (Complete.module_file m) ~default:path) (src, { A.body = List.map runs body });
  Semantic.Front_units.main_module := m;
  let imports = List.filter (fun (s : A.stmt) -> match s.s with A.Import _ | A.ImportFrom _ -> true | _ -> false) body in
  let imported = List.concat_map W.import_names imports in
  let names = List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> Some f.fname | A.ClassDef c -> Some c.cname | _ -> None) body
              @ Hashtbl.fold (fun n () acc -> n :: acc) (W.assigned_names body) [] in
  let names = List.filter (fun n -> not (W.is_private n || List.mem n imported)) (List.sort_uniq compare names) in
  let line, _ = add_text session path ("import " ^ m) in
  let at col = { A.line; col; end_line = line; end_col = col + 1 } in
  (* (a name that is no value or type to import, an alias of a type, is left out: the error is at its place) *)
  let rec import names =
    let aliases = List.mapi (fun i n -> { A.aname = n; asname = None; alias_loc = at (i + 1) }) names in
    let s = if names = [] then A.Import [ { A.aname = m; asname = None; alias_loc = at 0 } ] else A.ImportFrom (Some m, aliases, 0) in
    let bad = ref None in
    if not (chunk_run session ~exits:false ~refused:(fun (l : A.loc) msg ->
        if own_error session () && l.line = line && l.col >= 1 && l.col <= List.length names then bad := Some (l.col - 1) else complain session l msg;
        false) [ { A.s; sloc = at 0 } ] ~first:line ~last:line) then
      Option.iter (fun i -> import (List.filteri (fun j _ -> j <> i) names)) !bad in
  import names;
  List.iter (fun (s : A.stmt) -> 
      let line, _ = add_text session path (Help.text (Help.source ~module_:m src) s.sloc) in
      let place (l : A.loc) = { l with A.line; end_line = line } in
      let again = match s.s with
        | A.Import ns -> A.Import (List.map (fun (a : A.alias) -> { a with alias_loc = place a.alias_loc }) ns)
        | A.ImportFrom (m, ns, level) -> A.ImportFrom (m, List.map (fun (a : A.alias) -> { a with alias_loc = place a.alias_loc }) ns, level)
        | d -> d in
      ignore (chunk_run session ~refused:(fun _ _ -> false) [ { A.s = again; sloc = place s.sloc } ] ~first:line ~last:line)) imports

(* A file run as the session begins: by its statements where it is dynamic code *)
let run_file (session : session) path =
  let { dynamic; _ } = session in
  match Syntax.Parse.read_file path with
  | exception Sys_error msg -> prerr_endline ("repl: " ^ msg)
  | src ->
    Diag.file := path;
    match Syntax.Parse.module_ src with
    | exception Diag.Error (l, msg) -> prerr_endline (Diag.format ~file:path l msg)
    | { A.body } ->
      let name = Filename.remove_extension (Filename.basename path) in
      let as_cells = not dynamic || Semantic.Dynamic.is_dynamic_source src || Semantic.Dynamic.lacks_hints body || not (Complete.identifier name) in
      if as_cells then run_statements session path src body else run_module session (absolute path) src body

(* Chunks read by lines, where there is no terminal *)
let rec by_lines (session : session) () =
  match reading read_chunk with
  | exception Interrupted -> print_endline "\nKeyboardInterrupt"; by_lines session ()
  | None -> print_newline ()
  | Some "" -> by_lines session ()
  | Some chunk ->
    typed_chunk session ~all:true chunk;
    flush stderr;
    by_lines session ()

(* What the end of [line] may be completed with *)
let candidates (session : session) line =
  let { dynamic; state; _ } = session in
  match Complete.place line with
  | Module (package, w) -> (w, Complete.modules_in package)
  | From (m, w) -> (w, List.map (fun n -> List.hd (String.split_on_char '(' n)) (Complete.module_names m))
  | Name w ->
    let own = session_names session () in
    let hidden n = List.mem n own || List.mem (n ^ "(") own in
    let builtins = List.filter (fun n -> not (hidden n)) Complete.builtins in
    (w, own @ Complete.keywords @ List.map (fun n -> n ^ "(") builtins)
  | Attribute (base, w) -> (
    match module_of session base with
    | Some m -> (w, Complete.module_names m)
    | None ->
      match if dynamic then members session base else [] with
      | [] ->
        (* (what dynamic code holds no value of, an Enum's class: what its definition says) *)
        let st = !state in
        (match List.find_opt (fun (c : cell) -> c.kind = Class && c.name = base && not (replaced st c)) st.cells with
         | Some { stmt = { s = A.ClassDef k; _ }; _ } ->
           (w, List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f -> Some (f.fname ^ "(") | _ -> None) k.cbody
               @ Hashtbl.fold (fun n () acc -> n :: acc) (W.assigned_names (List.filter (fun (s : A.stmt) -> match s.s with A.FunctionDef _ -> false | _ -> true) k.cbody)) [])
         | _ -> (w, []))
      | names -> (w, names))
  | Nothing -> ("", [])

(* Tab: what the editor puts in, or lists *)
let complete (session : session) (e : Lineedit.t) =
  !Tty.signals @@ fun () ->   (* (Ctrl-C stops the device, should it take long) *)
  let start = Lineedit.line_start e.text e.pos in
  let typed, names = candidates session (String.sub e.text start (e.pos - start)) in
  let names = Complete.choose typed names in
  let more = Complete.common names in
  if String.length more > String.length typed then begin
    let rest = String.sub more (String.length typed) (String.length more - String.length typed) in
    (* (a "(" that is there already is not put again) *)
    let there = e.pos < String.length e.text && e.text.[e.pos] = '(' in
    let n = String.length rest in
    Lineedit.insert e (if there && rest.[n - 1] = '(' then String.sub rest 0 (n - 1) else rest)
  end
  else if List.length names > 1 then begin
    let rows, cols = Tty.size () in
    let text_rows = List.length (String.split_on_char '\n' e.text) in
    e.message <- Complete.columns ~rows:(max 2 (rows - text_rows - 1)) ~cols names
  end

(* Chunks read with the line editor, [history] the texts typed before, the last first *)
let rec by_editor (session : session) history =
  let { history_file; _ } = session in
  flush stdout;
  let opens line = extent line = Colon in
  match Lineedit.read ~history ~finished ~opens ~complete:(complete session) () with
  | None -> by_lines session ()
  | Some End -> ()
  | Some Dropped -> print_endline "KeyboardInterrupt"; by_editor session history
  | Some (Text text) ->
    (* (without the empty lines that ended it) *)
    let rec strip s = match String.rindex_opt s '\n' with
      | Some i when String.trim (String.sub s i (String.length s - i)) = "" -> strip (String.sub s 0 i)
      | _ -> s in
    let text = strip text in
    if String.trim text = "" then by_editor session history
    else begin
      let again = match history with h :: _ -> h = text | [] -> false in
      if not again then Option.iter (fun f -> History.add f text) history_file;
      typed_chunk session ~all:false text;
      flush stderr;
      by_editor session (if again then history else text :: history)
    end

let run ~project ~device:cmd ~dynamic ~program:command () =
  (* a name for the session's file (there is none): in the current directory, or that of the program
     run first, whose modules an import finds, as `python` does *)
  let dir = match command with f :: _ -> Filename.dirname (absolute f) | [] -> Sys.getcwd () in
  let file = Filename.concat dir "<stdin>.py" in
  Complete.program_dir := dir;
  (* dynamic code (docs/design/microcontroller.md, 9.8) unless --mode=snakehead *)
  if dynamic then Semantic.Dynamic.forced := [ file ];
  Semantic.Dynamic.late_names := dynamic;
  if dynamic then Semantic.Module_values.session := file;
  Semantic.Class_consts.all_plain := true;
  Semantic.Class_consts.open_ended := true;
  let dev_pid, dev_out, dev_in = Unix.open_shell cmd in
  let device = { dev_out; dev_in; dev_pid; features = [] } in
  on_ctrl_c Unix.Signal_ignore;
  let text = Buffer.create 4096
  and lines = ref 0 in
  let chunks = ref [] in
  let state = ref { cells = []; numbers = []; vars = []; loose = [] }
  and sent = ref 0 in
  let shown = ref false in
  let module_files = Hashtbl.create 16 in
  (* a module's tree without the bodies the device has (Interface): made again as it gets more *)
  let interfaces = Hashtbl.create 16 in
  (* the modules' files as they were when they were first imported: the device has their code *)
  let loaded : (string, string * A.module_) Hashtbl.t = Hashtbl.create 16 in
  let loads = Hashtbl.create 4 in
  let made = Hashtbl.create 64 in
  (* the definitions as they were typed, by their lines, for help(): the cells leave out hints *)
  let written = Hashtbl.create 16 in
  if command = [] then print_endline "Snakehead REPL (the register VM; an empty line ends a block, Ctrl-D quits)";
  flush stdout;
  ask_features device;
  let count = ref 0 in
  let history_file = History.path () in
  let session = { project; dynamic; file; dev_pid; dev_out; dev_in; device; text; lines; chunks; state; sent;
    shown; module_files; interfaces; loaded; loads; made; written; count; history_file } in
  (match command with f :: _ -> run_file session f; flush stderr | [] -> ());
  if Tty.usable () then Tty.session ();
  if Tty.usable () then by_editor session (match history_file with Some f -> History.load f | None -> []) else by_lines session ();
  leave session 0
