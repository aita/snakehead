(* SPDX-License-Identifier: MIT *)
(* How much a program's check checks again (SNAKEHEAD_CHECK_STATS=1; tests/check_counts_test.py): the loads of the whole program,
   the checks of all its modules, and the statements checked, each time one is. No clock: the numbers are the same on every machine. *)

let enabled = lazy (Sys.getenv_opt "SNAKEHEAD_CHECK_STATS" <> None)

let loads = ref 0 and checks = ref 0

(* The functions and methods that Check.check_init_order followed, each time it did *)
let followed = ref 0

(* How often inference came to the bound of its runs (Infer.run): a fault of ours, each time, for which the names that it was
   looking for are Anys *)
let unsettled = ref 0
let unsettled_text () = if !unsettled = 0 then None else Some (Printf.sprintf "inference did not settle, %d times: names may be Any that need not" !unsettled)

(* (whether of the standard library, module, line, column) -> how often *)
let statements : (bool * string * int * int, int ref) Hashtbl.t = Hashtbl.create 64

let statement ~std md line col =
  let k = (std, md, line, col) in
  match Hashtbl.find_opt statements k with Some r -> incr r | None -> Hashtbl.replace statements k (ref 1)

(* The parts of the report: the program's own statements, and the standard library's *)
let report () =
  let sum std =
    Hashtbl.fold (fun (s, md, line, _) n (seen, all, most) ->
        if s <> std then (seen, all, most) else (seen + 1, all + !n, max most (!n, md, line))) statements (0, 0, (0, "", 0)) in
  let show what std =
    let seen, all, (most, md, line) = sum std in
    Printf.sprintf "%s: %d statements, %d checked%s" what seen all (if most = 0 then "" else Printf.sprintf ", most %d times (%s:%d)" most md line) in
  prerr_endline (Printf.sprintf "check: %d loads, %d checks; %s; %s; %d functions followed for the order of initialisation%s" !loads !checks (show "program" false) (show "standard library" true) !followed
                   (match unsettled_text () with Some t -> "; " ^ t | None -> ""))
