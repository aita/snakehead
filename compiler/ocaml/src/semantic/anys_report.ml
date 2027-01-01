(* SPDX-License-Identifier: MIT *)
(* How many names of a program's dynamic modules have a type, the last lines of
   `snakehead check --report=types` (docs/design/dynamic-speed.md, 9). *)
open Hir

type kind = Parameter | Result | Local | Field | Global

let kind_text = function
  | Parameter -> "parameters" | Result -> "results" | Local -> "locals" | Field -> "fields" | Global -> "module variables"

let is_dynamic m = Hashtbl.mem Types.dynamic_mods m || Hashtbl.mem Types.marked_mods m

(* A name: [owner], the place of its function, of a parameter, a result or a local; the class of a field *)
type name = { kind : kind; ty : ty; name : string; owner : loc option; of_class : string }

(* The names without a hint (or with the Any that Dynamic.module_ writes) of the module [md], each once *)
let names (p : program) md =
  let seen = Hashtbl.create 64 and out = ref [] in
  let add ?owner ?(of_class = "") key name kind ty =
    if not (Hashtbl.mem seen (key, kind)) then begin
      Hashtbl.replace seen (key, kind) ();
      out := { kind; ty; name; owner; of_class } :: !out
    end in
  let hidden n = Names.is_hidden n || String.starts_with ~prefix:"_dyn" n in
  let var ?owner where (v : var) =
    if not (hidden v.vname || (Types.hinted_var v && v.vty <> TAny)) then
      match v.vglobal with
      | None -> add ?owner (where ^ v.vname) v.vname Local v.vty
      | Some m -> if m = md then add v.vname v.vname Global v.vty in
  let body ?owner where stmts =
    List.iter (iter_stmt (fun s -> match s.s with
        | Assign (v, _) | ForRange (v, _, _, _, _) | ForList (v, _, _) | ForIter (v, _, _) -> var ?owner where v
        | _ -> ())) stmts in
  let fn ~is_method (loc : loc) name (params : param list) ret stmts (source : H1.Tree.stmt list) =
    if not (hidden name || String.ends_with ~suffix:Syntax.Iterclass.iterate_name name) then begin
      let where = Printf.sprintf "%d:%d:%s:" loc.line loc.col name in
      List.iter (fun (q : param) ->
          Hashtbl.replace seen (where ^ q.pname, Local) ();
          if not (hidden q.pname && not (String.starts_with ~prefix:"_dyn_" q.pname) || (Types.hinted_var q.pvar && q.pty <> TAny)) then add ~owner:loc (where ^ q.pname) q.pname Parameter q.pty) params;
      let written = match source with st :: _ -> Hashtbl.mem Types.hinted_rets (md, st.sloc) | [] -> true in
      if not ((written && ret <> TAny) || (is_method && Dynamic.dunder_ret name <> None)) then add ~owner:loc where name Result ret
    end;
    body ~owner:loc (Printf.sprintf "%d:%d:%s:" loc.line loc.col name) stmts in
  enter_mod md;
  List.iter (fun (f : func) -> if f.fmod = md && not (Syntax.Complex_forms.is_real f.name) then fn ~is_method:false f.floc_ f.name f.fsig.params f.fsig.ret f.body f.fast.body) (program_funcs p);
  List.iter (fun (m : module_) -> if m.mod_name = md then Option.iter (fun (f : func) -> body "" f.body) m.main) p.modules;
  List.iter (fun (c : cls) ->
      if c.cmod = md then begin
        List.iter (fun (m : meth) -> fn ~is_method:true m.mloc m.mname m.msig.params m.msig.ret m.mbody m.mast.body) c.methods;
        List.iter (fun (f : field) -> if not (Types.hinted_field c f && f.fty <> TAny) then add ~of_class:c.cname (c.cname ^ "." ^ f.fname) f.fname Field f.fty) c.fields
      end) (program_classes p);
  !out

let lines (p : program) =
  List.concat_map (fun (m : module_) -> match Hashtbl.find_opt Log_calls.places m.mod_name with
      | Some (_, _, path) -> Dropped_hints.lines ~file:m.file path
      | None -> []) p.modules @
  (match !Anys.whole_for with
   | why when why <> "" -> [ "every name without a hint is an Any, since no fewer of them would do for: " ^ why ]
   | _ -> []) @
  List.filter_map (fun (m : module_) ->
      if not (is_dynamic m.mod_name) then None
      else begin
        let all = names p m.mod_name in
        let any = List.filter (fun n -> n.ty = TAny) all in
        let partly = List.filter (fun n -> n.ty <> TAny && Types.mentions_any n.ty) all in
        let count k xs = List.length (List.filter (fun n -> n.kind = k) xs) in
        let kinds = List.filter_map (fun k ->
            if count k all = 0 then None else Some (Printf.sprintf "%s %d of %d" (kind_text k) (count k any) (count k all)))
            [ Parameter; Result; Local; Field; Global ] in
        Some (Printf.sprintf "%s: %d names without hints: %d are Any (%s), %d hold Any items" m.file (List.length all) (List.length any)
                (String.concat ", " kinds) (List.length partly))
      end) p.modules
