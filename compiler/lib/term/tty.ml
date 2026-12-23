(* SPDX-License-Identifier: MIT *)
(* The terminal a line editor reads keys from and draws on. *)

external size_ : unit -> int * int = "snk_tty_size"
external console_raw : unit -> bool = "snk_console_raw"
external console_restore : unit -> unit = "snk_console_restore"
external console_wait : int -> bool = "snk_console_wait"
external console_read : unit -> string = "snk_console_read"
external console_signals : bool -> unit = "snk_console_signals"
external console_utf8 : bool -> unit = "snk_console_utf8"
external sigwinch : unit -> int = "snk_sigwinch"

(* rows and columns *)
let size () = match size_ () with
  | r, c when r > 0 && c > 0 -> (r, c)
  | _ -> (24, 80)

(* Whether an editor can run: both ends a terminal that knows more than lines *)
let usable () =
  Unix.isatty Unix.stdin && Unix.isatty Unix.stdout
  && (Sys.win32 || (match Sys.getenv_opt "TERM" with None | Some ("" | "dumb") -> false | Some _ -> true))

(* What gives the terminal back what it was, while an editor has it: also where the program ends in
   the middle of a key (at_exit, below) *)
let restore : (unit -> unit) ref = ref (fun () -> ())

(* ^Z under raw: the process stopped, as the shell expects, and the terminal its own meanwhile *)
let stop : (unit -> unit) ref = ref (fun () -> ())

(* [f ()] under raw with Ctrl-C a signal: what it waits for can be interrupted *)
let signals : ((unit -> unit) -> unit) ref = ref (fun f -> f ())

(* a signal (the window's new size) may end a write: it goes on where it was *)
let write s =
  let rec go i =
    if i < String.length s then
      match Unix.write_substring Unix.stdout s i (String.length s - i) with
      | n -> go (i + n)
      | exception Unix.Unix_error (Unix.EINTR, _, _) -> go i in
  go 0

let paste_on = "\x1b[?2004h" and paste_off = "\x1b[?2004l"

(* [f ()] with each key given as it is typed, not echoed, Ctrl-C a key and a paste marked as one;
   None: this terminal cannot *)
let raw f =
  let during ~leave ~signals:s ~stop:st =
    let left = ref false in
    let back () = if not !left then begin left := true; (try write paste_off with Unix.Unix_error _ -> ()); leave () end in
    restore := back;
    signals := (fun g -> s true; Fun.protect ~finally:(fun () -> s false) g);
    stop := st;
    write paste_on;
    Some (Fun.protect ~finally:(fun () -> back (); restore := ignore; signals := (fun g -> g ())) f) in
  if Sys.win32 then
    if not (console_raw ()) then None else during ~leave:console_restore ~signals:console_signals ~stop:ignore
  else
    match Unix.tcgetattr Unix.stdin with
    | exception Unix.Unix_error _ -> None
    | saved ->
      let set t = try Unix.tcsetattr Unix.stdin Unix.TCSADRAIN t with Unix.Unix_error _ -> () in
      let raw = { saved with c_icanon = false; c_echo = false; c_isig = false; c_ixon = false; c_icrnl = false; c_vmin = 1; c_vtime = 0 } in
      set raw;
      during ~leave:(fun () -> set saved) ~signals:(fun on -> set { raw with c_isig = on })
        ~stop:(fun () ->
            write paste_off;
            set saved;
            Unix.kill 0 Sys.sigtstp;   (* (the group: the device, a process of this terminal, too) *)
            set raw;
            write paste_on)

(* A session begins: the console's output in UTF-8, and the terminal left as it was however the
   program ends, by TERM or HUP too *)
let session () =
  console_utf8 true;
  at_exit (fun () -> !restore (); console_utf8 false);
  if not Sys.win32 then
    List.iter (fun (s, code) -> Sys.set_signal s (Sys.Signal_handle (fun _ -> exit code))) [ (Sys.sigterm, 143); (Sys.sighup, 129) ]

(* [f] called as the window gets a new size *)
let on_resize f = match sigwinch () with
  | 0 -> ()
  | s -> (try Sys.set_signal s (Sys.Signal_handle (fun _ -> f ())) with Invalid_argument _ | Sys_error _ -> ())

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
