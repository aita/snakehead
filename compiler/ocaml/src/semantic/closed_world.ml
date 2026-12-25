(* SPDX-License-Identifier: MIT *)
(* Checks whose answer depends on the classes below a class: what `a += 1`, `if a:`, print(a) or
   a == b does with an A depends on the methods and fields a subclass defines, and a subclass may
   be declared after the use is checked, in a module that imports this one. Such a check runs
   where the use is, for the classes known there, and again once every module is checked
   (Front, after Check.recheck_attributes), with the error at the use. A check may also mark what
   the generated C++ needs of the subclasses (Hir.cls.printed, compared). Lifetime: one run of
   the checker over the program. *)

let checks : (string * string * (unit -> unit)) list ref = ref []
let keys : (string, unit) Hashtbl.t = Hashtbl.create 16
let running = ref false

let reset () = checks := []; Hashtbl.reset keys

(* [f] now and at the end; at the end once for each [key]: the use, the module it is in and
   what it is of. *)
let check key f =
  f ();
  let key = !Hir.cur_mod ^ ":" ^ key in
  if not (!running || Hashtbl.mem keys key) then begin
    Hashtbl.replace keys key ();
    checks := (!Syntax.Diag.file, !Hir.cur_mod, f) :: !checks
  end

let run ~enter_mod =
  let all = List.rev !checks in
  running := true;
  Fun.protect ~finally:(fun () -> running := false) (fun () ->
      List.iter (fun (file, m, f) -> enter_mod m; Syntax.Diag.file := file; f ()) all)
