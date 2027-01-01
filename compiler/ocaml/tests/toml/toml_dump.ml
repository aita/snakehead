(* SPDX-License-Identifier: MIT *)
(* toml_dump: reads the names of files from its input, and prints a line for each: what the TOML in it holds, as Python writes it, or
   "error LINE:COLUMN: MESSAGE" *)

module T = Syntax.Toml

let rec text b (v : T.value) =
  let out = Buffer.add_string b in
  match v.d with
  | T.String s -> out "s"; String.iter (fun c -> out (Printf.sprintf "%02x" (Char.code c))) s
  | Int n -> out (Printf.sprintf "i%d" n)
  | Big t -> out ("b" ^ t)
  | Float f -> out (if Float.is_nan f then "fnan" else Printf.sprintf "f%.17g" f)
  | Bool x -> out (if x then "true" else "false")
  | Date t -> out ("d" ^ String.map (fun c -> if c = ' ' || c = 't' then 'T' else if c = 'z' then 'Z' else c) t)
  | Array l -> out "["; List.iter (fun v -> text b v; out ",") l; out "]"
  | Tables ts -> out "["; List.iter (fun t -> table b t; out ",") (List.rev ts.all); out "]"
  | Table t -> table b t

and table b t =
  Buffer.add_string b "{";
  List.iter (fun (f : T.field) -> text b { d = String f.key; loc = f.at }; Buffer.add_string b ":"; text b f.value; Buffer.add_string b ",") (T.fields t);
  Buffer.add_string b "}"

let () =
  let rec go () = match input_line stdin with
    | exception End_of_file -> ()
    | f ->
      (match T.read (In_channel.with_open_bin f In_channel.input_all) with
       | t -> let b = Buffer.create 1024 in table b t; print_endline (Buffer.contents b)
       | exception Syntax.Diag.Error (l, m) -> print_endline (Printf.sprintf "error %d:%d: %s" l.line (l.col + 1) m));
      go () in
  go ()
