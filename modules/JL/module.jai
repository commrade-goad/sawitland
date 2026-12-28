// JL: a small embeddable lisp, a Jai port of fe (https://github.com/rxi/fe).
//
// The language is fe's, plus: > >= % concat, quasiquote (` , ,@), gensym,
// cached macro expansions, tail-call optimization, immutable quoted pairs,
// typed pointers with optional finalizers, line numbers with backtraces, and
// round-trip string escaping. Unlike fe, the heap, the root stack and strings
// grow as needed, errors are returned instead of exiting, and runaway scripts
// are stopped.
//
//     jl: Jl;
//     jl_init(*jl);
//     jl_define(*jl, "hello", (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
//         print("hello %\n", jl_to_string(jl, jl_next_arg(jl, *args)));
//         return jl_nil(jl);
//     });
//     result, ok := jl_run(*jl, "(hello \"world\")");
//     if !ok  print("%\n", jl.error);
//
// The collector only sees objects reachable from globals, jl_protect, or the root
// stack. Everything allocated is pushed on that stack; a long loop in the host
// should jl_save and jl_restore around each turn.

#import "Basic";
#import "String";
#import "Hash_Table";
#import "Math";

Jl_Type :: enum u8 { NIL; FREE; PAIR; NUMBER; SYMBOL; STRING; FUNC; MACRO; PRIM; NATIVE; POINTER; }

// `args` are already evaluated. Call jl_fail to report an error.
Jl_Native :: #type (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object;

// Runs during GC sweep or jl_deinit; must not allocate JL objects or call jl_run/jl_apply.
Jl_Finalizer :: #type (jl: *Jl, data: *void);

Jl_Trace_Frame :: struct {
    line: s32;
    name: string;
}

Jl_Object :: struct {
    type:      Jl_Type;
    marked:    bool;
    immutable: bool;  // Set on quoted literal pairs so setcar/setcdr cannot mutate code.
    keyword:   bool;  // Leading ':' with length > 1; self-evaluating and unassignable.
    line:      s32;   // Where a pair was read from, for error messages.

    union {
        pair:    struct { car, cdr: *Jl_Object; };  // Also FUNC and MACRO: (env params body...).
        number:  float64;
        text:    string;
        symbol:  struct { name: string; value: *Jl_Object; };
        native:  struct { procedure: Jl_Native; data: *void; };
        prim:    Jl_Prim;
        pointer: struct { data: *void; type: *Type_Info; finalizer: Jl_Finalizer; };
        next:    *Jl_Object;  // FREE
    }
}

Jl :: struct {
    allocator: Allocator;

    block_size := 1024;        // Objects added at a time; set before jl_init.
    max_depth  := 2000;        // Limits non-tail native recursion; frames are large in debug builds.
    max_steps  := 20_000_000;  // Per jl_run or jl_apply.
    max_trace  := 16;          // Stack frames recorded when an error unwinds.

    // Bytes, 0 for no limit.
    max_string  := 0;          // One string, which also bounds what concat and print build.
    max_strings := 0;          // All the strings alive at once.

    // Where (print ...) goes.
    output: (text: string) = jl_write_stderr;

    failed: bool;
    error:  string;
    trace:  [..] Jl_Trace_Frame;

    // Internal.
    blocks:      [..] *Jl_Object;
    free_list:   *Jl_Object;
    free_count:  int;
    string_bytes: int;
    roots:       [..] *Jl_Object;
    protected:   [..] *Jl_Object;
    mark_stack:  [..] *Jl_Object;
    symbols:     Table(string, *Jl_Object);
    macro_cache: Table(*Jl_Object, Macro_Cache_Entry);
    nil_object:  Jl_Object;
    // Also nil to JL code. A host that serializes can tell them apart.
    false_object: Jl_Object;
    empty_object: Jl_Object;
    true_symbol: *Jl_Object;
    sym_quote:            *Jl_Object;
    sym_list:             *Jl_Object;
    sym_quasiquote:       *Jl_Object;
    sym_unquote:          *Jl_Object;
    sym_unquote_splicing: *Jl_Object;
    gensym_counter: int;
    line:  s32;
    depth: int;
    steps: int;
}

jl_init :: (jl: *Jl) {
    if !jl.allocator.proc  jl.allocator = context.allocator;
    jl.trace.allocator       = jl.allocator;
    jl.blocks.allocator      = jl.allocator;
    jl.roots.allocator       = jl.allocator;
    jl.protected.allocator   = jl.allocator;
    jl.mark_stack.allocator  = jl.allocator;
    jl.symbols.allocator     = jl.allocator;
    jl.macro_cache.allocator = jl.allocator;
    jl.nil_object.marked     = true;
    jl.false_object.marked   = true;
    jl.empty_object.marked   = true;

    jl.true_symbol = jl_symbol(jl, "t");
    jl_set(jl, jl.true_symbol, jl.true_symbol);

    jl.sym_quote            = jl_symbol(jl, "quote");
    jl.sym_list             = jl_symbol(jl, "list");
    jl.sym_quasiquote       = jl_symbol(jl, "quasiquote");
    jl.sym_unquote          = jl_symbol(jl, "unquote");
    jl.sym_unquote_splicing = jl_symbol(jl, "unquote-splicing");

    for PRIM_NAMES {
        object := alloc(jl, .PRIM);
        object.prim = xx it_index;
        jl_set(jl, jl_symbol(jl, it), object);
    }
    jl.roots.count = 0;
}

jl_deinit :: (jl: *Jl) {
    for jl.blocks {
        for i: 0..jl.block_size-1  release(jl, *it[i]);
        free(it,, jl.allocator);
    }
    for jl.trace  free(it.name,, jl.allocator);
    array_reset(*jl.trace);
    array_reset(*jl.blocks);
    array_reset(*jl.roots);
    array_reset(*jl.protected);
    array_reset(*jl.mark_stack);
    deinit(*jl.macro_cache);
    deinit(*jl.symbols);
    free(jl.error,, jl.allocator);
}

// Values

jl_nil :: (jl: *Jl) -> *Jl_Object {
    return *jl.nil_object;
}

jl_is_nil :: (object: *Jl_Object) -> bool {
    return object.type == .NIL;
}

jl_bool :: (jl: *Jl, value: bool) -> *Jl_Object {
    return ifx value then jl.true_symbol else *jl.false_object;
}

jl_is_false :: (jl: *Jl, object: *Jl_Object) -> bool {
    return object == *jl.false_object;
}

// nil that stands for a list with nothing in it.
jl_empty_list :: (jl: *Jl) -> *Jl_Object {
    return *jl.empty_object;
}

jl_is_empty_list :: (jl: *Jl, object: *Jl_Object) -> bool {
    return object == *jl.empty_object;
}

jl_cons :: (jl: *Jl, car: *Jl_Object, cdr: *Jl_Object) -> *Jl_Object {
    object := alloc(jl, .PAIR, car, cdr);
    object.pair.car = car;
    object.pair.cdr = cdr;
    return object;
}

