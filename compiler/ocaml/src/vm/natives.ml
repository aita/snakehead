(* SPDX-License-Identifier: MIT *)
(* The register VM's natives (natives.def): their names, and the runtime's functions that are one whatever their arguments.
   A call of a native the VM has not is refused by the compiler, not when the image is loaded; tests/vm_test.py compares the
   names with those of runtime/vm/vm.cpp. *)

let names : (string, unit) Hashtbl.t = Hashtbl.create 1024
let functions : (string, string) Hashtbl.t = Hashtbl.create 256

let () =
  let words s = List.filter (( <> ) "") (String.split_on_char ' ' (String.trim s)) in
  List.iter (fun line ->
      if line <> "" && line.[0] <> '#' then
        match words line with
        | [ name ] -> Hashtbl.replace names name ()
        | name :: "=" :: (_ :: _ as fs) ->
          Hashtbl.replace names name ();
          List.iter (fun f -> Hashtbl.replace functions f name) fs
        | _ -> failwith ("natives.def: " ^ line)) (String.split_on_char '\n' Natives_text.text)

let known name = Hashtbl.mem names name || String.starts_with ~prefix:"sys:" name
let of_function f = Hashtbl.find_opt functions f
