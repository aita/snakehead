(* SPDX-License-Identifier: MIT *)
(* Enums and Flags in C++ (specification 3.4): the enum class and the helpers generated code
   and the runtime call, written out as C++ text. *)

open Hir
open Cnames
open Comments

(* An Enum's descriptor (N10): a constant next to it, which type() of a member gives and
   reflection reads; the members themselves carry no header. *)
(* what str() and repr() call it: its __name__ *)
let own_name (en : enum_) = Syntax.Nested.own_name en.ename

let descriptor_line (en : enum_) =
  let md = Option.value (Hashtbl.find_opt mod_pynames en.emod) ~default:"__main__" in
  Printf.sprintf "inline constexpr snakehead::Descriptor %s{\"%s\", nullptr, nullptr, \"%s\", snakehead::type_id(\"%s\", \"%s\"), snakehead::Kind::Enum};"
    (Semantic.Names.join (Semantic.Names.cpp en.ename) "type_") en.ename md md en.ename

(* What an Enum with a twin in dynamic code (Semantic.Enum_twins) has beside it *)
let twin (en : enum_) =
  if not (Semantic.Enum_twins.has_twin en) then []
  else [ ""; "// the name dynamic code's members of it are known by (snakehead::dyn::enum_member)";
         Printf.sprintf "inline constexpr const char* enum_twin_(%s) { return %s; }" (enum_cpp en) (c_string (en.emod ^ "." ^ en.ename)) ]

(* An Enum: a C++ enum class of its members in order, its descriptor, and next to it the helpers
   generated code calls (they take the enum type, so Color{} picks the overload)
   and the ones the runtime finds by argument-dependent lookup: to_text (print,
   f-strings), repr_text (in containers, repr()), hash_key and key_equal (dict
   keys, sets). *)