jl_number :: (jl: *Jl, value: float64) -> *Jl_Object {
    object := alloc(jl, .NUMBER);
    object.number = value;
    return object;
}

// The string is copied. Over a limit it fails and the result is "".
jl_string :: (jl: *Jl, value: string) -> *Jl_Object {
    text := value;
    if jl.max_string && text.count > jl.max_string {
        fail_long_string(jl);
        text = "";
    }
    if jl.max_strings && jl.string_bytes + text.count > jl.max_strings {
        collect(jl, null, null);  // Some of the total may be garbage.
        if jl.string_bytes + text.count > jl.max_strings {
            jl_fail(jl, "strings take more than % bytes", jl.max_strings);
            text = "";
        }
    }
    object := alloc(jl, .STRING);
    object.text = copy_string(text,, jl.allocator);
    jl.string_bytes += text.count;
    return object;
}

jl_pointer :: (jl: *Jl, value: *void, type: *Type_Info = null, finalizer: Jl_Finalizer = null) -> *Jl_Object {
    object := alloc(jl, .POINTER);
    object.pointer.data      = value;
    object.pointer.type      = type;
    object.pointer.finalizer = finalizer;
    return object;
}

jl_symbol :: (jl: *Jl, name: string) -> *Jl_Object {
    existing, found := table_find(*jl.symbols, name);
    if existing  return found;

    object := alloc(jl, .SYMBOL);
    object.symbol.name  = copy_string(name,, jl.allocator);
    if name.count > 1 && name[0] == #char ":" {
        object.keyword      = true;
        object.symbol.value = object;
    } else {
        object.symbol.value = jl_nil(jl);
    }
    table_set(*jl.symbols, object.symbol.name, object);  // Symbols live as long as `jl`.
    return object;
}

jl_set :: (jl: *Jl, symbol: *Jl_Object, value: *Jl_Object) {
    if !check(jl, symbol, .SYMBOL)  return;
    if symbol.keyword {
        jl_fail(jl, "cannot set keyword %", symbol.symbol.name);
        return;
    }
    symbol.symbol.value = value;
}

jl_define :: (jl: *Jl, name: string, procedure: Jl_Native, data: *void = null) {
    save := jl_save(jl);
    object := alloc(jl, .NATIVE);
    object.native.procedure = procedure;
    object.native.data      = data;
    jl_set(jl, jl_symbol(jl, name), object);
    jl_restore(jl, save);
}

// Keeps an object alive for as long as `jl`.
jl_protect :: (jl: *Jl, object: *Jl_Object) {
    array_add(*jl.protected, object);
}

jl_save :: (jl: *Jl) -> int {
    return jl.roots.count;
}

jl_restore :: (jl: *Jl, count: int) {
    jl.roots.count = count;
}

jl_car :: (jl: *Jl, object: *Jl_Object) -> *Jl_Object {
    if object.type == .NIL || !check(jl, object, .PAIR)  return jl_nil(jl);
    return object.pair.car;
}

jl_cdr :: (jl: *Jl, object: *Jl_Object) -> *Jl_Object {
    if object.type == .NIL || !check(jl, object, .PAIR)  return jl_nil(jl);
    return object.pair.cdr;
}

jl_next_arg :: (jl: *Jl, args: **Jl_Object) -> *Jl_Object {
    list := args.*;
    if list.type != .PAIR {
        jl_fail(jl, ifx list.type == .NIL then "too few arguments" else "dotted pair in argument list");
        return jl_nil(jl);
    }
    args.* = list.pair.cdr;
    return list.pair.car;
}

jl_to_number :: (jl: *Jl, object: *Jl_Object) -> float64 {
    if !check(jl, object, .NUMBER)  return 0;
    return object.number;
}

// The text of a string or the name of a symbol (leading ':' stripped for keywords), valid while the object is.
jl_to_string :: (jl: *Jl, object: *Jl_Object) -> string {
    if object.type == .SYMBOL {
        if object.keyword  return slice(object.symbol.name, 1, object.symbol.name.count - 1);
        return object.symbol.name;
    }
    if !check(jl, object, .STRING)  return "";
    return object.text;
}

jl_to_pointer :: (jl: *Jl, object: *Jl_Object, expected: *Type_Info = null) -> *void {
    if !check(jl, object, .POINTER)  return null;
    if expected && object.pointer.type != expected {
        jl_fail(jl, "expected pointer of type %, got %", pointer_type_name(expected), pointer_type_name(object.pointer.type));
        return null;
    }
    return object.pointer.data;
}

jl_fail :: (jl: *Jl, format: string, args: .. Any) {
    if jl.failed  return;  // The first error is the useful one.
    jl.failed = true;

    message := tprint(format, ..args);
    free(jl.error,, jl.allocator);
    if jl.line  jl.error = sprint("line %: %", jl.line, message,, jl.allocator);
    else        jl.error = copy_string(message,, jl.allocator);
}

jl_write_error :: (builder: *String_Builder, jl: *Jl) {
    append(builder, jl.error);
    for jl.trace {
        if it.line  print_to_builder(builder, "\n  line %: %", it.line, it.name);
        else        print_to_builder(builder, "\n  %", it.name);
    }
}

// Running

Jl_Reader :: struct {
    text: string;
    at:   int;
    line: s32 = 1;
}

// The next expression, or null at the end of the text.
jl_read :: (jl: *Jl, reader: *Jl_Reader) -> *Jl_Object {
    object := read(jl, reader, 0);
    if object == *close_paren {
        jl_fail(jl, "stray ')'");
        return null;
    }
    if object == *close_bracket {
        jl_fail(jl, "stray ']'");
        return null;
    }
    if object == *close_brace {
        jl_fail(jl, "stray '}'");
        return null;
    }
    return object;
}

jl_eval :: (jl: *Jl, object: *Jl_Object) -> *Jl_Object {
    return eval(jl, object, jl_nil(jl), null);
}

// Evaluates every expression in `source`. The result is valid until the next allocation.
jl_run :: (jl: *Jl, source: string) -> result: *Jl_Object, success: bool {
    save := jl_save(jl);
    result, ok := jl_run_keep(jl, source);
    jl_restore(jl, save);
    return result, ok;
}

// Same as jl_run, except `result` stays pushed on jl.roots until the caller calls jl_restore.
jl_run_keep :: (jl: *Jl, source: string) -> result: *Jl_Object, success: bool {
    reset_error(jl);
    reader := Jl_Reader.{text = source};
    result := jl_nil(jl);
    save   := jl_save(jl);
    while !jl.failed {
        jl_restore(jl, save);
        jl.line = reader.line;
        expression := jl_read(jl, *reader);
        if !expression  break;
        result = jl_eval(jl, expression);
    }
    jl_restore(jl, save);
    push(jl, result);
    return result, !jl.failed;
}

// Calls a function or native with a list of already evaluated arguments.
// The result is valid until the next allocation.
jl_apply :: (jl: *Jl, function: *Jl_Object, args: *Jl_Object) -> result: *Jl_Object, success: bool {
    save := jl_save(jl);
    result, ok := jl_apply_keep(jl, function, args);
    jl_restore(jl, save);
    return result, ok;
}

