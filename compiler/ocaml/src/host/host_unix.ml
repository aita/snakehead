(* SPDX-License-Identifier: MIT *)
(* All that the compiler asks of the system beside files read and written whole: processes, signals, descriptors, locks, the
   terminal. The modules that use it name it Unix (`module Unix = Host_unix`), and its functions are named as OCaml's Unix
   names them where they are the same.

   python_of_ocaml does not translate this module: runtime/host_unix.py stands in its place, with the same types and
   functions. So every type is written out here, no function takes an optional argument, and what is added here is added there. *)

type error =
  | EACCES | EAGAIN | EEXIST | EINTR | EINVAL | EIO | ENOENT | ENOLCK | ENOSYS | EOPNOTSUPP | EWOULDBLOCK | Other of string  (** its message *)

exception Unix_error of error * string * string

type file_descr = Unix.file_descr
type process_status = WEXITED of int | WSIGNALED of int | WSTOPPED of int
type file_kind = S_REG | S_DIR | S_CHR | S_BLK | S_LNK | S_FIFO | S_SOCK
type stats = { st_dev : int; st_ino : int; st_kind : file_kind; st_size : int; st_mtime : float; st_ctime : float }
type open_flag = O_RDWR | O_WRONLY | O_CREAT | O_TRUNC | O_APPEND | O_CLOEXEC
type lock_command = F_LOCK | F_TLOCK
type access_permission = W_OK | X_OK
type signal_behavior = Signal_default | Signal_ignore | Signal_handle of (int -> unit)

let error_of : Unix.error -> error = function
  | Unix.EACCES -> EACCES | Unix.EAGAIN -> EAGAIN | Unix.EEXIST -> EEXIST | Unix.EINTR -> EINTR | Unix.EINVAL -> EINVAL | Unix.EIO -> EIO
  | Unix.ENOENT -> ENOENT | Unix.ENOLCK -> ENOLCK | Unix.ENOSYS -> ENOSYS | Unix.EOPNOTSUPP -> EOPNOTSUPP | Unix.EWOULDBLOCK -> EWOULDBLOCK
  | e -> Other (Unix.error_message e)

let error_message = function
  | EACCES -> Unix.error_message Unix.EACCES | EAGAIN -> Unix.error_message Unix.EAGAIN | EEXIST -> Unix.error_message Unix.EEXIST
  | EINTR -> Unix.error_message Unix.EINTR | EINVAL -> Unix.error_message Unix.EINVAL | EIO -> Unix.error_message Unix.EIO
  | ENOENT -> Unix.error_message Unix.ENOENT | ENOLCK -> Unix.error_message Unix.ENOLCK | ENOSYS -> Unix.error_message Unix.ENOSYS
  | EOPNOTSUPP -> Unix.error_message Unix.EOPNOTSUPP | EWOULDBLOCK -> Unix.error_message Unix.EWOULDBLOCK
  | Other text -> text

(* Whether this executable has the register VM in it, started by the first argument --as-vm: the compiler that is translated and compiled by itself
   alone (tools/self_host.py) *)
let vm_inside () = false

let asked f = try f () with Unix.Unix_error (e, what, of_) -> raise (Unix_error (error_of e, what, of_))

(* -- files -- *)

(* (each a value of this module's own, not another name of Unix': python_of_ocaml follows those) *)
let own = Fun.id
let stdin : file_descr = own Unix.stdin
let stdout : file_descr = own Unix.stdout
let stderr : file_descr = own Unix.stderr

let stats_of (s : Unix.stats) =
  let st_kind = match s.st_kind with
    | Unix.S_REG -> S_REG | Unix.S_DIR -> S_DIR | Unix.S_CHR -> S_CHR | Unix.S_BLK -> S_BLK | Unix.S_LNK -> S_LNK | Unix.S_FIFO -> S_FIFO | Unix.S_SOCK -> S_SOCK in
  { st_dev = s.st_dev; st_ino = s.st_ino; st_kind; st_size = s.st_size; st_mtime = s.st_mtime; st_ctime = s.st_ctime }

