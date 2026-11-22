(* The front end as one call: parse, check, definite assignment, effects. *)

(* The module's C++ name: the file's name made an identifier (my-prog -> my_prog,
   class -> class_). *)
let module_name file =
  let base = Filename.remove_extension (Filename.basename file) in
  let ok c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '_' in
  let s = String.map (fun c -> if ok c then c else '_') base in
  let s = if s = "" || (s.[0] >= '0' && s.[0] <= '9') then "m_" ^ s else s in
  Names.cpp s

let load ?(project : Project.t = Project.empty) file : Hir.module_ =
  let source = Syntax.Parse.read_file file in
  let ast = Syntax.Parse.module_ source in
  let m = Check.check_module ~mod_name:(module_name file) ~file:(Filename.basename file) ~source ~stubs:project.stubs ast in
  List.iter (function
      | Hir.IFunc f -> Defassign.check_func f
      | Hir.IClass c -> List.iter Defassign.check_meth c.methods
      | Hir.IConst _ | Hir.IEnum _ -> ()) m.items;
  List.iter (fun ((c : Hir.func), _) -> Defassign.check_func c) m.closures;
  List.iter (fun ((c : Hir.func), _) -> Defassign.check_func c) m.method_closures;
  Effects.run m;
  m
