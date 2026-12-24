(* SPDX-License-Identifier: MIT *)
(* snakehead build --pack (docs/design/build-kinds.md, section 7): the executable of a native build or a
   bundle packed as an .AppImage, for Linux: a small runtime that mounts what follows it, and a
   squashfs of the AppDir: the program, its desktop entry and icon, the libraries of snakehead.ffi. *)

let write path data = Out_channel.with_open_bin path (fun oc -> output_string oc data)
let read path = In_channel.with_open_bin path In_channel.input_all

let rec remove path =
  match Unix.lstat path with
  | { st_kind = Unix.S_DIR; _ } -> Array.iter (fun f -> remove (Filename.concat path f)) (Sys.readdir path); Unix.rmdir path
  | _ -> Unix.unlink path
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> ()

let copy ?(mode = 0o644) src dst =
  write dst (read src);
  Unix.chmod dst mode

(* -- the runtime at the front ----------------------------------------------------------- *)

(* type2-runtime's release and the digest of its file for each processor. Another release is a
   change here and in runtime/pack/APPIMAGE-NOTICES.txt, which says what is in it. *)
let runtime_release = "20251108"
let runtimes = [
  ("x86_64", "2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d");
  ("aarch64", "00cbdfcf917cc6c0ff6d3347d59e0ca1f7f45a6df1a428a0d6d8a78664d87444") ]