let stat path = asked (fun () -> stats_of (Unix.stat path))
let lstat path = asked (fun () -> stats_of (Unix.lstat path))
let fstat (fd : file_descr) = asked (fun () -> stats_of (Unix.fstat fd))
let realpath path = asked (fun () -> Unix.realpath path)
let mkdir path mode = asked (fun () -> Unix.mkdir path mode)
let rmdir path = asked (fun () -> Unix.rmdir path)
let unlink path = asked (fun () -> Unix.unlink path)
let symlink target path = asked (fun () -> Unix.symlink target path)
let chmod path mode = asked (fun () -> Unix.chmod path mode)
let access path (how : access_permission list) = asked (fun () -> Unix.access path (List.map (function W_OK -> Unix.W_OK | X_OK -> Unix.X_OK) how))

let openfile path (flags : open_flag list) mode : file_descr = asked (fun () ->
    Unix.openfile path (List.map (function
        | O_RDWR -> Unix.O_RDWR | O_WRONLY -> Unix.O_WRONLY | O_CREAT -> Unix.O_CREAT | O_TRUNC -> Unix.O_TRUNC | O_APPEND -> Unix.O_APPEND
        | O_CLOEXEC -> Unix.O_CLOEXEC) flags) mode)
let close (fd : file_descr) = asked (fun () -> Unix.close fd)
let read (fd : file_descr) b at n = asked (fun () -> Unix.read fd b at n)
let write_substring (fd : file_descr) s at n = asked (fun () -> Unix.write_substring fd s at n)
(* another descriptor of the same file, which no process started later has *)
let dup (fd : file_descr) : file_descr = asked (fun () -> Unix.dup ~cloexec:true fd)
let dup2 (fd : file_descr) (as_ : file_descr) = asked (fun () -> Unix.dup2 fd as_)
let fsync (fd : file_descr) = asked (fun () -> Unix.fsync fd)
let lockf (fd : file_descr) (how : lock_command) size = asked (fun () -> Unix.lockf fd (match how with F_LOCK -> Unix.F_LOCK | F_TLOCK -> Unix.F_TLOCK) size)
(* a pipe whose ends no process started later has *)
let pipe () : file_descr * file_descr = asked (fun () -> Unix.pipe ~cloexec:true ())
let set_nonblock (fd : file_descr) = asked (fun () -> Unix.set_nonblock fd)
(* whether [fd] has something to read within [seconds] *)
let readable (fd : file_descr) seconds = asked (fun () -> let r, _, _ = Unix.select [ fd ] [] [] seconds in r <> [])

(* -- processes -- *)

let getpid () = Unix.getpid ()
let gettimeofday () = Unix.gettimeofday ()
let environment () = Unix.environment ()
let putenv name value = asked (fun () -> Unix.putenv name value)

let status_of = function Unix.WEXITED c -> WEXITED c | Unix.WSIGNALED s -> WSIGNALED s | Unix.WSTOPPED s -> WSTOPPED s

