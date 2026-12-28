# JL Language Reference

JL is a small, embeddable Lisp-1 (a Jai port of [fe](https://github.com/rxi/fe)) extended with quasiquote, `gensym`, cached macro expansions, tail-call optimization, immutable quoted pairs, typed host pointers with finalizers, round-trip string escaping, line numbers with backtraces, and optional string memory limits.

It shares a single namespace for functions, primitives, globals, and locals. Unlike Scheme, its surface syntax is flat and imperative (closer to Arc): `let` is a statement inside `do`/`fn`/`mac`, and `if` takes flat condition/value pairs.

## 1. Core Rules & Evaluation Model

1. **Truthiness:** Only `nil` is false. Everything else (`t`, `0`, `""`, pairs, functions, pointers) is true. `nil` is also the empty list.

2. **Atoms evaluate to themselves:** Numbers, strings, keywords (`:foo`), `nil`, functions, macros, primitives, and pointers evaluate to themselves.

3. **Symbols look up bindings:** A symbol walks the current local environment linked list from innermost to outermost, comparing **symbol pointers**. If not found, it reads the symbol's global value slot.

4. **Lists are calls:** `(head arg1 arg2 ...)` evaluates `head`, then invokes it as a primitive, macro, function, or native Jai function.

5. **Errors stop execution safely:** Runtime errors set `jl.failed`, record the source line and up to `max_trace` unwinding stack frames, and return to the host instead of exiting the process.

6. **Limits protect the host:** Every step increments `jl.steps` (capped by `max_steps`, default `20_000_000`), and non-tail recursion increments `jl.depth` (capped by `max_depth`, default `2000`). String operations (`is`, `concat`, `print`) also charge `count / 1024` steps so large strings remain bounded by `max_steps`.

## 2. Memory & String Limits (Disabled by Default)

Unlike `fe`, JL's heap, root stack, and strings grow dynamically. To protect against runaway memory use in untrusted scripts, `Jl` provides two optional byte limits (both default to `0` = disabled):

* **`max_string`** (`int`, default `0`): Maximum length in bytes of any single string. Also bounds the internal `String_Builder` used by `concat` and `print` so shared/cyclic lists cannot expand exponentially.
  * When exceeded, JL fails with `"a string is longer than <N> bytes"` and returns `""` (or `nil` for `print`).
* **`max_strings`** (`int`, default `0`): Maximum total bytes of all **live** strings alive at once (`jl.string_bytes`).
  * Before failing, JL triggers a garbage collection (`collect`) so unreachable/garbage strings do not count against the limit.
  * If live strings plus the new string still exceed `max_strings`, JL fails with `"strings take more than <N> bytes"` and returns `""`.

```jai
jl: Jl;
jl.max_string  = 16 * 1024;        // 16 KiB per string
jl.max_strings = 4 * 1024 * 1024;  // 4 MiB total live strings
jl_init(*jl);
```

## 3. How `let` Scoping Works (and Goes Out of Scope)

In Scheme or Common Lisp, `let` creates its own block: `(let ((x 1)) body...)`.
In JL, `let` is a **statement** that modifies the environment for the *rest of the enclosing block* (`do`, `fn`, or `mac`).

### Under the hood

* `do`, `fn`, and `mac` bodies run inside a loop holding a local C/Jai pointer `next_env` (a linked list of `(symbol . value)` pairs).
* When an expression inside that loop is `(let sym val)`, `eval` passes `*next_env` as `new_env`.
* `.LET` evaluates `val` and prepends a new binding cell onto `next_env`:

  ```text
  next_env = ((sym . val) . previous_next_env)
  ```

* Every **subsequent** expression in that same `do`/`fn`/`mac` loop sees the new `next_env`.
* **When it goes out of scope:** When the `do`, `fn`, or `mac` body finishes, the C/Jai function returns. Its local `next_env` variable is popped off the stack and disappears. Any bindings prepended during that block are no longer reachable from the caller's environment (unless a closure `(fn ...)` captured `next_env`), so the garbage collector reclaims them automatically.

### Examples

```lisp
(= x "global")

(do
  (let x 1)          ; prepends (x . 1) to this `do`'s env
  (let y (+ x 10))   ; sees x = 1, prepends (y . 11)
  (= x 2)            ; mutates the local (x . 1) -> (x . 2), NOT global x
  (print x y))       ; prints: 2 11

(print x y)          ; prints: global nil  (local x and y are gone)
```

### Top-level `let` rule

At top level, `jl_eval` passes `new_env = null`. Because there is no enclosing block to own the binding, `(let x 1)` at top level is a **no-op**. Always use `(= x 1)` for globals.

### Closures

A `(fn ...)` captures the exact `next_env` linked list that was active when the function was created:

```lisp
(= make-adder (fn (n)
  (fn (m) (+ n m))))  ; captures (n . <value>)

(= add5 (make-adder 5))
(add5 10)  ; -> 15
```

## 4. Data Types

| Type | Description | Example |
| :--- | :--- | :--- |
| `nil` | False and empty list | `nil` |
| `number` | IEEE-754 `float64` (decimal or `0x` hex integer) | `42`, `-3.5`, `0x5b8cccff` |
| `symbol` | Interned name (or uninterned via `gensym`). Leading `:` (`name.count > 1`) creates a self-evaluating, immutable **keyword**; `jl_to_string` strips the leading `:`. | `foo`, `+`, `t`, `:spawn` |
| `string` | Immutable byte string (`\n`, `\r`, `\t`, `\\`, `\"` escapes), or raw `::...::` (no escapes) | `"hello\n"`, `::a "b"::` |
| `pair` | Cons cell `(car . cdr)` | `'(1 2 3)`, `'(a . b)` |
| `function` | User closure created with `fn` | `(fn (a b) (+ a b))` |
| `macro` | AST transformer created with `mac` | `(mac (c . b) ...)` |
| `primitive` | Built-in special form or function | `if`, `+`, `cons` |
| `native` | Host Jai callback registered with `jl_define` | Host-defined |
| `pointer` | Host `*void` with optional `*Type_Info` and GC finalizer | Host-defined |

## 5. Special Forms & Control Flow

| Form | Behavior |
| :--- | :--- |
| `(let sym val)` | Binds `sym` to `val` in the enclosing `do`/`fn`/`mac` body. No-op at top level. |
| `(= sym val)` | Mutates the innermost local binding of `sym`, or sets its global value if none exists. |
| `(do e1 e2 ...)` | Runs expressions in order in a fresh child scope; returns the last result (tail-call optimized). |
| `(if c1 v1 c2 v2 ... [else])` | Flat conditional (like Scheme's `cond`). Evaluates tests in order; runs the matching branch (tail-call optimized). `(if c)` returns `c` if truthy, else `nil`. |
| `(and e1 e2 ...)` | Evaluates left-to-right; stops and returns `nil` on first `nil`, else last value (tail-call optimized). |
| `(or e1 e2 ...)` | Evaluates left-to-right; stops and returns first non-`nil` value (tail-call optimized). |
| `(while cond body...)` | Loops while `cond` is non-`nil`. Body runs in a fresh `do` scope each turn. Always returns `nil`. |
| `(fn params body...)` | Creates a closure. `params` can be `(a b)`, `(a . rest)`, or `args`. Last body form is tail-call optimized. |
| `(mac params body...)` | Creates a macro. Receives unevaluated argument forms; returns a new form evaluated in the caller's environment. |
| `(quote x)` / `'x` / `[e1 e2 ...]` | Returns `x` unevaluated (`[...]` expands to `(quote (...))`). Quoted pairs are marked **immutable** (`setcar`/`setcdr` fail on them). |
| `(list e1 e2 ...)` / `{e1 e2 ...}` | Evaluates elements and returns a proper list (`{...}` expands to `(list ...)`). |
| `` `x `` / `(quasiquote x)` | Like `quote`, except `,expr` evaluates `expr` and `,@expr` splices a list into the enclosing list. Supports nesting. |

## 6. Built-in Primitives

### Lists & Pairs

* `(cons a b)` — Allocates a mutable pair `(a . b)`.
* `(car p)` / `(cdr p)` — Returns first/second element (`nil` if `p` is `nil`).
* `(list e1 e2 ...)` — Evaluates arguments and returns a proper list.
* `(setcar p v)` / `(setcdr p v)` — Mutates a pair. Fails with `"cannot mutate quoted pair"` on quoted literals.
* `(atom x)` — Returns `t` if `x` is not a pair, else `nil`.
* `(not x)` — Returns `t` if `x` is `nil`, else `nil`.
* `(is a b)` — True if identical pointers, equal numbers, or equal strings (charges `min(a.count, b.count) / 1024` steps for strings). Does not deep-compare lists.

### Math & Comparison

* `(+ a b ...)` / `(- a b ...)` / `(* a b ...)` / `(/ a b ...)` — Left-associative `float64` arithmetic.
* `(% a b)` — Truncated floating-point remainder (safe for large magnitudes; returns `NaN` on division by zero).
* `(< a b)` / `(<= a b)` / `(> a b)` / `(>= a b)` — Numeric comparison; returns `t` or `nil`.

### Text & Macros

* `(concat e1 e2 ...)` — Formats arguments (unquoted) and returns a new string. Respects `max_string`, `max_strings`, and charges `count / 1024` steps.
* `(print e1 e2 ...)` — Formats arguments separated by spaces with a trailing newline to `jl.output` (stderr by default). Respects `max_string` and charges `count / 1024` steps. Returns `nil`.
* `(sprintf format e1 ...)` — Returns `format` with each `%` replaced by the next argument, unquoted. `%2` takes the second argument and continues from there, so one can be used twice; `%%` is a percent sign. Too few arguments is an error. Same limits as `concat`.
* `(printf format e1 ...)` — The same, written to `jl.output`. No newline is added.
* `(gensym [prefix])` — Returns a new **uninterned** symbol (`#:<prefix>_<n>`, default prefix `"g"`). It is never added to `jl.symbols`, so it cannot collide with any user symbol.

## 7. Macros, Caching & Hygiene

JL macros are unhygienic AST transformers: they receive raw unevaluated lists and return a new list to evaluate in the caller's environment.

* **Expansion caching:** Macro expansions are cached in `jl.macro_cache` keyed by the call-site pair and verified against the active macro object. Re-running a macro in a loop expands it only once. Redefining the macro invalidates the cache automatically, and GC prunes entries whose call site or macro is no longer reachable.
* **Emitting `let`:** Macros preserve the caller's `new_env`, so a macro like `(mac (k v) `(let ,k ,v))` can intentionally introduce a binding into an enclosing `do`/`fn`.
* **Avoiding capture:** Always wrap internal macro temporaries in `(do ...)` and allocate their names with `(gensym)`.

```lisp
(= for (mac (var start end . body)
  (let stop (gensym "stop"))
  `(do
     (let ,var ,start)
     (let ,stop ,end)
     (while (<= ,var ,stop)
       ,@body
       (= ,var (+ ,var 1))))))

(for n 1 9
  (bind (concat "Mod+" n)            'view n)
  (bind (concat "Mod+Shift+" n)      'tag n)
  (bind (concat "Mod+Ctrl+" n)       'toggle-view n)
  (bind (concat "Mod+Ctrl+Shift+" n) 'toggle-tag n))
```

## 8. Tail-Call Optimization (TCO)

Tail calls in the last expression of `fn`, `do`, `and`, `or`, any branch of `if`, and macro expansions reuse the current `eval` loop frame instead of recursing natively. You can write recursive loops of arbitrary depth without hitting `max_depth` (they remain bounded by `max_steps`).

```lisp
(= sum-to (fn (n acc)
  (if (<= n 0)
      acc
      (sum-to (- n 1) (+ acc n)))))

(sum-to 5000 0)  ; -> 12502500
```

## 9. Embedding API (Jai)

### Configuration Fields (`Jl`)

* `allocator` — Custom allocator (defaults to `context.allocator`).
* `block_size := 1024` — Objects added per GC block; set before `jl_init`.
* `max_depth := 2000` — Limits non-tail native recursion.
* `max_steps := 20_000_000` — Step budget per `jl_run` or `jl_apply`.
* `max_trace := 16` — Stack frames recorded when an error unwinds.
* `max_string := 0` — Max bytes for a single string (`0` = no limit).
* `max_strings := 0` — Max total bytes for all live strings (`0` = no limit).
* `output` — Callback for `(print ...)`, defaults to `jl_write_stderr`.

### Lifecycle

* `jl_init(*jl)` — Initializes heap, symbols, and primitives.
* `jl_deinit(*jl)` — Releases all memory blocks, runs remaining pointer finalizers, and frees internal tables.

### Execution

* `jl_run(*jl, source) -> *Jl_Object, bool` — Evaluates all expressions in `source`. Result is valid until the next allocation.
* `jl_run_keep(*jl, source) -> *Jl_Object, bool` — Same, but leaves the result pushed on `jl.roots` until the host calls `jl_restore`.
* `jl_apply(*jl, fn, args) -> *Jl_Object, bool` — Calls a `FUNC` or `NATIVE` with an already-evaluated argument list.
* `jl_apply_keep(*jl, fn, args) -> *Jl_Object, bool` — Same, keeping the result rooted.

### Host Interop & GC Safety

* `jl_define(*jl, name, proc, data = null)` — Registers a `Jl_Native :: #type (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object`.
* `jl_pointer(*jl, ptr, type: *Type_Info = null, finalizer: Jl_Finalizer = null)` — Wraps a host pointer with optional runtime type checking and GC/deinit cleanup.
* `jl_to_pointer(*jl, obj, expected: *Type_Info = null) -> *void` — Unwraps a pointer and fails cleanly if the `*Type_Info` tag does not match.
* `jl_save(*jl) -> int` / `jl_restore(*jl, count)` — Scopes temporary GC roots in host loops.
* `jl_protect(*jl, obj)` — Permanently roots an object for the lifetime of `jl`.
* `jl_fail(*jl, fmt, args...)` / `jl_write_error(*builder, *jl)` — Reports an error and formats `jl.error` plus the captured backtrace frames.
* `jl_write(*builder, obj, quoted = false, depth = 0, limit = 0)` — Prints any value. With `quoted = true`, strings escape `\\`, `\"`, `\n`, `\r`, and `\t` for safe round-tripping. With `limit > 0`, stops soon after the builder exceeds that length (preventing exponential output on shared lists).

```jai
jl: Jl;
jl_init(*jl);
defer jl_deinit(*jl);

jl_define(*jl, "hello", (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    print("hello %\n", jl_to_string(jl, jl_next_arg(jl, *args)));
    return jl_nil(jl);
});

result, ok := jl_run(*jl, "(hello \"world\")");
if !ok {
    b: String_Builder;
    jl_write_error(*b, *jl);
    print("%\n", builder_to_string(*b));
}
```