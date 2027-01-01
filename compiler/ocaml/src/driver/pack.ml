(* SPDX-License-Identifier: MIT *)
(* snakehead build --pack (docs/design/build-kinds.md, section 7): the executable of a native build or a
   bundle packed as an .AppImage, for Linux: a small runtime that mounts what follows it, and a
   squashfs of the AppDir: the program, its desktop entry and icon, the libraries of snakehead.ffi.
   Or as an .app, macOS' directory of the same; what is made has not been run on a Mac. *)

module Unix = Host_unix

let write path data = Out_channel.with_open_bin path (fun oc -> output_string oc data)
let read path = In_channel.with_open_bin path In_channel.input_all

let rec remove path =
  match Unix.lstat path with
  | { st_kind = Unix.S_DIR; _ } -> Array.iter (fun f -> remove (Filename.concat path f)) (Sys.readdir path); Unix.rmdir path
  | _ -> Unix.unlink path
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> ()

let copy ?(mode : int = 0o644) src dst =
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
      Syntax.Diag.notice ("note: fetching AppImage's runtime, once: " ^ url);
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

(* The shared libraries an executable names, but for the system's own: glibc's and GCC's of an ELF
   file (DT_NEEDED in .dynamic), those under /usr/lib and /System of a Mach-O one *)
let needed s =
  let u16 = Bundle.u16 s and u32 = Bundle.u32 s and u64 = Bundle.u64 s in
  let text at = String.sub s at (String.index_from s at '\000' - at) in
  if String.length s < 64 then []
  else if String.starts_with ~prefix:"\x7fELF\x02\x01" s then begin
    let section i = u64 40 + i * u16 58 in
    let entries at =
      let strings = u64 (section (u32 (at + 40)) + 24) and from = u64 (at + 24) in
      let rec go at = match u64 at with 0 -> [] | 1 -> text (strings + u64 (at + 8)) :: go (at + 16) | _ -> go (at + 16) in
      go from in
    let system l = List.exists (fun p -> String.starts_with ~prefix:p l)
        [ "libc.so."; "libm.so."; "libdl.so."; "libpthread.so."; "librt.so."; "ld-linux"; "libgcc_s.so."; "libstdc++.so." ] in
    List.init (u16 60) section |> List.filter (fun at -> u32 (at + 4) = 6) |> List.concat_map entries
    |> List.filter (fun l -> not (system l))
  end
  else if u32 0 = 0xfeedfacf then begin
    let rec go i at =
      if i = 0 then []
      else
        let rest = go (i - 1) (at + u32 (at + 4)) in
        if u32 at = 0xc then text (at + u32 (at + 8)) :: rest else rest in
    List.filter (fun l -> not (String.starts_with ~prefix:"/usr/lib/" l || String.starts_with ~prefix:"/System/" l)) (go (u32 16) 32)
  end
  else []

(* A shared library by its file's name: x.so, x.so.1.2, x.dylib, x.tbd *)
let is_shared f =
  let f = Filename.basename f in
  List.exists (Filename.check_suffix f) [ ".so"; ".dylib"; ".tbd" ] || (* (libx.so.1.2) *)
     (let rec numbered f = match String.rindex_opt f '.' with
         | Some i when i + 1 < String.length f && Syntax.Find.run Syntax.Find.digit f (i + 1) = String.length f ->
           let rest = String.sub f 0 i in Filename.check_suffix rest ".so" || numbered rest
         | _ -> false in
      numbered f)

(* What the linker found by name in libraries in [host] and the system where [out] runs must have *)
let note_needed ~out ~libraries data =
  let beside = List.map Filename.basename libraries in
  match List.filter (fun l -> not (List.mem (Filename.basename l) beside)) (needed data) with
  | [] -> ()
  | ls -> Syntax.Diag.notice (Printf.sprintf "note: %s needs %s where it runs, which %s not in it" out (String.concat ", " ls) (if List.length ls = 1 then "is" else "are"))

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
      let data = try read f with Sys_error e -> failwith ("icon in [application]: " ^ e) in
      if not (is_png data) then failwith (Printf.sprintf "icon in [application]: %s is not a PNG file" f);
      let w, h = png_size data in
      if w <> h || not (List.mem w [ 512; 1024 ]) then
        failwith (Printf.sprintf "icon in [application]: %s is %d x %d pixels: 512 x 512 or 1024 x 1024 are taken" f w h);
      (data, w)) app.icon

(* The program's name as a file's: no separator, no space *)
let file_name s = String.map (fun c -> if c = '/' || c = '\\' || c = ' ' || Char.code c < 32 then '_' else c) s

(* What is checked before anything is built: the packing's own needs. [native]: a native build is packed. *)
let check ~pack ~native (project : Semantic.Project.t) =
  (match List.filter is_shared project.libraries with
   | l :: _ as ls when native && pack <> "file" ->
     failwith (Printf.sprintf "--pack=%s: libraries in [host] links %s, and a shared library linked so is not packed: link the \
                               static one (%s.a), or call it through snakehead.ffi, whose libraries are packed"
                 pack (String.concat ", " (List.map Filename.basename ls)) (List.hd (String.split_on_char '.' (Filename.basename l))))
   | _ -> ());
  match pack with
  | "appimage" ->
    ignore (icon_of (app_of project));
    if Sys.win32 then failwith "--pack=appimage: an .AppImage is made on Linux";
    if Toolchain.find_on_path (Option.value (Sys.getenv_opt "PATH") ~default:"") "mksquashfs" = None then
      failwith "--pack=appimage needs mksquashfs, which was not found: install the package squashfs-tools (Debian, Ubuntu: apt install squashfs-tools)"
  | "app" ->
    let app = app_of project in
    ignore (icon_of app);
    let need what v = if v = None then failwith (Printf.sprintf "--pack=app needs %s in [application] of snakehead.toml" what) in
    need "name" app.name;
    need "identifier" app.identifier;
    need "version" app.version;
    (* (CFBundleShortVersionString is numbers: a store and the installer compare them) *)
    let numbers v = let ps = String.split_on_char '.' v in
      List.length ps <= 3 && List.for_all (fun p -> p <> "" && String.for_all (fun c -> c >= '0' && c <= '9') p) ps in
    Option.iter (fun v -> if not (numbers v) then
                    failwith (Printf.sprintf "--pack=app: macOS takes a version of one to three numbers with dots between, not %S" v)) app.version;
    if app.terminal then
      failwith "--pack=app: an .app has no terminal when it is started from the Finder: ship a terminal program as the executable itself (--pack=file)"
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
  (* (where the program looks when it is in a bin/: runtime/src/place.cpp) *)
  if app.data <> [] then Build.lay_data ~project (p ("usr/share/" ^ program));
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
  Fun.protect ~finally:(fun () -> remove squashfs; remove appdir) @@ fun () ->
  (* (every time the same: the same program gives the same file. mksquashfs refuses its options of the
     times where SOURCE_DATE_EPOCH is set too) *)
  let env = Array.of_list (List.filter (fun v -> not (String.starts_with ~prefix:"SOURCE_DATE_EPOCH=" v)) (Array.to_list (Unix.environment ()))) in
  let status = Toolchain.run ~env ~quiet:true "mksquashfs"
      [ appdir; squashfs; "-root-owned"; "-noappend"; "-comp"; "zstd"; "-all-time"; "0"; "-mkfs-time"; "0"; "-no-progress" ] in
  if status <> 0 then failwith (Printf.sprintf "mksquashfs failed (exit status %d)" status);
  let version = match app.version with Some v -> "-" ^ file_name v | None -> "" in
  let out = Filename.concat dir (Printf.sprintf "%s%s-%s.AppImage" (file_name name) version sys.cpu) in
  let part = out ^ ".part" in
  write part (front ^ read squashfs);
  Unix.chmod part 0o755;
  Sys.rename part out;
  (match List.fold_left (fun acc f -> max acc (glibc_of (read f))) (glibc_of data) libraries with
   | Some v -> Syntax.Diag.notice (Printf.sprintf "note: %s needs glibc 2.%d or later where it runs: to serve older systems, build on the oldest of them" out v)
   | None -> ());
  note_needed ~out ~libraries data;
  out

(* -- .app ------------------------------------------------------------------------------------ *)

let xml_text s =
  let b = Buffer.create (String.length s) in
  String.iter (function '&' -> Buffer.add_string b "&amp;" | '<' -> Buffer.add_string b "&lt;" | '>' -> Buffer.add_string b "&gt;" | c -> Buffer.add_char b c) s;
  Buffer.contents b

type plist = Text of string | Bool of bool

let plist entries =
  String.concat "\n"
    ([ {|<?xml version="1.0" encoding="UTF-8"?>|};
       {|<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">|};
       {|<plist version="1.0">|}; "<dict>" ]
     @ List.concat_map (fun (k, v) ->
         [ Printf.sprintf "\t<key>%s</key>" k;
           (match v with Text s -> Printf.sprintf "\t<string>%s</string>" (xml_text s) | Bool b -> if b then "\t<true/>" else "\t<false/>") ]) entries
     @ [ "</dict>"; "</plist>"; "" ])

(* An .icns file of one PNG: 512 pixels, or 1024, the same size at twice the resolution *)
let icns (png, side) =
  let b = Buffer.create (String.length png + 16) in
  let word n = Buffer.add_int32_be b (Int32.of_int n) in
  Buffer.add_string b "icns";
  word (String.length png + 16);
  Buffer.add_string b (if side = 1024 then "ic10" else "ic09");
  word (String.length png + 8);
  Buffer.add_string b png;
  Buffer.contents b

(* The oldest macOS a Mach-O executable is linked for (LC_BUILD_VERSION's) *)
let minimum_macos s =
  let rec go i at =
    if i = 0 then None
    else if Bundle.u32 s at = 0x32 then
      let v = Bundle.u32 s (at + 12) in
      Some (Printf.sprintf "%d.%d" (v lsr 16) (v lsr 8 land 255))
    else go (i - 1) (at + Bundle.u32 s (at + 4)) in
  go (Bundle.u32 s 16) 32

(* DIR/NAME.app *)
let app ~notices ~(project : Semantic.Project.t) ~dir ~program ~libraries exe =
  let data = read exe in
  let sys = Bundle.system_of ~name:exe data in
  if sys.os <> "macos" then failwith (Printf.sprintf "--pack=app is for macOS, and %s is for %s" exe sys.os);
  let a = app_of project in
  let name = Option.get a.name in
  Toolchain.mkdir_p dir;
  let out = Filename.concat dir (String.map (fun c -> if c = '/' || c = ':' then '_' else c) name ^ ".app") in
  remove out;
  let p f = Filename.concat out (Filename.concat "Contents" f) in
  List.iter (fun d -> Toolchain.mkdir_p (p d)) [ "MacOS"; "Resources" ];
  let inside f = p (Filename.concat "MacOS" f) in
  write (inside program) data;
  Unix.chmod (inside program) 0o755;
  (* (beside the executable, where the program looks for them) *)
  let libraries = List.map (fun l -> let f = inside (Filename.basename l) in copy ~mode:0o755 l f; f) libraries in
  let icon = icon_of a in
  Option.iter (fun i -> write (p "Resources/icon.icns") (icns i)) icon;
  let version = Option.get a.version in
  write (p "Info.plist")
    (plist ([ ("CFBundleDevelopmentRegion", Text "en"); ("CFBundleExecutable", Text program);
              ("CFBundleIdentifier", Text (Option.get a.identifier)); ("CFBundleInfoDictionaryVersion", Text "6.0");
              ("CFBundleName", Text name); ("CFBundleDisplayName", Text name); ("CFBundlePackageType", Text "APPL");
              ("CFBundleShortVersionString", Text version); ("CFBundleVersion", Text version) ]
            @ (if icon = None then [] else [ ("CFBundleIconFile", Text "icon") ])
            @ (match minimum_macos data with Some v -> [ ("LSMinimumSystemVersion", Text v) ] | None -> [])
            @ [ ("NSHighResolutionCapable", Bool true) ]));
  write (p "PkgInfo") "APPL????";
  Build.lay_data ~project (p "Resources");
  write (p "Resources/THIRD-PARTY-NOTICES.txt") notices;
  write (Filename.concat dir "THIRD-PARTY-NOTICES.txt") notices;
  (* ad hoc, with no certificate: what an arm64 Mac needs to start it. What is inside, then the whole *)
  let codesign = "/usr/bin/codesign" in
  let sign f = Toolchain.run ~quiet:true codesign [ "--force"; "--sign"; "-"; f ] = 0 in
  if not (Sys.file_exists codesign) then
    Syntax.Diag.notice (Printf.sprintf "note: %s is not signed, and a Mac may refuse to start it: on a Mac, codesign --force --deep --sign - %s" out (Filename.quote out))
  else if not (List.for_all sign (libraries @ [ out ])) then failwith (Printf.sprintf "codesign could not sign %s" out);
  out
