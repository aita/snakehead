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
  check "f's types" (List.map Cdef.c_name f.args = [ "int"; "int" ] && Cdef.c_name f.ret = "int");
  check "g's result" (Cdef.cpp_name g.ret = "unsigned long long" && g.args = []);
  check "h: void, and the typedef by its name in C, resolved in C++ and in cffi's name" (h.ret.d = Cdef.Void
      && List.map Cdef.c_name h.args = [ "short"; "signed char"; "unsigned int"; "long"; "flags_t" ]
      && Cdef.cpp_name (List.nth h.args 4) = "std::uint32_t" && Cdef.show (List.nth h.args 4) = "uint32_t");
  check "k's kinds" (List.map (fun (t : Cdef.ctype) -> match t.d with Cdef.Scalar (_, _, k) -> k | _ -> KChar) k.args = [ KFloat; KFloat; KBool; KBool ]);
  check "line of a declaration" ((List.nth d.fns 0).floc.line = 13);
  check "the typedef, by its base" (List.map (fun (t : Cdef.tdef) -> (t.tname, Cdef.c_name t.base, t.tloc.line)) d.tdefs = [ ("flags_t", "uint32_t", 12) ])

(* pointers and arrays: a type's three spellings (cffi's name, the cdef's C, C++) *)
let () =
  let d = parse {|
    typedef struct box box;
    typedef ... opaque_t;
    typedef unsigned char byte;
    typedef int (*callback)(int, void *);
    const char *const *f(char *restrict s, const box *b, struct box **c, opaque_t *o);
    void g(int a[4], const byte v[], int m[][3], callback cb, char (*name)(void)), k(FILE *);
  |} in
  let fn n = List.find (fun (f : Cdef.fn) -> f.name = n) d.fns in
  let spelled t = (Cdef.show t, Cdef.c_name t, Cdef.cpp_name t) in
  check "a result" (spelled (fn "f").ret = ("char * *", "const char *const *", "const char *const *"));
  check "f's parameters" (List.map spelled (fn "f").args
                          = [ ("char *", "char *", "char *"); ("struct box *", "const box *", "const void *");
                              ("struct box * *", "struct box **", "void **"); ("opaque_t *", "opaque_t *", "void *") ]);
  check "g's parameters: arrays are pointers" (List.map spelled (fn "g").args
      = [ ("int *", "int *", "int *"); ("unsigned char *", "const byte *", "const unsigned char *"); ("int(*)[3]", "int (*)[3]", "int (*)[3]");
          ("int(*)(int, void *)", "callback", "int (*)(int, void *)"); ("char(*)()", "char (*)(void)", "char (*)(void)") ]);
  check "two declarations in one, and FILE" (List.map Cdef.show (fn "k").args = [ "FILE *" ]);
  let env = Cdef.new_env () in
  ignore (Cdef.parse ~env { Cdef.text = "typedef struct point point_t;"; at; skip = 0 });
  let t text = Cdef.show (Cdef.parse_type env ~at text) in
  check "types in strings" (List.map t [ "int[3]"; "char[]"; "point_t *"; "unsigned  int*"; "int[2][3]"; "char *[0x10]"; "long int" ]
                            = [ "int[3]"; "char[]"; "struct point *"; "unsigned int *"; "int[2][3]"; "char *[16]"; "long" ]);
  let bad name text want =
    match error_of (fun () -> Cdef.parse_type env ~at text) with
    | Some (_, msg) -> check (Printf.sprintf "%s: %S" name msg) (contains msg want)
    | None -> check (name ^ ": accepted") false in
  bad "a name in a type" "int x" "x is not part of a type";
  bad "more than a type" "int *)" "unexpected )";
  bad "unknown" "nope *" "unknown type nope";
  bad "unfinished" "int[" "not finished"

(* structs and unions *)
let () =
  let env = Cdef.new_env () in
  let d = Cdef.parse ~env { Cdef.text = {|
    struct node;
    struct node { int a, *b; char name[4]; struct node *next; int (*call)(struct node *); };
    typedef struct { struct node first; unsigned char tail; } list_t;
    union word { int i; float f; };
    struct part { int id; ...; };
    list_t make(union word w);
  |}; at; skip = 3 } in
  let show (r : Cdef.record) = (r.rname, r.partial, r.union, List.map (fun (f : Cdef.member) -> (f.mname, Cdef.show f.mty)) (Option.get r.members)) in
  check "structs, in order" (List.map show (List.rev env.defined)
      = [ ("struct node", false, false, [ ("a", "int"); ("b", "int *"); ("name", "char[4]"); ("next", "struct node *"); ("call", "int(*)(struct node *)") ]);
          ("list_t", false, false, [ ("first", "struct node"); ("tail", "unsigned char") ]);
          ("union word", false, true, [ ("i", "int"); ("f", "float") ]); ("struct part", true, false, [ ("id", "int") ]) ]);
  let f = List.hd d.fns in
  check "by value" (Cdef.show f.ret = "list_t" && List.map Cdef.show f.args = [ "union word" ] && not (Cdef.unsized f.ret));
  check "sizes known" (Cdef.unsized (Cdef.parse_type env ~at "FILE") && not (Cdef.unsized (Cdef.parse_type env ~at "struct part")))

(* extern "Python" *)
let () =
  let d = parse {|
    extern "Python" int one(int, void *);
    extern "Python" { void two(void); char three(char c); }
    extern "Python+C" int four(void);
    int after(int x);
  |} in
  check "callbacks" (List.map (fun (c : Cdef.callback) -> (c.cfn.name, List.map Cdef.show c.cfn.args, c.exported)) d.callbacks
      = [ ("one", [ "int"; "void *" ], false); ("two", [], false); ("three", [ "char" ], false); ("four", [], true) ]);
  check "a function after them" (List.map (fun (f : Cdef.fn) -> f.name) d.fns = [ "after" ])

(* constants and enums *)
let () =
  let env = Cdef.new_env () in
  let d = Cdef.parse ~env { Cdef.text = {|
    #define A 0x10     /* a comment */
    #define B -3 // another
    #define C ...
    #define HUGE 18446744073709551615
    enum color { RED, GREEN = 5, BLUE, LAST = ..., AFTER, ... };
    typedef enum { UP = -1, DOWN = 'A', SIDE = (1 << 3 | 1) * 2 - ~0, WIDE = A } dir_t;
    enum { LONE = 07u };
    static const int S;
    static const double RATIO;
    static char *const NAME;
    enum color next(enum color c, dir_t d);
  |}; at; skip = 3 } in
  check "constants" (List.map (fun (c : Cdef.const) -> (c.cname, c.value)) d.consts
      = [ ("A", Some 16L); ("B", Some (-3L)); ("C", None); ("HUGE", None); ("RED", Some 0L); ("GREEN", Some 5L); ("BLUE", Some 6L);
          ("LAST", None); ("AFTER", None); ("UP", Some (-1L)); ("DOWN", Some 65L); ("SIDE", Some 19L); ("WIDE", Some 16L);
          ("LONE", Some 7L); ("S", None); ("RATIO", None); ("NAME", None) ]);
  check "constants that are no integers" (List.filter_map (fun (c : Cdef.const) -> Option.map (fun t -> (c.cname, Cdef.show t)) c.ctype) d.consts
      = [ ("RATIO", "double"); ("NAME", "char *") ]);
  check "enums, and whether one is negative" (List.map (fun (e : Cdef.enum_) -> (e.ename, e.signed)) d.enums = [ ("enum color", false); ("dir_t", true) ]);
  let f = List.hd d.fns in
  check "an enum's three spellings" (List.map (fun t -> (Cdef.show t, Cdef.c_name t, Cdef.cpp_name t)) (f.ret :: f.args)
      = [ ("enum color", "enum color", Cdef.enum_int); ("enum color", "enum color", Cdef.enum_int); ("dir_t", "dir_t", "int") ]);
  check "no typedef to check for an anonymous enum" (d.tdefs = []);
  check "an array as long as a constant" (Cdef.show (Cdef.parse_type env ~at "int[BLUE][A]") = "int[6][16]");
  match error_of (fun () -> Cdef.parse_type env ~at "int[C]") with
  | Some (_, msg) -> check "a length only the header knows" (contains msg "must be known when compiling")
  | None -> check "a length only the header knows: accepted" false

let () =
  rejects "define without a value" "#define FOO" "#define FOO has no value";
  rejects "define of an expression" "#define FOO (1 + 2)" "an integer, or ...";
  rejects "define of a string" "#define FOO \"a\"" "an integer, or ...";
  rejects "define twice" "#define A 1\n#define A 1" "declared twice";
  rejects "an enumerator twice" "enum a { X }; enum b { X };" "X is declared twice";
  rejects "an enum not declared" "void f(enum color c);" "enum color is not declared";
  rejects "an unknown constant" "enum a { X = Y };" "Y is not a constant";
  let wide = " has a value past 32 bits: as a type it is not supported (its size is the C compiler's own); write the integer type, int64_t or uint64_t" in
  rejects "a wide enum as a type" "enum a { X, Y = 0x100000000 }; void f(enum a x);" ("enum a" ^ wide);
  rejects "a wide enum in a struct" "enum a { X = -1, Y = 0xFFFFFFFF }; struct s { enum a x; };" ("enum a" ^ wide);
  rejects "a bit field" "struct s { int x : 3; };" "bit fields are not supported";
  rejects "a flexible array" "struct s { int n; int data[]; };" "a flexible array member";
  rejects "an anonymous member" "struct s { struct { int a; } in; };" "an anonymous struct or union inside a struct";
  rejects "a member twice" "struct s { int a; char a; };" "two members a";
  rejects "no members" "struct s { };" "without members";
  rejects "a member of an opaque struct" "struct s { struct t a; };" "whose members the cdef does not declare";
  rejects "a struct twice" "struct s { int a; };\nstruct s { int a; };" ~line:11 "struct s is declared twice";
  rejects "more after ..." "struct s { ...; int a; };" "the last line";
  rejects "a struct that declares nothing" "struct { int a; };" "declares nothing";
  rejects "a pointer to an anonymous struct" "typedef struct { int a; } *p;" "name the struct first";
  rejects "struct by value" "struct s; int f(void); typedef void nothing;" "a typedef of void";
  rejects "function typedef" "typedef int cb(int);" "a typedef of a function type";
  rejects "array of functions" "int (*f[2])(int); int g[2](int);" "global variables";
  rejects "array of unknown lengths" "void f(int a[][]);" "only an array's first length";
  rejects "extern C" "extern \"C\" int cb(int);" "extern \"C\" is not read";
  rejects "extern Python of a variable" "extern \"Python\" int cb;" "declares functions, not int";
  rejects "extern Python not closed" "extern \"Python\" { int cb(int);" "not finished";
  rejects "variadic" "int printf(int, ...);" "variadic functions";
  rejects "global" "int counter;" "global variables";
  rejects "a pointer that may change" "static const char *NAME;" "global variables";
  rejects "a constant struct" "typedef struct { int x; } p; static const p ORIGIN;" "global variables";
  rejects "long double" "long double f(void);" "long double";
  rejects "unknown type" "foo_t f(void);" "unknown type foo_t";
  rejects "ssize_t" "ssize_t f(void);" "ptrdiff_t";
  rejects "empty parameters" "int f();" "f(void)";
  rejects "twice" "int f(void); int f(void);" "declared twice";
  rejects "static" "static int f(void);" "storage classes";
  rejects "no semicolon" "int f(void)" "a ; is missing";
  rejects "signed and unsigned" "signed unsigned f(void);" "both signed and unsigned";
  rejects "line of an error" ~line:12 "\n  int f(void);\n  wchar_t g(void);\n" "wchar_t"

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
  check "C source" (m.csource = Some "#include \"mod.h\"");
  let c = Ffi.c_unit m in
  check "C unit checks the header" (contains c "_Static_assert(_Generic(&add, int (*)(int, int): 1, default: 0)");
  check "C unit includes the source" (contains c "#include \"mod.h\"");
  check "C unit checks the typedef" (contains c "_Static_assert(_Generic((real)0, double: 1, default: 0), \"good_build.py:8: the cdef declares typedef double real");
  check "C unit names the line" (contains c "\"good_build.py:6: the cdef declares int (*add)(int, int)");
  check "a one-quote cdef's columns" ((List.nth m.fns 1).floc.col = 38);
  let p = Ffi.read_build_file (build_file "const_build.py" "from cffi import FFI\nffibuilder = FFI()\nffibuilder.cdef(\"char *f(char *);\")\nffibuilder.set_source(\"m\", \"\")\n") in
  check "a pointer's const, left out or added, as cffi builds it"
    (contains (Ffi.c_unit p) "_Generic(&f, char *(*)(char *): 1, char *(*)(const char *): 1, const char *(*)(char *): 1, const char *(*)(const char *): 1, default: 0)");
  check "looked up: a weak reference, and a stand-in on Windows" (contains c "__attribute__((weakref(\"half\")))"
                                                                  && contains c "/alternatename:half=snakehead_ffi_absent_half")

(* set_source("m", None): the library is the program's to open, and the C unit has the cdef's structs *)
let () =
  let m = Ffi.read_build_file (build_file "dl_build.py"
    "from cffi import FFI\nffibuilder = FFI()\nffibuilder.cdef(\"\"\"typedef uint8_t byte;\nenum e { A, B };\ntypedef struct { byte b; struct t *next; } s;\nstruct t { s in; enum e how; };\nint f(s x, byte y); int g(int); int h(int); struct t k(void);\"\"\")\nffibuilder.set_source(\"m\", None)\n") in
  check "by dlopen" (Ffi.by_dlopen m && not (Ffi.looked_up m));
  check "a wrapper for each type" (List.length (Ffi.callers m) = 3);
  let c = Ffi.c_unit m in
  List.iter (fun want -> check ("no source, C unit: " ^ want) (contains c want))
    [ "typedef struct snakehead_ffi_tag_s s;"; "struct snakehead_ffi_tag_s { uint8_t b; struct t *next; };"; "struct t { s in; unsigned int how; };";
      "const size_t snakehead_ffi_layout_m_s[] = { sizeof(s), offsetof(s, b), offsetof(s, next) };"; "(*(const s*)a0, a1)" ];
  check "no source, C unit: no function's name" (not (contains c "&f"))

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
  build_rejects "no source: a constant" "from cffi import FFI\nffibuilder = FFI()\nffibuilder.cdef(\"#define N ...\")\nffibuilder.set_source(\"m\", None)\n" "the value of N has to be written here";
  build_rejects "no source: a struct" "from cffi import FFI\nffibuilder = FFI()\nffibuilder.cdef(\"struct s { int a; ...; };\")\nffibuilder.set_source(\"m\", None)\n" "struct s leaves members out";
  build_rejects "no source: a callback" "from cffi import FFI\nffibuilder = FFI()\nffibuilder.cdef(\"extern \\\"Python\\\" int f(int);\")\nffibuilder.set_source(\"m\", None)\n" "needs set_source's C source";
  build_rejects "no source: keywords" "from cffi import FFI\nffibuilder = FFI()\nffibuilder.cdef(\"int f(void);\")\nffibuilder.set_source(\"m\", None, libraries=[\"m\"])\n" "takes no keywords";
  build_rejects "import cffi" "import cffi\n" "from cffi import FFI";
  build_rejects "FFI before import" "ffibuilder = FFI()\n" "imported first";
  build_rejects "cdef error at its line" ~line:7
    "from cffi import FFI\n\nffibuilder = FFI()\nffibuilder.cdef(\"\"\"\n    int add(int a, int b);\n\n    int p(int, ...);\n\"\"\")\n" "variadic"

(* two C types never have one name in C++, and an integer past 63 bits is not a negative one *)
let () =
  let names = [ "int *"; "int_P"; "int_UP"; "int **"; "int *[2]"; "int(*)(int)"; "unsigned int"; "unsigned_int"; "unsigned_Sint"; "a"; "a_"; "a_ *"; "a__P"; "a[2]"; "a_A2" ] in
  let mangled = List.map Semantic.Ffi.mangle_type names in
  check "mangled names differ" (List.length (List.sort_uniq compare mangled) = List.length names);
  check "0xFFFFFFFFFFFFFFFF" (Cdef.int_literal "0xFFFFFFFFFFFFFFFF" = None && Cdef.int_literal "0x7fffffffffffffffULL" = Some Int64.max_int)

let () =
  if !failures > 0 then (Printf.printf "%d failure(s)\n" !failures; exit 1)
  else print_endline "cdef: ok"
