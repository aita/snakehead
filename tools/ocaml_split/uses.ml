(* SPDX-License-Identifier: MIT *)
(* What a module's top defines, and which of it each definition uses, from its .cmt, as JSON for split.py *)

open Typedtree

let text = Printf.sprintf "%S"

let () =
  let structure = match (Cmt_format.read_cmt Sys.argv.(1)).cmt_annots with Implementation s -> s | _ -> failwith "not an implementation" in
  let tops : (string, string) Hashtbl.t = Hashtbl.create 999 in   (* by the unique name *)
  let defined (vb : value_binding) = match vb.vb_pat.pat_desc with
    | Tpat_var (id, _, _) | Tpat_alias (_, id, _, _) -> Some id
    | _ -> None in
  let note item = match item.str_desc with
    | Tstr_value (_, vbs) -> List.iter (fun vb -> Option.iter (fun id -> Hashtbl.replace tops (Ident.unique_name id) (Ident.name id)) (defined vb)) vbs
    | _ -> () in
  List.iter note structure.str_items;
  let used visit =
    let found = Hashtbl.create 16 in
    let expr self (e : expression) =
      (match e.exp_desc with
       | Texp_ident (Path.Pident id, _, _) -> Option.iter (fun n -> Hashtbl.replace found n ()) (Hashtbl.find_opt tops (Ident.unique_name id))
       | _ -> ());
      Tast_iterator.default_iterator.expr self e in
    visit { Tast_iterator.default_iterator with expr };
    String.concat "," (List.sort compare (Hashtbl.fold (fun n () l -> text n :: l) found [])) in
  let part ?(makes = []) ?(types = []) ~item ~recursive ~name ~(loc : Location.t) ~uses () =
    Printf.printf "{\"item\":%d,\"rec\":%b,\"name\":%s,\"start\":%d,\"end\":%d,\"uses\":[%s],\"makes\":[%s],\"types\":[%s]},\n" item recursive (text name)
      loc.loc_start.pos_cnum loc.loc_end.pos_cnum uses (String.concat "," (List.map text makes)) (String.concat "," (List.map text types)) in
  (* the names of types, constructors, fields, exceptions and modules *)
  let made item = match item.str_desc with
    | Tstr_type (_, types) ->
      List.concat_map (fun t ->
          t.typ_name.txt :: (match t.typ_kind with
              | Ttype_variant cs -> List.map (fun c -> c.cd_name.txt) cs
              | Ttype_record fs -> List.map (fun f -> f.ld_name.txt) fs
              | _ -> [])) types
    | Tstr_exception e -> [ e.tyexn_constructor.ext_name.txt ]
    | Tstr_module { mb_name = { txt = Some n; _ }; _ } -> [ n ]
    | _ -> [] in
  let types item = match item.str_desc with Tstr_type (_, types) -> List.map (fun t -> t.typ_name.txt) types | _ -> [] in
  print_string "[";
  List.iteri (fun i item ->
      match item.str_desc with
      | Tstr_value (r, vbs) ->
        List.iter (fun vb ->
            part ~item:i ~recursive:(r = Recursive) ~name:(match defined vb with Some id -> Ident.name id | None -> "") ~loc:vb.vb_loc
              ~uses:(used (fun it -> it.expr it vb.vb_expr)) ()) vbs
      | _ -> part ~makes:(made item) ~types:(types item) ~item:i ~recursive:false ~name:"" ~loc:item.str_loc ~uses:(used (fun it -> it.structure_item it item)) ()) structure.str_items;
  print_string "null]\n"
