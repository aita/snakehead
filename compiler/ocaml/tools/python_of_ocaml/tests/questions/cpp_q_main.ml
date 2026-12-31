(* SPDX-License-Identifier: MIT *)
let () =
  set_binary_mode_out stdout true;
  let modules = Array.length Sys.argv > 2 && Sys.argv.(2) = "--modules" in
  print_string (Cpp_q.answer ~modules Sys.argv.(1))
