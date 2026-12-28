// jaic modules/JL/tests.jai -import_dir modules && ./modules/JL/tests
#import "Basic";
#import "String";
#import "JL";

Entity  :: struct { id: int; }
Texture :: struct { id: int; }

finalizer_calls: int;

test_finalizer :: (jl: *Jl, data: *void) {
    finalizer_calls += 1;
}

total, failures: int;

check :: (jl: *Jl, source: string, expected: string, loc := #caller_location) {
    result, ok := jl_run(jl, source);
    b: String_Builder;
    if ok  jl_write(*b, result, true);
    else   print_to_builder(*b, "ERR %", jl.error);
    got := builder_to_string(*b);
    total += 1;
    if got != expected {
        failures += 1;
        print("FAIL line %: %\n  want %\n  got  %\n", loc.line_number, source, expected, got);
    }
}

check_true :: (ok: bool, label: string, loc := #caller_location) {
    total += 1;
    if !ok {
        failures += 1;
        print("FAIL line %: %\n", loc.line_number, label);
    }
}

write_object :: (object: *Jl_Object) -> string {
    b: String_Builder;
    jl_write(*b, object, true);
    return builder_to_string(*b);
}

test_string_limits :: () {
    jl: Jl;
    jl.max_string  = 16;
    jl.max_strings = 64;
    jl_init(*jl);
    defer jl_deinit(*jl);

    check(*jl, "(concat \"12345678\" \"12345678\")", "\"1234567812345678\"");
    check(*jl, "(concat \"12345678\" \"123456789\")", "ERR line 1: a string is longer than 16 bytes");
    check(*jl, "\"12345678901234567\"", "ERR line 1: a string is longer than 16 bytes");
    // Garbage does not count towards the total.
    check(*jl, "(= i 0) (while (< i 100) (concat \"123456789\" i) (= i (+ i 1))) i", "100");
    check(*jl, "(= l nil) (while t (= l (cons (concat \"123456789\" \"0\") l)))", "ERR line 1: strings take more than 64 bytes");
    check(*jl, "(= l nil) (concat \"freed\" \"\")", "\"freed\"");
    // 2^40 atoms if it were printed whole.
    check(*jl, "(= x (list 1 1)) (= i 0) (while (< i 40) (= x (list x x)) (= i (+ i 1))) (concat x)",
          "ERR line 1: a string is longer than 16 bytes");
}