(* [args]: with the program's name first *)
let create_process_env prog (args : string array) (env : string array) (input : file_descr) (output : file_descr) (errors : file_descr) =
  asked (fun () -> Unix.create_process_env prog args env input output errors)
let create_process prog args (input : file_descr) (output : file_descr) (errors : file_descr) = create_process_env prog args (environment ()) input output errors
type wait_flag = WNOHANG
let waitpid (flags : wait_flag list) pid = asked (fun () ->
    let ended, status = Unix.waitpid (List.map (fun WNOHANG -> Unix.WNOHANG) flags) pid in (ended, status_of status))
(* the first child to end *)
let wait () = asked (fun () -> let ended, status = Unix.wait () in (ended, status_of status))
(* the end of [pid] written to [fd] when it comes, 32 bytes at once: the process, the exit status (255 where a signal ended it) and the
   time in microseconds, spaces after them. A thread waits, which touches nothing else of the program's *)
let tell_end pid (fd : file_descr) =
  ignore (Thread.create (fun () ->
      let rec wait () = try snd (Unix.waitpid [] pid) with Unix.Unix_error (Unix.EINTR, _, _) -> wait () in
      let code = match wait () with Unix.WEXITED c -> c | Unix.WSIGNALED _ | Unix.WSTOPPED _ -> 255 in
      let line = Printf.sprintf "%-32s" (Printf.sprintf "%d %d %.0f" pid code (Unix.gettimeofday () *. 1e6)) in
      let rec write () = try ignore (Unix.write_substring fd line 0 32) with
        | Unix.Unix_error (Unix.EINTR, _, _) -> write ()
        | Unix.Unix_error ((Unix.EAGAIN | Unix.EWOULDBLOCK), _, _) -> Thread.delay 0.001; write () in
      write ()) ())
(* a command of the shell's, with the ends of the pipes to it: what it writes, and what it reads *)
let open_shell command : int * file_descr * file_descr = asked (fun () ->
    (* (Windows: cmd.exe takes the rest of its command line as it is, where create_process would quote it once more) *)
    if Sys.win32 then
      let from, into = Unix.open_process command in
      (Unix.process_pid (from, into), Unix.descr_of_in_channel from, Unix.descr_of_out_channel into)
    else
    let out_r, out_w = Unix.pipe ~cloexec:true () in
    let in_r, in_w = Unix.pipe ~cloexec:true () in
    let pid = Unix.create_process "/bin/sh" [| "/bin/sh"; "-c"; command |] in_r out_w Unix.stderr in
    Unix.close in_r; Unix.close out_w;
    (pid, out_r, in_w))
(* 30 bits that no other process has *)
let random = lazy (Random.State.make_self_init ())
let random_bits () = Random.State.bits (Lazy.force random)
let processors () = Domain.recommended_domain_count ()

(* -- signals, by the numbers that `kill` and `signal` take -- *)

let sigint = own Sys.sigint
let sigterm = own Sys.sigterm
let sighup = own Sys.sighup
let sigkill = own Sys.sigkill
let sigtstp = own Sys.sigtstp
let kill pid s = asked (fun () -> Unix.kill pid s)

let of_sys = function Sys.Signal_default -> Signal_default | Sys.Signal_ignore -> Signal_ignore | Sys.Signal_handle f -> Signal_handle f
let to_sys = function Signal_default -> Sys.Signal_default | Signal_ignore -> Sys.Signal_ignore | Signal_handle f -> Sys.Signal_handle f
(* Sys_error or Invalid_argument: this system has it not *)
let signal s f = of_sys (Sys.signal s (to_sys f))
let set_signal s f = Sys.set_signal s (to_sys f)

(* -- the terminal (tty_stubs.c) -- *)

external size_ : unit -> int * int = "snk_tty_size"
external console_raw_ : unit -> bool = "snk_console_raw"
external console_restore_ : unit -> unit = "snk_console_restore"
external console_wait_ : int -> bool = "snk_console_wait"
external console_read_ : unit -> string = "snk_console_read"
external console_signals_ : bool -> unit = "snk_console_signals"
external console_utf8_ : bool -> unit = "snk_console_utf8"
external sigwinch_ : unit -> int = "snk_sigwinch"

let console_raw () = console_raw_ ()
let console_restore () = console_restore_ ()
let console_wait ms = console_wait_ ms
let console_read () = console_read_ ()
let console_signals on = console_signals_ on
let console_utf8 on = console_utf8_ on
let terminal_size () = size_ ()
let sigwinch () = sigwinch_ ()
let isatty (fd : file_descr) = Unix.isatty fd

let saved : Unix.terminal_io option ref = ref None
(* the terminal of stdin kept as it is, to be made raw and put back; false: it is none *)
let keep_terminal () = match Unix.tcgetattr Unix.stdin with
  | exception Unix.Unix_error _ -> false
  | t -> saved := Some t; true
let set t = try Unix.tcsetattr Unix.stdin Unix.TCSADRAIN t with Unix.Unix_error _ -> ()
let restore_terminal () = Option.iter set !saved
(* a key at a time, not echoed; [signals]: Ctrl-C and Ctrl-Z are signals, not keys *)
let raw_terminal signals =
  Option.iter (fun (t : Unix.terminal_io) ->
      set { t with c_icanon = false; c_echo = false; c_isig = signals; c_ixon = false; c_icrnl = false; c_vmin = 1; c_vtime = 0 }) !saved
