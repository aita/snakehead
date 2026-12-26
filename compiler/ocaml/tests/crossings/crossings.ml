(* SPDX-License-Identifier: MIT *)
(* Writes a program's environment and what one part of the checker of bodies asks the others
   (docs/design/self-hosting-checker.md, "The contract"; the form: docs/design/checker-replay.md), for the port of that part
   to be run against (compiler/python/semantic/check_replay.py).

     crossings PART LIST     lines "SOURCE OUTPUT". PART: match, statements, expressions, calls, or none (the
                             environment alone) *)

open Hir
open Semantic
open Context
module W = Hirjson.Write
module N = Narrow

(* -- the state of a body, as it was: every part immutable -- *)

type narrowing = { base : int; names : string list; kind : string; count : int; ty : ty; assigned : bool }

type state = {
  md : string; dynamic : bool; self_cls : cls option; in_init : bool; ret : ty; gen_elt : ty option;
  vars : (string * var) list; scoped : (string * var) list; local_names : string list; cells : string list;
  unbound : string list; narrowed : narrowing list; loops : int; in_finally : int option; handlers : var option list;
  captures : var list; param_names : string list; in_comp : bool; uses_self : bool; nonlocals : string list;
  binding : binding; type_vars : string list; in_progress : string list;
  subjects : (int * int * string list) list; held : (int * var) list; walrus : (int * var) list;
  code_ran : int; loud : int; outer : state option }

let keys t = List.sort compare (Hashtbl.fold (fun k _ acc -> k :: acc) t [])
let pairs t = List.sort (fun (a, _) (b, _) -> compare a b) (Hashtbl.fold (fun k v acc -> (k, v) :: acc) t [])

