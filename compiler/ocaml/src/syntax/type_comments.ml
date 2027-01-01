(* SPDX-License-Identifier: MIT *)
(* The comments that mypy reads (`# type: ignore`, `# type: list[int]`), which Snakehead does not. In typed code they are errors: the
   program Snakehead accepts must pass mypy --strict as it is, and mypy reports an ignore that is not needed (warn_unused_ignores) and
   checks a type comment Snakehead never sees. Dynamic code is checked by no one: they are comments there, as its hints are. *)

(* Where what follows `type:` begins in a comment, [text] from its # *)
let find text =
  let n = String.length text in
  let rec skip_space i = if i < n && (text.[i] = ' ' || text.[i] = '\t') then skip_space (i + 1) else i in
  let rec go i =
    if i >= n then None
    else if text.[i] = '#' then
      let j = skip_space (i + 1) in
      if j + 5 <= n && String.sub text j 5 = "type:" then Some (skip_space (j + 5)) else go (i + 1)
    else go (i + 1) in
  go 0

(* The error of the first one in [src], a module's text that parses *)
let refuse src =
  (* (most texts have no such word, and are not read again) *)
  let rec may i = match String.index_from_opt src i '#' with
    | None -> false
    | Some i ->
      let stop = Option.value (String.index_from_opt src i '\n') ~default:(String.length src) in
      find (String.sub src i (stop - i)) <> None || (stop < String.length src && may stop) in
  if may 0 then begin
    let _, comments = Lexer.tokenize_with_trivia ~parse_expr:Parse.expr_of_string src in
    List.iter (fun (c : Lexer.comment) ->
        Option.iter (fun k ->
            let loc = { Ast.line = c.cs.pline; col = c.cs.pcol; end_line = c.cs.pline; end_col = c.cs.pcol } in
            if k + 6 <= String.length c.ctext && String.sub c.ctext k 6 = "ignore" then
              Diag.error loc "`# type: ignore` is not supported: Snakehead checks every line, and mypy --strict reports an ignore it does not need"
            else Diag.error loc "type comments are not supported: write an annotation (mypy reads `# type:` comments; Snakehead does not)")
          (find c.ctext)) comments
  end
