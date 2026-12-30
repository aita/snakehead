(* SPDX-License-Identifier: MIT *)
(* TRIAL (docs/design/hir-check.md): writes the HIR document of each program, or its error.

     hir_trial tree|hir LIST     lines "SOURCE OUTPUT": bodies checked from the syntax tree, or by Hir_check *)

open Semantic
module W = Hirjson.Write

let one source =
  Hir_check.reset ();
  let project = Project.load source in
  Syntax.Int_mode.set (Option.value project.int_size ~default:Syntax.Int_mode.Big);
  match Front.load_program ~project source with
  | p -> W.to_string ~source p
  | exception Syntax.Diag.Error (l, m) -> Printf.sprintf "error %d:%d-%d:%d %s\n" l.line l.col l.end_line l.end_col m

let () =
  Syntax.Diag.all_off ();
  let how, list = Sys.argv.(1), Sys.argv.(2) in
  if how = "hir" then Hir_check.install ();
  List.iter (fun job -> match String.split_on_char ' ' job with
      | [ source; out ] ->
        let text = try one source with (Failure m | Sys_error m | Invalid_argument m) -> "failure " ^ m | Stack_overflow -> "stack overflow" | e -> "exception " ^ Printexc.to_string e in
        Out_channel.with_open_bin out (fun oc -> output_string oc text)
      | _ -> ()) (String.split_on_char '\n' (In_channel.with_open_bin list In_channel.input_all));
  if how = "hir" then begin
    Printf.printf "questions %d\nnames agreed %d\nnames made %d\n" !Hir_check.questions !Hir_check.agreed !Hir_check.made;
    Hashtbl.iter (fun k n -> Printf.printf "differs %d %s\n" n k) Hir_check.differs
  end
