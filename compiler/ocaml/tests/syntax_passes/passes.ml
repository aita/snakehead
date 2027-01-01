(* SPDX-License-Identifier: MIT *)
(* Writes programs' syntax trees, and what the passes over the tree that run right after the parse make of
   them, for tests/syntax_passes_test.py: the port (compiler/python/print_passes.py) reads the first and must write
   the second. The form of a tree: compiler/python/syntax/ast_text.py; before it a line, `dynamic` or `static`: whether the
   program is dynamic code.

       passes LIST       LIST: lines of `SOURCE TREE OUTPUT`

   A source that does not parse gives neither file. A pass that finds an error leaves the tree as it was
   for the next. *)

open Syntax
open Ast
open Tree_text

let dynamic = ref false

(* The pass as the compiler runs it once the inference found no types for a cached function without hints (Memo.refuse_asked): the
   load before that, which leaves the decorator out to look for them, is not ported *)
let rec decorated m =
  match Decorate.module_ ~dynamic:!dynamic m with
  | _ when Memo.refuse_asked () -> decorated m
  | made -> made
  | exception Diag.Error _ when Memo.refuse_asked () -> decorated m

let passes = [
  ("cpython_warnings", (fun m -> Cpython_warnings.check m; m), false);
  ("walrus", (fun m -> Walrus.check m; m), false);
  ("suspend", Suspend.module_, true);
  ("ctxmgr", Ctxmgr.module_, true);
  ("threads", Threads.module_, true);
  ("decorate", (fun m -> Memo.reset (); decorated m), true);
  ("mangle", Mangle.module_, true);
  (* (of names that many programs have, as if our standard library had them too: the port's are the same) *)
  ("own_member", (fun m ->
      List.iter (fun n -> Hashtbl.replace Own_member.names n ()) [ "_index"; "_next"; "_state"; "x"; "name"; "n"; "items" ];
      Fun.protect ~finally:(fun () -> Hashtbl.reset Own_member.names) (fun () -> Own_member.module_ m)), true);
  ("dynamic", (fun m -> Semantic.Anys.everything ""; Semantic.Typed_loops.enabled := false; Semantic.Dynamic.(forget_given (); Hashtbl.reset hooked; Hashtbl.reset hook_facts); Semantic.Dynamic.module_ ~path:"" m), true) ]   (* (of every program, as if it said it is dynamic code; the loops written twice are a pass of their own, which the port has not) *)

(* what Ctxmgr and Decorate keep of a module for later passes *)
let facts () =
  let places what t = Hashtbl.fold (fun (_, (l : loc)) () acc -> Printf.sprintf "%s %d %d %d %d\n" what l.line l.col l.end_line l.end_col :: acc) t [] in
  let names = Hashtbl.fold (fun (_, made, line) name acc -> Printf.sprintf "source_name %s %d %s\n" made line name :: acc) Ctxmgr.source_names [] in
  let all = places "generated" Ctxmgr.generated @ places "passes_on" Ctxmgr.passes_on @ names
            @ Hashtbl.fold (fun n () acc -> Printf.sprintf "left_out %s\n" n :: acc) Decorate.left_out [] in
  String.concat "" (List.sort compare all)

(* what each function's body yields: anything, and in what dropping the generator leaves to run *)
let rec yields (body : stmt list) =
  String.concat "" (List.map (fun (s : stmt) ->
      match s.s with
      | FunctionDef f ->
        Printf.sprintf "yields %s %d %b %b\n" f.fname s.sloc.line (Ast_walk.contains_yield f.body) (Ast_walk.yield_in_cleanup f.body) ^ yields f.body
      | ClassDef c -> yields c.cbody
      | _ -> String.concat "" (List.map yields (Ast_walk.blocks s))) body)

let write path s = Out_channel.with_open_bin path (fun oc -> output_string oc s)

let () =
  Diag.file := "prog.py";   (* (the port is told the same: a method's def is named by it) *)
  let seconds = Array.make (List.length passes) 0. and programs = ref 0 in
  In_channel.with_open_bin Sys.argv.(1) In_channel.input_all |> String.split_on_char '\n'
  |> List.iter (fun job -> match String.split_on_char ' ' job with
      | [ path; parsed; out ] -> (
        let src = Parse.read_file path in
        match Parse.module_ src with
        | exception Diag.Error _ -> ()
        | m ->
          incr programs;
          dynamic := Semantic.Dynamic.is_dynamic_source src;
          write parsed ((if !dynamic then "dynamic\n" else "static\n") ^ tree m);
          let o = Buffer.create 65536 in
          let last = ref m in
          Hashtbl.reset Ctxmgr.generated;
          Hashtbl.reset Ctxmgr.passes_on;
          Hashtbl.reset Ctxmgr.source_names;
          Hashtbl.reset Decorate.left_out;
          List.iteri (fun i (name, pass, changes) ->
              let start = Unix.gettimeofday () in
              match pass !last with
              | m ->
                seconds.(i) <- seconds.(i) +. Unix.gettimeofday () -. start;
                if changes then (last := m; Printf.bprintf o "== %s %s\n" name (tree m));
                if name = "ctxmgr" || name = "decorate" then Buffer.add_string o (facts ())
              | exception Diag.Error (l, msg) ->
                (* (a := after the error has not been seen: what asks for them asks the tree) *)
                Ast_walk.any_walrus := true;
                Printf.bprintf o "== %s error %d %d %d %d %s\n" name l.line l.col l.end_line l.end_col msg) passes;
          Buffer.add_string o (yields !last.body);
          write out (Buffer.contents o))
      | _ -> ());
  Printf.printf "%d programs; %s\n" !programs
    (String.concat ", " (List.mapi (fun i (name, _, _) -> Printf.sprintf "%s %.3f s" name seconds.(i)) passes))