main :: () {
    for block: int.[8, 1024] {
        finalizer_calls = 0;

        jl: Jl;
        jl.block_size = block;
        jl_init(*jl);

        // Original language tests
        check(*jl, "1", "1");
        check(*jl, "(+ 1 2 3)", "6");
        check(*jl, "(- 10 2 3)", "5");
        check(*jl, "(/ 1 4)", "0.25");
        check(*jl, "(% 7 3)", "1");
        check(*jl, "(* -2 3.5)", "-7");
        check(*jl, "0x5b8cccff", "1535954175");
        check(*jl, "'(a . b)", "(a . b)");
        check(*jl, "'(1 (2 \"x\\\"y\") nil)", "(1 (2 \"x\\\"y\") nil)");
        check(*jl, "(= x 5) x", "5");
        check(*jl, "(do (let y 2) (+ y x))", "7");
        check(*jl, "y", "nil");
        check(*jl, "(if nil 1 2)", "2");
        check(*jl, "(if nil 1 nil 2 3)", "3");
        check(*jl, "(and 1 2 nil 3)", "nil");
        check(*jl, "(or nil nil 4)", "4");
        check(*jl, "(< 1 2)", "t");
        check(*jl, "(>= 1 2)", "nil");
        check(*jl, "(is \"abcdefghijklmnop\" \"abcdefghijklmnop\")", "t");
        check(*jl, "(concat \"a\" 1 'b)", "\"a1b\"");
        check(*jl, "(sprintf \"%-% 100%%\" 1 'b)", "\"1-b 100%\"");
        check(*jl, "(sprintf \"%2 %1 %\" \"a\" \"b\")", "\"b a b\"");
        check(*jl, "(sprintf \"none\")", "\"none\"");
        check(*jl, "(sprintf \"% %\" 1)", "ERR line 1: no argument 2 for the format \"% %\"");
        check(*jl, "(= add (fn (a b) (+ a b))) (add 2 3)", "5");
        check(*jl, "(= rest (fn (a . r) r)) (rest 1 2 3)", "(2 3)");
        check(*jl, "(= all (fn args args)) (all 1 2)", "(1 2)");
        check(*jl, "(= adder (fn (n) (fn (m) (+ n m)))) (= a5 (adder 5)) (a5 10)", "15");
        check(*jl, "(= unless (mac (c . body) (list 'if c nil (cons 'do body)))) (unless nil 1 2)", "2");
        check(*jl, "(= i 0) (= acc nil) (while (< i 5000) (= acc (cons (concat \"s\" i) acc)) (= i (+ i 1))) (car acc)", "\"s4999\"");
        check(*jl, "(= count (fn (l) (if l (+ 1 (count (cdr l))) 0))) (= i 0) (= s nil) (while (< i 500) (= s (cons i s)) (= i (+ i 1))) (count s)", "500");
        check(*jl, "(car (cdr (map-missing)))", "ERR line 1: tried to call a nil");
        check(*jl, "1\n\n(+ 1 \"a\")", "ERR line 3: expected number, got string");
        check(*jl, "(+ 1", "ERR line 1: unclosed list");
        check(*jl, "\"abc", "ERR line 1: unclosed string");
        check(*jl, ")", "ERR line 1: stray ')'");
        check(*jl, "]", "ERR line 1: stray ']'");
        check(*jl, "}", "ERR line 1: stray '}'");
        check(*jl, "']", "ERR line 1: stray '''");
        check(*jl, "`}", "ERR line 1: stray '`'");
        check(*jl, ",]", "ERR line 1: stray ','");
        check(*jl, "[1 2 3]", "(1 2 3)");
        check(*jl, "[0 0 160 90 mm]", "(0 0 160 90 mm)");
        check(*jl, "(setcar [1 2] 9)", "ERR line 1: cannot mutate quoted pair");
        check(*jl, "(= w 160) (= h 90) {0 0 w h 'mm}", "(0 0 160 90 mm)");
        check(*jl, "(+ 1 2]", "ERR line 1: mismatched delimiter");
        check(*jl, "[1 2)", "ERR line 1: mismatched delimiter");
        check(*jl, ":foo", ":foo");
        check(*jl, "':foo", ":foo");
        check(*jl, "(is :foo :foo)", "t");
        check(*jl, "(is :foo 'foo)", "nil");
        check(*jl, "[:a :b]", "(:a :b)");
        check(*jl, "{:a (+ 1 2)}", "(:a 3)");
        check(*jl, "(let :foo 1)", "ERR line 1: cannot bind keyword :foo");
        check(*jl, "(do (let :foo 1))", "ERR line 1: cannot bind keyword :foo");
        check(*jl, "(= :foo 1)", "ERR line 1: cannot set keyword :foo");
        check(*jl, "(= f (fn (:x) :x)) (f 1)", "ERR line 1: cannot bind keyword :x");
        check(*jl, "((fn (:x)) 1)", "ERR line 1: cannot bind keyword :x");
        check(*jl, "(= f (fn :args :args)) (f 1)", "ERR line 1: cannot bind keyword :args");
        kw_save := jl_save(*jl);
        kw, kw_ok := jl_run_keep(*jl, ":map-from-region");
        check_true(kw_ok && kw.keyword && jl_to_string(*jl, kw) == "map-from-region", "keyword jl_to_string strips leading ':'");
        bare_colon, bare_ok := jl_run_keep(*jl, "':");
        check_true(bare_ok && !bare_colon.keyword && jl_to_string(*jl, bare_colon) == ":", "bare ':' stays a normal symbol");
        gs, gs_ok := jl_run_keep(*jl, "(gensym :tmp)");
        check_true(gs_ok && begins_with(write_object(gs), "#:tmp_"), "gensym accepts keyword prefix via jl_to_string");
        jl_restore(*jl, kw_save);
        check(*jl, ":foo", ":foo");
        check(*jl, "':foo", ":foo");
        check(*jl, "(is :foo :foo)", "t");
        check(*jl, "(is :foo 'foo)", "nil");
        check(*jl, "[:a :b]", "(:a :b)");
        check(*jl, "{:a (+ 1 2)}", "(:a 3)");
        check(*jl, "(let :foo 1)", "ERR line 1: cannot bind keyword :foo");
        check(*jl, "(do (let :foo 1))", "ERR line 1: cannot bind keyword :foo");
        check(*jl, "(= :foo 1)", "ERR line 1: cannot set keyword :foo");
        check(*jl, "(= f (fn (:x) :x)) (f 1)", "ERR line 1: cannot bind keyword :x");
        check(*jl, "((fn (:x)) 1)", "ERR line 1: cannot bind keyword :x");
        check(*jl, "(= f (fn :args :args)) (f 1)", "ERR line 1: cannot bind keyword :args");
        kw_save = jl_save(*jl);
        kw, kw_ok = jl_run_keep(*jl, ":map-from-region");
        check_true(kw_ok && kw.keyword && jl_to_string(*jl, kw) == "map-from-region", "keyword jl_to_string strips leading ':'");
        bare_colon, bare_ok = jl_run_keep(*jl, "':");
        check_true(bare_ok && !bare_colon.keyword && jl_to_string(*jl, bare_colon) == ":", "bare ':' stays a normal symbol");
        gs, gs_ok = jl_run_keep(*jl, "(gensym :tmp)");
        check_true(gs_ok && begins_with(write_object(gs), "#:tmp_"), "gensym accepts keyword prefix via jl_to_string");
        jl_restore(*jl, kw_save);

        // Step & depth limits (tail recursion now hits max_steps instead of max_depth)
        jl.max_steps = 1000;
        check(*jl, "(= f (fn () (f))) (f)", "ERR line 1: script ran too long");
        check(*jl, "(while t)", "ERR line 1: script ran too long");
        jl.max_steps = 20_000_000;
        check(*jl, "(+ 1 2)", "3");

        // Values only the evaluator holds, while later arguments force collections.
        check(*jl, "(= v (cons \"keep\" nil)) (list v (do (= v nil) (= i 0) (while (< i 300) (cons i i) (= i (+ i 1))) 1))", "((\"keep\") 1)");
        check(*jl, "(= w (fn (n) (if (< 0 n) (do (and (or (not (is (+ 0 (w (- n 1))) 0)) t)) n) 0))) (w 100000)", "ERR line 1: recursion too deep");

        // 1. Macros: quasiquote, unquote, splicing, gensym, hygiene, caching, let-in-do
        check(*jl, "(= qx 2) `(1 ,qx (+ 1 2))", "(1 2 (+ 1 2))");
        check(*jl, "(= qxs '(2 3)) `(1 ,@qxs 4)", "(1 2 3 4)");
        check(*jl, "(= qxs nil) `(1 ,@qxs 2)", "(1 2)");
        check(*jl, "`(1 2 . ,3)", "(1 2 . 3)");
        check(*jl, "(= qa 1) `(x `(y ,,qa))", "(x (quasiquote (y (unquote 1))))");
        check(*jl, "`", "ERR line 1: stray '`'");
        check(*jl, ",", "ERR line 1: stray ','");
        check(*jl, ",@", "ERR line 1: stray ',@'");
        check(*jl, "(= qxs '(1 2)) `,@qxs", "ERR line 1: unquote-splicing outside list context");
        check(*jl, "`(1 ,@2 3)", "ERR line 1: unquote-splicing expected list, got number");

        check(*jl, "(is (gensym) (gensym))", "nil");
        check(*jl, "(is (gensym \"t\") (gensym \"t\"))", "nil");
        check(*jl, "(= swap (mac (a b) (let tmp (gensym \"tmp\")) `(do (let ,tmp ,a) (= ,a ,b) (= ,b ,tmp)))) (= tmp 10) (= sy 20) (swap tmp sy) (list tmp sy)", "(20 10)");

        check(*jl, "(= expansions 0) (= m (mac (x) (= expansions (+ expansions 1)) `(+ ,x 10))) (= run-m (fn () (m 5))) (list (run-m) (run-m) (run-m) expansions)", "(15 15 15 1)");
        // Force a collection and redefine the macro to confirm cache survival + invalidation
        check(*jl, tprint("(= i 0) (while (< i %) (cons i i) (= i (+ i 1))) (list (run-m) expansions)", jl.block_size + 200), "(15 1)");
        check(*jl, "(= m (mac (x) (= expansions (+ expansions 1)) `(+ ,x 20))) (list (run-m) (run-m) expansions)", "(25 25 2)");

        check(*jl, "(= deflocal (mac (sym val) `(let ,sym ,val))) (do (deflocal z 99) (+ z 1))", "100");
        check(*jl, "z", "nil");

        // 2. Tail-call optimization past max_depth (2000)
        check(*jl, "(= sum-to (fn (n acc) (if (<= n 0) acc (sum-to (- n 1) (+ acc n))))) (sum-to 5000 0)", "12502500");
        check(*jl, "(= tdo (fn (n) (if (<= n 0) 'done (do (+ 1 2) (tdo (- n 1)))))) (tdo 5000)", "done");
        check(*jl, "(= tand (fn (n) (if (<= n 0) 'ok (and t (tand (- n 1)))))) (tand 5000)", "ok");
        check(*jl, "(= tor (fn (n) (if (<= n 0) 'ok (or nil (tor (- n 1)))))) (tor 5000)", "ok");

        // 3. Embedding API: immutable quoted pairs, typed pointers, finalizers, *_keep
        check(*jl, "(setcar '(1 2) 9)", "ERR line 1: cannot mutate quoted pair");
        check(*jl, "(setcdr '(1 2) 9)", "ERR line 1: cannot mutate quoted pair");
        check(*jl, "(setcar (car '((1) 2)) 9)", "ERR line 1: cannot mutate quoted pair");
        check(*jl, "(= p (cons 1 2)) (setcar p 9) (setcdr p 8) p", "(9 . 8)");

        ent := Entity.{id = 42};
        tex := Texture.{id = 99};
        jl_define(*jl, "entity-id", (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
            raw := jl_to_pointer(jl, jl_next_arg(jl, *args), type_info(Entity));
            if jl.failed  return jl_nil(jl);
            return jl_number(jl, xx (cast(*Entity) raw).id);
        });
        ptr_save := jl_save(*jl);
        jl_set(*jl, jl_symbol(*jl, "ent"), jl_pointer(*jl, *ent, type_info(Entity)));
        jl_set(*jl, jl_symbol(*jl, "tex"), jl_pointer(*jl, *tex, type_info(Texture)));
        jl_restore(*jl, ptr_save);

        check(*jl, "(entity-id ent)", "42");
        check(*jl, "(entity-id tex)", "ERR line 1: expected pointer of type Entity, got Texture");

        jl_define(*jl, "make-tracked", (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
            return jl_pointer(jl, null, type_info(Entity), test_finalizer);
        });
        jl_run(*jl, "(make-tracked)");
        jl_run(*jl, tprint("(= i 0) (while (< i %) (cons i i) (= i (+ i 1)))", jl.blocks.count * jl.block_size + 200));
        check_true(finalizer_calls == 1, "unprotected pointer finalizer ran during GC sweep");

        prot := jl_pointer(*jl, null, type_info(Entity), test_finalizer);
        jl_protect(*jl, prot);
        jl_run(*jl, tprint("(= i 0) (while (< i %) (cons i i) (= i (+ i 1)))", jl.blocks.count * jl.block_size + 200));
        check_true(finalizer_calls == 1, "protected pointer survived GC sweep");

        keep_save := jl_save(*jl);
        kept, kept_ok := jl_run_keep(*jl, "(cons \"kept\" 1)");
        jl_run(*jl, tprint("(= i 0) (while (< i %) (cons i i) (= i (+ i 1)))", jl.block_size + 200));
        check_true(kept_ok && write_object(kept) == "(\"kept\" . 1)", "jl_run_keep result survived GC");
        jl_restore(*jl, keep_save);

        apply_save := jl_save(*jl);
        list_fn, _ := jl_run_keep(*jl, "(fn (a b) (list a b))");
        args := jl_cons(*jl, jl_number(*jl, 10), jl_cons(*jl, jl_string(*jl, "hi"), jl_nil(*jl)));
        applied, applied_ok := jl_apply_keep(*jl, list_fn, args);
        jl_run(*jl, tprint("(= i 0) (while (< i %) (cons i i) (= i (+ i 1)))", jl.block_size + 200));
        check_true(applied_ok && write_object(applied) == "(10 \"hi\")", "jl_apply_keep result survived GC");
        jl_restore(*jl, apply_save);

        // 4. String escaping round-trip, large-float %, backtrace
        check(*jl, "\"a\\nb\\rc\\td\\\\e\\\"f\"", "\"a\\nb\\rc\\td\\\\e\\\"f\"");
        check(*jl, "\"abc\\", "ERR line 1: unclosed string");
        check(*jl, "::::", "\"\"");
        check(*jl, "::a\\nb 'c' \"d\" | e::", "\"a\\\\nb 'c' \\\"d\\\" | e\"");
        check(*jl, "::mandor-jaluk \"(dpms (quote off))\"::", "\"mandor-jaluk \\\"(dpms (quote off))\\\"\"");
        check(*jl, "::xhost +SI:localuser:root::", "\"xhost +SI:localuser:root\"");
        check(*jl, "::unclosed", "ERR line 1: unclosed raw string");
        check(*jl, "::unclosed:", "ERR line 1: unclosed raw string");
        check(*jl, "':foo", ":foo");
        check(*jl, "(% -7 3)", "-1");
        check(*jl, "(% 36893488147419103232 3)", "2");
        check(*jl, "(is (% 5 0) (% 5 0))", "nil");
        check(*jl, "(if 42)", "42");
        check(*jl, "(if nil)", "nil");

        _, bt_ok := jl_run(*jl, "(= boom (fn () (+ 1 \"a\")))\n(= mid (fn () (+ 0 (boom))))\n(+ 0 (mid))");
        bt_builder: String_Builder;
        jl_write_error(*bt_builder, *jl);
        bt := builder_to_string(*bt_builder);
        check_true(!bt_ok && jl.trace.count >= 3 && contains(bt, "line 1: boom") && contains(bt, "line 2: mid") && contains(bt, "line 3: +"), "backtrace records unwinding frames");

        print("block %: % blocks\n", block, jl.blocks.count);
        jl_deinit(*jl);
        check_true(finalizer_calls == 2, "protected pointer finalizer ran during jl_deinit");
    }
    test_string_limits();
    print("% checks, % failed\n", total, failures);
}

