(* SPDX-License-Identifier: MIT *)
(* check_q_main FILE: what the checker says of it *)
let () = set_binary_mode_out stdout true; print_string (Check_q.answer Sys.argv.(1))
