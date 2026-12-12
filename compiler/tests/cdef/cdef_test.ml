(* SPDX-License-Identifier: MIT *)
(* snakehead.ffi (tier 1 step 1): Cdef's parse of cffi's cdef grammar, and Ffi's reading of
   a build file, on small inputs: what step 1 reads, and the error (its line and its text) for
   each form it does not. A reject program could only show one build file per project; these
   show many. *)

open Semantic

let failures = ref 0

let check name cond =
  if not cond then begin
    incr failures;
    Printf.printf "FAIL %s\n" name
  end

let at = { Syntax.Ast.line = 10; col = 4; end_line = 10; end_col = 4 }

let parse text = Cdef.parse { Cdef.text; at; skip = 3 }

(* the error of [text], as (line, message), or None *)
let error_of f =
  match f () with
  | _ -> None
  | exception Syntax.Diag.Error (loc, msg) -> Some (loc.line, msg)

let contains s sub =
  let n = String.length sub in
  let rec go i = i + n <= String.length s && (String.sub s i n = sub || go (i + 1)) in
  go 0

let rejects name ?line text want =
  match error_of (fun () -> parse text) with
  | None -> check (name ^ ": accepted") false
  | Some (l, msg) ->
    check (Printf.sprintf "%s: %S does not say %S" name msg want) (contains msg want);
    Option.iter (fun line -> check (Printf.sprintf "%s: line %d, not %d" name l line) (l = line)) line

let () =
  let d = parse {|
    /* a comment */ // and another
    typedef uint32_t flags_t;
    int f(int a, int);
    unsigned long long g(void);
    void h(const short s, signed char c, unsigned u, long int l, flags_t fl);
    double k(float, double, _Bool, bool);
    size_t n(ptrdiff_t, intptr_t, uint8_t, int64_t);
  |} in
  let names = List.map (fun (f : Cdef.fn) -> f.name) d.fns in
  check "names" (names = [ "f"; "g"; "h"; "k"; "n" ]);
  let f = List.nth d.fns 0 and g = List.nth d.fns 1 and h = List.nth d.fns 2 and k = List.nth d.fns 3 in
  check "f's types" (List.map (fun (t : Cdef.ctype) -> t.c) f.args = [ "int"; "int" ] && (Option.get f.ret).c = "int");
  check "g's result" ((Option.get g.ret).cpp = "unsigned long long" && g.args = []);
  check "h: void, and the typedef by its name in C, resolved in C++" (h.ret = None
      && List.map (fun (t : Cdef.ctype) -> t.c) h.args = [ "short"; "signed char"; "unsigned int"; "long"; "flags_t" ]
      && (List.nth h.args 4).cpp = "std::uint32_t");
  check "k's kinds" (List.map (fun (t : Cdef.ctype) -> t.kind) k.args = [ KFloat; KFloat; KBool; KBool ]);
  check "line of a declaration" ((List.nth d.fns 0).floc.line = 13);
  check "the typedef, by its base" (List.map (fun (t : Cdef.tdef) -> (t.tname, t.base.c, t.tloc.line)) d.tdefs = [ ("flags_t", "uint32_t", 12) ])

let () =
  rejects "char" "char c(void);" "bytes";
  rejects "pointer" "int f(int *p);" "pointers come step 2";
  rejects "pointer result" "void *f(void);" "pointers";
  rejects "struct" "struct s { int x; };" "struct types come step 2";
  rejects "enum" "enum e { A, B };" "enum types";
  rejects "define" "#define FOO 1" "#define constants come step 2";
  rejects "callback" "int f(int (*cb)(int));" "function pointers and callbacks";
  rejects "extern Python" "extern \"Python\" int cb(int);" "extern \"Python\" callbacks";
  rejects "variadic" "int printf(int, ...);" "variadic functions";
  rejects "array" "int f(int a[4]);" "array parameters";
  rejects "global" "int counter;" "global variables";
  rejects "long double" "long double f(void);" "long double";
  rejects "unknown type" "foo_t f(void);" "unknown type foo_t";
  rejects "ssize_t" "ssize_t f(void);" "ptrdiff_t";
  rejects "empty parameters" "int f();" "f(void)";
  rejects "twice" "int f(void); int f(void);" "declared twice";
  rejects "static" "static int f(void);" "storage classes";
  rejects "no semicolon" "int f(void)" "a ; is missing";
  rejects "signed and unsigned" "signed unsigned f(void);" "both signed and unsigned";
  rejects "line of an error" ~line:12 "\n  int f(void);\n  char g(void);\n" "bytes"

(* -- build files ----------------------------------------------------------------- *)

let dir = Filename.concat (Filename.get_temp_dir_name ()) (Printf.sprintf "cdef_test_%d" (Unix.getpid ()))

