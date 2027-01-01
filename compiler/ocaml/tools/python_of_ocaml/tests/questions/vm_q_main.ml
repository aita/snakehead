(* SPDX-License-Identifier: MIT *)
let () = set_binary_mode_out stdout true; print_string (Vm_q.answer Sys.argv.(1))
