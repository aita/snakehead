(* SPDX-License-Identifier: MIT *)
(* A module as a value of dynamic code: `work(pickle)`, whose parameter is then asked for `.dumps`.

   Such a read of the module's name becomes a call that gives an object (stdlib/_dyn_modules.py), one for each module. What
   the object is asked for it gets from a function written here, at the top of the module that reads the name:

     def _snk_module_pickle(n: str) -> Any:
         import pickle as _snk_m
         if n == "dumps":
             return _snk_m.dumps
         ...

   It gives the public names of the module that the program writes anywhere, as an attribute or as a text (getattr(m, "dumps")):
   all that it reaches is compiled, and all of `os` is not wanted for one name of it. Another name of the module's, which the
   program puts together as it runs, is a TypeError that says so, and never "no attribute".

   Which names stand for modules the loader knows (Front_load.resolve), and what the program writes is known once it is read: so
   the program is loaded again with what was met (Front.load_program). *)
open Syntax
module A = Ast
module W = Ast_walk

(* The reads met: the module's file and the place; the name as written (`os.path`: `os` begins at the same place), and the module
   that it stands for. Lifetime: one program *)
let reads : (string * (int * int), string * string) Hashtbl.t = Hashtbl.create 4
(* The public names of the modules met *)
let public : (string, string list) Hashtbl.t = Hashtbl.create 4
(* Those of their names that an object never gives: private ones, and modules *)
let hidden : (string, string list) Hashtbl.t = Hashtbl.create 4
(* What the program writes, as an attribute or as a text *)
let written : (string, unit) Hashtbl.t = Hashtbl.create 64
(* What a module's object was made to give, in the load that is made *)
let given : (string, string list) Hashtbl.t = Hashtbl.create 4
(* The names that no value of dynamic code stands for, and why *)
let refused : (string * string, string) Hashtbl.t = Hashtbl.create 4
(* The lines of the functions written here, which are no lines of a file *)
let lines : (int, string * string) Hashtbl.t = Hashtbl.create 16
let first_line = 10_000_000
let found = ref false
exception Load_again

(* The REPL's programs are parts of one, what each chunk needs: an object made in one is asked in a later one, by code that
   need not read the module again, that an earlier one compiled, or that is another module's. So the session's own file (its
   path; "": no session) has the functions of all modules met so far, whose names only get more, and the objects ask those.
   Lifetime of the four: the process *)
let session = ref ""
let kept : (string, string list) Hashtbl.t = Hashtbl.create 4   (* the names given, by the module *)
let all_met : string list ref = ref []
(* The text of each function in the session's file, by its name: the device has it already, or an earlier one (Repl_chunk) *)
let texts : (string, string) Hashtbl.t = Hashtbl.create 4

let reset () =
  if !session = "" then (List.iter Hashtbl.reset [ public; hidden ]; Hashtbl.reset refused);
  Hashtbl.reset given; Hashtbl.reset texts;
  Hashtbl.reset reads; Hashtbl.reset written; Hashtbl.reset lines; found := false

let start_load () = Hashtbl.reset given; Hashtbl.reset lines; found := false

let wanted m =
  let before = Option.value (Hashtbl.find_opt kept m) ~default:[] in
  List.filter (fun n -> Hashtbl.mem written n || List.mem n before) (Option.value (Hashtbl.find_opt public m) ~default:[])

let key path (l : A.loc) = (path, Anys.at (A.written l))

(* A read of [m] as a value, met by the loader *)
let meet ~path (e : A.expr) m ~names ~others =
  Hashtbl.replace reads (key path e.loc) (Option.value (W.dotted_name e) ~default:"", m);
  Hashtbl.replace public m (List.sort_uniq compare names);
  Hashtbl.replace hidden m (List.sort_uniq compare others);
  if !session <> "" && not (List.mem m !all_met) then all_met := !all_met @ [ m ];
  found := true

(* Whether the program is to be loaded again: a read was met, or it writes names that an object does not give yet *)
let again () = !found || Hashtbl.fold (fun m names any -> any || wanted m <> names) given false

(* An error of a name in one of the functions written here: the object does not give it, and says why *)
let refuse (l : A.loc) why = match Hashtbl.find_opt lines l.line with
  | Some (m, n) when not (Hashtbl.mem refused (m, n)) -> Hashtbl.replace refused (m, n) why; true
  | _ -> false

let note_written (body : A.stmt list) =
  let is_name s = s <> "" && String.for_all (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true | _ -> false) s in
  List.iter (fun s -> ignore (Ctxmgr.map_stmt (fun (e : A.expr) ->
      (match e.desc with
       | A.Attribute (_, n) -> Hashtbl.replace written n ()
       | A.Constant (A.Str n) when is_name n -> Hashtbl.replace written n ()
       | _ -> ()); e) s)) body

let getter m = "_snk_module_" ^ String.concat "_" (String.split_on_char '.' m)
let maker = "_snk_module_of"

(* The function that gives the names of [m] *)
let function_of ~own m =
  let names = wanted m in
  Hashtbl.replace given m names;
  if !session <> "" then Hashtbl.replace kept m names;
  let raises n why = Printf.sprintf "        raise TypeError(%s)" (Printf.sprintf "%S" (Printf.sprintf "%s.%s of a module that is a value is not supported: %s" m n why)) in
  let one n = Printf.sprintf "    if n == \"%s\":" n
    :: [ (match Hashtbl.find_opt refused (m, n) with Some why -> raises n why | None -> Printf.sprintf "        return _snk_m.%s" n) ] in
  let all t = Option.value (Hashtbl.find_opt t m) ~default:[] in
  let others = List.filter (fun n -> not (List.mem n names)) (all public @ all hidden) in
  let text = String.concat "\n"
      ([ Printf.sprintf "def %s(n: str) -> Any:" (getter m); Printf.sprintf "    import %s as _snk_m" m ]
       @ List.concat_map one names
       @ (if others = [] then [] else
            [ Printf.sprintf "    if n in (%s,):" (String.concat ", " (List.map (Printf.sprintf "\"%s\"") others));
              "        raise TypeError(\"a module that is a value does not give the name \" + n + \": it is private, a module, or nowhere written in the program\")" ])
       @ [ Printf.sprintf "    raise AttributeError(\"module '%s' has no attribute '\" + n + \"'\")" m; "" ]) in
  if own then Hashtbl.replace texts (getter m) text;
  (Parse.module_ text).body

(* [m] with an object where it reads a module as a value *)
let module_ ~path (m : A.module_) : A.module_ =
  note_written m.body;
  let earlier = if path = !session then !all_met else [] in
  if earlier = [] && not (Hashtbl.fold (fun (p, _) _ any -> any || p = path) reads false) then m
  else begin
    let used = ref earlier in
    let expr (e : A.expr) = match e.desc with
      | A.Name _ | A.Attribute _ -> (
        match Hashtbl.find_opt reads (key path e.loc) with
        | Some (written, md) when W.dotted_name e = Some written ->
          if not (List.mem md !used) then used := !used @ [ md ];
          let at desc = { e with desc } in
          at (A.Call (at (A.Name maker), [ at (A.Constant (A.Str md)); at (A.Name (getter md)) ], []))
        | _ -> e)
      | _ -> e in
    let body = List.map (Ctxmgr.map_stmt expr) m.body in
    if !used = [] then m
    else begin
      let at = match body with s :: _ -> { s.A.sloc with end_line = s.sloc.line; end_col = s.sloc.col } | [] -> A.no_loc in
      let made md =
        let base = first_line + (1000 * Hashtbl.length lines) in
        List.map (fun (s : A.stmt) ->
            let count = ref 0 in
            let rec moved (l : A.loc) (s : A.stmt) : A.stmt =
              let expr l (e : A.expr) = { e with A.loc = l } in
              let l = match s.s with
                | A.Return (Some { desc = A.Attribute (_, n); _ }) ->
                  incr count;
                  let line = base + !count in
                  Hashtbl.replace lines line (md, n);
                  { l with line; end_line = line }
                | _ -> l in
              let s = match s.s with
                | A.FunctionDef f -> { s with s = A.FunctionDef { f with body = List.map (moved l) f.body } }
                | A.If (c, a, b) -> { s with s = A.If (c, List.map (moved l) a, List.map (moved l) b) }
                | A.Import names -> { s with s = A.Import (List.map (fun (a : A.alias) -> { a with alias_loc = l }) names) }
                | _ -> s in
              let s = match s.s with A.FunctionDef _ | A.If _ -> s | _ -> Ctxmgr.map_stmt (expr l) s in
              { s with sloc = l } in
            moved at s) (function_of ~own:(path = !session) md) in
      let functions = List.concat_map made !used in
      (* (at a line that no chunk has: run by the chunk that brings the function, or one with more names) *)
      let ours md =
        let loc = { A.no_loc with line = first_line; end_line = first_line } in
        let e desc = { A.desc; loc } in
        { A.s = A.Expr (e (A.Call (e (A.Name maker), [ e (A.Constant (A.Str md)); e (A.Name (getter md)); e (A.Constant (A.Bool true)) ], []))); sloc = loc } in
      let functions = if path = !session then functions @ List.map ours !used else functions in
      let rec after = function
        | ({ A.s = A.ImportFrom (Some "__future__", _, _); _ } as f) :: rest -> f :: after rest
        | rest -> functions @ rest in
      let body = match body with
        | ({ s = A.Expr { desc = A.Constant (A.Str _); _ }; _ } as doc) :: rest -> doc :: after rest
        | _ -> after body in
      { A.body = Implicit_import.add ~m:"_dyn_modules" ~as_:maker "module_of" body }
    end
  end