// Same as jl_apply, except `result` stays pushed on jl.roots until the caller calls jl_restore.
jl_apply_keep :: (jl: *Jl, function: *Jl_Object, args: *Jl_Object) -> result: *Jl_Object, success: bool {
    reset_error(jl);
    save := jl_save(jl);
    push(jl, function);
    push(jl, args);
    result := jl_nil(jl);
    if function.type == {
        case .NATIVE;  result = function.native.procedure(jl, args, function.native.data);
        case .FUNC;    result = call_function(jl, function, args);
        case;          jl_fail(jl, "cannot call a %", type_name(function.type));
    }
    jl_restore(jl, save);
    push(jl, result);
    return result, !jl.failed;
}

// Printing

// With a `limit`, stops soon after the builder is longer than that. Lists that share
// their tails print exponentially otherwise.
jl_write :: (builder: *String_Builder, object: *Jl_Object, quoted := false, depth := 0, limit := 0) {
    if limit && builder_string_length(builder) > limit  return;
    if object.type == {
        case .NIL;     append(builder, "nil");
        case .NUMBER;  print_to_builder(builder, "%", object.number);
        case .SYMBOL;  append(builder, object.symbol.name);
        case .STRING;
        if !quoted {
            append(builder, object.text);
            return;
        }
        append(builder, "\"");
        for 0..object.text.count-1 {
            c := object.text[it];
            if c == {
                case #char "\\";  append(builder, "\\\\");
                case #char "\"";  append(builder, "\\\"");
                case #char "\n";  append(builder, "\\n");
                case #char "\r";  append(builder, "\\r");
                case #char "\t";  append(builder, "\\t");
                case;             append(builder, slice(object.text, it, 1));
            }
        }
        append(builder, "\"");
        case .PAIR;
        if depth > 64 {  // setcar and setcdr can make loops.
            append(builder, "(...)");
            return;
        }
        append(builder, "(");
        rest  := object;
        count := 0;
        while rest.type == .PAIR && count < 1000 {
            if limit && builder_string_length(builder) > limit  return;
            if count  append(builder, " ");
            jl_write(builder, rest.pair.car, true, depth + 1, limit);
            rest = rest.pair.cdr;
            count += 1;
        }
        if rest.type != .NIL {
            append(builder, " . ");
            if rest.type == .PAIR  append(builder, "...");
            else                   jl_write(builder, rest, true, depth + 1, limit);
        }
        append(builder, ")");
        case .POINTER;
        if object.pointer.type  print_to_builder(builder, "[pointer % %]", pointer_type_name(object.pointer.type), object.pointer.data);
        else                    print_to_builder(builder, "[pointer %]", object.pointer.data);
        case;
        print_to_builder(builder, "[% %]", type_name(object.type), cast(*void) object);
    }
}

jl_write_stderr :: (text: string) {
    write_string(text, to_standard_error = true);
}

jl_to_key :: (jl: *Jl, obj: *Jl_Object) -> string {
    if obj.type == .SYMBOL && obj.keyword {
        return slice(obj.symbol.name, 1, obj.symbol.name.count - 1);
    }
    if obj.type == .SYMBOL  jl_fail(jl, "expected keyword like :%, got %", obj.symbol.name, obj.symbol.name);
    else                    jl_fail(jl, "expected keyword");
    return "";
}

#scope_file

Macro_Cache_Entry :: struct {
    macro:     *Jl_Object;
    expansion: *Jl_Object;
}

Jl_Prim :: enum u8 {
    LET; SET; IF; FN; MAC; WHILE; QUOTE; QUASIQUOTE; AND; OR; DO; CONS; CAR; CDR; SETCAR; SETCDR;
    LIST; NOT; IS; ATOM; GENSYM; PRINT; LT; LTE; GT; GTE; ADD; SUB; MUL; DIV; MOD; CONCAT; PRINTF; SPRINTF;
}

PRIM_NAMES :: string.[
    "let", "=", "if", "fn", "mac", "while", "quote", "quasiquote", "and", "or", "do", "cons", "car", "cdr", "setcar", "setcdr",
    "list", "not", "is", "atom", "gensym", "print", "<", "<=", ">", ">=", "+", "-", "*", "/", "%", "concat", "printf", "sprintf",
];

close_paren:   Jl_Object;  // What read returns for ")".
close_bracket: Jl_Object;  // What read returns for "]".
close_brace:   Jl_Object;  // What read returns for "}".

reset_error :: (jl: *Jl) {
    jl.failed = false;
    jl.steps  = 0;
    jl.depth  = 0;
    jl.line   = 0;
    for jl.trace  free(it.name,, jl.allocator);
    jl.trace.count = 0;
}

record_trace :: (jl: *Jl, call_obj: *Jl_Object, callee: *Jl_Object = null) {
    if !jl.failed || jl.trace.count >= jl.max_trace  return;
    name := "<expr>";
    head := callee;
    if !head && call_obj.type == .PAIR  head = call_obj.pair.car;
    if head {
        if head.type      == .SYMBOL name = head.symbol.name;
        else if head.type == .PAIR   name = "<fn>";
    }
    line := ifx call_obj.type == .PAIR then call_obj.line else jl.line;
    array_add(*jl.trace, .{line = line, name = copy_string(name,, jl.allocator)});
}

type_name :: (type: Jl_Type) -> string {
    names := string.["nil", "free", "pair", "number", "symbol", "string", "function", "macro", "primitive",
                     "native function", "pointer"];
    return names[cast(int) type];
}

pointer_type_name :: (info: *Type_Info) -> string {
    if !info  return "untyped";
    if info.type == .STRUCT  return (cast(*Type_Info_Struct) info).name;
    return "typed";
}

check :: (jl: *Jl, object: *Jl_Object, type: Jl_Type) -> bool {
    if object.type == type  return true;
    jl_fail(jl, "expected %, got %", type_name(type), type_name(object.type));
    return false;
}

// Memory

push :: (jl: *Jl, object: *Jl_Object) {
    array_add(*jl.roots, object);
}

// `keep_a` and `keep_b` are about to be stored in the new object, so must survive a collection.
alloc :: (jl: *Jl, type: Jl_Type, keep_a: *Jl_Object = null, keep_b: *Jl_Object = null) -> *Jl_Object {
    if !jl.free_list {
        collect(jl, keep_a, keep_b);
        // Grows when a collection frees little, so it does not collect on every allocation.
        if jl.free_count <= jl.blocks.count * jl.block_size / 4  add_block(jl);
    }
    object := jl.free_list;
    jl.free_list   = object.next;
    jl.free_count -= 1;

    memset(object, 0, size_of(Jl_Object));
    object.type = type;
    push(jl, object);
    return object;
}

add_block :: (jl: *Jl) {
    block := cast(*Jl_Object) alloc(jl.block_size * size_of(Jl_Object),, jl.allocator);
    array_add(*jl.blocks, block);
    for i: 0..jl.block_size-1 {
        object := *block[i];
        memset(object, 0, size_of(Jl_Object));
        object.type  = .FREE;
        object.next  = jl.free_list;
        jl.free_list = object;
    }
    jl.free_count += jl.block_size;
}

