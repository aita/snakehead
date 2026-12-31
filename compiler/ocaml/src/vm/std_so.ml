(* SPDX-License-Identifier: MIT *)
(* The standard modules that the register VM has compiled to C++, in a shared library of its own (docs/design/stdlib-so.md): libsnakehead_std.so,
   which Driver.Std_library makes and runtime/vm/std_so.cpp opens. An image calls what they have by typed natives, "std:MODULE.NAME": an argument's
   word goes as the VM has it, with no name looked up and no Any made. Their classes are to the VM what a host's are, objects that it
   holds and does not look into (Hir.cls.chost), and no bytecode of these modules is in the image.

   A module can be one of them if what others use of it takes and gives only what both sides hold alike ([crosses]). Which are worth it is
   measured (bench/vm_jit/std_so.py). *)

open Hir

let modules = [ "re._engine"; "json._scan" ]

(* Whether the image being made is for a VM that has the library (Cli.Vm_cmd) *)
let active = ref false

(* The digest of the sources of each that the program has (Driver.Std_library.sources), which the library has too: an image and a library of
   different sources do not go together. "std:MODULE#DIGEST" is among the image's natives, where runtime/vm/std_so.cpp compares it *)
let sources : (string * string) list ref = ref []

let prefix = "std:"
let source_name (md, digest) = prefix ^ md ^ "#" ^ digest
let is_name n = String.starts_with ~prefix n
let is_class (c : cls) = match c.chost with Some n -> is_name n | None -> false

let module_of n = List.find_opt (fun m -> String.starts_with ~prefix:(prefix ^ m ^ ".") n) modules

(* What a value of type [t] is in both: its word, or the same object. A list of others is the VM's own form *)
let crosses (t : ty) =
  match t with
  | TInt | TFloat | TBool | TStr | TBytes | TByteArray | TFixed _ | TNone | TAny -> true
  | TList (TInt | TFloat | TBool | TStr) -> true
  | TClass c | TOptional (TClass c) -> is_class c
  | _ -> false

(* The names that the image calls, by which it is refused where one does not cross ([used]: the type and what has it) *)
let member (c : cls) name = Option.get c.chost ^ "." ^ name

let python_name (m : module_) = Option.value (Hashtbl.find_opt mod_pynames m.mod_name) ~default:m.mod_name

(* What takes the marks off again *)
let undo : (unit -> unit) list ref = ref []
let unmark () = List.iter (fun f -> f ()) !undo; undo := []; active := false

(* Marks what the program [p] has of these modules, before its image is made *)
let mark (p : program) =
  if !active && !undo = [] then
    List.iter (fun (m : module_) ->
        let py = python_name m in
        if List.mem py modules && (match Hashtbl.find_opt mod_files m.mod_name with Some f -> Semantic.Stdmods.in_dir f | None -> false) then begin
          let extern name = Some { cpp = prefix ^ py ^ "." ^ name; reenters = false; allocates = true } in
          List.iter (function
              (* (an exception is raised and caught inside: Driver.Std_library.text has entries of classes that derive from nothing) *)
              | IClass c when c.base = None ->
                undo := (fun () -> c.chost <- None; List.iter (fun (k : meth) -> k.mhost <- None) c.methods) :: !undo;
                c.chost <- Some (prefix ^ py ^ "." ^ c.cname);
                List.iter (fun (k : meth) -> k.mhost <- extern (c.cname ^ "." ^ k.mname)) c.methods
              (* (its start, and what is a native of the VM's already) *)
              | IFunc f when f.extern = None && not (Semantic.Names.is_hidden f.name) ->
                undo := (fun () -> f.extern <- None) :: !undo;
                f.extern <- extern f.name
              | _ -> ()) m.items
        end) p.modules