let rec lower_enum src (en : enum_) : C.decl list =
  if is_flag en then lower_flag src en else begin
  need "array";
  need "cstdint";
  need "string";
  let n = enum_cpp en in
  let members = List.map (fun (m, _) -> n ^ "::" ^ Semantic.Names.cpp m) en.members in
  let is_str = match en.members with (_, EStr _) :: _ -> true | _ -> false in
  let values = List.map (function
      | _, EInt k -> int_literal k
      | _, EStr s -> c_string s) en.members in
  let value_text v = if is_str then "snakehead::repr(" ^ v ^ ").text()" else "snakehead::to_text(" ^ v ^ ")" in
  let lines = [
    Printf.sprintf "enum class %s { %s };" n (String.concat ", " (List.map (fun (m, _) -> Semantic.Names.cpp m) en.members));
    descriptor_line en;
    "";
    Printf.sprintf "inline constexpr std::array<%s, %d> enum_members_(%s)" n (List.length members) n;
    "{";
    Printf.sprintf "    return {%s};" (String.concat ", " members);
    "}";
    "";
    Printf.sprintf "inline const char* enum_name_(%s c)" n;
    "{";
    Printf.sprintf "    constexpr const char* names[] = {%s};"
      (String.concat ", " (List.map (fun (m, _) -> c_string m) en.members));
    "    return names[static_cast<int>(c)];";
    "}";
    "";
    Printf.sprintf "inline %s enum_value_(%s c)" (if is_str then "snakehead::str" else "snakehead::Int") n;
    "{";
    Printf.sprintf "    constexpr %s values[] = {%s};" (if is_str then "const char*" else "std::int64_t") (String.concat ", " values);
    "    return values[static_cast<int>(c)];";
    "}";
    "";
    Printf.sprintf "// %s(value): the member's position, -1 for none (then the caller raises ValueError)" en.ename;
    Printf.sprintf "inline int enum_index_(%s, %s value)" n (if is_str then "const snakehead::str&" else "snakehead::Int");
    "{";
    Printf.sprintf "    for (%s c : enum_members_(%s{}))" n n;
    "        if (enum_value_(c) == value)";
    "            return static_cast<int>(c);";
    "    return -1;";
    "}";
    "";
    "// the error's message (not inlined: the error is then reported at the caller's line; the";
    "// caller's line number, unused, keeps two calls from being merged)";
    Printf.sprintf "[[gnu::noinline]] inline const char* enum_missing_(%s, %s value, int)" n (if is_str then "const snakehead::str&" else "snakehead::Int");
    "{";
    "    static std::string message;";
    Printf.sprintf "    message = %s + \" is not a valid %s\";" (value_text "value") en.ename;
    "    return message.c_str();";
    "}";
    "";
    Printf.sprintf "// %s[name]: the member's position, -1 for none (then the caller raises KeyError)" en.ename;
    Printf.sprintf "inline int enum_name_index_(%s, const snakehead::str& name)" n;
    "{";
    Printf.sprintf "    for (%s c : enum_members_(%s{}))" n n;
    "        if (name == enum_name_(c))";
    "            return static_cast<int>(c);" ]
    @ List.concat_map (fun (a, k) ->
        [ Printf.sprintf "    if (name == %s)   // an alias of %s" (c_string a) (fst (List.nth en.members k));
          Printf.sprintf "        return %d;" k ]) en.ealiases
    @ [
    "    return -1;";
    "}";
    "" ]
    @ dunder_protos en
    @ [
    (match (en.estr, en.ekind) with
     | Some f, _ -> Printf.sprintf "inline std::string to_text(%s c) { return %s(c).text(); }  // its __str__" n (func_cpp f)
     | None, EPlain -> Printf.sprintf "inline std::string to_text(%s c) { return std::string(%s) + enum_name_(c); }" n (c_string (own_name en ^ "."))
     | None, _ ->
       Printf.sprintf "inline std::string to_text(%s c) { return snakehead::to_text(enum_value_(c)); }  // str() of an %s member: its value" n
         (if en.ekind = EIntEnum then "IntEnum" else "StrEnum"));
    "" ]
    @ (match en.erepr with
        | Some f -> [ Printf.sprintf "inline std::string repr_text(%s c) { return %s(c).text(); }  // its __repr__" n (func_cpp f) ]
        | None ->
          [ Printf.sprintf "inline std::string repr_text(%s c)" n;
            "{";
            Printf.sprintf "    return std::string(%s) + enum_name_(c) + \": \" + %s + \">\";"
              (c_string ("<" ^ own_name en ^ ".")) (value_text "enum_value_(c)");
            "}" ])
    @ [
    "";
    Printf.sprintf "inline std::uint64_t hash_key(%s c) { return snakehead::hash_key(snakehead::Int(static_cast<int>(c))); }" n;
    Printf.sprintf "inline bool key_equal(%s a, %s b) { return a == b; }" n n;
  ] @ twin en in
  C.DComment (header_comment src ~decorators:[] en.eloc @ doc_comment en.edoc)
  :: List.map (fun l -> if l = "" then C.DBlank else C.DText l) lines
  end