release :: (jl: *Jl, object: *Jl_Object) {
    if object.type == .STRING {
        jl.string_bytes -= object.text.count;
        free(object.text,, jl.allocator);
    }
    if object.type == .SYMBOL   free(object.symbol.name,, jl.allocator);
    if object.type == .POINTER && object.pointer.finalizer {
        object.pointer.finalizer(jl, object.pointer.data);
    }
}

mark :: (jl: *Jl, first: *Jl_Object) {
    if !first  return;
    // Its own stack, so a long list cannot overflow ours.
    array_add(*jl.mark_stack, first);
    while jl.mark_stack.count {
        object := pop(*jl.mark_stack);
        if object.marked  continue;
        object.marked = true;
        if object.type == {
            case .PAIR; #through;
            case .FUNC; #through;
            case .MACRO;
            array_add(*jl.mark_stack, object.pair.car);
            array_add(*jl.mark_stack, object.pair.cdr);
            case .SYMBOL;
            array_add(*jl.mark_stack, object.symbol.value);
        }
    }
}

mark_immutable :: (jl: *Jl, first: *Jl_Object) {
    if first.type != .PAIR || first.immutable  return;
    array_add(*jl.mark_stack, first);
    while jl.mark_stack.count {
        object := pop(*jl.mark_stack);
        if object.type != .PAIR || object.immutable  continue;
        object.immutable = true;
        array_add(*jl.mark_stack, object.pair.car);
        array_add(*jl.mark_stack, object.pair.cdr);
    }
}

collect :: (jl: *Jl, keep_a: *Jl_Object, keep_b: *Jl_Object) {
    mark(jl, keep_a);
    mark(jl, keep_b);
    for jl.roots      mark(jl, it);
    for jl.protected  mark(jl, it);
    for jl.symbols    mark(jl, it);

    // Keep cached macro expansions alive as long as both call site and macro survive.
    while jl.macro_cache.count {
        marked_more := false;
        for entry, key: jl.macro_cache {
            if key.marked && entry.macro.marked && !entry.expansion.marked {
                mark(jl, entry.expansion);
                marked_more = true;
            }
        }
        if !marked_more  break;
    }

    // Drop entries whose call site or macro object became unreachable.
    dead := 0;
    for entry, key: jl.macro_cache {
        if !key.marked || !entry.macro.marked  dead += 1;
    }
    if dead {
        new_cache: Table(*Jl_Object, Macro_Cache_Entry);
        new_cache.allocator = jl.allocator;
        for entry, key: jl.macro_cache {
            if key.marked && entry.macro.marked {
                table_set(*new_cache, key, entry);
            }
        }
        deinit(*jl.macro_cache);
        jl.macro_cache = new_cache;
    }

    jl.free_list  = null;
    jl.free_count = 0;
    for block: jl.blocks {
        for i: 0..jl.block_size-1 {
            object := *block[i];
            if object.marked {
                object.marked = false;
                continue;
            }
            release(jl, object);
            object.type  = .FREE;
            object.next  = jl.free_list;
            jl.free_list = object;
            jl.free_count += 1;
        }
    }
}

// Reading

peek :: (reader: *Jl_Reader) -> u8 {
    return ifx reader.at < reader.text.count then reader.text[reader.at] else 0;
}

take :: (reader: *Jl_Reader) -> u8 {
    c := peek(reader);
    if c == #char "\n"  reader.line += 1;
    reader.at += 1;
    return c;
}

skip_space :: (reader: *Jl_Reader) {
    while reader.at < reader.text.count {
        c := peek(reader);
        if c == #char ";" {
            while reader.at < reader.text.count && peek(reader) != #char "\n"  take(reader);
        } else if c == #char " " || c == #char "\t" || c == #char "\r" || c == #char "\n" {
            take(reader);
        } else {
            break;
        }
    }
}

is_delimiter :: (c: u8) -> bool {
    return c == #char " " || c == #char "\t" || c == #char "\r" || c == #char "\n" ||
        c == #char "(" || c == #char ")" || c == #char "[" || c == #char "]" ||
        c == #char "{" || c == #char "}" || c == #char ";" ||
        c == #char "`" || c == #char "," || c == 0;
}

make_tagged_form :: (jl: *Jl, tag: *Jl_Object, item: *Jl_Object, line: s32) -> *Jl_Object {
    inner := jl_cons(jl, item, jl_nil(jl));
    inner.line = line;
    outer := jl_cons(jl, tag, inner);
    outer.line = line;
    return outer;
}

read :: (jl: *Jl, reader: *Jl_Reader, depth: int) -> *Jl_Object {
    skip_space(reader);
    if jl.failed || reader.at >= reader.text.count  return null;
    if depth > jl.max_depth {
        jl_fail(jl, "nested too deeply");
        return null;
    }

    line := reader.line;
    jl.line = line;
    c := take(reader);

    if c == {
        case #char ")";
        return *close_paren;

        case #char "]";
        return *close_bracket;

        case #char "}";
        return *close_brace;

        case #char "("; #through;
        case #char "["; #through;
        case #char "{";
        closer := ifx c == #char "(" then *close_paren else ifx c == #char "[" then *close_bracket else *close_brace;
        result := jl_nil(jl);
        tail   := *result;
        while true {
            item := read(jl, reader, depth + 1);
            if item == closer {
                if c == #char "["  return make_tagged_form(jl, jl.sym_quote, result, line);
                if c == #char "{" {
                    call := jl_cons(jl, jl.sym_list, result);
                    call.line = line;
                    return call;
                }
                return result;
            }
            if item == *close_paren || item == *close_bracket || item == *close_brace {
                jl.line = line;
                jl_fail(jl, "mismatched delimiter");
                return null;
            }
            if !item {
                jl.line = line;
                jl_fail(jl, "unclosed list");
                return null;
            }
            if item.type == .SYMBOL && item.symbol.name == "." {
                last := read(jl, reader, depth + 1);
                if !last || last == *close_paren || last == *close_bracket || last == *close_brace {
                    jl_fail(jl, "nothing after '.'");
                    return null;
                }
                tail.* = last;
            } else {
                cell := jl_cons(jl, item, jl_nil(jl));
                cell.line = line;
                tail.* = cell;
                tail = *cell.pair.cdr;
            }
        }

        case #char "'";
        quoted := read(jl, reader, depth + 1);
        if !quoted || quoted == *close_paren || quoted == *close_bracket || quoted == *close_brace {
            jl_fail(jl, "stray '''");
            return null;
        }
        return make_tagged_form(jl, jl.sym_quote, quoted, line);

        case #char "`";
        quoted := read(jl, reader, depth + 1);
        if !quoted || quoted == *close_paren || quoted == *close_bracket || quoted == *close_brace {
            jl_fail(jl, "stray '`'");
            return null;
        }
        return make_tagged_form(jl, jl.sym_quasiquote, quoted, line);

        case #char ",";
        is_splice := peek(reader) == #char "@";
        if is_splice  take(reader);
        item := read(jl, reader, depth + 1);
        if !item || item == *close_paren || item == *close_bracket || item == *close_brace {
            jl_fail(jl, ifx is_splice then "stray ',@'" else "stray ','");
            return null;
        }
        tag := ifx is_splice then jl.sym_unquote_splicing else jl.sym_unquote;
        return make_tagged_form(jl, tag, item, line);

        case #char "\"";
        builder: String_Builder;
        builder.allocator = temp;
        while true {
            if reader.at >= reader.text.count {
                jl.line = line;
                jl_fail(jl, "unclosed string");
                return null;
            }
            next := take(reader);
            if next == #char "\""  break;
            if next == #char "\\" {
                if reader.at >= reader.text.count {
                    jl.line = line;
                    jl_fail(jl, "unclosed string");
                    return null;
                }
                next = take(reader);
                if      next == #char "n"  next = #char "\n";
                else if next == #char "r"  next = #char "\r";
                else if next == #char "t"  next = #char "\t";
            }
            append(*builder, cast(u8) next);
        }
        return jl_string(jl, builder_to_string(*builder,, temp));

        case #char ":";
        if peek(reader) == #char ":" {
            take(reader);
            builder: String_Builder;
            builder.allocator = temp;
            while true {
                if reader.at >= reader.text.count {
                    jl.line = line;
                    jl_fail(jl, "unclosed raw string");
                    return null;
                }
                next := take(reader);
                if next == #char ":" && peek(reader) == #char ":" {
                    take(reader);
                    break;
                }
                append(*builder, cast(u8) next);
            }
            return jl_string(jl, builder_to_string(*builder,, temp));
        }
    }

    start := reader.at - 1;
    while reader.at < reader.text.count && !is_delimiter(peek(reader))  reader.at += 1;
    atom := slice(reader.text, start, reader.at - start);

    if atom == "nil"  return jl_nil(jl);
    number, is_number := parse_number(atom);
    if is_number  return jl_number(jl, number);
    return jl_symbol(jl, atom);
}

