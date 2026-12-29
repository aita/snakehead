(* SPDX-License-Identifier: MIT *)
(* The answers of Format_parse: format.exe QUESTIONS OUTPUT ROUNDS, a question WHAT TEXT, in hex. harness/run_format.py is the same. *)
module A = Syntax.Ast
module F = Semantic.Format_parse
open Hir
let hex s = String.concat "" (List.map (fun c -> Printf.sprintf "%02x" (Char.code c)) (List.of_seq (String.to_seq s)))
let unhex h = String.init (String.length h / 2) (fun i -> Char.chr (int_of_string ("0x" ^ String.sub h (2 * i) 2)))
let opt f = function None -> "-" | Some x -> f x
let formats what text =
  let asked = Buffer.create 64 in
  let ask fmt = Printf.ksprintf (fun s -> Buffer.add_string asked (s ^ ";")) fmt in
  let parsed f = match f () with
    | ps -> Buffer.contents asked ^ " = " ^ String.concat " " ps
    | exception Syntax.Diag.Error (_, msg) -> Buffer.contents asked ^ " error " ^ msg in
  let lit s = "'" ^ hex s ^ "'" in
  match what with
  | "template" ->
    parsed (fun () ->
        F.str_format A.no_loc text ~positional:(fun k -> ask "arg %d" k; string_of_int k) ~named:(fun n -> ask "arg %s" (hex n); "x" ^ hex n) ~lit
          ~lookup:(fun x l -> let l = match l with `Attr a -> "." ^ hex a | `Key k -> "[" ^ hex k ^ "]" in ask "%s" l; x ^ l)
          ~field:(fun x conv spec ->
              let spec = match spec with `None -> "" | `Lit s -> ":" ^ lit s | `Dyn ps -> ":(" ^ String.concat " " ps ^ ")" in
              let part = Printf.sprintf "{%s!%s%s}" x (match conv with 0 -> "" | c -> String.make 1 (Char.chr c)) spec in
              ask "%s" part; part))
  | "percent" ->
    parsed (fun () ->
        F.percent A.no_loc text ~lit ~conversion:(fun c ->
            let part = Printf.sprintf "%%(%s)%s:%s:%s:%b:%b:%s:%s" (opt (fun k -> "k" ^ hex k) c.key) c.shown c.spec (opt (fun p -> "p" ^ p) c.precision)
                c.star_width c.star_precision c.flags c.width in
            ask "%s" part; part))
  | "fstring" -> opt string_of_int (F.as_fstring text) ^ " " ^ opt string_of_int (F.as_fstring ~ascii:false text)
  | _ -> String.concat " | " (List.map (fun t -> Option.value (F.spec_error t text) ~default:"fine") [ TStr; TFloat; TInt ])
let () =
  let qs = In_channel.with_open_bin Sys.argv.(1) In_channel.input_all |> String.split_on_char '\n' |> List.filter (( <> ) "") in
  let n = int_of_string Sys.argv.(3) in
  for i = 1 to n do
    let out = List.map (fun q -> match String.split_on_char ' ' q with [ w; t ] -> formats w (unhex t) | _ -> failwith q) qs in
    if i = n then Out_channel.with_open_bin Sys.argv.(2) (fun oc -> List.iter (fun l -> output_string oc (l ^ "\n")) out)
  done
