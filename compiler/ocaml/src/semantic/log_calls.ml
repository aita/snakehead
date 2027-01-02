(* SPDX-License-Identifier: MIT *)
(* snakehead.log's calls that take `**values` (docs/design/log.md, section 4): which they are, the keywords
   and the values they refuse, and what a call says of its place. stdlib/_snakehead_log.py has their names
   only; Check_library.log_call writes them out, a test of the level around a call of the runtime's. *)

open Hir
module A = Syntax.Ast
module W = Syntax.Ast_walk

let log_module = "_snakehead_log"

let is_log_module m = m = log_module && Stdmods.is_std_module m

(* The functions with a level of their own, and it *)
let levels = [ ("debug", 10L); ("info", 20L); ("warning", 30L); ("error", 40L) ]

let is_function (f : func) = is_log_module f.fmod && (List.mem_assoc f.name levels || List.mem f.name [ "log"; "enabled"; "bind"; "logger" ])

let is_method (m : meth) =
  is_log_module m.mcls.cmod
  && (match m.mcls.cname with
      | "Logger" -> List.mem_assoc m.mname levels || List.mem m.mname [ "log"; "bind" ]
      | "Record" -> m.mname = "with_values"
      | _ -> false)

(* The hidden local that is a log call's place as an expression *)
let mark = "log_call"
let is_mark name = String.starts_with ~prefix:(Names.hidden ("part_" ^ mark)) name

(* In C++: a value evaluated before the test, and what the runtime gives back *)
let held_cpp k (l : A.loc) = Names.cpp (Printf.sprintf "%s_%d_%d_" k l.line l.col)
let made_cpp (l : A.loc) = held_cpp "made" l

let no_value loc shown =
  Syntax.Diag.error loc "%s as a value is not supported: a call says its own place (write a lambda: lambda m: %s(m))" shown shown

(* A record's own keys (section 2.3) *)
let own_keys =
  [ "time"; "level"; "logger"; "msg"; "file"; "line"; "func"; "thread"; "span"; "trace_id"; "span_id"; "duration_ms" ]

(* The keywords of a call of [what], each a value's name *)
let keywords what (kws : A.keyword list) =
  let seen = ref [] in
  List.map (fun (k : A.keyword) ->
      match k.arg with
      | None -> Syntax.Diag.error k.kloc "** in a call of log.%s() is not supported: the keys are written at the call; pass the dict as one value (values=d)" what
      | Some n ->
        if List.mem n own_keys then
          Syntax.Diag.error k.kloc "log.%s(%s=...): %s is a key of every record's own; name the value otherwise (CPython's side raises ValueError)" what n n;
        if List.mem n !seen then Syntax.Diag.error k.kloc "keyword argument repeated: %s" n;
        seen := n :: !seen;
        (n, k.value)) kws

(* Whether a value of type [t] may be one of a record (section 3), else why not. [show]: checks that a
   type shown by its repr() has one. *)
let check_value loc ~show (t : ty) =
  let rec go t = match t with
    | TInt | TFloat | TBool | TStr | TNone | TFixed _ | TAny -> ()
    | TLiteral (b, _) -> go b
    | TList t | TTupleOf t | TOptional t -> go t
    | TTuple ts | TUnion ts -> List.iter go ts
    | TDict ((TStr | TLiteral (TStr, _)), v) -> go v
    | TDict _ -> Syntax.Diag.error loc "a log value: a dict's keys must be strs, not those of a %s (CPython's side raises TypeError)" (ty_name t)
    | TSet _ | TFrozenSet _ -> Syntax.Diag.error loc "a log value: a set has no order; pass sorted(s) (CPython's side raises TypeError)"
    | TClass c when is_typeddict c -> Syntax.Diag.error loc "a log value of the TypedDict %s is not supported yet: write the dict out ({\"k\": d[\"k\"]})" c.cname
    | TClass c when is_protocol c -> Syntax.Diag.error loc "a log value of the Protocol %s is not supported yet: its object's class is not known here" c.cname
    | TEnum { erepr = Some _; ename; _ } ->
      Syntax.Diag.error loc "a log value of the Enum %s, which has a __repr__ of its own, is not supported yet: pass its name (x.name)" ename
    | TVar _ -> Syntax.Diag.error loc "a log value of a type parameter's type is not supported yet: pass repr(x)"
    | TClass c when (match c.cmod with "datetime" -> not (Stdmods.is_std_module c.cmod) | _ -> false) ->
      Syntax.Diag.error loc "a log value of %s: a module of the program's own named datetime hides the standard one, whose classes are written by their isoformat(); rename it" c.cname
    | TClass c when subclass c Exceptions.base_exc -> ()
    | TBytes | TByteArray | TEnum _ | TClass _ | TType _ | TExcType -> show t
    | _ -> Syntax.Diag.error loc "a log value of type %s is not supported: pass a str of it" (ty_name t) in
  go t

(* -- a call's place ----------------------------------------------------------------------- *)

(* Each module's Python name (the first one's too) and its file as tracebacks name it. Lifetime: one
   program (Front). *)
let places : (string, string * string * string) Hashtbl.t = Hashtbl.create 8

(* The logger's name of the module [m]: its own; the main module's is its file's, a package's __main__ the package's. *)
let logger_of m =
  let py = match Hashtbl.find_opt places m with Some (py, _, _) -> py | None -> m in
  if String.ends_with ~suffix:".__main__" py then String.sub py 0 (String.length py - 9) else py

let file_of m = match Hashtbl.find_opt places m with Some (_, rel, _) -> rel | None -> m

let within (l : A.loc) (a : A.loc) (b : A.loc) =
  (l.line > a.line || (l.line = a.line && l.col >= a.col)) && (l.line < b.end_line || (l.line = b.end_line && l.col < b.end_col))

(* The code objects of each file, by the source range of what runs in them, with their names as CPython's
   co_qualname gives them; an inner one after the one around it. Read again from the source: the
   checker's tree has decorated functions and generators moved. *)
let scopes : (string, (A.loc * A.loc * string) list) Hashtbl.t = Hashtbl.create 8

let scopes_of path =
  match Hashtbl.find_opt scopes path with
  | Some s -> s
  | None ->
    let out = ref [] in
    let add a b n = out := (a, b, n) :: !out in
    let rec expr prefix (e : A.expr) =
      match e.desc with
      | A.Lambda (_, body) ->
        let n = prefix ^ "<lambda>" in
        add body.loc body.loc n;
        expr (n ^ ".<locals>.") body
      | A.GeneratorExp (elt, first :: rest) ->
        (* (the first iterable is evaluated outside it) *)
        let n = prefix ^ "<genexpr>" in
        List.iter (fun (x : A.expr) -> add x.loc x.loc n; expr (n ^ ".<locals>.") x)
          ((elt :: first.ifs) @ List.concat_map (fun (c : A.comprehension) -> c.iter :: c.ifs) rest);
        expr prefix first.iter
      | _ -> List.iter (expr prefix) (W.children e) in
    let rec block prefix (body : A.stmt list) = List.iter (stmt prefix) body
    and stmt prefix (s : A.stmt) =
      match s.s with
      | A.FunctionDef f ->
        let n = prefix ^ f.fname in
        (match f.body with [] -> () | first :: _ -> add first.sloc (List.nth f.body (List.length f.body - 1)).sloc n);
        block (n ^ ".<locals>.") f.body
      | A.ClassDef c -> block (prefix ^ c.cname ^ ".") c.cbody
      | _ ->
        List.iter (expr prefix) (W.own_exprs s);
        List.iter (block prefix) (W.blocks s) in
    (match Syntax.Parse.module_ (Syntax.Parse.read_file path) with
     | m -> block "" m.body
     | exception _ -> ());
    let s = List.rev !out in
    Hashtbl.replace scopes path s;
    s

(* The function a call at [loc] of the module [m] is written in *)
let func_at m (loc : A.loc) =
  let loc = A.written loc in   (* (in a copy too: the ranges are the file's) *)
  let path = match Hashtbl.find_opt places m with Some (_, _, path) -> path | None -> "" in
  List.fold_left (fun found (a, b, n) -> if within loc a b then n else found) "<module>" (scopes_of path)

(* The line CPython gives a call: of `(log\n .info("x"))` its method's *)
let line_of (f : A.expr) (loc : A.loc) =
  match f.desc with A.Attribute _ when f.loc.end_line > f.loc.line -> f.loc.end_line | _ -> loc.line

let reset () = Hashtbl.reset places; Hashtbl.reset scopes
