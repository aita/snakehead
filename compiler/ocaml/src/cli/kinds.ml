(* SPDX-License-Identifier: MIT *)
(* snakehead build --kind (docs/design/build-kinds.md): the form a program is built in. native, an
   executable compiled from the C++; bytecode, an image for the register VM; bundle, one file of the
   VM and the image; wasm, WebAssembly compiled from the C++. *)

module A = Syntax.Ast

let names = Semantic.Project.kinds

(* --kind=A,B: the kinds asked for, each once *)
let parse text =
  let kinds = String.split_on_char ',' text in
  List.iter (fun k -> if not (List.mem k names) then
                failwith (Printf.sprintf "--kind takes %s, or several with commas, not %S" (String.concat ", " names) text)) kinds;
  List.fold_left (fun acc k -> if List.mem k acc then acc else acc @ [ k ]) [] kinds

let compiles_cpp k = k = "native" || k = "wasm"
let on_vm k = not (compiles_cpp k)

(* What a kind is, in an error *)
let noun = function "bytecode" -> "bytecode" | _ -> "a bundle"

let emscripten cc = cc = "wasm" || cc = "emscripten"

(* The kinds of a build: the command line's, else the project's. [cc]: --cc where it is given, of
   which wasm is a kind; [cpp_options]: the options given that are of compiled C++ alone. *)
let of_options ~kind ~cc ~cpp_options (project : Semantic.Project.t) =
  let kinds = match kind, cc with
    | Some k, _ -> parse k
    | None, Some c when emscripten c -> [ "wasm" ]
    | None, _ -> if project.kind = [] then [ "native" ] else project.kind in
  (match cc with
   | Some c when emscripten c && kinds <> [ "wasm" ] ->
     failwith (Printf.sprintf "--cc %s is --kind=wasm, not --kind=%s: --cc names the C++ compiler of a native build" c (String.concat "," kinds))
   | Some c when not (emscripten c) && not (List.mem "native" kinds) ->
     failwith (Printf.sprintf "--cc %s is the C++ compiler of a native build: --kind=%s has none" c (String.concat "," kinds))
   | _ -> ());
  (match cpp_options with
   | o :: _ when not (List.exists compiles_cpp kinds) ->
     failwith (Printf.sprintf "%s is of a program compiled to C++: --kind=%s compiles none" o (String.concat "," kinds))
   | _ -> ());
  kinds

(* What each executable is packed in: the command line's, else the project's *)
let packs_of_options ~pack ~kinds (project : Semantic.Project.t) =
  let known = Semantic.Project.packs in
  let packs = match pack with
    | Some text ->
      let packs = String.split_on_char ',' text in
      List.iter (fun p -> if not (List.mem p known) then
                    failwith (Printf.sprintf "--pack takes %s, or several with commas, not %S" (String.concat ", " known) text)) packs;
      List.fold_left (fun acc p -> if List.mem p acc then acc else acc @ [ p ]) [] packs
    | None -> if project.pack = [] then [ "file" ] else project.pack in
  if packs <> [ "file" ] then begin
    (match List.find_opt (fun k -> k = "bytecode" || k = "wasm") kinds with
     | Some k -> failwith (Printf.sprintf "--pack=%s packs an executable: --kind=%s makes none" (String.concat "," packs) k)
     | None -> ());
    List.iter (fun pack -> Driver.Pack.check ~pack ~native:(List.mem "native" kinds) project) packs
  end;
  packs

(* The files of one kind to print: the executable [exe] itself, and what it is packed in, each in
   DIR/pack/KIND/ *)
