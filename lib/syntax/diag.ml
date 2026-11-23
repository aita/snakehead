(* Located errors, shared by every pass. *)

exception Error of Ast.loc * string

let error loc fmt = Printf.ksprintf (fun msg -> raise (Error (loc, msg))) fmt

(* The file errors are in, when the program has several (set as each module is checked,
   analysed and lowered); empty: the file the command was given. *)
let file = ref ""

(* How every user error prints: "WHERE: error: MESSAGE", WHERE the file, line and column
   (file:line:col), the file alone for an error of the whole file (a no_loc one), or "snakehead"
   for one of no file (a missing toolchain, a bad option). *)
let format ~file (loc : Ast.loc) msg =
  if loc = Ast.no_loc then Printf.sprintf "%s: error: %s" file msg else
  Printf.sprintf "%s:%d:%d: error: %s" file loc.line (loc.col + 1) msg
