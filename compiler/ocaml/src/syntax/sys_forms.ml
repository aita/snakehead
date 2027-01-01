(* SPDX-License-Identifier: MIT *)
(* What dynamic code asks of sys beside what the compiler knows, as names of stdlib/_dyn_sys.py:

       import sys                             import sys
       sys.version_info.micro                 version_info.micro      (from _dyn_sys)
       getattr(sys, "stdout")                 getattr(itself, "stdout")

   `sys.version_info >= (3, 11)` is a constant by now (Implicit_import.files). *)

module A = Ast
module W = Ast_walk

let own_module = "_dyn_sys"
let hidden n = "_snk_of_sys_" ^ n
let names = [ "version_info"; "version"; "hexversion"; "api_version"; "copyright"; "float_repr_style"; "int_info"; "hash_info"; "implementation"; "executable"; "prefix";
              "base_prefix"; "exec_prefix"; "base_exec_prefix"; "dont_write_bytecode"; "warnoptions"; "orig_argv"; "intern"; "exc_info"; "get_int_max_str_digits";
              "is_finalizing"; "gettrace"; "getprofile"; "getfilesystemencodeerrors" ]

(* (what the compiler knows as sys.maxsize alone) *)
let imported = names @ [ "maxsize"; "argv"; "exception"; "getrecursionlimit"; "setrecursionlimit" ]

let module_ (m : A.module_) : A.module_ =
  let sys = Implicit_import.module_names "sys" m.body in
  let used = Hashtbl.create 4 in
  let own n = Hashtbl.replace used n (); hidden n in
  let marked = "$sys" in
  let first (e : A.expr) = match e.desc with
    | A.Name n when List.mem n sys -> { e with desc = A.Name (marked ^ n) }
    | A.Attribute (({ desc = A.Name n; _ } as x), f) when String.starts_with ~prefix:marked n ->
      if f = "__name__" then { e with desc = A.Constant (A.Str "sys") } else if List.mem f names then { e with desc = A.Name (own f) }
      else { e with desc = A.Attribute ({ x with desc = A.Name (String.sub n 4 (String.length n - 4)) }, f) }
    | _ -> e in
  (* (what is left is read as a value) *)
  let last (e : A.expr) = match e.desc with A.Name n when String.starts_with ~prefix:marked n -> { e with desc = A.Name (own "itself") } | _ -> e in
  let rec imports (s : A.stmt) : A.stmt list = match s.s with
    | A.ImportFrom (Some "sys", als, 0) when List.exists (fun (a : A.alias) -> List.mem a.aname imported) als ->
      let mine, others = List.partition (fun (a : A.alias) -> List.mem a.aname imported) als in
      { s with s = A.ImportFrom (Some own_module, mine, 0) } :: (if others = [] then [] else [ { s with s = A.ImportFrom (Some "sys", others, 0) } ])
    | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = List.concat_map imports f.body } } ]
    | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = List.concat_map imports c.cbody } } ]
    | _ -> [ W.map_blocks (List.concat_map imports) s ] in
  let body = List.concat_map imports m.body in
  let body = if sys = [] then body else List.map (fun s -> Ctxmgr.map_stmt last (Ctxmgr.map_stmt first s)) body in
  { A.body = Hashtbl.fold (fun n () body -> Implicit_import.add ~m:own_module ~as_:(hidden n) n body) used body }