let packed ?runtime ~(project : Semantic.Project.t) ~build_dir ~packs ~kind file exe =
  List.map (fun pack ->
      if pack = "file" then exe
      else
        let runtime = Driver.Build.find_runtime ?runtime () in
        let _, _, _, _, program, _ = Semantic.Front.root_of file in
        let libraries = if kind = "native" then Semantic.Ffi.files () else [] in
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

(* The error of a kind that cannot take the program, at the import that needs more *)
let refuse ~file ~kind name why =
  let msg = Printf.sprintf "import of %s: %s, build it with --kind=native" name (why (noun kind)) in
  match import_of name with
  | Some (f, loc) -> Syntax.Diag.file := f; raise (Syntax.Diag.Error (loc, msg))
  | None -> Syntax.Diag.file := file; raise (Syntax.Diag.Error (A.no_loc, msg))

(* The program's image, or the error of what the register VM has not (before a kind of the build
   writes anything); and the glue of its host's C++ API ([own_vm]: a bundle, whose VM is then built with it) *)
let image ~kind ~own_vm ~(project : Semantic.Project.t) file =
  if not !Syntax.Int_mode.bigint then
    failwith (Printf.sprintf "%s runs on the register VM, which has Python's int only: --int 64, 32 or native (--no-bigint; build(int=...) in the project file) is of programs compiled to C++" (noun kind));
  let p, settable = Driver.Exports.load_vm ~project file in
  Vmgen.settable := settable; Vmgen.offer := Driver.Exports.offer;
  (* (the standard library's own functions of the system are natives of the VM: runtime/vm/system.py) *)
  (match List.filter (fun (m : Semantic.Ffi.cmod) -> Semantic.Stdmods.build_file m.mname = None) (Semantic.Ffi.used ()) with
   | m :: _ -> refuse ~file ~kind m.mname (Printf.sprintf "%s runs on the register VM, which has no snakehead.ffi")
   | [] -> ());
  let why n = Printf.sprintf "%s runs on a VM without the program's host" n in
  let host what = failwith (Printf.sprintf "%s: %s: %s, build it with --kind=native (or run it with snakehead vm --run)" file what (why (noun kind))) in
  if project.main <> None then host "build(main=...)";
  if project.runner <> None && not own_vm then host "build(runner=...)";
  ignore (Opt.run ~vm:true p);
  Vm_cmd.give_beside project;
  match Vmgen.compile p with
  | exception Vmgen.Unsupported (l, msg) ->
    raise (Syntax.Diag.Error (l, Printf.sprintf "not supported by the VM yet, which %s runs on: %s" (noun kind) msg))
  | image ->
    (* (of a program that loads modules it names what they may import) *)
    if project.register <> Semantic.Project.Reg_none && not (Vmgen.loads_modules ()) then host "build(register=...)";
    if !Vmgen.host_calls <> [] && not own_vm then begin
      let stubs = List.map (fun (sp : Semantic.Project.stubspec) -> sp.module_name) project.stubs in
      match List.find_opt (fun n -> import_of n <> None) stubs with
      | Some n -> refuse ~file ~kind n why
      | None -> host "a host's C++ API"
    end;
    (image, if own_vm then Vm_cmd.host_glue ~project file p image else None)

(* DIR/bytecode/PROGRAM.shbc, with the notices beside it: the standard modules' code is in it *)
let write_bytecode ?runtime ~project ~build_dir file image =
  let dir = Filename.concat build_dir "bytecode" in
  Driver.Toolchain.mkdir_p dir;
  let _, _, _, _, program, _ = Semantic.Front.root_of file in
  let out = Filename.concat dir (program ^ ".shbc") in
  let same = Sys.file_exists out && In_channel.with_open_bin out In_channel.input_all = image in
  if not same then Out_channel.with_open_bin out (fun oc -> output_string oc image);
  Driver.Build.write_notices ~runtime:(Driver.Build.find_runtime ?runtime ()) ~natives:[] ~project dir;
  out

(* DIR/bundle-SYSTEM/PROGRAM: [shvm] with the image attached, and the notices of both beside it *)
let write_bundle ?runtime ~needs ~project ~build_dir ~shvm file image =
  let _, _, _, _, program, _ = Semantic.Front.root_of file in
  let out, dir, natives = Driver.Bundle.write ~shvm ~needs ~build_dir ~program image in
  Driver.Build.write_notices ~runtime:(Driver.Build.find_runtime ?runtime ()) ~natives ~project dir;
  out
