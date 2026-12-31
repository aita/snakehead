(* SPDX-License-Identifier: MIT *)
(* The comments `# snakehead: ignore[TAG, ...]` of a module (COMPILER.md, "Warnings"): read from the lexer's
   comments, so that a str that holds such a text is none. *)

let marker = "# snakehead: ignore["

(* What another tool reads at a comment's start may stand before it: `# type: ignore[x]  # snakehead: ignore[TAG]` *)
let others = [ "# type: ignore"; "# noqa"; "# pyright: ignore"; "# pragma:" ]

(* Where in a comment its own text for this compiler starts: the start of the comment, unless another tool's is there.
   One that only speaks of the marker (`# write # snakehead: ignore[TAG]`) has none. *)
let start_of text =
  if not (List.exists (fun p -> String.starts_with ~prefix:p text) others) then 0
  else
    let n = String.length text in
    let rec next i = if i >= n then 0 else if text.[i] = '#' && (text.[i - 1] = ' ' || text.[i - 1] = '\t') then i else next (i + 1) in
    next 1

(* A comment that looks like the marker and names no tag, so that it does nothing: what to say of it *)
let malformed text =
  let from = start_of text in
  let text = String.sub text from (String.length text - from) and from = 0 in
  let head = "ignore" in
  let n = String.length head in
  match Options.speaks text with
  | Some (_, said) when String.starts_with ~prefix:head said ->
    let rest = String.concat "" (String.split_on_char ' ' (String.sub said n (String.length said - n))) in
    let tags = match String.index_opt rest ']' with Some i when rest.[0] = '[' -> String.sub rest 1 (i - 1) | _ -> "" in
    let named = List.filter (( <> ) "") (String.split_on_char ',' tags) in
    if named <> [] then
      if String.starts_with ~prefix:marker (String.sub text from (String.length text - from)) then
        (* ignore[untyped], no-bigint *)
        (match String.index_opt rest ']' with
         | Some i when i + 1 < String.length rest && rest.[i + 1] = ',' ->
           Some "what follows ignore[...] does nothing: the options of the file stand in a comment of their own, at its top"
         | _ -> None)
      else Some (Printf.sprintf "it is not written as the compiler reads it, so it does nothing: write # snakehead: ignore[%s]" (String.concat ", " named))
    else if rest = "" || rest.[0] = '[' || rest.[0] = '#' then Some "it names no tag, so it does nothing: write # snakehead: ignore[TAG]"
    else None
  | _ -> None

(* The tags a comment names, each with where it starts in the comment *)
let tags_of text =
  let n = String.length text and m = String.length marker in
  let rec find i =
    if i + m > n || String.sub text i m <> marker then []
    else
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
        tags (i + m) in
  find (start_of text)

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
  let found = if Options.mentions src = [] then [] else
      let tree, _, comments = Parse.module_with_trivia src in
      List.concat_map (fun (c : Lexer.comment) ->
          let loc = Lexer.loc_of c.cs c.ce in
          if own then Option.iter (Diag.remark ~file loc) (malformed c.ctext);
          List.filter_map (fun (name, start) ->
              let col = loc.col + start in
              let at = { loc with col; end_col = col + String.length name } in
              match Diag.tag_named name with
              | Some itag -> Some { Diag.itag; at; own; within = within loc.line tree.body }
              | None when Diag.is_own_tag name -> Some { Diag.itag = Own (name, Warn); at; own; within = within loc.line tree.body }
              | None when own ->
                Diag.error at "there is no warning tag %s to ignore: the tags are %s" name (String.concat ", " Diag.tag_names)
              | None -> None) (tags_of c.ctext)) comments in
  Hashtbl.replace Diag.ignores file found
