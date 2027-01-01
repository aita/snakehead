(* SPDX-License-Identifier: MIT *)
(* The register VM's own library of standard modules (docs/design/stdlib-so.md): libsnakehead_std.so, the modules of Vmgen.Std_so compiled to C++
   once for each version of them, of the compiler, of the runtime and of the C++ compiler, and kept in the user's cache. runtime/vm/std_so.cpp opens it.

   It is a program of its own, whose one module, written here, has a function for each thing that an image may ask for: a function of
   the module's, a method, a constructor, a field read or set. That module is the program's own and is registered for a host
   (Project.register), so nothing that the analyses find rests on who calls it. Its entries are natives of the VM's
   (vm_host.hpp's Entry), which take the VM's words (runtime/vm/std_entry.hpp). *)

module A = Syntax.Ast

(* The name by which `snakehead build --lib` knows it, and its root module's file *)
let name = "<vm-library>"
let root = "_snk_vm_library.py"
let module_name = "snakehead_std"

let types = [ "int"; "float"; "bool"; "str"; "bytes"; "bytearray"; "i8"; "i16"; "i32"; "i64"; "u8"; "u16"; "u32"; "u64"; "f32"; "f64" ]

(* The text of the hint [e] in a module whose classes are [classes], or None where its values are not alike in the VM and in C++ (Vmgen.Std_so.crosses) *)
let rec hint ~classes (e : A.expr) =
  match e.desc with
  | A.Name n when List.mem n types || n = "Any" || List.mem n classes -> Some n
  | A.Constant A.None_ -> Some "None"
  | A.Constant (A.Str n) when List.mem n classes -> Some n
  | A.Subscript ({ desc = A.Name "list"; _ }, { desc = A.Name (("int" | "float" | "bool" | "str") as n); _ }) -> Some ("list[" ^ n ^ "]")
  | A.Subscript ({ desc = A.Name "Final"; _ }, t) -> hint ~classes t
  | A.BinOp ({ desc = A.Name n; _ }, A.BitOr, { desc = A.Constant A.None_; _ }) when List.mem n classes -> Some (n ^ " | None")
  | _ -> None

let public n = not (String.starts_with ~prefix:"_" n)

(* The module's text, and the names of its functions with what each is to the VM *)
let text () =
  let b = Buffer.create 4096 and entries = ref [] and count = ref 0 in
  let line fmt = Printf.ksprintf (fun s -> Buffer.add_string b s; Buffer.add_char b '\n') fmt in
  line "from typing import Any";
  line "from snakehead.types import f32, f64, i8, i16, i32, i64, u8, u16, u32, u64";
  List.iteri (fun at md ->
      let path = match Lazy.force Semantic.Stdmods.dir with
        | None -> failwith "the standard library (stdlib/) is not found"
        | Some d ->
          let f = Filename.concat d (String.concat Filename.dir_sep (String.split_on_char '.' md)) in
          if Sys.file_exists (f ^ ".py") then f ^ ".py" else Filename.concat f "__init__.py" in
      let body = (Syntax.Parse.module_ (Syntax.Parse.read_file path)).body in
      let classes = List.filter_map (fun (s : A.stmt) -> match s.s with A.ClassDef c when public c.cname && c.bases = [] -> Some c.cname | _ -> None) body in
      let functions = List.filter_map (fun (s : A.stmt) -> match s.s with A.FunctionDef f when public f.fname && f.decorators = [] -> Some f.fname | _ -> None) body in
      (* (two modules may each have a class State) *)
      let own n = Printf.sprintf "m%d_%s" at n in
      let hint e =
        let t = hint ~classes e in
        Option.map (fun t -> match List.find_opt (fun c -> t = c || t = c ^ " | None") classes with
            | Some c -> own c ^ String.sub t (String.length c) (String.length t - String.length c)
            | None -> t) t in
      if classes @ functions <> [] then
        line "from %s import %s" md (String.concat ", " (List.map (fun n -> n ^ " as " ^ own n) (classes @ functions)));
      let entry name params ret body =
        if List.for_all (fun (_, t) -> t <> None) params && ret <> None then begin
          let f = Printf.sprintf "e%d" !count in
          incr count;
          entries := (f, Vmgen.Std_so.prefix ^ md ^ "." ^ name) :: !entries;
          line "def %s(%s) -> %s:" f (String.concat ", " (List.map (fun (n, t) -> n ^ ": " ^ Option.get t) params)) (Option.get ret);
          line "    %s" body
        end in
      (* The parameters of [f], its own first one left out: None where there is one of another kind *)
      let params ~self (f : A.funcdef) =
        let a = f.fargs in
        if a.vararg <> None || a.kwarg <> None || a.kwonlyargs <> [] || f.type_params <> [] || f.is_async then None
        else
          let all = a.posonlyargs @ a.args in
          Some (List.mapi (fun i (p : A.arg) -> (Printf.sprintf "a%d" i, Option.bind p.annotation hint)) (if self then List.tl all else all)) in
      let names ps = String.concat ", " (List.map fst ps) in
      let call ~returns text = if returns = Some "None" then text else "return " ^ text in
      List.iter (fun (s : A.stmt) -> match s.s with
          | A.FunctionDef f when List.mem f.fname functions ->
            Option.iter (fun ps -> let ret = Option.bind f.returns hint in entry f.fname ps ret (call ~returns:ret (own f.fname ^ "(" ^ names ps ^ ")"))) (params ~self:false f)
          | A.ClassDef c when List.mem c.cname classes ->
            let self = ("self", Some (own c.cname)) in
            let field n t =
              if public n && hint t <> None then begin
                entry (c.cname ^ "." ^ n) [ self ] (hint t) ("return self." ^ n);
                entry (c.cname ^ "." ^ n ^ "=") [ self; ("a0", hint t) ] (Some "None") ("self." ^ n ^ " = a0")
              end in
            let made = ref false in
            List.iter (fun (s : A.stmt) -> match s.s with
                | A.AnnAssign ({ desc = A.Name n; _ }, t, _, _) -> field n t
                | A.FunctionDef f when f.fname = "__init__" ->
                  made := true;
                  Option.iter (fun ps -> entry (c.cname ^ ".__init__") ps (Some (own c.cname)) ("return " ^ own c.cname ^ "(" ^ names ps ^ ")")) (params ~self:true f);
                  let given = f.fargs.posonlyargs @ f.fargs.args in
                  List.iter (fun (s : A.stmt) -> match s.s with
                      (* (self.x = x: of the parameter's type) *)
                      | A.Assign ([ { desc = A.Attribute ({ desc = A.Name "self"; _ }, n); _ } ], { desc = A.Name p; _ }) ->
                        Option.iter (fun (p : A.arg) -> Option.iter (field n) p.annotation) (List.find_opt (fun (a : A.arg) -> a.name = p) given)
                      | A.AnnAssign ({ desc = A.Attribute ({ desc = A.Name "self"; _ }, n); _ }, t, _, _) -> field n t
                      | _ -> ()) f.body
                | A.FunctionDef f when public f.fname && f.decorators = [] ->
                  Option.iter (fun ps -> let ret = Option.bind f.returns hint in
                                entry (c.cname ^ "." ^ f.fname) (self :: ps) ret (call ~returns:ret ("self." ^ f.fname ^ "(" ^ names ps ^ ")"))) (params ~self:true f)
                | _ -> ()) c.cbody;
            if not !made then entry (c.cname ^ ".__init__") [] (Some (own c.cname)) ("return " ^ own c.cname ^ "()")
          | _ -> ()) body) Vmgen.Std_so.modules;
  (* (what runs when it is opened: the imports) *)
  line "_ready = [0]";
  (Buffer.contents b, List.rev !entries)

(* The digest of the sources of each of the modules that the program just loaded has: its own and those of all standard modules that it imports, made
   as a loaded module's is (Syntax.Loaded.source) *)
let sources () =
  let units = !Semantic.Front.all_units in
  List.filter_map (fun md ->
      if not (Hashtbl.mem units md) then None
      else begin
        let seen = Hashtbl.create 16 in
        let rec visit n = match Hashtbl.find_opt units n with
          | Some (u : Semantic.Front.unit_) when not (Hashtbl.mem seen n) && Semantic.Stdmods.in_dir u.path ->
            Hashtbl.replace seen n (Syntax.Parse.read_file u.path);
            List.iter visit u.deps
          | _ -> () in
        visit md;
        let all = List.sort compare (List.of_seq (Hashtbl.to_seq seen)) in
        Some (md, Digest.to_hex (Digest.string (String.concat "\000" (List.concat_map (fun (n, text) -> [ n; text ]) all))))
      end) Vmgen.Std_so.modules

(* What stands before the digests in the library, a line "MODULE DIGEST" for each, and then a line for each entry *)
let sources_mark = "\nsnakehead-std-sources\n"

(* The entries of the library found *)
let entries : (string, unit) Hashtbl.t = Hashtbl.create 256

(* Whether the image just made asks the library for what it has not (what the program itself uses of these modules, which are the standard library's own) *)
let lacks names = List.exists (fun n -> Vmgen.Std_so.is_name n && not (String.contains n '#' || Hashtbl.mem entries n)) names

(* Whether the library in [file] was made of the sources of the program just loaded, as far as it uses it *)
let fits file =
  let text = In_channel.with_open_bin file In_channel.input_all in
  match Str.search_forward (Str.regexp_string sources_mark) text 0 with
  | exception Not_found -> false
  | at ->
    let from = at + String.length sources_mark in
    let lines = String.split_on_char '\n' (String.sub text from (String.index_from text from '\000' - from)) in
    Hashtbl.reset entries;
    List.iter (fun l -> if Vmgen.Std_so.is_name l then Hashtbl.replace entries l ()) lines;
    List.for_all (fun (md, d) -> List.mem (md ^ " " ^ d) lines) (sources ())

(* The unit beside the modules': the key, the entries and the start *)
let unit ~key ~root entries =
  let space = Hir.namespace_of root in
  Printf.sprintf {|// The entries of the register VM's library of standard modules (generated by Snakehead; runtime/vm/std_so.cpp).
#include "%s.hpp"
#include "std_entry.hpp"

extern "C" {
extern const char snakehead_std_key[];
const char snakehead_std_key[] =
%s;
extern const char snakehead_std_sources[];
const char snakehead_std_sources[] =
%s;
extern const snakehead::vm::host::Entry snakehead_std_entries[];
const snakehead::vm::host::Entry snakehead_std_entries[] = {
%s    {nullptr, nullptr},
};
void snakehead_std_start() { %s::snk_h_start(); }
}
|} root (Loadable.literal key)
    (Loadable.literal ~blank:true (String.sub sources_mark 0 (String.length sources_mark - 1) ^ String.concat "" (List.map (fun (md, d) -> "\n" ^ md ^ " " ^ d) (sources ()) @ List.map (fun (_, n) -> "\n" ^ n) entries)))
    (String.concat "" (List.map (fun (f, n) -> Printf.sprintf "    {\"%s\", snakehead::vm::host::std_entry<&%s::%s>},\n" n space f) entries)) space

(* The VM's unit with the key (runtime/vm/build.py --std-key) *)
let key_mark = "snakehead-std-key"
let vm_unit key =
  Printf.sprintf "// What the library of standard modules must have been made with (generated by Snakehead; runtime/vm/std_so.cpp).\n\
                  extern const char snakehead_vm_std_key[];\nconst char snakehead_vm_std_key[] =\n%s;\n" (Loadable.literal key)

(* What the VM and the library must have the same of. [flags]: those that the VM is compiled with and that change a header *)
let flags = [ "-DSNAKEHEAD_GC_CONSERVATIVE=1"; "-DSNAKEHEAD_VM_THREADS=1" ]

let key (t : Toolchain.t) ~runtime =
  (* (not the compiler's executable: the one that makes the image has made the library too) *)
  (* (the VM's threads take turns and it has ints of any size, whatever the program that is being compiled has) *)
  let threads = !Syntax.Threads.on and bigint = !Syntax.Int_mode.bigint in
  Syntax.Threads.on := false; Syntax.Int_mode.bigint := true;
  let text = Fun.protect ~finally:(fun () -> Syntax.Threads.on := threads; Syntax.Int_mode.bigint := bigint) (fun () -> Loadable.key t ~checks:false ~runtime) in
  let lines = String.split_on_char '\n' text in
  String.concat "\n" (key_mark :: List.filter (fun l -> l <> "" && not (String.starts_with ~prefix:"snakehead " l)) lines) ^ "\n"

(* The files of stdlib/ that the modules' code may come from *)
let rec files_of d =
  List.concat_map (fun f ->
      let p = Filename.concat d f in
      if f = "__pycache__" then [] else if Sys.is_directory p then files_of p else if Filename.check_suffix f ".py" then [ p ] else [])
    (List.sort compare (Array.to_list (Sys.readdir d)))

(* The library's file: made by this compiler, in a process of its own, where the cache has none for [key] *)
let path (t : Toolchain.t) ~key =
  (* (by their times: each run of a program that uses the library asks) *)
  let stamp f = let s = Unix.stat f in Printf.sprintf "%s %d %.6f" f s.st_size s.st_mtime in
  let source = String.concat "\n" (List.map stamp (match Lazy.force Semantic.Stdmods.dir with Some d -> files_of d | None -> [])) in
  let compiler = stamp Sys.executable_name in
  let dir = Filename.concat (Filename.concat (match Cache.root () with Some d -> d | None -> Filename.get_temp_dir_name ()) "vm-std")
      (String.sub (Digest.to_hex (Digest.string (String.concat "\n" [ compiler; key; source ]))) 0 24) in
  Toolchain.mkdir_p dir;
  let file = Filename.concat dir "libsnakehead_std.so" in
  Toolchain.with_lock dir (fun () ->
      if not (Sys.file_exists file) then begin
        Syntax.Diag.notice "note: compiling standard modules to C++ for the register VM, once";
        let cxx = match t.kind with Clang c | Gcc c | Emscripten c -> c | Msvc { cl; _ } -> cl in
        let cc = (match t.kind with Gcc _ -> "gcc=" | _ -> "clang=") ^ cxx in
        let out = Unix.openfile Filename.null [ O_WRONLY; O_CLOEXEC ] 0 in
        let argv = [| Sys.executable_name; "build"; "--lib"; name; "--release"; "--cc"; cc; "--build-dir"; Filename.concat dir "build"; "-o"; file |] in
        let pid = Unix.create_process Sys.executable_name argv Unix.stdin out Unix.stderr in
        Unix.close out;
        match Unix.waitpid [] pid with
        | _, Unix.WEXITED 0 when Sys.file_exists file -> ()
        | _ -> failwith "compiling the standard modules for the register VM failed"
      end);
  Cache.mark_used dir;
  file

(* SNAKEHEAD_LOAD_LOG=1 says why there is no library; which one is opened, shvm says itself (runtime/vm/std_so.cpp) *)
let log why = match Sys.getenv_opt "SNAKEHEAD_LOAD_LOG" with
  | None | Some ("" | "0") -> ()
  | Some _ -> prerr_endline ("snakehead: the standard modules' bytecode is used, not their library: " ^ why)

(* The library that lies beside [shvm], the file itself and not a link to it, as a release has it, if that VM takes it: the text of the key is in both *)
let beside shvm =
  let shvm = try Unix.realpath shvm with Unix.Unix_error _ -> shvm in
  let file = Filename.concat (Filename.dirname shvm) "libsnakehead_std.so" in
  if not (Sys.file_exists file) then (log ("there is no " ^ file); None)
  else
    let text f = In_channel.with_open_bin f In_channel.input_all in
    let library = text file in
    match Str.search_forward (Str.regexp_string (key_mark ^ "\n")) library 0 with
    | exception Not_found -> log (file ^ " is not that library"); None
    | at ->
      let key = String.sub library at (String.index_from library at '\000' - at) in
      (match Str.search_forward (Str.regexp_string key) (text shvm) 0 with
       | _ when fits file -> Vmgen.Std_so.sources := sources (); Some file
       | _ -> log (file ^ " was made of other sources"); None
       | exception Not_found -> log (file ^ " was not made for " ^ shvm); None)

(* The library for the program just loaded, whose image then calls it, or None: the modules' bytecode is used *)
let find t ~key =
  match path t ~key with
  | file when fits file -> Vmgen.Std_so.sources := sources (); Some file
  | file -> log (file ^ " was made of other sources"); None
  | exception (Failure why | Sys_error why) -> log why; None
