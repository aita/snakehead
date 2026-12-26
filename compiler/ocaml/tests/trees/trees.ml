(* SPDX-License-Identifier: MIT *)
(* Writes programs' syntax trees, or the error of one that does not parse, for tests/parser_port_test.py: the port
   (compiler/python/print_trees.py) must write the same. The form of a tree: compiler/python/syntax/ast_text.py.

       trees LIST       LIST: lines of `SOURCE OUTPUT` *)

open Syntax

let () =
  let files = ref 0 and seconds = ref 0. in
  In_channel.with_open_bin Sys.argv.(1) In_channel.input_all |> String.split_on_char '\n'
  |> List.iter (fun job -> match String.split_on_char ' ' job with
      | [ path; out ] ->
        let src = Parse.read_file path in
        let start = Unix.gettimeofday () in
        let text = match Parse.module_ src with
          | m -> seconds := !seconds +. Unix.gettimeofday () -. start; Tree_text.tree m
          | exception Diag.Error (l, why) -> Printf.sprintf "error %d %d %d %d %s" l.line l.col l.end_line l.end_col why in
        Out_channel.with_open_bin out (fun oc -> output_string oc text; output_char oc '\n');
        incr files
      | _ -> ());
  Printf.printf "%d files in %.3f s\n" !files !seconds
