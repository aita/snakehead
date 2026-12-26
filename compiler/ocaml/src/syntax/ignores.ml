(* SPDX-License-Identifier: MIT *)
(* The comments `# snakehead: ignore[TAG, ...]` of a module (COMPILER.md, "Warnings"): read from the lexer's
   comments, so that a str that holds such a text is none. *)

let marker = "# snakehead: ignore["

let contains text part =
  let n = String.length part in
  let rec at i = i + n <= String.length text && (String.sub text i n = part || at (i + 1)) in
  at 0

(* The tags a comment names, each with where it starts in the comment. A comment may hold others before it
   (`# noqa  # snakehead: ignore[...]`), but the marker starts a word. *)
let tags_of text =
  let n = String.length text and m = String.length marker in
  let rec find i =
    if i + m > n then []
    else if String.sub text i m = marker && (i = 0 || text.[i - 1] = ' ' || text.[i - 1] = '\t') then
      match String.index_from_opt text i ']' with
      | None -> []
      | Some stop ->
        let rec tags from =
          let next = match String.index_from_opt text from ',' with Some c when c < stop -> c | _ -> stop in
          let first = ref from in
          while !first < next && (text.[!first] = ' ' || text.[!first] = '\t') do incr first done;
          let name = String.trim (String.sub text !first (next - !first)) in
          let rest = if next = stop then [] else tags (next + 1) in
          if name = "" then rest else (name, !first) :: rest in
        tags (i + m) @ find (stop + 1)
    else find (i + 1) in
  find 0

(* The lines of the header of the outermost function (a method is one) that holds the line, or of the innermost
   class where there is none *)
let rec within line (body : Ast.stmt list) =
  match List.find_opt (fun (s : Ast.stmt) -> s.sloc.line <= line && line <= s.sloc.end_line) body with
  | None -> None
  | Some s ->
    let header body = Some (s.sloc.line, match body with (b : Ast.stmt) :: _ -> max s.sloc.line (b.sloc.line - 1) | [] -> s.sloc.line) in
    (match s.s with
     | Ast.FunctionDef f -> header f.body
     | Ast.ClassDef c -> (match within line c.cbody with None -> header c.cbody | found -> found)
     | _ -> List.find_map (within line) (Ast_walk.blocks s))

(* Notes a module, [file] as errors name it, and its ignores for Diag. [own]: the program's module, not one of
   stdlib/ or an installed package: a tag that there is not is an error in it. *)
let note ~file ~own src =
  if not own then Hashtbl.remove Diag.own file
  else if not (Hashtbl.mem Diag.own file) then Hashtbl.replace Diag.own file { Diag.modes = []; pedantic = None };
  let found = if not (contains src marker) then [] else
      let tree, _, comments = Parse.module_with_trivia src in
      List.concat_map (fun (c : Lexer.comment) ->
          let loc = Lexer.loc_of c.cs c.ce in
          List.filter_map (fun (name, start) ->
              let col = loc.col + start in
              let at = { loc with col; end_col = col + String.length name } in
              match Diag.tag_named name with
              | Some itag -> Some { Diag.itag; at; own; within = within loc.line tree.body }
              | None when own ->
                Diag.error at "there is no warning tag %s to ignore: the tags are %s" name (String.concat ", " Diag.tag_names)
              | None -> None) (tags_of c.ctext)) comments in
  Hashtbl.replace Diag.ignores file found
