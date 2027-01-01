(* SPDX-License-Identifier: MIT *)
(* The forms a program is built in (docs/design/build-kinds.md): an executable compiled from the C++; an image for the
   register VM (--vm); one file of the VM and the image (--vm --standalone); WebAssembly compiled from the C++
   (--target=wasm). *)

module Unix = Host_unix

module A = Syntax.Ast

type form = Native | Image | Standalone | Wasm

let on_vm = function Image | Standalone -> true | Native | Wasm -> false

(* As the command line has it *)
let written = function Native -> "an executable compiled from C++" | Image -> "--vm" | Standalone -> "--vm --standalone" | Wasm -> "--target=wasm"

(* The options given that are of compiled C++ alone, of a form that compiles none *)
let check_options ~what ~cpp_options form =
  match cpp_options with
  | o :: _ when on_vm form -> failwith (Printf.sprintf "%s is of a program compiled to C++: %s compiles none" o what)
  | _ -> ()

(* What each executable is packed in: the command line's, else the project's *)
let packs_of_options ~pack ~form (project : Semantic.Project.t) =
  let known = Semantic.Project.packs in
  let packs = match pack with
    | Some text ->
      let packs = String.split_on_char ',' text in
      List.iter (fun p -> if not (List.mem p known) then
                    failwith (Printf.sprintf "--pack takes %s, or several with commas, not %S" (String.concat ", " known) text)) packs;
      List.fold_left (fun acc p -> if List.mem p acc then acc else acc @ [ p ]) [] packs
    | None -> if project.pack = [] then [ "file" ] else project.pack in
  if packs <> [ "file" ] then begin
    (match form with
     | Image | Wasm -> failwith (Printf.sprintf "--pack=%s packs an executable: %s makes none" (String.concat "," packs) (written form))
     | Native | Standalone -> ());
    List.iter (fun pack -> Driver.Pack.check ~pack ~native:(form = Native) project) packs
  end;
  packs

