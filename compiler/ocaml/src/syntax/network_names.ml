(* SPDX-License-Identifier: MIT *)
(* Names of the standard library's servers and clients that a program's source is read otherwise for:

   - http.client.HTTPSConnection, http.server.HTTPSServer and ThreadingHTTPSServer are in the module _http_tls, which imports ssl: a program that names
     none of them (and does not import ssl or urllib.request) is not linked with OpenSSL (docs/design/socket.md);
   - class S(ThreadingMixIn, Server), socketserver's mixin before a server, is a class below one that has the mixin's methods written
     into it, as the mixin of another module is not copied (Several_bases). *)

module A = Ast
module W = Ast_walk

let tls_module = "_http_tls"
let tls = [ ("http.client", [ "HTTPSConnection" ]); ("http.server", [ "HTTPSServer"; "ThreadingHTTPSServer" ]) ]
let hidden n = "_snk_tls_" ^ n

(* What the names of the module mean: its own name for a module (`hc`, `http.client`), and for what is imported from one *)
type names = { modules : (string * string) list; given : (string * (string * string)) list }

let names_of (body : A.stmt list) =
  let wanted = "socketserver" :: List.map fst tls in
  let modules = ref [] and given = ref [] in
  let rec stmt (s : A.stmt) =
    (match s.s with
     | A.Import aliases ->
       List.iter (fun (a : A.alias) ->
           if List.mem a.aname wanted then modules := (Option.value a.asname ~default:a.aname, a.aname) :: !modules) aliases
     | A.ImportFrom (Some m, aliases, 0) ->
       List.iter (fun (a : A.alias) ->
           let n = Option.value a.asname ~default:a.aname in
           if List.mem (m ^ "." ^ a.aname) wanted then modules := (n, m ^ "." ^ a.aname) :: !modules
           else if List.mem m wanted then given := (n, (m, a.aname)) :: !given) aliases
     | A.FunctionDef f -> List.iter stmt f.body
     | A.ClassDef c -> List.iter stmt c.cbody
     | _ -> ());
    List.iter (List.iter stmt) (W.blocks s) in
  List.iter stmt body;
  { modules = !modules; given = !given }

(* The module and the name that [e] is, where it is one of those *)
let meant names (e : A.expr) = match e.desc with
  | A.Name n -> List.assoc_opt n names.given
  | A.Attribute (b, n) -> Option.bind (W.dotted_name b) (fun path -> Option.map (fun m -> (m, n)) (List.assoc_opt path names.modules))
  | _ -> None

(* ThreadingMixIn's part of a class (stdlib/socketserver.py) *)
let mixin = "\
class _snk_mixed:
    daemon_threads = False
    block_on_close = True

    def process_request_thread(self, request: Any, client_address: Any) -> None:
        _snk_thread(self, request, client_address)

    def process_request(self, request: Any, client_address: Any) -> None:
        _snk_start(self, request, client_address)

    def server_close(self) -> None:
        super().server_close()
        _snk_join(self)
"

let module_ (m : A.module_) : A.module_ =
  let names = names_of m.body in
  if names.modules = [] && names.given = [] then m
  else begin
    let used = ref [] and mixed = ref false in
    (* the names of a module that has them apart *)
    let rec imports (body : A.stmt list) = List.concat_map (fun (s : A.stmt) ->
        match s.s with
        | A.ImportFrom (Some from, aliases, 0) when List.mem_assoc from tls ->
          let ours, rest = List.partition (fun (a : A.alias) -> List.mem a.aname (List.assoc from tls)) aliases in
          (if rest = [] then [] else [ { s with s = A.ImportFrom (Some from, rest, 0) } ])
          @ (if ours = [] then [] else [ { s with s = A.ImportFrom (Some tls_module, ours, 0) } ])
        | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = imports f.body } } ]
        | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = imports c.cbody } } ]
        | _ -> [ W.map_blocks imports s ]) body in
    let expr (e : A.expr) = match e.desc, meant names e with
      | A.Attribute _, Some (from, n) when (match List.assoc_opt from tls with Some ns -> List.mem n ns | None -> false) ->
        if not (List.mem n !used) then used := n :: !used;
        { e with desc = A.Name (hidden n) }
      | _ -> e in
    let is_mixin e = meant names e = Some ("socketserver", "ThreadingMixIn") in
    let rec classes (body : A.stmt list) = List.concat_map (fun (s : A.stmt) ->
        match s.s with
        | A.ClassDef ({ bases = first :: (_ :: _ as others); _ } as c) when is_mixin first ->
          mixed := true;
          let name = "_snk_threading_" ^ c.cname in
          let own = match (Parse.module_ (String.make (max 0 (s.sloc.line - 1)) '\n' ^ mixin)).body with
            | [ { s = A.ClassDef k; _ } ] -> (* (on the line above: the class below it names it on its own) *)
              { A.s = A.ClassDef { k with cname = name; bases = others }; sloc = { s.sloc with line = s.sloc.line - 1; end_line = s.sloc.line - 1; end_col = s.sloc.col } }
            | _ -> assert false in
          [ own; { s with s = A.ClassDef { c with bases = [ { first with desc = A.Name name } ]; cbody = classes c.cbody } } ]
        | A.FunctionDef f -> [ { s with s = A.FunctionDef { f with body = classes f.body } } ]
        | A.ClassDef c -> [ { s with s = A.ClassDef { c with cbody = classes c.cbody } } ]
        | _ -> [ W.map_blocks classes s ]) body in
    let body = classes (List.map (Ctxmgr.map_stmt expr) (imports m.body)) in
    let body = List.fold_left (fun body n -> Implicit_import.add ~m:tls_module ~as_:(hidden n) n body) body !used in
    let body = if not !mixed then body
      else
        List.fold_left (fun body n -> Implicit_import.add ~m:"socketserver" n body)
          (if Implicit_import.binds "Any" body then body else Implicit_import.add ~m:"typing" "Any" body) [ "_snk_join"; "_snk_start"; "_snk_thread" ] in
    { A.body = body }
  end
