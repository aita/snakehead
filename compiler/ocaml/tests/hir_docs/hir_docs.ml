(* SPDX-License-Identifier: MIT *)
(* Writes the HIR document of each program, or its error, with the warnings.

     hir_docs LIST     lines "SOURCE OUTPUT"

   It names nothing of the checker's insides, so that it builds in another version's tree too (tests/hir_same_test.py). *)

open Semantic
module W = Hirjson.Write

let place (l : Syntax.Ast.loc) = Printf.sprintf "%d:%d-%d:%d" l.line l.col l.end_line l.end_col

let one source =
  let project = Project.load source in
  Syntax.Int_mode.set (Option.value project.int_size ~default:Syntax.Int_mode.Big);
  match Front.load_program ~project source with
  | p -> W.to_string ~source p
  | exception Syntax.Diag.Error (l, m) -> Printf.sprintf "error %s %s\n" (place l) m

let () =
  (* every kind of warning *)
  let given = ref [] in
  Syntax.Diag.warning_view := (fun w -> given := w :: !given; None);
  Syntax.Diag.command.modes <- List.map (fun (k : Syntax.Diag.kind) -> (k.tag, Syntax.Diag.Warn)) Syntax.Diag.kinds;
  List.iter (fun job -> match String.split_on_char ' ' job with
      | [ source; out ] ->
        given := [];
        let text = try one source with (Failure m | Sys_error m | Invalid_argument m) -> "failure " ^ m | Stack_overflow -> "stack overflow" | e -> "exception " ^ Printexc.to_string e in
        Out_channel.with_open_bin out (fun oc -> output_string oc text);
        Out_channel.with_open_bin (out ^ ".warnings") (fun oc -> output_string oc (String.concat "\n" (List.map (Syntax.Diag.format_warning ~severity:"warning") (List.rev !given))))
      | _ -> ()) (String.split_on_char '\n' (In_channel.with_open_bin Sys.argv.(1) In_channel.input_all))