(* Prototypes of an Enum's __str__ and __repr__, which to_text and repr_text call: they are
   defined after the module's other definitions. *)
and dunder_protos (en : enum_) =
  List.map (fun (f : func) -> Printf.sprintf "snakehead::str %s(%s self);" (func_decl_cpp f) (enum_cpp en))
    (Option.to_list en.estr @ Option.to_list en.erepr)

(* A Flag or IntFlag: a C++ enum class whose values are the flags themselves, so that any
   combination is a value of it, with the operators and helpers combinations need. *)
and lower_flag src (en : enum_) : C.decl list =
  need "array";
  need "cstdint";
  need "string";
  need "variant";
  let n = enum_cpp en in
  let value k = match snd (List.nth en.members k) with EInt v -> v | EStr _ -> 0L in
  let canonical = canonical_members en in
  let mask = List.fold_left (fun acc (_, v) -> match v with EInt k -> Int64.logor acc k | EStr _ -> acc) 0L en.members in
  let int_flag = en.ekind = EIntFlag in
  let v64 x = "static_cast<std::int64_t>(" ^ x ^ ")" in
  let all_names = List.map fst en.members in
  let lines = [
    Printf.sprintf "enum class %s : std::int64_t { %s };" n
      (String.concat ", " (List.mapi (fun k (m, _) -> Semantic.Names.cpp m ^ " = " ^ Int64.to_string (value k)) en.members));
    descriptor_line en;
    "";
    "// the members of one bit, which iteration and len() count";
    Printf.sprintf "inline constexpr std::array<%s, %d> enum_members_(%s)" n (List.length canonical) n;
    "{";
    Printf.sprintf "    return {%s};" (String.concat ", " (List.map (fun (m, _) -> n ^ "::" ^ Semantic.Names.cpp m) canonical));
    "}";
    "";
    Printf.sprintf "inline snakehead::Int enum_value_(%s c) { return %s; }" n (v64 "c");
    "";
    "// a member's name, or its members' joined by | (bits no member has as a number); empty for none";
    Printf.sprintf "inline std::string enum_flag_name_(%s c)" n;
    "{";
    Printf.sprintf "    constexpr std::int64_t values[] = {%s};" (String.concat ", " (List.mapi (fun k _ -> Int64.to_string (value k)) en.members));
    Printf.sprintf "    constexpr const char* names[] = {%s};" (String.concat ", " (List.map c_string all_names));
    Printf.sprintf "    return snakehead::flag_name(%s, values, names, %d);" (v64 "c") (List.length en.members);
    "}";
    "";
    Printf.sprintf "inline snakehead::Union<snakehead::str, std::monostate> enum_name_or_none_(%s c)" n;
    "{";
    "    std::string name = enum_flag_name_(c);";
    "    if (name.empty())";
    "        return std::monostate{};";
    "    return snakehead::str(name);";
    "}";
    "";
    (if int_flag then Printf.sprintf "// %s(value): any value of no negative bits, -1 for a negative one (then the caller raises ValueError)" en.ename
     else Printf.sprintf "// %s(value): the value when its bits are members', -1 otherwise (then the caller raises ValueError)" en.ename);
    Printf.sprintf "inline std::int64_t enum_index_(%s, snakehead::Int value)" n;
    "{";
    (if int_flag then "    return value.value() >= 0 ? value.value() : -1;"
     else Printf.sprintf "    return (value.value() & ~std::int64_t{%Ld}) == 0 ? value.value() : -1;" mask);
    "}";
    "";
    "// the error's message (not inlined: the error is then reported at the caller's line; the";
    "// caller's line number, unused, keeps two calls from being merged)";
    Printf.sprintf "[[gnu::noinline]] inline const char* enum_missing_(%s, snakehead::Int value, int)" n;
    "{";
    "    static std::string message;";
    Printf.sprintf "    message = \"<flag %s> invalid value \" + snakehead::to_text(value);" (String.escaped ("'" ^ own_name en ^ "'")) ]
  (* a Flag's (boundary STRICT): CPython's two more lines, the value's bits and the members', as
     its enum.bin() writes them (the sign bit, then as many bits as the wider has) *)
  @ (if int_flag then [] else [
    "    const auto length = [](std::int64_t x) {";
    "        int n = 0;";
    "        for (std::uint64_t m = x < 0 ? 0 - static_cast<std::uint64_t>(x) : static_cast<std::uint64_t>(x); m != 0; m >>= 1)";
    "            ++n;";
    "        return n;";
    "    };";
    "    const auto bits = [&](std::int64_t x, int width) {";
    "        const char sign = x < 0 ? '1' : '0';";
    "        std::string digits;";
    "        for (int k = length(x) - 1; k >= 0; --k)";
    "            digits += ((static_cast<std::uint64_t>(x) >> k) & 1) != 0 ? '1' : '0';";
    "        if (static_cast<int>(digits.size()) < width)";
    "            digits.insert(0, static_cast<std::size_t>(width) - digits.size(), sign);";
    "        return std::string(\"0b\") + sign + ' ' + digits;";
    "    };";
    Printf.sprintf "    const std::int64_t v = value.value(), mask = %Ld;" mask;
    "    const int width = length(v) > length(mask) ? length(v) : length(mask);";
    "    message += \"\\n    given \" + bits(v, width) + \"\\n  allowed \" + bits(mask, width);" ])
  @ [
    "    return message.c_str();";
    "}";
    "";
    Printf.sprintf "// %s[name]: the member's value, -1 for none (then the caller raises KeyError)" en.ename;
    Printf.sprintf "inline std::int64_t enum_name_index_(%s, const snakehead::str& name)" n;
    "{" ]
    @ List.concat_map (fun (m, k) ->
        [ Printf.sprintf "    if (name == %s)" (c_string m); Printf.sprintf "        return %Ld;" k ])
      (List.mapi (fun k (m, _) -> (m, value k)) en.members @ List.map (fun (a, k) -> (a, value k)) en.ealiases)
    @ [
    "    return -1;";
    "}";
    "";
    "// combinations" ]
    @ List.map (fun op ->
        Printf.sprintf "inline %s operator%s(%s a, %s b) { return static_cast<%s>(%s %s %s); }" n op n n n (v64 "a") op (v64 "b"))
      [ "|"; "&"; "^" ]
    @ [
    (if int_flag then
       (* an IntFlag's ~ keeps the bits up to its highest member's or value's *)
       Printf.sprintf "inline %s enum_invert_(%s a) { return static_cast<%s>(snakehead::flag_invert(%s, %Ld)); }" n n n (v64 "a") mask
     else Printf.sprintf "inline %s enum_invert_(%s a) { return static_cast<%s>(%s ^ %Ld); }" n n n (v64 "a") mask);
    Printf.sprintf "inline bool enum_contains_(%s whole, %s part) { return (%s & %s) == %s; }" n n (v64 "whole") (v64 "part") (v64 "part");
    "";
    "// a value's members of one bit in definition order, and its bits (iterating and len() of a value)";
    Printf.sprintf "inline snakehead::list<%s> enum_value_members_(%s v)" n n;
    "{";
    Printf.sprintf "    snakehead::list<%s> out;" n;
    Printf.sprintf "    for (%s c : enum_members_(%s{}))" n n;
    "        if (enum_contains_(v, c))";
    "            out.append(c);";
    "    return out;";
    "}";
    Printf.sprintf "inline snakehead::Int enum_bit_count_(%s v)" n;
    "{";
    "    std::int64_t n = 0;";
    Printf.sprintf "    for (auto bits = static_cast<std::uint64_t>(%s); bits != 0; bits &= bits - 1)" (v64 "v");
    "        ++n;";
    "    return n;";
    "}";
    "" ]
    @ dunder_protos en
    @ [
    (match en.estr with
     | Some f -> Printf.sprintf "inline std::string to_text(%s c) { return %s(c).text(); }  // its __str__" n (func_cpp f)
     | None when int_flag -> Printf.sprintf "inline std::string to_text(%s c) { return snakehead::to_text(enum_value_(c)); }  // str() of an IntFlag value: its value" n
     | None ->
       Printf.sprintf "inline std::string to_text(%s c) { std::string name = enum_flag_name_(c); return name.empty() ? std::string(%s) + snakehead::to_text(enum_value_(c)) + \")\" : std::string(%s) + name; }"
         n (c_string (own_name en ^ "(")) (c_string (own_name en ^ ".")));
    "" ]
    @ (match en.erepr with
        | Some f -> [ Printf.sprintf "inline std::string repr_text(%s c) { return %s(c).text(); }  // its __repr__" n (func_cpp f) ]
        | None ->
          [ Printf.sprintf "inline std::string repr_text(%s c)" n;
            "{";
            "    std::string name = enum_flag_name_(c);";
            Printf.sprintf "    return std::string(%s) + (name.empty() ? \"\" : \".\" + name) + \": \" + snakehead::to_text(enum_value_(c)) + \">\";"
              (c_string ("<" ^ own_name en));
            "}" ])
    @ [
    "";
    (* as the int it reads as, without making one (a value past the small range would allocate) *)
    Printf.sprintf "inline std::uint64_t hash_key(%s c) { return snakehead::hash_key(%s); }" n (v64 "c");
    Printf.sprintf "inline bool key_equal(%s a, %s b) { return a == b; }" n n;
  ] in
  C.DComment (header_comment src ~decorators:[] en.eloc @ doc_comment en.edoc)
  :: List.map (fun l -> if l = "" then C.DBlank else C.DText l) lines
