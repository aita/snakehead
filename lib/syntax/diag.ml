(* Located errors, shared by every pass. *)

exception Error of Ast.loc * string

let error loc fmt = Printf.ksprintf (fun msg -> raise (Error (loc, msg))) fmt

let format ~file (loc : Ast.loc) msg =
  Printf.sprintf "%s:%d:%d: error: %s" file loc.line (loc.col + 1) msg