let build_file name text =
  if not (Sys.file_exists dir) then Sys.mkdir dir 0o755;
  let p = Filename.concat dir name in
  Out_channel.with_open_bin p (fun oc -> Out_channel.output_string oc text);
  p

let good = {|"""a build file"""
from cffi import FFI

ffibuilder = FFI()
ffibuilder.cdef("""
    int add(int a, int b);
""")
ffibuilder.cdef("typedef double real; real half(real);")
ffibuilder.set_source("pkg._mod", '#include "mod.h"', libraries=["mod"], include_dirs=["inc"], library_dirs=["lib"])

if __name__ == "__main__":
    ffibuilder.compile(verbose=True)
|}

let build_rejects name ?line text want =
  let p = build_file (name ^ "_build.py") text in
  match error_of (fun () -> Ffi.read_build_file p) with
  | None -> check (name ^ ": accepted") false
  | Some (l, msg) ->
    check (Printf.sprintf "%s: %S does not say %S" name msg want) (contains msg want);
    Option.iter (fun line -> check (Printf.sprintf "%s: line %d, not %d" name l line) (l = line)) line

let () =
  let m = Ffi.read_build_file (build_file "good_build.py" good) in
  check "module name" (m.mname = "pkg._mod");
  check "functions of both cdefs" (List.map (fun (f : Cdef.fn) -> f.name) m.fns = [ "add"; "half" ]);
  check "cdef line in the build file" ((List.hd m.fns).floc.line = 6);
  check "keys" (List.map fst m.keys = [ "mod" ]);
  check "include_dirs against the build file's directory" (m.include_dirs = [ Filename.concat dir "inc" ]);
  check "C source" (m.csource = "#include \"mod.h\"");
  let c = Ffi.c_unit m in
  check "C unit checks the header" (contains c "_Static_assert(_Generic(&add, int (*)(int, int): 1, default: 0)");
  check "C unit includes the source" (contains c "#include \"mod.h\"");
  check "C unit checks the typedef" (contains c "_Static_assert(_Generic((real)0, double: 1, default: 0), \"good_build.py:8: the cdef declares typedef double real");
  check "C unit names the line" (contains c "\"good_build.py:6: the cdef declares int (*add)(int, int)");
  check "a one-quote cdef's columns" ((List.nth m.fns 1).floc.col = 38);
  check "looked up: a weak reference, and a stand-in on Windows" (contains c "__attribute__((weakref(\"half\")))"
                                                                  && contains c "/alternatename:half=snakehead_ffi_absent_half")

let () =
  build_rejects "cdef not literal" ~line:3 "from cffi import FFI\nffibuilder = FFI()\nffibuilder.cdef(text)\nffibuilder.set_source(\"m\", \"\")\n" "literal string";
  build_rejects "cdef file" "from cffi import FFI\nffibuilder = FFI()\nffibuilder.cdef(open(\"m.cdef\").read())\n" "a cdef file comes later";
  build_rejects "no set_source" "from cffi import FFI\nffibuilder = FFI()\nffibuilder.cdef(\"int f(void);\")\n" "calls no set_source";
  build_rejects "two set_source" ~line:4 "from cffi import FFI\nffibuilder = FFI()\nffibuilder.set_source(\"m\", \"\")\nffibuilder.set_source(\"n\", \"\")\n" "set_source once";
  build_rejects "sources=" "from cffi import FFI\nffibuilder = FFI()\nffibuilder.set_source(\"m\", \"\", sources=[\"a.c\"])\n" "more C sources come later";
  build_rejects "unknown keyword" "from cffi import FFI\nffibuilder = FFI()\nffibuilder.set_source(\"m\", \"\", frobnicate=1)\n" "has no frobnicate=";
  build_rejects "source not literal" "from cffi import FFI\nffibuilder = FFI()\nffibuilder.set_source(\"m\", src)\n" "literal string";
  build_rejects "bad module name" "from cffi import FFI\nffibuilder = FFI()\nffibuilder.set_source(\"m-x\", \"\")\n" "is not a module name";
  build_rejects "other code" ~line:3 "from cffi import FFI\nffibuilder = FFI()\nimport os\nffibuilder.set_source(\"m\", \"\")\n" "reads it without running it";
  build_rejects "dlopen" ~line:3 "from cffi import FFI\nffibuilder = FFI()\nffibuilder.dlopen(\"x\")\n" "not read by the compiler";
  build_rejects "import cffi" "import cffi\n" "from cffi import FFI";
  build_rejects "FFI before import" "ffibuilder = FFI()\n" "imported first";
  build_rejects "cdef error at its line" ~line:7
    "from cffi import FFI\n\nffibuilder = FFI()\nffibuilder.cdef(\"\"\"\n    int add(int a, int b);\n\n    int *p(void);\n\"\"\")\n" "pointers"

let () =
  if !failures > 0 then (Printf.printf "%d failure(s)\n" !failures; exit 1)
  else print_endline "cdef: ok"