parse_number :: (atom: string) -> float64, bool {
    digits := atom;
    if digits.count && (digits[0] == #char "-" || digits[0] == #char "+")  advance(*digits);
    if digits.count && digits[0] == #char "."  advance(*digits);
    // Otherwise "inf", "nan" and "-" would be numbers.
    if !digits.count || digits[0] < #char "0" || digits[0] > #char "9"  return 0, false;

    if begins_with(atom, "0x") {
        value, ok, rest := string_to_int(slice(atom, 2, atom.count - 2), base = 16);
        return cast(float64) value, ok && !rest.count;
    }
    value, ok, rest := string_to_float64(atom);
    return value, ok && !rest.count;
}

// Evaluating

// The place a symbol's value is kept: its innermost local binding, or the global one.
lookup :: (symbol: *Jl_Object, env: *Jl_Object) -> **Jl_Object {
    while env.type == .PAIR {
        binding := env.pair.car;
        if binding.pair.car == symbol  return *binding.pair.cdr;
        env = env.pair.cdr;
    }
    return *symbol.symbol.value;
}

eval_list :: (jl: *Jl, list: *Jl_Object, env: *Jl_Object) -> *Jl_Object {
    result := jl_nil(jl);
    tail   := *result;
    while list.type != .NIL && !jl.failed {
        value := eval(jl, jl_next_arg(jl, *list), env, null);
        push(jl, value);
        cell := jl_cons(jl, value, jl_nil(jl));
        tail.* = cell;
        tail = *cell.pair.cdr;
    }
    return result;
}

// Runs a body in order; `let` extends the environment for what follows it.
do_list :: (jl: *Jl, list: *Jl_Object, env: *Jl_Object) -> *Jl_Object {
    result := jl_nil(jl);
    save := jl_save(jl);
    while list.type != .NIL && !jl.failed {
        jl_restore(jl, save);
        push(jl, list);
        push(jl, env);
        result = eval(jl, jl_next_arg(jl, *list), env, *env);
    }
    return result;
}

bind_args :: (jl: *Jl, params: *Jl_Object, args: *Jl_Object, env: *Jl_Object) -> *Jl_Object {
    while params.type != .NIL && !jl.failed {
        if params.type != .PAIR {  // (fn (a . rest) ...) or (fn args ...)
            if params.type == .SYMBOL && params.keyword {
                jl_fail(jl, "cannot bind keyword %", params.symbol.name);
                break;
            }
            push(jl, env);
            env = jl_cons(jl, jl_cons(jl, params, args), env);
            break;
        }
        if params.pair.car.type == .SYMBOL && params.pair.car.keyword {
            jl_fail(jl, "cannot bind keyword %", params.pair.car.symbol.name);
            break;
        }
        push(jl, env);
        env = jl_cons(jl, jl_cons(jl, params.pair.car, jl_car(jl, args)), env);
        params = params.pair.cdr;
        args   = jl_cdr(jl, args);
    }
    push(jl, env);
    return env;
}

// A function is (env params body...).
call_function :: (jl: *Jl, function: *Jl_Object, args: *Jl_Object) -> *Jl_Object {
    closure := function.pair.car;
    rest    := function.pair.cdr;
    env := bind_args(jl, rest.pair.car, args, closure);
    return do_list(jl, rest.pair.cdr, env);
}

expand_macro :: (jl: *Jl, function: *Jl_Object, call_obj: *Jl_Object, args: *Jl_Object) -> *Jl_Object {
    exists, cached := table_find(*jl.macro_cache, call_obj);
    if exists && cached.macro == function {
        push(jl, cached.expansion);
        return cached.expansion;
    }
    expansion := call_function(jl, function, args);
    if jl.failed  return jl_nil(jl);
    if expansion.type == .PAIR && !expansion.line  expansion.line = call_obj.line;
    push(jl, expansion);
    table_set(*jl.macro_cache, call_obj, .{macro = function, expansion = expansion});
    return expansion;
}

eval_quasiquote :: (jl: *Jl, form: *Jl_Object, env: *Jl_Object, depth: int) -> *Jl_Object {
    if jl.failed  return jl_nil(jl);
    if form.type != .PAIR  return form;
    if !within_limits(jl)  return jl_nil(jl);
    jl.depth += 1;
    defer jl.depth -= 1;

    save := jl_save(jl);
    push(jl, form);
    push(jl, env);

    result := jl_nil(jl);
    car := form.pair.car;
    cdr := form.pair.cdr;

    if car == jl.sym_unquote && cdr.type == .PAIR && cdr.pair.cdr.type == .NIL {
        if depth == 1 {
            result = eval(jl, cdr.pair.car, env, null);
        } else {
            inner := eval_quasiquote(jl, cdr.pair.car, env, depth - 1);
            result = jl_cons(jl, jl.sym_unquote, jl_cons(jl, inner, jl_nil(jl)));
        }
    } else if car == jl.sym_unquote_splicing && cdr.type == .PAIR && cdr.pair.cdr.type == .NIL {
        if depth == 1 {
            jl_fail(jl, "unquote-splicing outside list context");
        } else {
            inner := eval_quasiquote(jl, cdr.pair.car, env, depth - 1);
            result = jl_cons(jl, jl.sym_unquote_splicing, jl_cons(jl, inner, jl_nil(jl)));
        }
    } else if car == jl.sym_quasiquote && cdr.type == .PAIR && cdr.pair.cdr.type == .NIL {
        inner := eval_quasiquote(jl, cdr.pair.car, env, depth + 1);
        result = jl_cons(jl, jl.sym_quasiquote, jl_cons(jl, inner, jl_nil(jl)));
    } else {
        tail := *result;
        rest := form;
        while rest.type == .PAIR && !jl.failed {
            rcar := rest.pair.car;
            rcdr := rest.pair.cdr;
            if (rcar == jl.sym_unquote || rcar == jl.sym_unquote_splicing || rcar == jl.sym_quasiquote) &&
                rcdr.type == .PAIR && rcdr.pair.cdr.type == .NIL {
                    break;  // Dotted tail form like `(a . ,x).
                }
            if depth == 1 && rcar.type == .PAIR && rcar.pair.car == jl.sym_unquote_splicing &&
                rcar.pair.cdr.type == .PAIR && rcar.pair.cdr.pair.cdr.type == .NIL {
                    splice := eval(jl, rcar.pair.cdr.pair.car, env, null);
                    push(jl, splice);
                    while splice.type == .PAIR && !jl.failed {
                        cell := jl_cons(jl, splice.pair.car, jl_nil(jl));
                        cell.line = rcar.line;
                        tail.* = cell;
                        tail = *cell.pair.cdr;
                        splice = splice.pair.cdr;
                    }
                    if splice.type != .NIL && !jl.failed {
                        jl_fail(jl, "unquote-splicing expected list, got %", type_name(splice.type));
                    }
                } else {
                    value := eval_quasiquote(jl, rcar, env, depth);
                    push(jl, value);
                    cell := jl_cons(jl, value, jl_nil(jl));
                    cell.line = rest.line;
                    tail.* = cell;
                    tail = *cell.pair.cdr;
                }
            rest = rcdr;
        }
        if rest.type != .NIL && !jl.failed {
            tail.* = eval_quasiquote(jl, rest, env, depth);
        }
    }

    if jl.failed  result = jl_nil(jl);
    jl_restore(jl, save);
    push(jl, result);
    return result;
}

// Tail-call optimized evaluator loop for FUNC bodies, macro expansions, IF, DO, AND, OR.
eval :: (jl: *Jl, object: *Jl_Object, env: *Jl_Object, new_env: **Jl_Object) -> *Jl_Object {
    outer_save := jl_save(jl);
    if jl.failed  return jl_nil(jl);
    if jl.depth >= jl.max_depth {
        jl_fail(jl, "recursion too deep");
        return jl_nil(jl);
    }
    jl.depth += 1;
    defer jl.depth -= 1;

    curr_obj     := object;
    curr_env     := env;
    curr_new_env := new_env;
    frame_name:  *Jl_Object;

    while true {
        if jl.failed  break;
        if curr_obj.type == .SYMBOL {
            result := lookup(curr_obj, curr_env).*;
            jl_restore(jl, outer_save);
            push(jl, result);
            return result;
        }
        if curr_obj.type != .PAIR {
            jl_restore(jl, outer_save);
            push(jl, curr_obj);
            return curr_obj;
        }

        if curr_obj.line  jl.line = curr_obj.line;
        if !within_limits(jl)  break;

        // Re-root only the current tail expression, environment, and callee name on each bounce.
        jl_restore(jl, outer_save);
        push(jl, curr_obj);
        push(jl, curr_env);
        if frame_name  push(jl, frame_name);

        function := eval(jl, curr_obj.pair.car, curr_env, null);
        if jl.failed {
            record_trace(jl, curr_obj, frame_name);
            break;
        }
        push(jl, function);
        args := curr_obj.pair.cdr;

        if function.type == {
            case .FUNC;
            values := eval_list(jl, args, curr_env);
            if jl.failed {
                record_trace(jl, curr_obj, frame_name);
                break;
            }
            closure  := function.pair.car;
            rest     := function.pair.cdr;
            next_env := bind_args(jl, rest.pair.car, values, closure);
            if jl.failed {
                record_trace(jl, curr_obj, frame_name);
                break;
            }
            body     := rest.pair.cdr;
            if body.type == .NIL {
                jl_restore(jl, outer_save);
                push(jl, jl_nil(jl));
                return jl_nil(jl);
            }
            // Update before non-tail body forms so errors inside them report this function.
            // `curr_obj` stays rooted below `body_save`, keeping `frame_name` alive too.
            frame_name = curr_obj.pair.car;
            body_save := jl_save(jl);
            while body.type == .PAIR && body.pair.cdr.type != .NIL && !jl.failed {
                jl_restore(jl, body_save);
                push(jl, body);
                push(jl, next_env);
                eval(jl, jl_next_arg(jl, *body), next_env, *next_env);
            }
            if jl.failed {
                record_trace(jl, curr_obj, frame_name);
                break;
            }
            if body.type != .PAIR {
                jl_fail(jl, "dotted pair in argument list");
                record_trace(jl, curr_obj, frame_name);
                break;
            }
            curr_obj     = body.pair.car;
            curr_env     = next_env;
            curr_new_env = null;
            continue;

            case .MACRO;
            expansion := expand_macro(jl, function, curr_obj, args);
            if jl.failed {
                record_trace(jl, curr_obj, frame_name);
                break;
            }
            curr_obj = expansion;
            continue;  // Keep curr_env and curr_new_env so macro-emitted `let` works in `do`.

            case .PRIM;
            if function.prim == {
                case .IF;
                result  := jl_nil(jl);
                tail    := false;
                if_save := jl_save(jl);
                while args.type != .NIL && !jl.failed {
                    jl_restore(jl, if_save);
                    push(jl, args);
                    if args.type == .PAIR && args.pair.cdr.type == .NIL {
                        curr_obj     = args.pair.car;
                        curr_new_env = null;
                        tail = true;
                        break;
                    }
                    value := next_value(jl, *args, curr_env);
                    if jl.failed  break;
                    if value.type != .NIL {
                        curr_obj     = jl_next_arg(jl, *args);
                        curr_new_env = null;
                        tail = true;
                        break;
                    }
                    args = jl_cdr(jl, args);
                }
                if tail  continue;
                if jl.failed {
                    record_trace(jl, curr_obj, frame_name);
                    break;
                }
                jl_restore(jl, outer_save);
                push(jl, result);
                return result;

                case .DO;
                if args.type == .NIL {
                    jl_restore(jl, outer_save);
                    push(jl, jl_nil(jl));
                    return jl_nil(jl);
                }
                next_env  := curr_env;
                body_save := jl_save(jl);
                while args.type == .PAIR && args.pair.cdr.type != .NIL && !jl.failed {
                    jl_restore(jl, body_save);
                    push(jl, args);
                    push(jl, next_env);
                    eval(jl, jl_next_arg(jl, *args), next_env, *next_env);
                }
                if jl.failed {
                    record_trace(jl, curr_obj, frame_name);
                    break;
                }
                if args.type != .PAIR {
                    jl_fail(jl, "dotted pair in argument list");
                    record_trace(jl, curr_obj, frame_name);
                    break;
                }
                curr_obj     = args.pair.car;
                curr_env     = next_env;
                curr_new_env = null;
                continue;

                case .AND;
                if args.type == .NIL {
                    jl_restore(jl, outer_save);
                    push(jl, jl_nil(jl));
                    return jl_nil(jl);
                }
                result    := jl_nil(jl);
                tail      := false;
                cond_save := jl_save(jl);
                while args.type != .NIL && !jl.failed {
                    jl_restore(jl, cond_save);
                    push(jl, args);
                    if args.type == .PAIR && args.pair.cdr.type == .NIL {
                        curr_obj     = args.pair.car;
                        curr_new_env = null;
                        tail = true;
                        break;
                    }
                    result = next_value(jl, *args, curr_env);
                    if result.type == .NIL  break;
                }
                if tail  continue;
                if jl.failed {
                    record_trace(jl, curr_obj, frame_name);
                    break;
                }
                jl_restore(jl, outer_save);
                push(jl, result);
                return result;

                case .OR;
                if args.type == .NIL {
                    jl_restore(jl, outer_save);
                    push(jl, jl_nil(jl));
                    return jl_nil(jl);
                }
                result    := jl_nil(jl);
                tail      := false;
                cond_save := jl_save(jl);
                while args.type != .NIL && !jl.failed {
                    jl_restore(jl, cond_save);
                    push(jl, args);
                    if args.type == .PAIR && args.pair.cdr.type == .NIL {
                        curr_obj     = args.pair.car;
                        curr_new_env = null;
                        tail = true;
                        break;
                    }
                    result = next_value(jl, *args, curr_env);
                    if result.type != .NIL  break;
                }
                if tail  continue;
                if jl.failed {
                    record_trace(jl, curr_obj, frame_name);
                    break;
                }
                jl_restore(jl, outer_save);
                push(jl, result);
                return result;

                case .QUASIQUOTE;
                expr := jl_next_arg(jl, *args);
                result := eval_quasiquote(jl, expr, curr_env, 1);
                if jl.failed {
                    record_trace(jl, curr_obj, frame_name);
                    break;
                }
                jl_restore(jl, outer_save);
                push(jl, result);
                return result;

                case;
                result := call_prim(jl, function.prim, args, curr_env, curr_new_env);
                if jl.failed {
                    record_trace(jl, curr_obj, frame_name);
                    break;
                }
                jl_restore(jl, outer_save);
                push(jl, result);
                return result;
            }

            case .NATIVE;
            values := eval_list(jl, args, curr_env);
            if jl.failed {
                record_trace(jl, curr_obj, frame_name);
                break;
            }
            result := function.native.procedure(jl, values, function.native.data);
            if jl.failed {
                record_trace(jl, curr_obj, frame_name);
                break;
            }
            jl_restore(jl, outer_save);
            push(jl, result);
            return result;

            case;
            jl_fail(jl, "tried to call a %", type_name(function.type));
            record_trace(jl, curr_obj, frame_name);
            break;
        }
    }

    jl_restore(jl, outer_save);
    push(jl, jl_nil(jl));
    return jl_nil(jl);
}

// Long strings cost steps too, so that max_steps still bounds the time a script takes.
charge_bytes :: (jl: *Jl, count: int) {
    jl.steps += count / 1024;
}

within_limits :: (jl: *Jl) -> bool {
    jl.steps += 1;
    if jl.steps > jl.max_steps   jl_fail(jl, "script ran too long");
    if jl.depth >= jl.max_depth  jl_fail(jl, "recursion too deep");
    return !jl.failed;
}

call_prim :: (jl: *Jl, prim: Jl_Prim, args: *Jl_Object, env: *Jl_Object, new_env: **Jl_Object) -> *Jl_Object {
    if prim >= .LT && prim <= .GTE   return compare(jl, prim, args, env);
    if prim >= .ADD && prim <= .MOD  return arithmetic(jl, prim, args, env);
    if prim == .PRINT || prim == .CONCAT  return join_text(jl, prim, args, env);
    if prim == .PRINTF || prim == .SPRINTF  return format_text(jl, prim, args, env);
    if prim <= .DO  return control(jl, prim, args, env, new_env);
    return data_primitive(jl, prim, args, env);
}

// Evaluates the next argument and keeps it alive until the call returns.
next_value :: (jl: *Jl, args: **Jl_Object, env: *Jl_Object) -> *Jl_Object {
    value := eval(jl, jl_next_arg(jl, args), env, null);
    push(jl, value);
    return value;
}

control :: (jl: *Jl, prim: Jl_Prim, args: *Jl_Object, env: *Jl_Object, new_env: **Jl_Object) -> *Jl_Object {
    result := jl_nil(jl);
    if prim == {
        case .LET;
        symbol := jl_next_arg(jl, *args);
        if check(jl, symbol, .SYMBOL) {
            if symbol.keyword {
                jl_fail(jl, "cannot bind keyword %", symbol.symbol.name);
            } else if new_env {
                value := next_value(jl, *args, env);
                new_env.* = jl_cons(jl, jl_cons(jl, symbol, value), env);
            }
        }

        case .SET;
        symbol := jl_next_arg(jl, *args);
        if check(jl, symbol, .SYMBOL) {
            if symbol.keyword {
                jl_fail(jl, "cannot set keyword %", symbol.symbol.name);
            } else {
                value := next_value(jl, *args, env);
                lookup(symbol, env).* = value;
            }
        }

        case .FN; #through;
        case .MAC;
        closure := jl_cons(jl, env, args);
        jl_next_arg(jl, *args);  // There must be a parameter list.
        result = alloc(jl, ifx prim == .FN then Jl_Type.FUNC else Jl_Type.MACRO, closure);
        result.pair = closure.pair;

        case .WHILE;
        condition := jl_next_arg(jl, *args);
        turn := jl_save(jl);
        while eval(jl, condition, env, null).type != .NIL && !jl.failed {
            do_list(jl, args, env);
            jl_restore(jl, turn);
            within_limits(jl);
        }

        case .QUOTE;
        result = jl_next_arg(jl, *args);
        if !jl.failed  mark_immutable(jl, result);
    }
    return result;
}

make_gensym :: (jl: *Jl, args: *Jl_Object, env: *Jl_Object) -> *Jl_Object {
    prefix := "g";
    if args.type != .NIL {
        value := next_value(jl, *args, env);
        if jl.failed  return jl_nil(jl);
        prefix = jl_to_string(jl, value);
        if jl.failed  return jl_nil(jl);
    }
    jl.gensym_counter += 1;
    name := sprint("#:%_%", prefix, jl.gensym_counter,, jl.allocator);
    object := alloc(jl, .SYMBOL);  // Intentionally uninterned (not in jl.symbols).
    object.symbol.name  = name;
    object.symbol.value = jl_nil(jl);
    return object;
}

data_primitive :: (jl: *Jl, prim: Jl_Prim, args: *Jl_Object, env: *Jl_Object) -> *Jl_Object {
    if prim == .LIST    return eval_list(jl, args, env);
    if prim == .GENSYM  return make_gensym(jl, args, env);

    first := next_value(jl, *args, env);
    if prim == {
        case .CAR;   return jl_car(jl, first);
        case .CDR;   return jl_cdr(jl, first);
        case .NOT;   return jl_bool(jl, first.type == .NIL);
        case .ATOM;  return jl_bool(jl, first.type != .PAIR);
    }

    second := next_value(jl, *args, env);
    if prim == {
        case .CONS;  return jl_cons(jl, first, second);
        case .IS;
        if first.type == .STRING && second.type == .STRING  charge_bytes(jl, min(first.text.count, second.text.count));
        return jl_bool(jl, equal(first, second));
        case .SETCAR;
        if check(jl, first, .PAIR) {
            if first.immutable  jl_fail(jl, "cannot mutate quoted pair");
            else                first.pair.car = second;
        }
        case .SETCDR;
        if check(jl, first, .PAIR) {
            if first.immutable  jl_fail(jl, "cannot mutate quoted pair");
            else                first.pair.cdr = second;
        }
    }
    return jl_nil(jl);
}

next_number :: (jl: *Jl, args: **Jl_Object, env: *Jl_Object) -> float64 {
    return jl_to_number(jl, next_value(jl, args, env));
}

compare :: (jl: *Jl, prim: Jl_Prim, args: *Jl_Object, env: *Jl_Object) -> *Jl_Object {
    a := next_number(jl, *args, env);
    b := next_number(jl, *args, env);
    result: bool;
    if prim == {
        case .LT;   result = a <  b;
        case .LTE;  result = a <= b;
        case .GT;   result = a >  b;
        case .GTE;  result = a >= b;
    }
    return jl_bool(jl, result);
}

// Exact truncated floating-point remainder without overflowing s64 or requiring Math/libc.
float_mod :: (x: float64, y: float64) -> float64 {
    if x != x || y != y || y == 0  return FLOAT64_NAN;
    ax := ifx x < 0 then -x else x;
    ay := ifx y < 0 then -y else y;
    if ax == FLOAT64_INFINITY  return FLOAT64_NAN;
    if ay == FLOAT64_INFINITY || ax < ay  return x;

    q := ax / ay;
    if q < 9007199254740992.0 {  // 2^53: trunc(q) fits safely in s64.
        r := ax - ay * cast(float64) cast(s64) q;
        if r < 0    r += ay;
        if r >= ay  r -= ay;
        return ifx x < 0 then -r else r;
    }

    scale := ay;
    while scale <= ax * 0.5  scale *= 2.0;
    while ax >= ay {
        if ax >= scale  ax -= scale;
        scale *= 0.5;
    }
    return ifx x < 0 then -ax else ax;
}

arithmetic :: (jl: *Jl, prim: Jl_Prim, args: *Jl_Object, env: *Jl_Object) -> *Jl_Object {
    x := next_number(jl, *args, env);
    while args.type != .NIL && !jl.failed {
        y := next_number(jl, *args, env);
        if prim == {
            case .ADD;  x += y;
            case .SUB;  x -= y;
            case .MUL;  x *= y;
            case .DIV;  x /= y;
            case .MOD;  x = float_mod(x, y);
        }
    }
    return jl_number(jl, x);
}

join_text :: (jl: *Jl, prim: Jl_Prim, args: *Jl_Object, env: *Jl_Object) -> *Jl_Object {
    // Not temporary storage, which a long loop would only ever fill.
    builder: String_Builder;
    builder.allocator = jl.allocator;
    defer free_buffers(*builder);
    first := true;
    while args.type != .NIL && !jl.failed {
        value := next_value(jl, *args, env);
        if prim == .PRINT && !first  append(*builder, " ");
        jl_write(*builder, value, limit = jl.max_string);
        first = false;
        if jl.max_string && builder_string_length(*builder) > jl.max_string {
            fail_long_string(jl);
            return jl_nil(jl);
        }
    }
    if prim == .PRINT  append(*builder, "\n");
    text := builder_to_string(*builder, allocator = jl.allocator);
    defer free(text,, jl.allocator);
    charge_bytes(jl, text.count);
    if prim == .CONCAT  return jl_string(jl, text);
    jl.output(text);
    return jl_nil(jl);
}

// As Jai's print: "%" takes the next argument, "%2" the second one and goes on from there.
// "%%" is a percent sign: Jai writes that "\%", which only its compiler can tell apart.
format_text :: (jl: *Jl, prim: Jl_Prim, args: *Jl_Object, env: *Jl_Object) -> *Jl_Object {
    values := eval_list(jl, args, env);
    push(jl, values);
    rest   := values;
    format := jl_to_string(jl, jl_next_arg(jl, *rest));
    if jl.failed  return jl_nil(jl);

    builder: String_Builder;
    builder.allocator = jl.allocator;
    defer free_buffers(*builder);

    next, at: int;
    while at < format.count && !jl.failed {
        end := at;
        while end < format.count && format[end] != #char "%"  end += 1;
        append(*builder, slice(format, at, end - at));
        at = end + 1;
        if end < format.count {
            if at < format.count && format[at] == #char "%" {
                append(*builder, "%");
                at += 1;
            } else {
                if at < format.count && is_digit(format[at]) {
                    number := 0;
                    while at < format.count && is_digit(format[at]) {
                        number = min(number * 10 + (format[at] - #char "0"), 1_000_000);
                        at += 1;
                    }
                    next = number - 1;
                }
                value := rest;
                for 1..next  if value.type == .PAIR  value = value.pair.cdr;
                if next < 0 || value.type != .PAIR {
                    jl_fail(jl, "no argument % for the format \"%\"", next + 1, format);
                    break;
                }
                jl_write(*builder, value.pair.car, limit = jl.max_string);
                next += 1;
                charge_bytes(jl, builder_string_length(*builder));
                within_limits(jl);
            }
        }
        if jl.max_string && builder_string_length(*builder) > jl.max_string  fail_long_string(jl);
    }
    if jl.failed  return jl_nil(jl);

    text := builder_to_string(*builder, allocator = jl.allocator);
    defer free(text,, jl.allocator);
    charge_bytes(jl, text.count);
    if prim == .SPRINTF  return jl_string(jl, text);
    jl.output(text);
    return jl_nil(jl);
}

fail_long_string :: (jl: *Jl) {
    jl_fail(jl, "a string is longer than % bytes", jl.max_string);
}

equal :: (a: *Jl_Object, b: *Jl_Object) -> bool {
    if a == b  return true;
    if a.type != b.type  return false;
    if a.type == .NUMBER  return a.number == b.number;
    if a.type == .STRING  return a.text == b.text;
    return false;
}
