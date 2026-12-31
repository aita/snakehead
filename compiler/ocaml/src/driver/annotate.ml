(* SPDX-License-Identifier: MIT *)
(* snakehead annotate FILE... [--check] [--diff]: type inference
   over the program, and the hints it filled written into the source. Only the lines that get
   a hint change (a def's header, an assignment), printed as snakehead fmt prints them, plus the
   collections.abc imports the hints need; every other line is left as it is. The record of
   written hints (D6) beside the project file is kept up to date: a recorded hint unchanged in
   the source is inferred again by the next annotate or build, an edited one is fixed. *)

module A = Syntax.Ast
module W = Syntax.Ast_walk
module I = Semantic.Infer

let parse_hint text = I.relocate A.no_loc (Syntax.Ast_walk.expr_of_text text)

(* The statement at [loc] in [body], however deep. *)
let rec find (body : A.stmt list) (loc : A.loc) : A.stmt option =
  List.find_map (fun (s : A.stmt) ->
      if s.sloc = loc then Some s
      else
        let inner = match s.s with
          | A.FunctionDef f -> f.body
          | A.ClassDef c -> c.cbody
          | _ -> List.concat (W.blocks s) in
        find inner loc) body

(* A source as lines without their line endings, with how to put them back. *)
type text = { body : string; crlf : bool; bom : bool }

let read path =
  let raw = Syntax.Parse.read_file path in
  let bom = String.length raw >= 3 && String.sub raw 0 3 = "\xEF\xBB\xBF" in
  let raw = if bom then String.sub raw 3 (String.length raw - 3) else raw in
  let crlf = match String.index_opt raw '\n' with Some i -> i > 0 && raw.[i - 1] = '\r' | None -> false in
  let body = String.concat "\n" (List.map (fun l ->
      if String.length l > 0 && l.[String.length l - 1] = '\r' then String.sub l 0 (String.length l - 1) else l)
      (String.split_on_char '\n' raw)) in
  { body; crlf; bom }

let restore (t : text) s =
  let s = if t.crlf then String.concat "\r\n" (String.split_on_char '\n' s) else s in
  if t.bom then "\xEF\xBB\xBF" ^ s else s

(* Module [u]'s source with the hints of [r] written: (the source as it was, as it would be). *)
let rewrite (r : I.result) (u : I.unit_in) : string * string =
  let t = read u.path in
  let text = t.body in
  let m, toks, comments = Syntax.Parse.module_with_trivia text in
  let source = Formatter.Src.make text toks comments in
  let lines = Array.of_list (String.split_on_char '\n' text) in
  let starts = Array.make (Array.length lines + 1) 0 in
  Array.iteri (fun i l -> starts.(i + 1) <- starts.(i) + String.length l + 1) lines;
  let off line col = starts.(line - 1) + (col mod Syntax.Ast.copy_columns) in
  let line_of o = let l = ref 1 in while !l < Array.length lines && starts.(!l) <= o do incr l done; !l in
  let line_end l = starts.(l) - 1 in
  let n = String.length text in
  let comment_lines = List.concat_map (fun (c : Syntax.Lexer.comment) -> [ c.cs.pline; c.ce.pline ]) comments in
  (* lines l1..l2 replaced (line edits), or text inserted at an offset (where a comment is in the way) *)
  let line_edits = ref [] and inserts = ref [] in
  let skip_string i =
    let q = text.[i] in
    let triple = i + 2 < n && text.[i + 1] = q && text.[i + 2] = q in
    let rec go j =
      if j >= n then j
      else if text.[j] = '\\' then go (j + 2)
      else if triple && j + 2 < n && text.[j] = q && text.[j + 1] = q && text.[j + 2] = q then j + 3
      else if (not triple) && text.[j] = q then j + 1
      else go (j + 1) in
    go (if triple then i + 3 else i + 1) in
  let rec past_close i depth =
    if i >= n then i
    else match text.[i] with
      | '\'' | '"' -> past_close (skip_string i) depth
      | '#' -> let j = ref i in while !j < n && text.[!j] <> '\n' do incr j done; past_close !j depth
      | '(' | '[' | '{' -> past_close (i + 1) (depth + 1)
      | ')' | ']' | '}' -> if depth = 1 then i + 1 else past_close (i + 1) (depth - 1)
      | _ -> past_close (i + 1) depth in
  (* a def's parameter list's closing parenthesis, and its header's colon *)
  let header (s : A.stmt) =
    let i = ref (off s.sloc.line s.sloc.col) in
    while !i < n && text.[!i] <> '(' do (if text.[!i] = '[' then i := past_close !i 0 - 1); incr i done;
    let rp = past_close !i 0 in
    let j = ref rp in
    while !j < n && text.[!j] <> ':' do
      (match text.[!j] with
       | '(' | '[' | '{' -> j := past_close !j 0 - 1
       | '\'' | '"' -> j := skip_string !j - 1
       | _ -> ());
      incr j
    done;
    (rp, !j) in
  (* `target = value` becomes `target: hint = value`, printed by snakehead fmt where the statement
     has its lines to itself *)
  let write_assign (s : A.stmt) hint =
    match s.s with
    | A.Assign ([ tg ], v) | A.AnnAssign (tg, _, Some v, _) ->
      let before = String.sub text starts.(s.sloc.line - 1) s.sloc.col in
      let e = off s.sloc.end_line s.sloc.end_col in
      let tail = String.sub text e (line_end s.sloc.end_line - e) in
      let tail_ok = let k = String.trim tail in k = "" || k.[0] = '#' in
      if String.trim before = "" && tail_ok && not (List.exists (fun cl -> cl >= s.sloc.line && cl < s.sloc.end_line) comment_lines) then begin
        let filled = { s with s = A.AnnAssign (tg, parse_hint hint, Some v, (match tg.desc with A.Name _ -> true | _ -> false)) } in
        let printed = Formatter.Pyfmt.simple_stmt ~source ~indent:s.sloc.col filled in
        line_edits := (s.sloc.line, s.sloc.end_line, printed ^ tail) :: !line_edits
      end else (match s.s with A.Assign _ -> inserts := (off tg.loc.end_line tg.loc.end_col, ": " ^ hint) :: !inserts | _ -> ())
    | _ -> () in
  List.iter (fun (ff : I.fn_fill) ->
      match ff.forms with
      | fm :: _ when ff.fu.py = u.py ->
        let fm = { fm with params = I.written_params ff fm } in
        (match find m.body ff.fstmt.sloc with
         | Some ({ s = A.FunctionDef f; _ } as s) when fm.params <> [] || fm.ret <> None || fm.tparams <> [] ->
           let rp, colon = header s in
           let l1 = s.sloc.line and l2 = line_of colon in
           if List.exists (fun cl -> cl >= l1 && cl <= l2) comment_lines then begin
             (* a comment in the header, which snakehead fmt's printer could move: the hints as text *)
             List.iter (fun ((l : A.loc), h) -> inserts := (off l.end_line l.end_col, ": " ^ h) :: !inserts) fm.params;
             (match fm.ret with Some h -> inserts := (rp, " -> " ^ h) :: !inserts | None -> ());
             if fm.tparams <> [] then begin
               let name_at = ref (off s.sloc.line s.sloc.col) in
               while !name_at < n && text.[!name_at] <> '(' && text.[!name_at] <> '[' do incr name_at done;
               let tps = String.concat ", " (List.map (fun (nm, b) -> nm ^ (match b with Some b -> ": " ^ b | None -> "")) fm.tparams) in
               if text.[!name_at] = '[' then inserts := (past_close !name_at 0 - 1, ", " ^ tps) :: !inserts
               else inserts := (!name_at, "[" ^ tps ^ "]") :: !inserts
             end
           end else begin
             (* a slot inferred again (its recorded hint unchanged) is written anew too *)
             let arg (x : A.arg) = match List.assoc_opt x.aloc fm.params with
               | Some h -> { x with annotation = Some (parse_hint h) }
               | None -> x in
             let a = f.fargs in
             let fargs = { a with posonlyargs = List.map arg a.posonlyargs; args = List.map arg a.args; vararg = Option.map arg a.vararg;
                                  kwonlyargs = List.map arg a.kwonlyargs } in
             let returns = match fm.ret with Some h -> Some (parse_hint h) | None -> f.returns in
             let tps = List.map (fun (nm, b) -> { A.tname = nm; tbound = Option.map parse_hint b; tloc = A.no_loc }) fm.tparams in
             (* the written type parameters: those inference did not take back from the record *)
             let kept = List.filter (fun (t : A.type_param) -> List.exists (fun (k : A.type_param) -> k.tname = t.tname) ff.fdef.type_params) f.type_params in
             let filled = { s with s = A.FunctionDef { f with fargs; returns; type_params = kept @ tps } } in
             let printed = Formatter.Pyfmt.def_header ~source ~indent:s.sloc.col filled in
             let tail = String.sub text (colon + 1) (line_end l2 - colon - 1) in
             line_edits := (l1, l2, printed ^ tail) :: !line_edits
           end
         | _ -> ());
        List.iter (fun ((l : A.loc), h) -> match find m.body l with Some s -> write_assign s h | None -> ()) fm.locals
      | _ -> ()) r.fns;
  List.iter (fun (v : I.var_fill) ->
      if v.vu.py = u.py then match find m.body v.vloc with Some s -> write_assign s v.vhint | None -> ()) r.vars;
  (* the text insertions (inside lines no line edit replaces), last first *)
  let text' = List.fold_left (fun t (at, s) -> String.sub t 0 at ^ s ^ String.sub t at (String.length t - at)) text
      (List.sort (fun (a, _) (b, _) -> compare b a) !inserts) in
  let ls = String.split_on_char '\n' text' in
  let eds = List.sort (fun (a, _, _) (b, _, _) -> compare a b) !line_edits in
  let rec go i ls eds acc =
    match (ls, eds) with
    | [], _ -> List.rev acc
    | _ :: _, (l1, l2, t) :: eds' when l1 = i ->
      let rest = List.filteri (fun k _ -> k > l2 - l1) ls in
      go (l2 + 1) rest eds' (List.rev_append (String.split_on_char '\n' t) acc)
    | l :: rest, _ -> go (i + 1) rest eds (l :: acc) in
  let out = go 1 ls eds [] in
  (* the imports the hints need: collections.abc's and typing's after the docstring and the __future__
     imports, and `from __future__ import annotations` after the docstring where a hint is a
     forward reference (I.needs_future). The line edits above do not touch the docstring or
     the imports: the lines are counted the same. *)
  let doc, k = I.import_lines m.body in
  let at line imp out = List.filteri (fun i _ -> i < line) out @ [ imp ] @ List.filteri (fun i _ -> i >= line) out in
  let line, types = I.type_import_lines u m.body (String.split_on_char '\n' text) in
  let out = List.fold_right (at line) types out in
  let out = List.fold_right (fun s out -> at k (Formatter.Pyfmt.simple_stmt ~indent:0 s) out) (I.missing_imports r u m.body) out in
  let out = if I.needs_future r u m.body then at doc I.future_import out else out in
  (restore t text, restore t (String.concat "\n" out))

(* The record's entries for the modules of [r] made anew, the others kept. *)
let update_record ~read ~write (r : I.result) =
  let old = I.Record.read read in
  let kept = List.filter (fun (k, _) -> not (List.exists (fun u -> I.Record.of_unit u k) r.units)) old in
  let entries = kept @ I.record_of r in
  if entries <> [] || Sys.file_exists read then I.Record.write write entries

(* snakehead annotate: each program's modules written with their hints (or, with --check, listed;
   with --diff, the change printed). The number of files that change, or would. *)
let run ?project ?dynamic ?(prepare = fun _ _ -> ()) ~check ~diff (files : string list) =
  let changed = ref 0 in
  List.iter (fun file ->
      let project = Semantic.Project.load ?project file in
      let project = match dynamic with Some d -> { project with dynamic = d } | None -> project in
      (* (the project's own checks are of the program, not of what is written into it) *)
      let project = { project with checks = [] } in
      prepare project file;
      ignore (Semantic.Front.load_program ~project file);
      match !I.last with
      | None -> ()
      | Some r ->
        let r = I.with_own_names r in
        (* (dynamic code with names that are Anys is left as it is: a hint is checked where it was not) *)
        List.iter (fun (u : I.unit_in) ->
            let before, after = if Hashtbl.mem Semantic.Types.mixed_mods u.cname then ("", "") else rewrite r u in
            if before <> after then begin
              incr changed;
              if diff then print_string (Formatter.Udiff.diff ~name:u.display before after);
              if check then print_endline ("would annotate " ^ u.display)
              else if not diff then begin
                let oc = open_out_bin u.path in
                output_string oc after;
                close_out oc
              end
            end) r.units;
        if not check && not diff then
          (match !I.record_used, !I.record_written with
           | Some read, Some write -> update_record ~read ~write r
           | _ -> ())) files;
  !changed