(* The runtime for [cpu]: SNAKEHEAD_APPIMAGE_RUNTIME's file (for a machine without a network), or fetched
   once into the user's cache ([scratch] without one); its digest is checked at each use. *)
let runtime ~cpu ~scratch =
  let want = match List.assoc_opt cpu runtimes with
    | Some d -> d
    | None -> failwith (Printf.sprintf "--pack=appimage: AppImage's runtime is for x86_64 and aarch64, not %s" cpu) in
  let name = "runtime-" ^ cpu in
  let url = Printf.sprintf "https://github.com/AppImage/type2-runtime/releases/download/%s/%s" runtime_release name in
  let checked file =
    let data = read file in
    if Sha256.hex data = want then Some data else None in
  match Sys.getenv_opt "SNAKEHEAD_APPIMAGE_RUNTIME" with
  | Some f ->
    (match checked f with
     | Some data -> data
     | None -> failwith (Printf.sprintf "%s (SNAKEHEAD_APPIMAGE_RUNTIME) is not AppImage's %s of the release %s: get %s" f name runtime_release url)
     | exception Sys_error e -> failwith ("SNAKEHEAD_APPIMAGE_RUNTIME: " ^ e))
  | None ->
    let dir = match Build.cache_root () with
      | Some c -> Filename.concat (Filename.concat c "appimage") runtime_release
      | None -> scratch in
    let file = Filename.concat dir name in
    match if Sys.file_exists file then checked file else None with
    | Some data -> data
    | None ->
      Toolchain.mkdir_p dir;
      let missing why = failwith (Printf.sprintf "AppImage's runtime could not be fetched (%s): put %s where SNAKEHEAD_APPIMAGE_RUNTIME names it" why url) in
      let part = Printf.sprintf "%s.%d" file (Unix.getpid ()) in
      prerr_endline ("note: fetching AppImage's runtime, once: " ^ url);
      (match Toolchain.run "curl" [ "--fail"; "--silent"; "--show-error"; "--location"; "--output"; part; url ] with
       | 0 -> ()
       | n -> remove part; missing (Printf.sprintf "curl: exit status %d" n)
       | exception Unix.Unix_error (e, _, _) -> missing ("curl: " ^ Unix.error_message e));
      match checked part with
      | Some data -> Sys.rename part file; data
      | None -> remove part; missing "what came is not that file: its SHA-256 is another"

(* -- what the executable demands ------------------------------------------------------------ *)

(* The newest glibc whose functions an ELF file uses (the versions' names, in .dynstr), if any *)
let glibc_of s =
  let u16 = Bundle.u16 s and u32 = Bundle.u32 s and u64 = Bundle.u64 s in
  if String.length s < 64 || not (String.starts_with ~prefix:"\x7fELF\x02\x01" s) then None
  else begin
    let sections = List.init (u16 60) (fun i -> u64 40 + i * u16 58) in
    (* (the string tables that are loaded: .dynstr, type SHT_STRTAB with SHF_ALLOC) *)
    let tables = List.filter (fun at -> u32 (at + 4) = 3 && u64 (at + 8) land 2 <> 0) sections in
    let version name =
      match String.split_on_char '.' name with
      | [ "GLIBC_2"; minor ] -> int_of_string_opt minor
      | [ "GLIBC_2"; minor; _ ] -> int_of_string_opt minor
      | _ -> None in
    List.concat_map (fun at -> String.split_on_char '\000' (String.sub s (u64 (at + 24)) (u64 (at + 32)))) tables
    |> List.filter_map version
    |> List.fold_left (fun acc v -> max acc (Some v)) None
  end

(* -- .AppImage --------------------------------------------------------------------------- *)

let app_of (project : Semantic.Project.t) = Option.value project.application ~default:Semantic.Project.no_application

(* A value of a desktop entry (a string: the backslash and what ends a line) *)
let desktop_string s =
  let b = Buffer.create (String.length s) in
  String.iter (function '\\' -> Buffer.add_string b "\\\\" | '\n' -> Buffer.add_string b "\\n" | '\r' -> Buffer.add_string b "\\r" | c -> Buffer.add_char b c) s;
  Buffer.contents b

let is_png s = String.starts_with ~prefix:"\x89PNG\r\n\x1a\n" s && String.length s > 24
let png_size s = (Int32.to_int (String.get_int32_be s 16), Int32.to_int (String.get_int32_be s 20))

let icon_of (app : Semantic.Project.application) =
  Option.map (fun f ->
      let data = try read f with Sys_error e -> failwith ("application(icon=...): " ^ e) in
      if not (is_png data) then failwith (Printf.sprintf "application(icon=...): %s is not a PNG file" f);
      let w, h = png_size data in
      if w <> h || not (List.mem w [ 512; 1024 ]) then
        failwith (Printf.sprintf "application(icon=...): %s is %d x %d pixels: 512 x 512 or 1024 x 1024 are taken" f w h);
      (data, w)) app.icon

(* The program's name as a file's: no separator, no space *)
let file_name s = String.map (fun c -> if c = '/' || c = '\\' || c = ' ' || Char.code c < 32 then '_' else c) s

(* What is checked before anything is built: the packing's own needs *)
let check ~pack (project : Semantic.Project.t) =
  match pack with
  | "appimage" ->
    ignore (icon_of (app_of project));
    if Sys.win32 then failwith "--pack=appimage: an .AppImage is made on Linux";
    if Toolchain.find_on_path (Option.value (Sys.getenv_opt "PATH") ~default:"") "mksquashfs" = None then
      failwith "--pack=appimage needs mksquashfs, which was not found: install the package squashfs-tools (Debian, Ubuntu: apt install squashfs-tools)"
  | _ -> ()

let appimage ~runtime_dir ~notices ~(project : Semantic.Project.t) ~dir ~program ~libraries exe =
  let data = read exe in
  let sys = Bundle.system_of ~name:exe data in
  if sys.os <> "linux" then failwith (Printf.sprintf "--pack=appimage is for Linux, and %s is for %s" exe sys.os);
  let app = app_of project in
  let name = Option.value app.name ~default:program in
  Toolchain.mkdir_p dir;
  let front = runtime ~cpu:sys.cpu ~scratch:dir in
  let appdir = Filename.concat dir (program ^ ".AppDir") in
  remove appdir;
  let p f = Filename.concat appdir f in
  List.iter (fun d -> Toolchain.mkdir_p (p d)) [ "usr/bin"; "usr/share/doc/" ^ program ];
  let bin f = p (Filename.concat "usr/bin" f) in
  write (bin program) data;
  Unix.chmod (bin program) 0o755;
  (* (a native build's: the Python lines of its reports) *)
  let map = Filename.remove_extension exe ^ ".snkmap" in
  if Filename.check_suffix exe ".exe" && Sys.file_exists map then copy map (bin (program ^ ".snkmap"));
  List.iter (fun l -> copy ~mode:0o755 l (bin (Filename.basename l))) libraries;
  Unix.symlink ("usr/bin/" ^ program) (p "AppRun");
  let id = match app.identifier with Some i -> i | None -> file_name program in
  let icon = icon_of app in
  Option.iter (fun (png, w) ->
      write (p (id ^ ".png")) png;
      Unix.symlink (id ^ ".png") (p ".DirIcon");
      let d = Printf.sprintf "usr/share/icons/hicolor/%dx%d/apps" w w in
      Toolchain.mkdir_p (p d);
      write (p (d ^ "/" ^ id ^ ".png")) png) icon;
  write (p (id ^ ".desktop"))
    (String.concat "\n"
       ([ "[Desktop Entry]"; "Type=Application"; "Name=" ^ desktop_string name; "Exec=" ^ program ]
        @ (if icon = None then [] else [ "Icon=" ^ id ])
        @ [ "Terminal=" ^ string_of_bool app.terminal ]
        @ (match app.version with Some v -> [ "X-AppImage-Version=" ^ desktop_string v ] | None -> [])) ^ "\n");
  let notices = notices ^ "\n" ^ read (Filename.concat runtime_dir "pack/APPIMAGE-NOTICES.txt") in
  write (p ("usr/share/doc/" ^ program ^ "/THIRD-PARTY-NOTICES.txt")) notices;
  write (Filename.concat dir "THIRD-PARTY-NOTICES.txt") notices;
  let squashfs = Filename.concat dir (program ^ ".squashfs") in
  remove squashfs;
  (* (every time the same: the same program gives the same file) *)
  let status = Toolchain.run ~quiet:true "mksquashfs"
      [ appdir; squashfs; "-root-owned"; "-noappend"; "-comp"; "zstd"; "-all-time"; "0"; "-mkfs-time"; "0"; "-no-progress" ] in
  if status <> 0 then failwith (Printf.sprintf "mksquashfs failed (exit status %d)" status);
  let version = match app.version with Some v -> "-" ^ file_name v | None -> "" in
  let out = Filename.concat dir (Printf.sprintf "%s%s-%s.AppImage" (file_name name) version sys.cpu) in
  let part = out ^ ".part" in
  write part (front ^ read squashfs);
  Unix.chmod part 0o755;
  Sys.rename part out;
  remove squashfs;
  remove appdir;
  (match List.fold_left (fun acc f -> max acc (glibc_of (read f))) (glibc_of data) libraries with
   | Some v -> prerr_endline (Printf.sprintf "note: %s needs glibc 2.%d or later where it runs: to serve older systems, build on the oldest of them" out v)
   | None -> ());
  out
