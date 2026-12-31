(* SPDX-License-Identifier: MIT *)
(* The types that the checker gives a program's expressions, by their places, for the checks of a project's own
   (docs/design/plugins.md): noted as each is checked (Check.check_expr_), where the project has such checks and else not
   at all. A place checked again (a load that starts over, a try that was taken back) has the last answer; the copies of a
   function (Syntax.Ast.copied) have one each. *)

open Hir
module A = Syntax.Ast

let on = ref false

(* By the file as errors name it, and the place in its copy *)
let types : (string * A.loc, ty) Hashtbl.t = Hashtbl.create 256

(* What a call calls, by its full name *)
let callees : (string * A.loc, string) Hashtbl.t = Hashtbl.create 64

let reset () = Hashtbl.reset types; Hashtbl.reset callees

let python_module m = match Hashtbl.find_opt mod_pynames m with
  | Some "re._constants" -> "re"
  | Some n -> n
  | None -> if m = "" then "" else "__main__"

let under m n = match python_module m with "" -> n | m -> m ^ "." ^ n

let class_name (c : cls) =
  let c = match c.origin with Some g -> g | None -> c in
  under c.cmod c.cname

(* The name of what the checked call calls; None: a function value, or what the compiler makes of it itself *)
let rec callee_of (x : expr) = match x.e with
  | Call ((Func f | Generic (f, _)), _, _) when f.extern = None || f.fmod <> "" ->
    let name = Option.value (Syntax.Ctxmgr.source_name ?file:(Hashtbl.find_opt mod_files f.fmod) f.name f.floc_.line) ~default:f.name in
    Some (under f.fmod name)
  | Call ((Method m | GenericMethod (m, _) | Super m), _, _) -> Some (class_name m.mcls ^ "." ^ m.mname)
  | Call (Ctor (c, _), _, _) -> Some (class_name c)
  | ToFloat y | Widen y | ToUnion (_, y) | WidenUnion y | NotNone (y, _) -> callee_of y
  | _ -> None

let note (e : H1.Tree.expr) (x : expr) =
  let k = (!Syntax.Diag.file, e.loc) in
  Hashtbl.replace types k x.ty;
  match e.desc with
  | H1.Tree.Call _ ->
    (match callee_of x with Some n -> Hashtbl.replace callees k n | None -> Hashtbl.remove callees k)
  | _ -> ()
