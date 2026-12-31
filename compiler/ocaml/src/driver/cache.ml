(* SPDX-License-Identifier: MIT *)
(* The user's cache of what builds made: the runtime's objects, shvm, the standard modules' image. *)

module Unix = Host_unix

(* SNAKEHEAD_CACHE_DIR: where the cache is; the user's cache directory otherwise. None with
   SNAKEHEAD_NO_CACHE (set to anything but "" or "0"), and where there is no such directory and none
   can be made. *)
let root () =
  let made d = (try Toolchain.mkdir_p d with Sys_error _ | Unix.Unix_error _ -> ()); Sys.file_exists d && Sys.is_directory d in
  Option.bind (
  let disabled = match Sys.getenv_opt "SNAKEHEAD_NO_CACHE" with Some s -> s <> "" && s <> "0" | None -> false in
  if disabled then None
  else match Sys.getenv_opt "SNAKEHEAD_CACHE_DIR" with
    | Some d when d <> "" -> Some d
    | _ ->
      if Sys.win32 then Option.map (fun d -> Filename.concat d "snakehead/cache") (Sys.getenv_opt "LOCALAPPDATA")
      else match Sys.getenv_opt "XDG_CACHE_HOME" with
        | Some d -> Some (Filename.concat d "snakehead")
        | None -> Option.map (fun d -> Filename.concat d ".cache/snakehead") (Sys.getenv_opt "HOME"))
    (fun d -> if made d then Some d else None)

(* Says that an entry, a directory of it, was used now (Build.prune_cache) *)
let mark_used entry = try Toolchain.write_file_atomic (Filename.concat entry "used") "" with Sys_error _ | Unix.Unix_error _ -> ()

(* This compiler: the digest of the executable, itself kept by its size and time, as reading it takes longer than a check *)
let compiler = lazy (
  let exe = Sys.executable_name in
  let digest () = Digest.to_hex (Digest.file exe) in
  match root (), Unix.stat exe with
  | None, _ | exception Unix.Unix_error _ -> digest ()
  | Some root, st ->
    let id = Digest.to_hex (Digest.string (Printf.sprintf "%s %d %d %.9f %.9f" exe st.st_ino st.st_size st.st_mtime st.st_ctime)) in
    let file = Filename.concat (Filename.concat root "compiler") id in
    match In_channel.with_open_bin file In_channel.input_all with
    | d when String.length d = 32 -> d
    | _ | exception Sys_error _ ->
      let d = digest () in
      (try Toolchain.mkdir_p (Filename.dirname file); Toolchain.write_file_atomic file d with Sys_error _ | Unix.Unix_error _ -> ());
      d)
