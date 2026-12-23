(* SPDX-License-Identifier: MIT *)
(* The terminal a line editor reads keys from and draws on. *)

external size_ : unit -> int * int = "snk_tty_size"
external console_raw : unit -> bool = "snk_console_raw"
external console_restore : unit -> unit = "snk_console_restore"
external console_wait : int -> bool = "snk_console_wait"
external console_read : unit -> string = "snk_console_read"

(* rows and columns *)
let size () = match size_ () with
  | r, c when r > 0 && c > 0 -> (r, c)
  | _ -> (24, 80)

(* Whether an editor can run: both ends a terminal that knows more than lines *)
let usable () =
  Unix.isatty Unix.stdin && Unix.isatty Unix.stdout
  && (Sys.win32 || (match Sys.getenv_opt "TERM" with None | Some ("" | "dumb") -> false | Some _ -> true))

(* ^Z under raw: the process stopped, as the shell expects, and the terminal its own meanwhile *)
let stop : (unit -> unit) ref = ref (fun () -> ())

(* [f ()] with each key given as it is typed, not echoed, and Ctrl-C a key; None: this terminal
   cannot *)
let raw f =
  if Sys.win32 then
    if not (console_raw ()) then None else Some (Fun.protect ~finally:console_restore f)
  else
    match Unix.tcgetattr Unix.stdin with
    | exception Unix.Unix_error _ -> None
    | saved ->
      let raw = { saved with c_icanon = false; c_echo = false; c_isig = false; c_ixon = false; c_icrnl = false; c_vmin = 1; c_vtime = 0 } in
      Unix.tcsetattr Unix.stdin Unix.TCSADRAIN raw;
      stop := (fun () ->
          Unix.tcsetattr Unix.stdin Unix.TCSADRAIN saved;
          Unix.kill 0 Sys.sigtstp;   (* (the group: the device, a process of this terminal, too) *)
          Unix.tcsetattr Unix.stdin Unix.TCSADRAIN raw);
      Some (Fun.protect ~finally:(fun () -> Unix.tcsetattr Unix.stdin Unix.TCSADRAIN saved) f)

let write s =
  let rec go i = if i < String.length s then go (i + Unix.write_substring Unix.stdout s i (String.length s - i)) in
  go 0

(* What is typed next: "" at the end of the input. *)
let read =
  let buf = Bytes.create 4096 in
  fun () ->
    if Sys.win32 then console_read ()
    else match Unix.read Unix.stdin buf 0 (Bytes.length buf) with
      | n -> Bytes.sub_string buf 0 n
      | exception Unix.Unix_error (Unix.EIO, _, _) -> ""

(* Whether more comes within [seconds] *)
let more seconds =
  if Sys.win32 then console_wait (int_of_float (seconds *. 1000.))
  else match Unix.select [ Unix.stdin ] [] [] seconds with
    | r, _, _ -> r <> []
    | exception Unix.Unix_error (Unix.EINTR, _, _) -> false