(* The files to print: the executable [exe] itself, and what it is packed in, each in DIR/pack/native/ or DIR/pack/bundle/ *)
let packed ?runtime ~(project : Semantic.Project.t) ~build_dir ~packs ~form file exe =
  let kind = if form = Native then "native" else "bundle" in
  List.map (fun pack ->
      if pack = "file" then exe
      else
        let runtime = Driver.Build.find_runtime ?runtime () in
        let _, _, _, _, program, _ = Semantic.Front.root_of file in
        let libraries = if form = Native then Semantic.Ffi.files () else [] in
        (* (those the build has just written beside the executable: with its C libraries') *)
        let notices = Driver.Pack.read (Filename.concat (Filename.dirname exe) "THIRD-PARTY-NOTICES.txt") and dir = Filename.concat (Filename.concat build_dir "pack") kind in
        if pack = "app" then Driver.Pack.app ~notices ~project ~dir ~program ~libraries exe
        else Driver.Pack.appimage ~runtime_dir:runtime ~notices ~project ~dir ~program ~libraries exe) packs

(* Where the program imports module [name]: the file and the place, in its own modules first. *)
let import_of name =
  let is n = n = name || String.starts_with ~prefix:(name ^ ".") n in
  let rec find (stmts : A.stmt list) =
    List.find_map (fun (s : A.stmt) ->
        match s.s with
        | A.Import aliases when List.exists (fun (a : A.alias) -> is a.aname) aliases -> Some s.sloc
        | A.ImportFrom (Some m, _, 0) when is m -> Some s.sloc
        | A.If (_, a, b) -> find (a @ b)
        | _ -> None) stmts in
  let files = List.sort compare (Hashtbl.fold (fun _ f acc -> f :: acc) Hir.mod_files []) in
  let ours, theirs = List.partition (fun f -> not (Semantic.Stdmods.in_dir f)) files in
  List.find_map (fun f ->
      match Syntax.Parse.module_ (Syntax.Parse.read_file f) with
      | m -> Option.map (fun loc -> (f, loc)) (find m.body)
      | exception (Syntax.Diag.Error _ | Sys_error _) -> None) (ours @ theirs)

(* The error of a program that the VM cannot take, at the import that needs more. [without]: what takes it *)
let refuse ~file ~without name why =
  let msg = Printf.sprintf "import of %s: %s: %s" name why without in
  match import_of name with
  | Some (f, loc) -> Syntax.Diag.file := f; raise (Syntax.Diag.Error (loc, msg))
  | None -> Syntax.Diag.file := file; raise (Syntax.Diag.Error (A.no_loc, msg))

let no_fixed_int = "the register VM has Python's int only: --int 64, 32 or native (int in [build] of the project file) is of programs compiled to C++"

(* The program's image, or the error of what the register VM has not (before anything is written); and the C++ glue of a
   host whose functions it calls, where [host] says that a VM is built with it (Vm_cmd.compile_file). [program]:
   [file]'s program, read back from its HIR's JSON; [board]: the image is for a board's firmware. *)
let image ?program ?std ?runtime ?libs ~host ~board ~without ~(project : Semantic.Project.t) file =
  if not !Syntax.Int_mode.bigint then failwith no_fixed_int;
  let no_host = "the VM has not the program's host" in
  let refused what = failwith (Printf.sprintf "%s: %s: %s: %s" file what no_host without) in
  if not host then begin
    if project.main <> None then refused "main in [host]";
    if project.runner <> None then refused "runner in [host]"
  end;
  (* (the standard library's own functions of the system are natives of the VM: runtime/vm/system.py) *)
  let loaded () = match List.filter (fun (m : Semantic.Ffi.cmod) -> Semantic.Stdmods.build_file m.mname = None) (Semantic.Ffi.used ()) with
    | m :: _ -> refuse ~file ~without m.mname "the VM has no snakehead.ffi"
    | [] -> () in
  Vmgen.for_board := board;
  match Vm_cmd.compile_file ?program ?std ?runtime ?libs ~loaded ~project file with
  | exception Vmgen.Unsupported (l, msg) ->
    Syntax.Diag.file := file;
    raise (Syntax.Diag.Error (l, Printf.sprintf "not supported by the VM yet: %s\n  hint: %s" msg without))
  | image, glue ->
    (* (of a program that loads modules it names what they may import) *)
    if project.register <> Semantic.Project.Reg_none && not (Vmgen.loads_modules ()) then
      failwith ("not supported by the VM yet: modules in [exports] of snakehead.toml, for a host (on the VM it names what the modules that a program loads with importlib.import_module may import, and this one loads none): " ^ without);
    if program <> None && Vmgen.loads_modules () then
      failwith "a program that loads modules (importlib.import_module) is compiled from its source: its HIR does not say what its modules export";
    if not host && !Vmgen.host_calls <> [] then begin
      let stubs = List.map (fun (sp : Semantic.Project.stubspec) -> sp.module_name) project.stubs in
      match List.find_opt (fun n -> import_of n <> None) stubs with
      | Some n -> refuse ~file ~without n no_host
      | None -> refused "a host's C++ API"
    end;
    (image, glue)

let program_of file = let _, _, _, _, program, _ = Semantic.Front.root_of file in program

(* Whether -o names a directory: one that is there, or a name that ends as one's *)
let is_directory out = out <> "" && (out.[String.length out - 1] = '/' || (Sys.win32 && out.[String.length out - 1] = '\\') || (Sys.file_exists out && Sys.is_directory out))

let read f = In_channel.with_open_bin f In_channel.input_all

let make_parent out = let d = Filename.dirname out in if not (Sys.file_exists d) then Driver.Toolchain.mkdir_p d

(* Where the image goes: DIR/bytecode/PROGRAM.shbc, or where -o says *)
let image_path ?out ~build_dir file =
  match out with
  | Some out when not (is_directory out) -> make_parent out; out
  | _ ->
    let dir = match out with Some d -> d | None -> Filename.concat build_dir "bytecode" in
    Driver.Toolchain.mkdir_p dir;
    Filename.concat dir (program_of file ^ ".shbc")

(* The image, with the notices beside it: the standard modules' code is in it *)
let write_image ?runtime ~project ~out image =
  let same = Sys.file_exists out && read out = image in
  if not same then Out_channel.with_open_bin out (fun oc -> output_string oc image);
  Option.iter (fun text -> Out_channel.with_open_bin (Filename.remove_extension out ^ ".exports") (fun oc -> output_string oc text)) (Driver.Given_out.text ());
  Vm_cmd.write_places out;
  Driver.Build.write_notices ~runtime:(Driver.Build.find_runtime ?runtime ()) ~natives:[] ~project (Filename.dirname out)

(* DIR/bundle-SYSTEM/PROGRAM: [shvm] with the image attached, and the notices of both beside it *)
let write_bundle ?runtime ~needs ~project ~build_dir ~shvm file image =
  let out, dir, natives = Driver.Bundle.write ~shvm ~needs ~build_dir ~program:(program_of file) image in
  Driver.Build.write_notices ~runtime:(Driver.Build.find_runtime ?runtime ()) ~natives ~project dir;
  out

(* [src], a file or a directory (an .app), copied to [dst]: what may be run may be run there too. It is written beside and renamed,
   so that a program that runs keeps its own *)
let rec copy src dst =
  if Sys.is_directory src then begin
    Driver.Toolchain.mkdir_p dst;
    Array.iter (fun f -> copy (Filename.concat src f) (Filename.concat dst f)) (Sys.readdir src)
  end
  else begin
    let part = dst ^ ".part" in
    (try Sys.remove part with Sys_error _ -> ());
    Out_channel.with_open_bin part (fun oc -> output_string oc (read src));
    if (match Unix.access src [ Unix.X_OK ] with () -> true | exception Unix.Unix_error _ -> false) then Unix.chmod part 0o755;
    Sys.rename part dst
  end

(* build -o OUT: the files that were built, copied to OUT with what each needs beside it: the lines of its reports, the
   notices, the libraries of snakehead.ffi and the project's data *)
let deliver ~project ~form ~packs ~out file built =
  let program = program_of file in
  let dir = is_directory out in
  if List.length built > 1 && not dir then failwith (Printf.sprintf "-o %s: several files are built, so it takes a directory: -o %s/" out out);
  if form = Wasm && not dir && Filename.basename out <> program ^ ".js" then
    failwith (Printf.sprintf "-o %s: a WebAssembly build is two files that name each other: -o DIR/ or -o DIR/%s.js" out program);
  List.map2 (fun pack exe ->
      let name = Filename.basename exe in
      let name = if pack = "file" && form = Native && not Sys.win32 then program else name in
      let dst = if dir then Filename.concat out name else out in
      make_parent dst;
      let there = Filename.dirname dst in
      if dir then Driver.Toolchain.mkdir_p there;
      if Sys.file_exists dst && Sys.is_directory dst && not (Sys.is_directory exe) then failwith (Printf.sprintf "-o %s: %s is a directory" out dst);
      copy exe dst;
      let beside ext = let f = Filename.remove_extension exe ^ ext in if Sys.file_exists f then copy f (Filename.remove_extension dst ^ ext) in
      if pack = "file" && not (on_vm form) then begin
        beside ".snkmap";
        if form = Wasm then beside ".wasm" else Driver.Build.copy_ffi_libraries there
      end;
      if pack = "file" && !Syntax.Place.moved then Driver.Build.lay_data ~project there;
      let notices = Filename.concat (Filename.dirname exe) "THIRD-PARTY-NOTICES.txt" in
      if Sys.file_exists notices then copy notices (Filename.concat there "THIRD-PARTY-NOTICES.txt");
      dst) packs built