(* a key of Narrow's: a local, self (0) or a field path from one *)
let rec path id = match Hashtbl.find_opt N.path_info id with
  | Some (b, "") -> path b
  | Some (b, f) -> let v, fs = path b in (v, fs @ [ f ])
  | None -> (id, [])

let rec snapshot (fs : fscope) : state =
  let marks = Hashtbl.fold (fun v (_, mark) acc -> (mark, v) :: acc) N.subjects [] in
  let shared = Hashtbl.fold (fun _ k acc -> k :: acc) N.assigned_ids [] in
  let narrowing ((id, ty) as entry) =
    let base, names = path id in
    let kind, count = match Hashtbl.find_opt N.lit_ids id, Hashtbl.find_opt N.unchecked id with
      | Some (_, n), _ -> ("value", n)
      | None, Some (_, n) -> ("unchecked", n)
      | None, None when List.mem_assoc id marks -> ("subject", List.assoc id marks)
      | None, None -> ((if List.mem id shared then "assigned" else "test"), 0) in
    { base; names; kind; count; ty; assigned = (match Hashtbl.find_opt N.by_assignment id with Some e -> e == entry | None -> false) } in
  { md = !cur_mod; dynamic = Types.dynamic_now (); self_cls = fs.self_cls; in_init = fs.in_init; ret = fs.ret; gen_elt = fs.gen_elt;
    vars = pairs fs.vars; scoped = fs.scoped; local_names = keys fs.local_names; cells = keys fs.cells; unbound = fs.unbound;
    narrowed = List.map narrowing fs.narrowed; loops = fs.loops; in_finally = fs.in_finally; handlers = fs.handler;
    captures = fs.captures; param_names = fs.param_names; in_comp = fs.comp_state <> None; uses_self = fs.uses_self; nonlocals = fs.nonlocals;
    binding = fctx.binding; type_vars = fctx.type_vars; in_progress = keys mctx.in_progress;
    subjects = List.map (fun (v, (key, _)) -> let b, ns = path key in (v, b, ns)) (pairs N.subjects);
    held = List.map (fun (i, (_, v)) -> (i, v)) (pairs N.held_reads); walrus = List.map (fun (i, (_, v)) -> (i, v)) (pairs N.walrus_ends);
    code_ran = !N.code_ran; loud = !N.loud; outer = Option.map snapshot fs.outer }

(* -- the questions -- *)

type question = { what : string; text : string; expected : ty option; about : cls option; loc : A.loc;
                  tests : (int * (int * string list * ty) list) list }
type answer = Value of expr | Block of stmt list | Unit | Error of A.loc * string
type crossing = { q : question; before : state; mutable after : state; mutable gave : answer; mutable inner : crossing list }

let whole f x = Tree_text.written f x

(* The narrowings recorded with the tests of a block's ifs (Context.match_narrowing), by the place of
   the if among those of the block, in the order they are written *)
let tests_of (b : A.stmt list) =
  let n = ref (-1) and out = ref [] in
  let rec block b = List.iter stmt b
  and stmt (s : A.stmt) =
    (match s.s with
     | A.If (c, _, _) ->
       incr n;
       (match List.find_opt (fun (e, _) -> e == c) !match_narrowing with
        | Some (_, ns) -> out := (!n, List.map (fun (id, t) -> let v, fs = path id in (v, fs, t)) ns) :: !out
        | None -> ())
     | _ -> ());
    match s.s with
    | A.If (_, x, y) -> block x; block y
    | _ -> () in
  if !match_narrowing <> [] then block b;
  List.rev !out

let question : type a. a Crossing.asked -> question = fun asked ->
  let q ?expected ?about ?(tests = []) what loc text = { what; text; expected; about; loc; tests } in
  match asked with
  | Expr (e, expected) -> q ?expected "expr" e.loc (whole Tree_text.expr e)
  | Cond e -> q "cond" e.loc (whole Tree_text.expr e)
  | Call (loc, f, args, kws, expected) -> q ?expected "call" loc (whole Tree_text.expr (A.mk (A.Call (f, args, kws)) loc))
  | Block b -> q "block" (match b with s :: _ -> s.sloc | [] -> A.no_loc) (Tree_text.block b) ~tests:(tests_of b)
  | Stmt s -> q "stmt" s.sloc (Tree_text.block [ s ]) ~tests:(tests_of [ s ])
  | Match (loc, x, cs) -> q "match" loc (Tree_text.block [ { A.s = A.Match (x, cs); sloc = loc } ])
  | Fields c -> q "fields" c.cloc "" ~about:c

let answer : type a. a Crossing.asked -> a -> answer = fun asked v ->
  match asked with
  | Expr _ -> Value v | Cond _ -> Value v | Call _ -> Value v
  | Block _ -> Block v | Stmt _ -> Block v | Match _ -> Block v
  | Fields _ -> Unit

(* the part under test, and whether it answers a question *)
let part = ref ""
let mine what =
  if !part = "match" then what = "match"
  else !part = (match what with "expr" | "cond" -> "expressions" | "call" -> "calls" | _ -> "statements")

let log : crossing list ref = ref []

(* The names of the module each crossing of the log is in, as its load made them: a program may be loaded again (Front.load_program),
   and the classes of a load before the last are none of the program's *)
let loads : (crossing * (string, global) Hashtbl.t option) list ref = ref []
let names_now md = Hashtbl.find_opt pctx.module_globals md
let of_last_load c =
  match List.assq_opt c !loads, names_now c.before.md with
  | Some (Some t), Some u -> t == u
  | _ -> false

(* who is answering, innermost first: whether the part is, and what is being written of its answer *)
let stack : crossing option list ref = ref []

let name : type a. a Crossing.asked -> string = function
  | Expr _ -> "expr" | Cond _ -> "cond" | Call _ -> "call" | Block _ -> "block" | Stmt _ -> "stmt" | Match _ -> "match" | Fields _ -> "fields"

let hear : type a. fscope -> a Crossing.asked -> (unit -> a) -> a = fun fs asked k ->
  if !Implicit.active then k ()
  else begin
    let ours = mine (name asked) and asker = match !stack with [] -> None | c :: _ -> c in
    (* a question of the part to itself is no crossing, nor is one between two others *)
    let made = if ours = (Option.is_none asker) then
        let s = snapshot fs in
        Some { q = question asked; before = s; after = s; gave = Unit; inner = [] }
      else None in
    let finish gave =
      stack := List.tl !stack;
      Option.iter (fun c ->
          c.after <- snapshot fs;
          c.gave <- gave;
          c.inner <- List.rev c.inner;
          match asker with Some p -> p.inner <- c :: p.inner | None -> log := c :: !log; loads := (c, names_now c.before.md) :: !loads) made in
    stack := (if not ours then None else if Option.is_none asker then made else asker) :: !stack;
    match k () with
    | v -> finish (answer asked v); v
    | exception Syntax.Diag.Error (l, m) -> finish (Error (l, m)); raise (Syntax.Diag.Error (l, m))
    | exception e -> stack := List.tl !stack; raise e
  end

(* -- as JSON -- *)

let place (v, names) : W.json = W.obj [ ("var", W.int v); ("fields", W.list W.str names) ]
let named f (n, v) : W.json = fun b -> W.obj [ ("name", W.str n); ("is", f v) ] b

let narrowing w n : W.json =
  W.obj [ ("place", place (n.base, n.names)); ("kind", W.string n.kind); ("count", W.int n.count); ("type", W.ty w n.ty); ("assigned", W.bool n.assigned) ]

let rec state w s : W.json =
  let var = W.var w and strs = W.list W.str in
  let binding = match s.binding with Instance -> W.node "instance" [] | Static -> W.node "static" []
    | Class n -> W.node "class" [ ("parameter", W.opt W.str n) ] in
  let numbered (i, v) = W.obj [ ("stmt", W.int i); ("var", var v) ] in
  W.obj [ ("module", W.str s.md); ("dynamic", W.bool s.dynamic); ("self_class", W.opt (W.cls w) s.self_cls); ("in_init", W.bool s.in_init);
          ("returns", W.ty w s.ret); ("yields", W.opt (W.ty w) s.gen_elt); ("vars", W.list (named var) s.vars);
          ("scoped", W.list (named var) s.scoped); ("local_names", strs s.local_names); ("cells", strs s.cells); ("unbound", strs s.unbound);
          ("narrowed", W.list (narrowing w) s.narrowed); ("loops", W.int s.loops); ("in_finally", W.opt W.int s.in_finally);
          ("handlers", W.list (W.opt var) s.handlers); ("captures", W.list var s.captures); ("params", strs s.param_names);
          ("in_comprehension", W.bool s.in_comp); ("uses_self", W.bool s.uses_self); ("nonlocals", strs s.nonlocals); ("binding", binding);
          ("type_vars", strs s.type_vars); ("in_progress", strs s.in_progress);
          ("subjects", W.list (fun (v, b, ns) -> W.obj [ ("var", W.int v); ("of", place (b, ns)) ]) s.subjects);
          ("held", W.list numbered s.held); ("walrus", W.list numbered s.walrus); ("code_ran", W.int s.code_ran); ("loud", W.int s.loud);
          ("outer", W.opt (state w) s.outer) ]

let error (l, m) : W.json = W.node "error" [ ("loc", W.loc l); ("text", W.str m) ]

let rec crossing w states c : W.json =
  let { what; text; expected; about; loc; tests } = c.q in
  let test (i, ns) = W.obj [ ("if", W.int i); ("narrows", W.list (fun (v, fs, t) -> W.obj [ ("place", place (v, fs)); ("type", W.ty w t) ]) ns) ] in
  let gave = match c.gave with
    | Value x -> W.node "value" [ ("value", W.expr w x) ] | Block b -> W.node "block" [ ("block", W.block w b) ]
    | Unit -> W.node "nothing" [] | Error (l, m) -> error (l, m) in
  let state s = W.intern states (state w s) in
  W.obj ([ ("what", W.string what); ("loc", W.loc loc); ("text", W.str text); ("expected", W.opt (W.ty w) expected); ("class", W.opt (W.cls w) about);
           ("tests", W.list test tests); ("before", state c.before); ("after", state c.after); ("gave", gave) ]
         @ if c.inner = [] then [] else [ ("asks", W.list (crossing w states) c.inner) ])

let global w (g : global) : W.json = match g with
  | GClass c -> W.node "class" [ ("class", W.cls w c) ]
  | GFunc f -> W.node "function" [ ("function", W.func w f) ]
  | GConst k -> W.node "const" [ ("const", W.const w k) ]
  | GModule MRandom -> W.node "module" [ ("name", W.string "random") ]
  | GModule MSys -> W.node "module" [ ("name", W.string "sys") ]
  | GModule MArray -> W.node "module" [ ("name", W.string "array") ]
  | GModule (MCffi (n, lib)) -> W.node "cffi" [ ("name", W.str n); ("lib", W.bool lib) ]
  | GTyping n -> W.node "typing" [ ("name", W.str n) ]
  | GEnum e -> W.node "enum" [ ("enum", W.enum w e) ]
  | GAlias t -> W.node "alias" [ ("type", W.ty w t) ]
  | GVar v -> W.node "variable" [ ("var", W.var w v) ]

let beside result w =
  let states = Hashtbl.create 64 in
  let environment = W.list (fun (md, names) ->
      let tree = match Hashtbl.find_opt Check.module_bodies md with Some b -> Tree_text.block b | None -> "" in
      (* the members of its own Enums of dynamic code, each with the one it is another name of *)
      let enums = List.filter_map (function
          | n, GClass c when c.cmod = md && c.cname = n -> Option.map (fun ms -> (n, ms)) (Dynamic.enum_members c)
          | _ -> None) (pairs names) in
      let member (n, first) = W.obj [ ("name", W.str n); ("first", W.str first) ] in
      W.obj [ ("module", W.str md); ("tree", W.str tree);
              ("no_match_args", W.list W.str (List.filter_map (fun (c : cls) -> if c.cmod = md then Some c.cname else None) !Semantic.Decl.dc_no_match_args));
              ("names", W.list (named (global w)) (pairs names));
              ("enums", W.list (fun (n, ms) -> W.obj [ ("name", W.str n); ("members", W.list member ms) ]) enums) ])
      (pairs pctx.module_globals) in
  [ ("environment", environment);
    ("checked", (match result with None -> W.node "whole" [] | Some e -> error e));
    ("crossings", W.list (crossing w states) (List.rev (List.filter of_last_load !log)));
    (* (read as each crossing is written, so after them) *)
    ("states", fun b -> W.list (fun (_, text) -> W.raw text) (List.sort compare (Hashtbl.fold (fun text i acc -> (i, text) :: acc) states [])) b) ]

let program (m : string) =
  let body = { mod_name = m; file = ""; source = ""; doc = None; items = []; main = None; host_imports = []; private_names = []; stmt_locs = Hashtbl.create 1;
               closures = []; method_closures = []; imports = [] } in
  { name = m; root = body; modules = [ body ] }

let write path s = Out_channel.with_open_bin path (fun oc -> output_string oc s)

let one source out =
  log := []; loads := []; stack := [];
  let project = Project.load source in
  Syntax.Int_mode.set (Option.value project.int_size ~default:Syntax.Int_mode.Big);
  let p, result = match Front.load_program ~project source with
    | p -> (p, None)
    | exception Syntax.Diag.Error (l, m) -> (program !cur_mod, Some (l, m)) in
  write out (W.to_string ~beside:(beside result) ~source p)

let () =
  Syntax.Diag.all_off ();
  match Array.to_list Sys.argv with
  | [ _; what; list ] ->
    part := what;
    if what <> "none" then Crossing.listener := Some { hear };
    let jobs = String.split_on_char '\n' (In_channel.with_open_bin list In_channel.input_all) in
    List.iter (fun job -> match String.split_on_char ' ' job with
        | [ source; out ] -> (
          match one source out with
          | () -> ()
          | exception (Failure m | Sys_error m) -> Printf.printf "%s: %s\n" source m)
        | _ -> ()) jobs
  | _ -> prerr_endline "usage: crossings PART LIST"; exit 2
