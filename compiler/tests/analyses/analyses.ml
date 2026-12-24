(* SPDX-License-Identifier: MIT *)
(* What the whole-program analyses find on a program's HIR (its document, docs/design/hir-json.md), as text:
   selfhost/print_analyses.py writes the same with their ports, and tests/analyses_test.py compares.

     analyses LIST              lines "DOCUMENT OUTPUT": the fields that may be unset, the levels, the small functions,
                                what escapes
     analyses --instances LIST  only whether the generic functions' instances have an end *)

open Hir
module U = Semantic.Unset
module E = Semantic.Escape
module L = Semantic.Levels

let read path = In_channel.with_open_bin path In_channel.input_all
let write path s = Out_channel.with_open_bin path (fun oc -> output_string oc s)
let lines s = List.filter (fun l -> l <> "") (String.split_on_char '\n' s)
let flag b = if b then "1" else "0"
let named (c : cls) = c.cmod ^ "." ^ c.cname
let number = function None -> "-" | Some i -> string_of_int i

let unset out (p : program) =
  let line fmt = Printf.bprintf out fmt in
  let own = List.filter (fun (c : cls) -> not c.cbuiltin && c.chost = None && c.origin = None) (program_classes p) in
  List.iter (fun (c : cls) ->
      let say what xs = if xs <> [] then line "  %s: %s\n" what (String.concat " " xs) in
      line "class %s: complete %s table %s closed %s sees %s root %s cap %d size %d\n" (named c) (flag (U.complete c)) (flag (U.has_table c)) (flag (U.closed c))
        (flag (U.construction_sees_self c)) (match U.order_root c with None -> "-" | Some k -> named k) (U.order_cap c) (U.layout_size c);
      say "maybe unset" c.maybe_unset;
      say "late" (U.late_fields c);
      say "made" (U.init_order c);
      say "above" (List.map string_of_int (U.above_root_order c));
      say "vars" (U.vars_order c);
      List.iter (fun (k : cls) -> List.iter (fun (f : field) ->
          let n = f.fname in
          line "  .%s %s %s only %s default %s\n" n (number (U.layout_index c n)) (number (U.order_index c n)) (flag (U.class_attribute_only c n))
            (flag (class_default_of c n <> None))) k.fields) (U.chain c)) own;
  let sorted what xs = List.iter (fun s -> line "%s %s\n" what s) (List.sort_uniq compare xs) in
  let field ((c : cls), n) = named c ^ "." ^ n in
  sorted "defaultable" (List.map field !defaultable);
  sorted "checked" (List.map field !proto_checked);
  sorted "exposed" (List.map field !bits_exposed)

let level = function Pure -> "pure" | Ordered -> "ordered" | Heap -> "heap"

let analyses (p : program) =
  let out = Buffer.create 4096 in
  let line fmt = Printf.bprintf out fmt in
  unset out p;
  List.iter (fun (k, l) -> line "level %s %s\n" k (level l))
    (List.sort compare (Hashtbl.fold (fun k l acc -> (k, l) :: acc) L.func_levels []));
  let size key n = line "small %s %s\n" key (number n) in
  List.iter (fun f -> size (func_key f) (Semantic.Small.func_size f)) (program_funcs p);
  List.iter (fun m -> size (meth_key m) (Semantic.Small.meth_size m)) (program_meths p);
  List.iter (fun (k, a) -> line "keeps %s %s\n" k (String.concat "" (List.map flag (Array.to_list a))))
    (List.sort compare (Hashtbl.fold (fun k a acc -> (k, a) :: acc) E.summaries []));
  List.iter (fun (m, (l : loc), c, where) -> line "object %s %d:%d %s %s\n" m l.line l.col c where) (List.rev !E.reports);
  List.iter (fun s -> line "frame %d\n" s) (List.sort compare (Hashtbl.fold (fun s () acc -> s :: acc) E.frame_sites []));
  Buffer.contents out

let instances (p : program) =
  match Semantic.Instances.check p with
  | () -> "an end\n"
  | exception Syntax.Diag.Error (l, msg) -> Printf.sprintf "%s:%d:%d %s\n" (Filename.basename !Syntax.Diag.file) l.line l.col msg

let () =
  let each f list = List.iter (fun job -> match String.split_on_char ' ' job with
      | [ json; out ] -> write out (f (snd (Hirjson.Read.of_string (read json))))
      | _ -> failwith job) (lines (read list)) in
  match List.tl (Array.to_list Sys.argv) with
  | [ "--instances"; list ] -> each instances list
  | [ list ] -> each (fun p -> Hirjson.Read.analyse p; analyses p) list
  | _ -> prerr_endline "usage: analyses [--instances] LIST"; exit 2
