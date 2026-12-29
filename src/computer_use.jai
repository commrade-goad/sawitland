// Runtime opt-in: (set :wm :i-know-what-i-am-doing-and-i-want-to-activate-computer-use-on-ipc t)
// Physical kill-switch bind: (bind "Mod+Shift+BackSpace" :computer-use-kill)

// TODO: Check if the color mode 10bit this thing can handle it or not...  (capture) i dont think it is but whatever....

// NOTE: This features is not that supported so it can be broken and i wont know and wont test...

CU_CONFIG_KEY :: "i-know-what-i-am-doing-and-i-want-to-activate-computer-use-on-ipc";

COMPUTER_USE_FORMS :: string.[
    "reveal-view",
    "view-close",
    "view-set-tags",
    "view-at",
    "view-move",
    "view-resize",
    "view-move-output",
    "popups",
    "cursor",
    "cursor-move",
    "cursor-move-rel",
    "cursor-down",
    "cursor-up",
    "cursor-scroll",
    "key-press",
    "key-hold",
    "key-down",
    "key-up",
    "key-pressed",
    "held",
    "hotkey",
    "type-text",
    "release-all",
    "computer-use-kill",
];

// Bound via (bind "..." :computer-use-kill) or (bind-locked "..." :computer-use-kill).
// Runs directly on the compositor thread so it fires even while vm_thread is sleeping.
cu_kill_action :: (argument: Argument) {
    config.allow_computer_use = false;
    if cu_initialized {
        Cu_Thread.lock(*cu_mutex);
        cu_abort_gen += 1;
        Cu_Thread.unlock(*cu_mutex);
    }
    cu_release_all_raw();
    log("computer-use disabled and all synthetic inputs released");
}

computer_use_define_host :: (jl: *Jl) {
    if !cu_initialized {
        cu_allocator = context.allocator;
        cu_jobs.allocator           = cu_allocator;
        cu_held_buttons.allocator   = cu_allocator;
        cu_held_keys.allocator      = cu_allocator;
        cu_timed.allocator          = cu_allocator;
        cu_capture_hashes.allocator = cu_allocator;
        Cu_Thread.init(*cu_mutex);
        cu_initialized = true;
    }

    jl_define(jl, "reveal-view",       cu_reveal_view);
    jl_define(jl, "view-close",        cu_view_close);
    jl_define(jl, "view-set-tags",     cu_view_set_tags);
    jl_define(jl, "view-at",           cu_view_at);
    jl_define(jl, "view-move",         cu_view_move);
    jl_define(jl, "view-resize",       cu_view_resize);
    jl_define(jl, "view-move-output",  cu_view_move_output);
    jl_define(jl, "popups",            cu_popups);
    jl_define(jl, "cursor",            cu_cursor);
    jl_define(jl, "cursor-move",       cu_cursor_move);
    jl_define(jl, "cursor-move-rel",   cu_cursor_move_rel);
    jl_define(jl, "cursor-down",       cu_cursor_down);
    jl_define(jl, "cursor-up",         cu_cursor_up);
    jl_define(jl, "cursor-scroll",     cu_cursor_scroll);
    jl_define(jl, "key-press",         cu_key_press);
    jl_define(jl, "key-hold",          cu_key_hold);
    jl_define(jl, "key-down",          cu_key_down);
    jl_define(jl, "key-up",            cu_key_up);
    jl_define(jl, "key-pressed",       cu_key_pressed);
    jl_define(jl, "held",              cu_held);
    jl_define(jl, "hotkey",            cu_hotkey);
    jl_define(jl, "type-text",         cu_type_text);
    jl_define(jl, "release-all",       cu_release_all);
    jl_define(jl, "computer-use-kill", cu_kill_ipc);
    jl_define(jl, "__cu-check",        cu_check);
    jl_define(jl, "__cu-pointer-hold", cu_pointer_hold);
    jl_define(jl, "__cu-capture-grab", cu_capture_grab);
}

computer_use_define_vm :: (jl: *Jl) {
    // These run on vm_thread so sleeps, drags, multi-clicks, downscaling, and PNG writes
    // never stall compositor frames or libinput.
    jl_define(jl, "sleep",        cu_sleep_vm);
    jl_define(jl, "cursor-click", cu_cursor_click_vm);
    jl_define(jl, "cursor-drag",  cu_cursor_drag_vm);
    jl_define(jl, "capture",      cu_capture_vm);
}

computer_use_finish :: () {
    if !cu_initialized  return;

    if cu_restore_timer {
        wl_event_source_remove(cu_restore_timer);
        cu_restore_timer = null;
    }
    cu_cleared_focus = false;

    cu_cancel_all_timed();

    Cu_Thread.lock(*cu_mutex);
    cu_abort_gen += 1;
    for * cu_jobs  array_reset(*it.pixels);
    array_reset(*cu_jobs);
    for * cu_capture_hashes  free(it.key,, cu_allocator);
    array_reset(*cu_capture_hashes);
    Cu_Thread.unlock(*cu_mutex);
    Cu_Thread.destroy(*cu_mutex);

    array_reset(*cu_held_buttons);
    array_reset(*cu_held_keys);
    cu_held_mods   = 0;
    cu_initialized = false;
}

#scope_file

Cu_Thread  :: #import "Thread";
Stbi_Write :: #import "stb_image_write";

cu_libc :: #system_library "libc";
libc_poll :: (fds: *void, nfds: u64, timeout_ms: s32) -> s32 #foreign cu_libc "poll";

CU_MAX_DIM        : s32 : 16384;
CU_MAX_SLEEP_MS   : s32 : 300_000;
CU_MAX_DRAG_STEPS : s32 : 200;
CU_MAX_CLICKS     : s32 : 10;
CU_FOCUS_DELAY_MS : s32 : 10;

Cu_Held_Key :: struct {
    kc:      u32;
    mod_bit: u32;
}

Cu_Timed_Release :: struct {
    timer:     *wl_event_source;
    is_button: bool;
    code:      u32;
    mod_bit:   u32;
    active:    bool;
}

Cu_Capture_Job :: struct {
    token:  u64;
    width:  s32;
    height: s32;
    stride: u32;
    format: u32;
    pixels: [..] u8;
}

Cu_Capture_Hash :: struct {
    key:  string;
    hash: u64;
}

Cu_Draw_Item :: struct {
    is_rect:     bool;
    box:         wlr_box;
    color:       wlr_render_color;
    texture:     *wlr_texture;
    src_box:     wlr_fbox;
    transform:   wl_output_transform;
    opacity:     float;
    filter_mode: wlr_scale_filter_mode;
}

cu_initialized:    bool;
cu_allocator:      Allocator;
cu_mutex:          Cu_Thread.Mutex;
cu_abort_gen:      u64;
cu_next_token:     u64 = 1;
cu_capture_seq:    u64;
cu_jobs:           [..] Cu_Capture_Job;
cu_capture_hashes: [..] Cu_Capture_Hash;

cu_restore_timer:  *wl_event_source;
cu_cleared_focus:  bool;

cu_held_buttons:   [..] u32;
cu_held_keys:      [..] Cu_Held_Key;
cu_held_mods:      u32;
cu_timed:          [..] *Cu_Timed_Release;

cu_ready :: (jl: *Jl) -> bool {
    if !config.allow_computer_use {
        jl_fail(jl, "computer-use is off; enable with (set :wm :% t)", CU_CONFIG_KEY);
        return false;
    }
    if server.locked {
        jl_fail(jl, "the session is locked");
        return false;
    }
    return true;
}

cu_check :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    return jl_bool(jl, true);
}

cu_kill_ipc :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    cu_kill_action(Argument.{});
    return jl_bool(jl, true);
}

cu_get_abort_gen :: () -> u64 {
    Cu_Thread.lock(*cu_mutex);
    defer Cu_Thread.unlock(*cu_mutex);
    return cu_abort_gen;
}

cu_sleep_ms :: (ms: s32) -> bool {
    if ms <= 0  return !ipc_shutting_down();
    start_gen := cu_get_abort_gen();
    deadline  := cu_now_ms() + cast(u32) ms;
    while true {
        if ipc_shutting_down() || cu_get_abort_gen() != start_gen  return false;
        remaining := cast(s32) (deadline - cu_now_ms());
        if remaining <= 0  return true;
        chunk := min(remaining, cast(s32) 10);
        libc_poll(null, 0, chunk);
    }
    return true;
}

cu_sleep_vm :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    ms_f := jl_to_number(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "sleep takes milliseconds");
    if !jl.failed && !(ms_f >= 0 && ms_f <= cast(float64) CU_MAX_SLEEP_MS) {
        jl_fail(jl, "sleep % is outside 0 to % ms", ms_f, CU_MAX_SLEEP_MS);
    }
    if jl.failed  return jl_nil(jl);

    ipc_forward(jl, "__cu-check", jl_nil(jl));
    if jl.failed  return jl_nil(jl);

    return jl_bool(jl, cu_sleep_ms(cu_iround(ms_f)));
}

cu_now_ms :: () -> u32 {
    now: Posix.timespec;
    Posix.clock_gettime(Posix.CLOCK_MONOTONIC, *now);
    return cast(u32) (cast(u64) now.tv_sec * 1000 + cast(u64) (now.tv_nsec / 1_000_000));
}

cu_round6 :: (value: float64) -> float64 {
    return floor(value * 1000000 + 0.5) / 1000000;
}

cu_iround :: (value: float64) -> s32 {
    return cast(s32) (value + (ifx value >= 0 then 0.5 else -0.5));
}

Cu_Plist :: struct {
    jl:    *Jl;
    items: [..] *Jl_Object;
}

cu_plist :: (jl: *Jl) -> Cu_Plist {
    p: Cu_Plist;
    p.jl = jl;
    p.items.allocator = cu_allocator;
    return p;
}

cu_put :: (p: *Cu_Plist, key: string, value: *Jl_Object) {
    array_add(*p.items, jl_symbol(p.jl, tprint(":%", key)), value);
}

cu_finish :: (p: *Cu_Plist) -> *Jl_Object {
    result := jl_nil(p.jl);
    for < p.items  result = jl_cons(p.jl, it, result);
    array_reset(*p.items);
    return result;
}

cu_cstr :: (jl: *Jl, value: *u8) -> *Jl_Object {
    return ifx value then jl_string(jl, to_string(value)) else jl_nil(jl);
}

cu_rect_plist :: (jl: *Jl, r: Rect) -> *Jl_Object {
    p := cu_plist(jl);
    cu_put(*p, "x",      jl_number(jl, cast(float64) r.x));
    cu_put(*p, "y",      jl_number(jl, cast(float64) r.y));
    cu_put(*p, "width",  jl_number(jl, cast(float64) r.width));
    cu_put(*p, "height", jl_number(jl, cast(float64) r.height));
    return cu_finish(*p);
}

// --- Timed release scheduler (compositor event-loop timers) ---

cu_reap_timed :: () {
    i := 0;
    while i < cu_timed.count {
        entry := cu_timed[i];
        if !entry.active {
            if entry.timer  wl_event_source_remove(entry.timer);
            free(entry,, cu_allocator);
            array_unordered_remove_by_index(*cu_timed, i);
        } else {
            i += 1;
        }
    }
}

cu_cancel_timed :: (is_button: bool, code: u32) {
    for cu_timed {
        if it.active && it.is_button == is_button && it.code == code {
            it.active = false;
            if it.timer  wl_event_source_timer_update(it.timer, 0);
        }
    }
}

cu_cancel_all_timed :: () {
    for cu_timed {
        it.active = false;
        if it.timer  wl_event_source_remove(it.timer);
        free(it,, cu_allocator);
    }
    cu_timed.count = 0;
}

cu_schedule_timed_release :: (is_button: bool, code: u32, mod_bit: u32, duration_ms: s32) -> bool {
    cu_reap_timed();
    cu_cancel_timed(is_button, code);

    entry := New(Cu_Timed_Release,, cu_allocator);
    entry.is_button = is_button;
    entry.code      = code;
    entry.mod_bit   = mod_bit;
    entry.active    = true;
    entry.timer     = wl_event_loop_add_timer(server.event_loop, on_cu_timed_release, entry);
    if !entry.timer {
        free(entry,, cu_allocator);
        return false;
    }
    wl_event_source_timer_update(entry.timer, duration_ms);
    array_add(*cu_timed, entry);
    return true;
}

on_cu_timed_release :: (data: *void) -> s32 #c_call {
    push_context callback_context {
        entry := cast(*Cu_Timed_Release) data;
        if entry.active {
            entry.active = false;
            if entry.timer  wl_event_source_timer_update(entry.timer, 0);
            if entry.is_button {
                if array_find(cu_held_buttons, entry.code)  cu_pointer_button(entry.code, false);
            } else {
                if cu_find_held_key(entry.code) >= 0  cu_send_key(entry.code, false, entry.mod_bit);
            }
        }
        reset_temporary_storage();
    }
    return 0;
}

// --- Windows & Hit-Testing ---

cu_view_by_id :: (id: string) -> *View {
    if !id  return null;
    for server.views {
        if it.foreign && it.foreign.identifier && to_string(it.foreign.identifier) == id {
            return it;
        }
    }
    return null;
}

cu_reveal_view :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    id := jl_to_string(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "reveal-view takes one id");
    if jl.failed  return jl_nil(jl);

    view := cu_view_by_id(id);
    if !view {
        jl_fail(jl, "no view with id \"%\"", id);
        return jl_nil(jl);
    }
    if view.output && !view_visible(view, view.output) {
        bit := view.tags & (~view.tags + 1);
        if bit {
            view.output.previous_tags = view.output.tags;
            view.output.tags = bit;
            arrange(view.output);
        }
    }
    focus_view(view);
    return jl_bool(jl, true);
}

cu_view_close :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    id := jl_to_string(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "view-close takes one id");
    if jl.failed  return jl_nil(jl);

    view := cu_view_by_id(id);
    if !view {
        jl_fail(jl, "no view with id \"%\"", id);
        return jl_nil(jl);
    }
    if view.x11           wlr_xwayland_surface_close(view.x11);
    else if view.toplevel wlr_xdg_toplevel_send_close(view.toplevel);
    return jl_bool(jl, true);
}

cu_view_set_tags :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    id  := jl_to_string(jl, jl_next_arg(jl, *args));
    raw := jl_next_arg(jl, *args);
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "view-set-tags takes id and mask");
    if jl.failed  return jl_nil(jl);

    view := cu_view_by_id(id);
    if !view {
        jl_fail(jl, "no view with id \"%\"", id);
        return jl_nil(jl);
    }

    max_mask := (cast(u64) 1 << MAX_TAGS) - 1;
    mask: u32;
    if raw.type == .PAIR {
        rest := raw;
        while !jl_is_nil(rest) && !jl.failed {
            tag := jl_to_number(jl, jl_next_arg(jl, *rest));
            if jl.failed  break;
            if !(tag >= 1 && tag <= MAX_TAGS) {
                jl_fail(jl, "tag % is outside 1 to %", tag, MAX_TAGS);
                break;
            }
            mask |= cast(u32) (cast(u64) 1 << cast(u64) (cast(int) tag - 1));
        }
    } else {
        value := jl_to_number(jl, raw);
        if !jl.failed && !(value >= 1 && value <= cast(float64) max_mask) {
            jl_fail(jl, "tag mask % is outside 1 to %", value, max_mask);
        }
        if !jl.failed  mask = cast(u32) cast(u64) value;
    }
    if jl.failed  return jl_nil(jl);

    view.tags = mask;
    if view.output  arrange(view.output);
    focus_top();
    return jl_bool(jl, true);
}

cu_hit_scene :: (x: float64, y: float64) -> surface: *wlr_surface, owner: *Owner, sx: float64, sy: float64 {
    sx, sy: float64;
    node := wlr_scene_node_at(*server.scene.tree.node, x, y, *sx, *sy);
    if !node  return null, null, 0, 0;

    surface: *wlr_surface;
    if node.type == .BUFFER {
        sb := wlr_scene_buffer_from_node(node);
        ss := wlr_scene_surface_try_from_buffer(sb);
        if ss  surface = ss.surface;
    }

    owner: *Owner;
    cursor := node;
    while cursor {
        if cursor.data {
            owner = cast(*Owner) cursor.data;
            break;
        }
        if cursor.parent  cursor = *cursor.parent.node;
        else              break;
    }
    return surface, owner, sx, sy;
}

cu_describe_hit :: (jl: *Jl, x: float64, y: float64) -> *Jl_Object {
    _, owner, sx, sy := cu_hit_scene(x, y);
    out := output_at(x, y);

    p := cu_plist(jl);
    cu_put(*p, "output", ifx out then cu_cstr(jl, out.wlr.name) else jl_nil(jl));
    if !owner {
        cu_put(*p, "kind", jl_nil(jl));
        return cu_finish(*p);
    }

    if owner.kind == {
        case .VIEW;
            view := cast(*View) owner;
            cu_put(*p, "kind",   jl_symbol(jl, ":view"));
            cu_put(*p, "id",     ifx view.foreign then cu_cstr(jl, view.foreign.identifier) else jl_nil(jl));
            cu_put(*p, "app-id", cu_cstr(jl, view_app_id(view)));
            cu_put(*p, "title",  cu_cstr(jl, view_title(view)));
        case .LAYER_SURFACE;
            layer := cast(*Layer_Surface) owner;
            cu_put(*p, "kind",      jl_symbol(jl, ":layer"));
            cu_put(*p, "namespace", cu_cstr(jl, layer.wlr.namespace));
        case .UNMANAGED;
            view := cast(*View) owner;
            cu_put(*p, "kind",   jl_symbol(jl, ":unmanaged"));
            cu_put(*p, "app-id", cu_cstr(jl, view_app_id(view)));
            cu_put(*p, "title",  cu_cstr(jl, view_title(view)));
            if view.x11 {
                cu_put(*p, "x",      jl_number(jl, cast(float64) view.x11.x));
                cu_put(*p, "y",      jl_number(jl, cast(float64) view.x11.y));
                cu_put(*p, "width",  jl_number(jl, cast(float64) view.x11.width));
                cu_put(*p, "height", jl_number(jl, cast(float64) view.x11.height));
            }
    }
    cu_put(*p, "sx", jl_number(jl, cu_round6(sx)));
    cu_put(*p, "sy", jl_number(jl, cu_round6(sy)));
    return cu_finish(*p);
}

cu_view_at :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    x := jl_to_number(jl, jl_next_arg(jl, *args));
    y := jl_to_number(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "view-at takes x and y");
    if jl.failed  return jl_nil(jl);

    return cu_describe_hit(jl, x, y);
}

cu_view_move :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    id := jl_to_string(jl, jl_next_arg(jl, *args));
    x  := jl_to_number(jl, jl_next_arg(jl, *args));
    y  := jl_to_number(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "view-move takes id, x, and y");
    if jl.failed  return jl_nil(jl);

    view := cu_view_by_id(id);
    if !view {
        jl_fail(jl, "no view with id \"%\"", id);
        return jl_nil(jl);
    }
    if view.fullscreen || !is_floating(view) {
        jl_fail(jl, "view \"%\" must be floating and not fullscreen to move", id);
        return jl_nil(jl);
    }

    r := view.rect;
    r.x = cu_iround(x);
    r.y = cu_iround(y);
    view.floating_rect = r;
    view_set_rect(view, r);
    view.floating_rect = view.rect;
    return cu_rect_plist(jl, view.rect);
}

cu_view_resize :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    id := jl_to_string(jl, jl_next_arg(jl, *args));
    w  := jl_to_number(jl, jl_next_arg(jl, *args));
    h  := jl_to_number(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "view-resize takes id, width, and height");
    if !jl.failed && !(w > 0 && h > 0)  jl_fail(jl, "width and height must be positive");
    if jl.failed  return jl_nil(jl);

    view := cu_view_by_id(id);
    if !view {
        jl_fail(jl, "no view with id \"%\"", id);
        return jl_nil(jl);
    }
    if view.fullscreen || !is_floating(view) {
        jl_fail(jl, "view \"%\" must be floating and not fullscreen to resize", id);
        return jl_nil(jl);
    }

    r := view.rect;
    r.width  = cu_iround(w);
    r.height = cu_iround(h);
    view.floating_rect = r;
    view_set_rect(view, r);
    view.floating_rect = view.rect;
    return cu_rect_plist(jl, view.rect);
}

cu_view_move_output :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    id   := jl_to_string(jl, jl_next_arg(jl, *args));
    name := jl_to_string(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "view-move-output takes id and output name");
    if jl.failed  return jl_nil(jl);

    view := cu_view_by_id(id);
    if !view {
        jl_fail(jl, "no view with id \"%\"", id);
        return jl_nil(jl);
    }
    target: *Output;
    for server.outputs {
        if to_string(it.wlr.name) == name && !it.mirror.source && it.area.width > 0 {
            target = it;
            break;
        }
    }
    if !target {
        jl_fail(jl, "no active non-mirror output named \"%\"", name);
        return jl_nil(jl);
    }
    if view.output == target  return jl_bool(jl, true);

    previous    := view.output;
    was_focused := view == focused_view();
    view_set_output(view, target);
    if was_focused  focus_view(view);
    if previous     arrange(previous);
    arrange(target);
    return jl_bool(jl, true);
}

cu_popups :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);

    result := jl_nil(jl);
    tree := server.layers[Scene_Layer.UNMANAGED];
    if !tree  return jl_empty_list(jl);

    probe: wlr_scene_node = ---;
    link_offset := cast(*u8) *probe.link - cast(*u8) *probe;
    link := tree.children.prev;
    while link != *tree.children {
        node := cast(*wlr_scene_node) (cast(*u8) link - link_offset);
        link = link.prev;
        if !node.enabled || !node.data  continue;
        owner := cast(*Owner) node.data;
        if owner.kind != .UNMANAGED  continue;
        view := cast(*View) owner;
        if !view.x11  continue;

        p := cu_plist(jl);
        cu_put(*p, "app-id",  cu_cstr(jl, view_app_id(view)));
        cu_put(*p, "title",   cu_cstr(jl, view_title(view)));
        cu_put(*p, "x",       jl_number(jl, cast(float64) view.x11.x));
        cu_put(*p, "y",       jl_number(jl, cast(float64) view.x11.y));
        cu_put(*p, "width",   jl_number(jl, cast(float64) view.x11.width));
        cu_put(*p, "height",  jl_number(jl, cast(float64) view.x11.height));
        cu_put(*p, "focused", jl_bool(jl, server.seat.keyboard_state.focused_surface == view.x11.surface));
        result = jl_cons(jl, cu_finish(*p), result);
    }
    return ifx jl_is_nil(result) then jl_empty_list(jl) else result;
}

// --- Pointer ---

cu_parse_button :: (jl: *Jl, obj: *Jl_Object) -> u32 {
    name := jl_to_key(jl, obj);
    if jl.failed  return 0;
    for MOUSE_BUTTONS  if it.name == name  return xx it.value;
    jl_fail(jl, "unknown button :%", name);
    return 0;
}

cu_try_button_name :: (name: string) -> ok: bool, code: u32 {
    for MOUSE_BUTTONS  if it.name == name  return true, xx it.value;
    return false, 0;
}

cu_button_name :: (code: u32) -> string {
    for MOUSE_BUTTONS  if xx it.value == code  return it.name;
    return "";
}

cu_pointer_motion :: (time_msec: u32) -> *View {
    surface, owner, sx, sy := cu_hit_scene(server.cursor.x, server.cursor.y);
    if !surface {
        wlr_seat_pointer_clear_focus(server.seat);
        return null;
    }
    if server.seat.pointer_state.focused_surface != surface {
        wlr_seat_pointer_notify_enter(server.seat, surface, sx, sy);
    }
    wlr_seat_pointer_notify_motion(server.seat, time_msec, sx, sy);
    wlr_seat_pointer_notify_frame(server.seat);
    if owner && owner.kind == .VIEW  return cast(*View) owner;
    return null;
}

cu_pointer_button :: (button: u32, pressed: bool) {
    t := cu_now_ms();
    view := cu_pointer_motion(t);
    if pressed && view {
        focus_view(view);
        if cu_held_mods  cu_send_mods(cu_held_mods);
    }
    state := ifx pressed then wl_pointer_button_state.PRESSED else wl_pointer_button_state.RELEASED;
    wlr_seat_pointer_notify_button(server.seat, t, button, state);
    wlr_seat_pointer_notify_frame(server.seat);

    if pressed {
        if !array_find(cu_held_buttons, button)  array_add(*cu_held_buttons, button);
    } else {
        cu_cancel_timed(true, button);
        for cu_held_buttons  if it == button  remove it;
    }
}

cu_cursor :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    _, owner, _, _ := cu_hit_scene(server.cursor.x, server.cursor.y);
    out := output_at(server.cursor.x, server.cursor.y);

    p := cu_plist(jl);
    cu_put(*p, "x",      jl_number(jl, cu_round6(server.cursor.x)));
    cu_put(*p, "y",      jl_number(jl, cu_round6(server.cursor.y)));
    cu_put(*p, "output", ifx out then cu_cstr(jl, out.wlr.name) else jl_nil(jl));
    if !owner {
        cu_put(*p, "kind", jl_nil(jl));
    } else if owner.kind == .VIEW {
        view := cast(*View) owner;
        cu_put(*p, "kind",    jl_symbol(jl, ":view"));
        cu_put(*p, "view-id", ifx view.foreign then cu_cstr(jl, view.foreign.identifier) else jl_nil(jl));
    } else if owner.kind == .LAYER_SURFACE {
        layer := cast(*Layer_Surface) owner;
        cu_put(*p, "kind",  jl_symbol(jl, ":layer"));
        cu_put(*p, "layer", cu_cstr(jl, layer.wlr.namespace));
    } else {
        view := cast(*View) owner;
        cu_put(*p, "kind",  jl_symbol(jl, ":unmanaged"));
        cu_put(*p, "title", cu_cstr(jl, view_title(view)));
    }
    return cu_finish(*p);
}

cu_cursor_move :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    x := jl_to_number(jl, jl_next_arg(jl, *args));
    y := jl_to_number(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "cursor-move takes x and y");
    if jl.failed  return jl_nil(jl);

    wlr_cursor_warp_closest(server.cursor, null, x, y);
    cu_pointer_motion(cu_now_ms());
    return jl_bool(jl, true);
}

cu_cursor_move_rel :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    dx := jl_to_number(jl, jl_next_arg(jl, *args));
    dy := jl_to_number(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "cursor-move-rel takes dx and dy");
    if jl.failed  return jl_nil(jl);

    wlr_cursor_warp_closest(server.cursor, null, server.cursor.x + dx, server.cursor.y + dy);
    cu_pointer_motion(cu_now_ms());
    return jl_bool(jl, true);
}

cu_cursor_down :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    btn := ifx jl_is_nil(args) then cast(u32) BTN_LEFT else cu_parse_button(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "cursor-down takes one button");
    if jl.failed  return jl_nil(jl);

    cu_pointer_button(btn, true);
    return jl_bool(jl, true);
}

cu_cursor_up :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    btn := ifx jl_is_nil(args) then cast(u32) BTN_LEFT else cu_parse_button(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "cursor-up takes one button");
    if jl.failed  return jl_nil(jl);

    cu_pointer_button(btn, false);
    return jl_bool(jl, true);
}

cu_pointer_hold :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    btn := cu_parse_button(jl, jl_next_arg(jl, *args));
    ms_f := jl_to_number(jl, jl_next_arg(jl, *args));
    if !jl.failed && !(ms_f > 0 && ms_f <= cast(float64) CU_MAX_SLEEP_MS) {
        jl_fail(jl, "hold % is outside 1 to % ms", ms_f, CU_MAX_SLEEP_MS);
    }
    if jl.failed  return jl_nil(jl);

    cu_pointer_button(btn, true);
    if !cu_schedule_timed_release(true, btn, 0, cu_iround(ms_f)) {
        cu_pointer_button(btn, false);
        jl_fail(jl, "could not arm button release timer");
        return jl_nil(jl);
    }
    return jl_bool(jl, true);
}

cu_cursor_click_vm :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    btn_name := "left";
    count: s32 = 1;
    interval_ms: s32 = 40;
    hold_ms: s32 = 0;

    first := true;
    rest := args;
    while !jl_is_nil(rest) && !jl.failed {
        key := jl_to_key(jl, jl_next_arg(jl, *rest));
        if jl.failed  break;
        is_btn, _ := cu_try_button_name(key);
        if first && is_btn {
            btn_name = key;
            first = false;
            continue;
        }
        first = false;
        if key == {
            case "count";
                v := jl_to_number(jl, jl_next_arg(jl, *rest));
                if !jl.failed && !(v >= 1 && v <= cast(float64) CU_MAX_CLICKS) {
                    jl_fail(jl, ":count % is outside 1 to %", v, CU_MAX_CLICKS);
                }
                count = cu_iround(v);
            case "interval";
                v := jl_to_number(jl, jl_next_arg(jl, *rest));
                if !jl.failed && !(v >= 0 && v <= 5000)  jl_fail(jl, ":interval % is outside 0 to 5000 ms", v);
                interval_ms = cu_iround(v);
            case "hold";
                v := jl_to_number(jl, jl_next_arg(jl, *rest));
                if !jl.failed && !(v >= 0 && v <= cast(float64) CU_MAX_SLEEP_MS) {
                    jl_fail(jl, ":hold % is outside 0 to % ms", v, CU_MAX_SLEEP_MS);
                }
                hold_ms = cu_iround(v);
            case;
                jl_fail(jl, "unknown cursor-click button or option :%", key);
        }
    }
    if jl.failed  return jl_nil(jl);

    btn_sym := jl_symbol(jl, tprint(":%", btn_name));
    if count == 1 && hold_ms > 0 {
        return ipc_forward(jl, "__cu-pointer-hold", jl_cons(jl, btn_sym, jl_cons(jl, jl_number(jl, cast(float64) hold_ms), jl_nil(jl))));
    }

    btn_args := jl_cons(jl, btn_sym, jl_nil(jl));
    for i: 0..count - 1 {
        ipc_forward(jl, "cursor-down", btn_args);
        if jl.failed  return jl_nil(jl);
        if hold_ms > 0 {
            if !cu_sleep_ms(hold_ms)  return jl_bool(jl, false);
        }
        ipc_forward(jl, "cursor-up", btn_args);
        if jl.failed  return jl_nil(jl);
        if i + 1 < count && interval_ms > 0 {
            if !cu_sleep_ms(interval_ms)  return jl_bool(jl, false);
        }
    }
    return jl_bool(jl, true);
}

cu_cursor_drag_vm :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    x1 := jl_to_number(jl, jl_next_arg(jl, *args));
    y1 := jl_to_number(jl, jl_next_arg(jl, *args));
    x2 := jl_to_number(jl, jl_next_arg(jl, *args));
    y2 := jl_to_number(jl, jl_next_arg(jl, *args));

    btn_name := "left";
    steps: s32 = 10;
    duration_ms: s32 = 200;

    while !jl_is_nil(args) && !jl.failed {
        key := jl_to_key(jl, jl_next_arg(jl, *args));
        if jl.failed  break;
        if key == {
            case "button";
                b := jl_to_key(jl, jl_next_arg(jl, *args));
                ok, _ := cu_try_button_name(b);
                if !jl.failed && !ok  jl_fail(jl, "unknown button :%", b);
                btn_name = b;
            case "steps";
                v := jl_to_number(jl, jl_next_arg(jl, *args));
                if !jl.failed && !(v >= 1 && v <= cast(float64) CU_MAX_DRAG_STEPS) {
                    jl_fail(jl, ":steps % is outside 1 to %", v, CU_MAX_DRAG_STEPS);
                }
                steps = cu_iround(v);
            case "duration";
                v := jl_to_number(jl, jl_next_arg(jl, *args));
                if !jl.failed && !(v >= 0 && v <= 30000)  jl_fail(jl, ":duration % is outside 0 to 30000 ms", v);
                duration_ms = cu_iround(v);
            case;
                jl_fail(jl, "unknown cursor-drag option :%", key);
        }
    }
    if jl.failed  return jl_nil(jl);

    start_args := jl_cons(jl, jl_number(jl, x1), jl_cons(jl, jl_number(jl, y1), jl_nil(jl)));
    btn_args   := jl_cons(jl, jl_symbol(jl, tprint(":%", btn_name)), jl_nil(jl));

    ipc_forward(jl, "cursor-move", start_args);
    if jl.failed  return jl_nil(jl);
    ipc_forward(jl, "cursor-down", btn_args);
    if jl.failed  return jl_nil(jl);

    step_ms := ifx steps > 0 then duration_ms / steps else cast(s32) 0;
    for i: 1..steps {
        if step_ms > 0 {
            if !cu_sleep_ms(step_ms)  return jl_bool(jl, false);
        }
        t := cast(float64) i / cast(float64) steps;
        mx := x1 + (x2 - x1) * t;
        my := y1 + (y2 - y1) * t;
        move_args := jl_cons(jl, jl_number(jl, mx), jl_cons(jl, jl_number(jl, my), jl_nil(jl)));
        ipc_forward(jl, "cursor-move", move_args);
        if jl.failed  return jl_nil(jl);
    }

    ipc_forward(jl, "cursor-up", btn_args);
    if jl.failed  return jl_nil(jl);
    return jl_bool(jl, true);
}

cu_cursor_scroll :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    dx := jl_to_number(jl, jl_next_arg(jl, *args));
    dy := jl_to_number(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "cursor-scroll takes dx and dy");
    if jl.failed  return jl_nil(jl);

    t := cu_now_ms();
    cu_pointer_motion(t);
    if dy != 0 {
        wlr_seat_pointer_notify_axis(server.seat, t, .VERTICAL_SCROLL, dy, cu_iround(dy * (120.0 / 15.0)), .WHEEL, .IDENTICAL);
    }
    if dx != 0 {
        wlr_seat_pointer_notify_axis(server.seat, t, .HORIZONTAL_SCROLL, dx, cu_iround(dx * (120.0 / 15.0)), .WHEEL, .IDENTICAL);
    }
    wlr_seat_pointer_notify_frame(server.seat);
    return jl_bool(jl, true);
}

// --- Keyboard ---

cu_ensure_keyboard :: () -> *wlr_keyboard {
    wlr := wlr_seat_get_keyboard(server.seat);
    if !wlr && server.keyboard_group {
        wlr = *server.keyboard_group.keyboard;
        wlr_seat_set_keyboard(server.seat, wlr);
    }
    return wlr;
}

cu_find_held_key :: (evdev_kc: u32) -> int {
    for cu_held_keys  if it.kc == evdev_kc  return it_index;
    return -1;
}

cu_send_mods :: (depressed: u32) {
    wlr := cu_ensure_keyboard();
    if !wlr  return;
    mods := wlr.modifiers;
    mods.depressed |= depressed;
    wlr_seat_keyboard_notify_modifiers(server.seat, *mods);
}

cu_recompute_held_mods :: () {
    mask: u32 = 0;
    for cu_held_keys  mask |= it.mod_bit;
    cu_held_mods = mask;
    cu_send_mods(cu_held_mods);
}

cu_send_key :: (evdev_kc: u32, pressed: bool, mod_bit: u32 = 0) {
    cu_ensure_keyboard();
    if pressed {
        idx := cu_find_held_key(evdev_kc);
        if idx >= 0 {
            if mod_bit  cu_held_keys[idx].mod_bit |= mod_bit;
            return;
        }
        wlr_seat_keyboard_notify_key(server.seat, cu_now_ms(), evdev_kc, 1);
        array_add(*cu_held_keys, .{kc = evdev_kc, mod_bit = mod_bit});
        if mod_bit  cu_recompute_held_mods();
    } else {
        cu_cancel_timed(false, evdev_kc);
        idx := cu_find_held_key(evdev_kc);
        wlr_seat_keyboard_notify_key(server.seat, cu_now_ms(), evdev_kc, 0);
        if idx >= 0 {
            had_mod := cu_held_keys[idx].mod_bit != 0;
            array_ordered_remove_by_index(*cu_held_keys, idx);
            if had_mod || mod_bit  cu_recompute_held_mods();
        } else if mod_bit {
            cu_recompute_held_mods();
        }
    }
}

cu_find_keycode :: (sym: xkb_keysym_t) -> ok: bool, evdev_kc: u32, needs_shift: bool {
    wlr := cu_ensure_keyboard();
    if !wlr || !wlr.keymap  return false, 0, false;
    keymap := wlr.keymap;
    layout := wlr.modifiers.group;
    min_kc := xkb_keymap_min_keycode(keymap);
    max_kc := xkb_keymap_max_keycode(keymap);
    for level: cast(u32) 0..1 {
        for kc: min_kc..max_kc {
            if kc < 8  continue;
            syms: *xkb_keysym_t;
            n := xkb_keymap_key_get_syms_by_level(keymap, kc, layout, xx level, *syms);
            for 0..n - 1 {
                if syms[it] == sym  return true, kc - 8, level == 1;
            }
        }
    }
    return false, 0, false;
}

cu_mod_bit_from_sym :: (sym: xkb_keysym_t) -> u32 {
    if sym == {
        case 0xffe1; return SHIFT;  // Shift_L
        case 0xffe2; return SHIFT;  // Shift_R
        case 0xffe3; return CTRL;   // Control_L
        case 0xffe4; return CTRL;   // Control_R
        case 0xffe7; return ALT;    // Meta_L
        case 0xffe8; return ALT;    // Meta_R
        case 0xffe9; return ALT;    // Alt_L
        case 0xffea; return ALT;    // Alt_R
        case 0xffeb; return SUPER;  // Super_L
        case 0xffec; return SUPER;  // Super_R
    }
    return 0;
}

cu_mod_keycode :: (bit: u32) -> ok: bool, evdev_kc: u32 {
    sym: xkb_keysym_t;
    fallback: u32;
    if bit == {
        case SHIFT;  sym = XKB_KEY_Shift_L;   fallback = 42;
        case CTRL;   sym = XKB_KEY_Control_L; fallback = 29;
        case ALT;    sym = XKB_KEY_Alt_L;     fallback = 56;
        case SUPER;  sym = XKB_KEY_Super_L;   fallback = 125;
        case;        return false, 0;
    }
    ok, kc, _ := cu_find_keycode(sym);
    if ok  return true, kc;
    return true, fallback;
}

cu_parse_mod :: (name: string) -> u32 {
    lower := to_lower_copy(name,, temp);
    if lower == {
        case "mod";      return config.mod;
        case "shift";    return SHIFT;
        case "ctrl";     return CTRL;
        case "control";  return CTRL;
        case "alt";      return ALT;
        case "super";    return SUPER;
        case "logo";     return SUPER;
    }
    return 0;
}

cu_key_name_to_sym :: (name: string) -> xkb_keysym_t {
    if !name  return 0;
    c_name := temp_c_string(name);
    sym := xkb_keysym_from_name(c_name, cast(xkb_keysym_flags) 0);
    if !sym  sym = xkb_keysym_from_name(c_name, .CASE_INSENSITIVE);
    return sym;
}

cu_resolve_key :: (name: string) -> ok: bool, evdev_kc: u32, mod_bit: u32, needs_shift: bool {
    mod_bit := cu_parse_mod(name);
    if mod_bit {
        _, kc := cu_mod_keycode(mod_bit);
        return true, kc, mod_bit, false;
    }
    sym := cu_key_name_to_sym(name);
    if !sym  return false, 0, 0, false;
    ok, kc, needs_shift := cu_find_keycode(sym);
    if !ok  return false, 0, 0, false;
    return true, kc, cu_mod_bit_from_sym(sym), needs_shift;
}

cu_tap_sym :: (sym: xkb_keysym_t) -> bool {
    ok, kc, needs_shift := cu_find_keycode(sym);
    if !ok  return false;

    mod_bit := cu_mod_bit_from_sym(sym);
    added_shift := false;
    shift_kc: u32;
    if needs_shift && !(cu_held_mods & SHIFT) {
        _, shift_kc = cu_mod_keycode(SHIFT);
        cu_send_key(shift_kc, true, SHIFT);
        added_shift = true;
    }
    cu_send_key(kc, true, mod_bit);
    cu_send_key(kc, false, mod_bit);
    if added_shift  cu_send_key(shift_kc, false, SHIFT);
    return true;
}

cu_hold_key_ms :: (jl: *Jl, name: string, duration_ms: s32) -> bool {
    ok, kc, mod_bit, needs_shift := cu_resolve_key(name);
    if !ok {
        jl_fail(jl, "unknown or unmapped key \"%\"", name);
        return false;
    }

    added_shift := false;
    shift_kc: u32;
    if needs_shift && !(cu_held_mods & SHIFT) {
        _, shift_kc = cu_mod_keycode(SHIFT);
        cu_send_key(shift_kc, true, SHIFT);
        added_shift = true;
    }
    cu_send_key(kc, true, mod_bit);

    armed := cu_schedule_timed_release(false, kc, mod_bit, duration_ms);
    if armed && added_shift {
        armed = cu_schedule_timed_release(false, shift_kc, SHIFT, duration_ms);
    }
    if !armed {
        cu_send_key(kc, false, mod_bit);
        if added_shift  cu_send_key(shift_kc, false, SHIFT);
        jl_fail(jl, "could not arm key release timer");
        return false;
    }
    return true;
}

// (key-press "Return") taps immediately; (key-press "w" 500) holds via a non-blocking timer.
cu_key_press :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    name := jl_to_string(jl, jl_next_arg(jl, *args));
    hold_ms: s32 = 0;
    if !jl_is_nil(args) && !jl.failed {
        v := jl_to_number(jl, jl_next_arg(jl, *args));
        if !jl.failed && !(v >= 0 && v <= cast(float64) CU_MAX_SLEEP_MS) {
            jl_fail(jl, "hold % is outside 0 to % ms", v, CU_MAX_SLEEP_MS);
        }
        hold_ms = cu_iround(v);
    }
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "key-press takes key name and optional hold ms");
    if jl.failed  return jl_nil(jl);

    if hold_ms > 0 {
        return jl_bool(jl, cu_hold_key_ms(jl, name, hold_ms));
    }

    sym := cu_key_name_to_sym(name);
    if !sym {
        jl_fail(jl, "unknown key \"%\"", name);
        return jl_nil(jl);
    }
    if !cu_tap_sym(sym) {
        jl_fail(jl, "key \"%\" is not on the active keymap", name);
        return jl_nil(jl);
    }
    return jl_bool(jl, true);
}

cu_key_hold :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    name := jl_to_string(jl, jl_next_arg(jl, *args));
    ms_f := jl_to_number(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "key-hold takes key name and duration ms");
    if !jl.failed && !(ms_f > 0 && ms_f <= cast(float64) CU_MAX_SLEEP_MS) {
        jl_fail(jl, "hold % is outside 1 to % ms", ms_f, CU_MAX_SLEEP_MS);
    }
    if jl.failed  return jl_nil(jl);

    return jl_bool(jl, cu_hold_key_ms(jl, name, cu_iround(ms_f)));
}

cu_key_down :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    name := jl_to_string(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "key-down takes one key name");
    if jl.failed  return jl_nil(jl);

    ok, kc, mod_bit, _ := cu_resolve_key(name);
    if !ok {
        jl_fail(jl, "unknown or unmapped key \"%\"", name);
        return jl_nil(jl);
    }
    cu_cancel_timed(false, kc);
    cu_send_key(kc, true, mod_bit);
    return jl_bool(jl, true);
}

cu_key_up :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    name := jl_to_string(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "key-up takes one key name");
    if jl.failed  return jl_nil(jl);

    ok, kc, mod_bit, _ := cu_resolve_key(name);
    if !ok {
        jl_fail(jl, "unknown or unmapped key \"%\"", name);
        return jl_nil(jl);
    }
    cu_send_key(kc, false, mod_bit);
    return jl_bool(jl, true);
}

cu_key_pressed :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    name := jl_to_string(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "key-pressed takes one key name");
    if jl.failed  return jl_nil(jl);

    mod_bit := cu_parse_mod(name);
    if mod_bit  return jl_bool(jl, (cu_held_mods & mod_bit) != 0);

    sym := cu_key_name_to_sym(name);
    if !sym  return jl_bool(jl, false);
    ok, kc, _ := cu_find_keycode(sym);
    if !ok  return jl_bool(jl, false);
    return jl_bool(jl, cu_find_held_key(kc) >= 0);
}

cu_keycode_label :: (evdev_kc: u32) -> string {
    wlr := cu_ensure_keyboard();
    if wlr && wlr.keymap {
        syms: *xkb_keysym_t;
        n := xkb_keymap_key_get_syms_by_level(wlr.keymap, evdev_kc + 8, wlr.modifiers.group, 0, *syms);
        if n > 0 {
            buf: [64] u8;
            len := xkb_keysym_get_name(syms[0], buf.data, buf.count);
            if len > 0  return copy_string(to_string(buf.data),, temp);
        }
    }
    return tprint("%", evdev_kc);
}

cu_held :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);

    keys := jl_nil(jl);
    for < cu_held_keys  keys = jl_cons(jl, jl_string(jl, cu_keycode_label(it.kc)), keys);

    mods := jl_nil(jl);
    if cu_held_mods & SUPER  mods = jl_cons(jl, jl_string(jl, "super"), mods);
    if cu_held_mods & ALT    mods = jl_cons(jl, jl_string(jl, "alt"),   mods);
    if cu_held_mods & CTRL   mods = jl_cons(jl, jl_string(jl, "ctrl"),  mods);
    if cu_held_mods & SHIFT  mods = jl_cons(jl, jl_string(jl, "shift"), mods);

    btns := jl_nil(jl);
    for < cu_held_buttons {
        name := cu_button_name(it);
        if name  btns = jl_cons(jl, jl_string(jl, name), btns);
        else     btns = jl_cons(jl, jl_number(jl, cast(float64) it), btns);
    }

    active_timers := 0;
    for cu_timed  if it.active  active_timers += 1;

    p := cu_plist(jl);
    cu_put(*p, "keys",    ifx jl_is_nil(keys) then jl_empty_list(jl) else keys);
    cu_put(*p, "mods",    ifx jl_is_nil(mods) then jl_empty_list(jl) else mods);
    cu_put(*p, "buttons", ifx jl_is_nil(btns) then jl_empty_list(jl) else btns);
    cu_put(*p, "timers",  jl_number(jl, cast(float64) active_timers));
    return cu_finish(*p);
}

cu_hotkey :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    parts: [..] string;
    parts.allocator = temp;
    while !jl_is_nil(args) && !jl.failed {
        array_add(*parts, jl_to_string(jl, jl_next_arg(jl, *args)));
    }
    if jl.failed  return jl_nil(jl);
    if parts.count < 1 {
        jl_fail(jl, "hotkey takes at least one key name");
        return jl_nil(jl);
    }

    Held :: struct { bit: u32; kc: u32; }
    held: [..] Held;
    held.allocator = temp;

    if parts.count > 1 {
        for 0..parts.count - 2 {
            name := parts[it];
            ok, kc, bit, _ := cu_resolve_key(name);
            if !ok {
                for < held  cu_send_key(it.kc, false, it.bit);
                jl_fail(jl, "unknown modifier or key \"%\"", name);
                return jl_nil(jl);
            }
            if cu_find_held_key(kc) < 0 {
                cu_send_key(kc, true, bit);
                array_add(*held, .{bit, kc});
            }
        }
    }

    final_name := parts[parts.count - 1];
    sym := cu_key_name_to_sym(final_name);
    tapped := sym != 0 && cu_tap_sym(sym);

    for < held  cu_send_key(it.kc, false, it.bit);

    if !tapped {
        jl_fail(jl, "unknown or unmapped key \"%\"", final_name);
        return jl_nil(jl);
    }
    return jl_bool(jl, true);
}

cu_next_utf8 :: (text: string, index: *int) -> u32 {
    b0 := text[index.*];
    index.* += 1;
    if b0 < 0x80  return cast(u32) b0;
    if (b0 & 0xE0) == 0xC0 && index.* < text.count {
        b1 := text[index.*];
        index.* += 1;
        return ((cast(u32) (b0 & 0x1F)) << 6) | cast(u32) (b1 & 0x3F);
    }
    if (b0 & 0xF0) == 0xE0 && index.* + 1 < text.count {
        b1 := text[index.*];
        b2 := text[index.* + 1];
        index.* += 2;
        return ((cast(u32) (b0 & 0x0F)) << 12) | ((cast(u32) (b1 & 0x3F)) << 6) | cast(u32) (b2 & 0x3F);
    }
    if (b0 & 0xF8) == 0xF0 && index.* + 2 < text.count {
        b1 := text[index.*];
        b2 := text[index.* + 1];
        b3 := text[index.* + 2];
        index.* += 3;
        return ((cast(u32) (b0 & 0x07)) << 18) | ((cast(u32) (b1 & 0x3F)) << 12) |
               ((cast(u32) (b2 & 0x3F)) << 6)  | cast(u32) (b3 & 0x3F);
    }
    return 0;
}

cu_type_text :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    text := jl_to_string(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "type-text takes one string");
    if jl.failed  return jl_nil(jl);

    index := 0;
    while index < text.count {
        cp := cu_next_utf8(text, *index);
        if cp == 0 || cp == #char "\r"  continue;
        sym: xkb_keysym_t;
        if cp == #char "\n"      sym = XKB_KEY_Return;
        else if cp == #char "\t" sym = XKB_KEY_Tab;
        else                     sym = xkb_utf32_to_keysym(cp);
        if sym  cu_tap_sym(sym);
    }
    return jl_bool(jl, true);
}

cu_release_all_raw :: () {
    cu_cancel_all_timed();
    if !server.seat  return;
    t := cu_now_ms();
    if cu_held_buttons.count {
        for cu_held_buttons {
            wlr_seat_pointer_notify_button(server.seat, t, it, .RELEASED);
        }
        wlr_seat_pointer_notify_frame(server.seat);
        cu_held_buttons.count = 0;
    }
    if cu_held_keys.count {
        cu_ensure_keyboard();
        for cu_held_keys {
            wlr_seat_keyboard_notify_key(server.seat, t, it.kc, 0);
        }
        cu_held_keys.count = 0;
    }
    if cu_held_mods {
        cu_held_mods = 0;
        cu_send_mods(0);
    }
}

cu_release_all :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    cu_release_all_raw();
    return jl_bool(jl, true);
}

// --- Capture (GPU grab on host thread; swizzle, downscale, hash & PNG encode on vm_thread) ---

cu_any_key_held :: () -> bool {
    for keyboards  if it.seat_keys.count > 0  return true;
    return false;
}

cu_schedule_restore_focus :: () {
    if !cu_cleared_focus  return;
    if !cu_restore_timer {
        cu_restore_timer = wl_event_loop_add_timer(server.event_loop, on_cu_restore_focus, null);
    }
    if cu_restore_timer {
        wl_event_source_timer_update(cu_restore_timer, CU_FOCUS_DELAY_MS);
    } else {
        cu_restore_focus();
    }
}

on_cu_restore_focus :: (_: *void) -> s32 #c_call {
    push_context callback_context {
        cu_restore_focus();
        reset_temporary_storage();
    }
    return 0;
}

cu_restore_focus :: () {
    if !cu_cleared_focus  return;
    cu_cleared_focus = false;
    if server.locked || server.seat.keyboard_state.focused_surface  return;
    if server.focused_layer {
        send_keyboard_enter(server.focused_layer.wlr.surface);
        return;
    }
    view := focused_view();
    if view && view.mapped  send_keyboard_enter(view_surface(view));
}

cu_collect_node :: (node: *wlr_scene_node, ox: s32, oy: s32,
                    rx: float64, ry: float64, scale: float64,
                    buf_w: s32, buf_h: s32,
                    items: *[..] Cu_Draw_Item, textures: *[..] *wlr_texture) {
    if !node || !node.enabled  return;
    nx := ox + node.x;
    ny := oy + node.y;

    if node.type == {
        case .TREE;
            tree := wlr_scene_tree_from_node(node);
            probe: wlr_scene_node = ---;
            link_offset := cast(*u8) *probe.link - cast(*u8) *probe;
            link := tree.children.next;
            while link != *tree.children {
                child := cast(*wlr_scene_node) (cast(*u8) link - link_offset);
                link = link.next;
                cu_collect_node(child, nx, ny, rx, ry, scale, buf_w, buf_h, items, textures);
            }

        case .RECT;
            rect := wlr_scene_rect_from_node(node);
            if rect.width <= 0 || rect.height <= 0  return;
            x1 := max(cast(s32) 0, cu_iround((nx - rx) * scale));
            y1 := max(cast(s32) 0, cu_iround((ny - ry) * scale));
            x2 := min(buf_w,       cu_iround((nx + rect.width  - rx) * scale));
            y2 := min(buf_h,       cu_iround((ny + rect.height - ry) * scale));
            if x2 <= x1 || y2 <= y1  return;
            item: Cu_Draw_Item;
            item.is_rect = true;
            item.box     = .{x1, y1, x2 - x1, y2 - y1};
            item.color   = .{rect.color[0], rect.color[1], rect.color[2], rect.color[3]};
            array_add(items, item);

        case .BUFFER;
            sb := wlr_scene_buffer_from_node(node);
            if !sb.buffer || sb.opacity <= 0  return;
            dw := sb.dst_width;
            dh := sb.dst_height;
            if dw <= 0 || dh <= 0 {
                bw := sb.buffer.width;
                bh := sb.buffer.height;
                if (cast(int) sb.transform & 1) != 0 {
                    tmp := bw;
                    bw = bh;
                    bh = tmp;
                }
                if dw <= 0  dw = bw;
                if dh <= 0  dh = bh;
            }
            if dw <= 0 || dh <= 0  return;
            x1 := cu_iround((nx - rx) * scale);
            y1 := cu_iround((ny - ry) * scale);
            x2 := cu_iround((nx + dw - rx) * scale);
            y2 := cu_iround((ny + dh - ry) * scale);
            if x2 <= 0 || y2 <= 0 || x1 >= buf_w || y1 >= buf_h  return;

            tex := wlr_texture_from_buffer(server.renderer, sb.buffer);
            if !tex  return;
            array_add(textures, tex);

            item: Cu_Draw_Item;
            item.is_rect     = false;
            item.box         = .{x1, y1, x2 - x1, y2 - y1};
            item.texture     = tex;
            item.src_box     = sb.src_box;
            item.transform   = sb.transform;
            item.opacity     = sb.opacity;
            item.filter_mode = sb.filter_mode;
            array_add(items, item);
    }
}

cu_pick_scale :: (rx: float64, ry: float64, rw: float64, rh: float64) -> float64 {
    best: *Output;
    best_area: float64 = 0;
    for server.outputs {
        if !it.wlr.enabled || it.asleep || it.area.width <= 0 || it.area.height <= 0  continue;
        ix1 := max(rx,      cast(float64) it.area.x);
        iy1 := max(ry,      cast(float64) it.area.y);
        ix2 := min(rx + rw, cast(float64) (it.area.x + it.area.width));
        iy2 := min(ry + rh, cast(float64) (it.area.y + it.area.height));
        if ix2 <= ix1 || iy2 <= iy1  continue;
        area := (ix2 - ix1) * (iy2 - iy1);
        if area > best_area {
            best_area = area;
            best = it;
        }
    }
    if best  return best.wlr.scale;
    if server.selected_output  return server.selected_output.wlr.scale;
    return 1.0;
}

cu_capture_grab :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);

    has_output, has_region: bool;
    output_name, path: string;
    rx, ry, rw, rh: float64;

    while !jl_is_nil(args) && !jl.failed {
        key := jl_to_key(jl, jl_next_arg(jl, *args));
        if jl.failed  break;
        if key == {
            case "output";
                output_name = jl_to_string(jl, jl_next_arg(jl, *args));
                has_output = true;
            case "path";
                path = jl_to_string(jl, jl_next_arg(jl, *args));
            case "region";
                first := jl_next_arg(jl, *args);
                if first.type == .PAIR {
                    r := first;
                    rx = jl_to_number(jl, jl_next_arg(jl, *r));
                    ry = jl_to_number(jl, jl_next_arg(jl, *r));
                    rw = jl_to_number(jl, jl_next_arg(jl, *r));
                    rh = jl_to_number(jl, jl_next_arg(jl, *r));
                    if !jl.failed && !jl_is_nil(r)  jl_fail(jl, "capture :region expects 4 numbers");
                } else {
                    rx = jl_to_number(jl, first);
                    ry = jl_to_number(jl, jl_next_arg(jl, *args));
                    rw = jl_to_number(jl, jl_next_arg(jl, *args));
                    rh = jl_to_number(jl, jl_next_arg(jl, *args));
                }
                has_region = true;
            case "max-width";
                _ := jl_next_arg(jl, *args);
            case "skip-if-unchanged";
                _ := jl_next_arg(jl, *args);
            case;
                jl_fail(jl, "unknown capture option :%", key);
        }
    }
    if jl.failed  return jl_nil(jl);
    if !path {
        jl_fail(jl, "capture requires :path");
        return jl_nil(jl);
    }
    if has_output == has_region {
        jl_fail(jl, "capture requires either :output or :region");
        return jl_nil(jl);
    }

    target_key: string;
    scale: float64 = 1.0;
    if has_output {
        target: *Output;
        for server.outputs  if to_string(it.wlr.name) == output_name  target = it;
        if !target {
            jl_fail(jl, "capture: no output named \"%\"", output_name);
            return jl_nil(jl);
        }
        if !target.wlr.enabled || target.asleep || target.area.width <= 0 || target.area.height <= 0 {
            jl_fail(jl, "capture: output \"%\" is disabled or asleep", output_name);
            return jl_nil(jl);
        }
        rx = cast(float64) target.area.x;
        ry = cast(float64) target.area.y;
        rw = cast(float64) target.area.width;
        rh = cast(float64) target.area.height;
        scale = target.wlr.scale;
        target_key = tprint("output:%", output_name);
    } else {
        if !(rw > 0 && rh > 0) {
            jl_fail(jl, "capture: region width and height must be positive");
            return jl_nil(jl);
        }
        scale = cu_pick_scale(rx, ry, rw, rh);
        target_key = tprint("region:%,%,%,%", cu_iround(rx), cu_iround(ry), cu_iround(rw), cu_iround(rh));
    }

    buf_w := max(cast(s32) 1, cu_iround(rw * scale));
    buf_h := max(cast(s32) 1, cu_iround(rh * scale));
    if buf_w > CU_MAX_DIM || buf_h > CU_MAX_DIM {
        jl_fail(jl, "capture: buffer %x% exceeds limit", buf_w, buf_h);
        return jl_nil(jl);
    }

    // Use the buffer capabilities required by the renderer.
    formats := wlr_renderer_get_texture_formats(
        server.renderer,
        server.renderer.render_buffer_caps
    );
    if !formats {
        jl_fail(jl, "capture: renderer has no supported texture formats");
        return jl_nil(jl);
    }

    fmt := wlr_drm_format_set_get(formats, DRM_FORMAT_XRGB8888); // XRGB8888
    if !fmt {
        fmt = wlr_drm_format_set_get(formats, DRM_FORMAT_ARGB8888); // ARGB8888
    }
    if !fmt {
        jl_fail(jl, "capture: no supported XRGB8888 or ARGB8888 format");
        return jl_nil(jl);
    }

    // Cancel physical client-side key repeat before GPU render/readback stalls the loop.
    if !server.locked && server.seat.keyboard_state.focused_surface && cu_any_key_held() {
        wlr_seat_keyboard_notify_clear_focus(server.seat);
        wl_display_flush_clients(server.display);
        cu_cleared_focus = true;
    }
    defer cu_schedule_restore_focus();

    buf := wlr_allocator_create_buffer(server.allocator, buf_w, buf_h, fmt);
    if !buf {
        jl_fail(jl, "capture: failed to allocate %x% buffer", buf_w, buf_h);
        return jl_nil(jl);
    }
    defer wlr_buffer_drop(buf);

    items: [..] Cu_Draw_Item;
    textures: [..] *wlr_texture;
    items.allocator    = temp;
    textures.allocator = temp;
    defer for textures  wlr_texture_destroy(it);

    cu_collect_node(*server.scene.tree.node, 0, 0, rx, ry, scale, buf_w, buf_h, *items, *textures);

    pass := wlr_renderer_begin_buffer_pass(server.renderer, buf, null);
    if !pass {
        jl_fail(jl, "capture: failed to begin render pass");
        return jl_nil(jl);
    }

    clear_opts: wlr_render_rect_options;
    clear_opts.box   = .{0, 0, buf_w, buf_h};
    clear_opts.color = .{0, 0, 0, 1};
    wlr_render_pass_add_rect(pass, *clear_opts);

    for items {
        if it.is_rect {
            rect_opts: wlr_render_rect_options;
            rect_opts.box   = it.box;
            rect_opts.color = it.color;
            wlr_render_pass_add_rect(pass, *rect_opts);
        } else {
            tex_opts: wlr_render_texture_options;
            tex_opts.texture     = it.texture;
            tex_opts.dst_box     = it.box;
            tex_opts.transform   = it.transform;
            tex_opts.filter_mode = it.filter_mode;
            if it.src_box.width > 0 && it.src_box.height > 0  tex_opts.src_box = it.src_box;
            alpha := it.opacity;
            if alpha < 1.0  tex_opts.alpha = *alpha;
            wlr_render_pass_add_texture(pass, *tex_opts);
        }
    }

    if !wlr_render_pass_submit(pass) {
        jl_fail(jl, "capture: render pass submit failed");
        return jl_nil(jl);
    }

    read_tex := wlr_texture_from_buffer(server.renderer, buf);
    if !read_tex {
        jl_fail(jl, "capture: failed to import rendered buffer for readback");
        return jl_nil(jl);
    }
    defer wlr_texture_destroy(read_tex);

    read_fmt := wlr_texture_preferred_read_format(read_tex);
    if !read_fmt  read_fmt = fmt.format;

    stride := cast(u32) buf_w * 4;
    pixels: [..] u8;
    pixels.allocator = cu_allocator;
    array_resize(*pixels, cast(s64) stride * cast(s64) buf_h);

    read_opts: wlr_texture_read_pixels_options;
    read_opts.data    = pixels.data;
    read_opts.format  = read_fmt;
    read_opts.stride  = stride;
    read_opts.src_box = .{0, 0, buf_w, buf_h};

    if !wlr_texture_read_pixels(read_tex, *read_opts) {
        if read_fmt != fmt.format {
            read_fmt = fmt.format;
            read_opts.format = read_fmt;
        }
        if !wlr_texture_read_pixels(read_tex, *read_opts) {
            array_reset(*pixels);
            jl_fail(jl, "capture: wlr_texture_read_pixels failed (format 0x%)", formatInt(read_fmt, base = 16));
            return jl_nil(jl);
        }
    }

    Cu_Thread.lock(*cu_mutex);
    token := cu_next_token;
    cu_next_token += 1;
    array_add(*cu_jobs, .{token = token, width = buf_w, height = buf_h, stride = stride, format = read_fmt, pixels = pixels});
    Cu_Thread.unlock(*cu_mutex);

    res := jl_nil(jl);
    res = jl_cons(jl, jl_string(jl, target_key), res);
    res = jl_cons(jl, jl_number(jl, cast(float64) stride), res);
    res = jl_cons(jl, jl_number(jl, cast(float64) read_fmt), res);
    res = jl_cons(jl, jl_number(jl, cu_round6(scale)), res);
    res = jl_cons(jl, jl_number(jl, cast(float64) buf_h), res);
    res = jl_cons(jl, jl_number(jl, cast(float64) buf_w), res);
    res = jl_cons(jl, jl_string(jl, path), res);
    res = jl_cons(jl, jl_number(jl, cast(float64) token), res);
    return res;
}

cu_take_job :: (token: u64) -> ok: bool, job: Cu_Capture_Job {
    Cu_Thread.lock(*cu_mutex);
    defer Cu_Thread.unlock(*cu_mutex);
    for cu_jobs {
        if it.token == token {
            job := it;
            array_unordered_remove_by_index(*cu_jobs, it_index);
            return true, job;
        }
    }
    return false, .{};
}

cu_fnv1a :: (data: [] u8) -> u64 {
    h: u64 = 0xcbf29ce484222325;
    for data {
        h ^= cast(u64) it;
        h *= 0x100000001b3;
    }
    return h;
}

cu_record_hash :: (target_key: string, hash: u64) -> changed: bool, seq: u64 {
    Cu_Thread.lock(*cu_mutex);
    defer Cu_Thread.unlock(*cu_mutex);
    cu_capture_seq += 1;
    seq := cu_capture_seq;
    for * cu_capture_hashes {
        if it.key == target_key {
            changed := it.hash != hash;
            it.hash = hash;
            return changed, seq;
        }
    }
    array_add(*cu_capture_hashes, .{key = copy_string(target_key,, cu_allocator), hash = hash});
    return true, seq;
}

cu_downscale_rgba :: (src: *u8, sw: s32, sh: s32, dw: s32, dh: s32, dst: *[..] u8) {
    array_resize(dst, cast(s64) dw * cast(s64) dh * 4);
    max_x := cast(float64) (sw - 1);
    max_y := cast(float64) (sh - 1);
    scale_x := cast(float64) sw / cast(float64) dw;
    scale_y := cast(float64) sh / cast(float64) dh;

    for y: 0..dh - 1 {
        sy := (cast(float64) y + 0.5) * scale_y - 0.5;
        if sy < 0      sy = 0;
        if sy > max_y  sy = max_y;
        y0 := cast(s32) floor(sy);
        y1 := min(y0 + 1, sh - 1);
        fy := sy - cast(float64) y0;

        row0 := src + cast(s64) y0 * cast(s64) sw * 4;
        row1 := src + cast(s64) y1 * cast(s64) sw * 4;
        out  := dst.data + cast(s64) y * cast(s64) dw * 4;

        for x: 0..dw - 1 {
            sx := (cast(float64) x + 0.5) * scale_x - 0.5;
            if sx < 0      sx = 0;
            if sx > max_x  sx = max_x;
            x0 := cast(s32) floor(sx);
            x1 := min(x0 + 1, sw - 1);
            fx := sx - cast(float64) x0;

            p00 := row0 + x0 * 4;
            p10 := row0 + x1 * 4;
            p01 := row1 + x0 * 4;
            p11 := row1 + x1 * 4;

            di := x * 4;
            for c: 0..2 {
                top := cast(float64) p00[c] * (1.0 - fx) + cast(float64) p10[c] * fx;
                bot := cast(float64) p01[c] * (1.0 - fx) + cast(float64) p11[c] * fx;
                v   := top * (1.0 - fy) + bot * fy + 0.5;
                if v < 0    v = 0;
                if v > 255  v = 255;
                out[di + c] = cast(u8) v;
            }
            out[di + 3] = 255;
        }
    }
}

cu_capture_vm :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    max_width: s32 = 0;
    skip_if_unchanged := false;

    scan := args;
    while !jl_is_nil(scan) && !jl.failed {
        key := jl_to_key(jl, jl_next_arg(jl, *scan));
        if jl.failed  break;
        val := jl_next_arg(jl, *scan);
        if key == "max-width" {
            v := jl_to_number(jl, val);
            if !jl.failed && !(v >= 1 && v <= cast(float64) CU_MAX_DIM) {
                jl_fail(jl, ":max-width % is outside 1 to %", v, CU_MAX_DIM);
            }
            max_width = cu_iround(v);
        } else if key == "skip-if-unchanged" {
            skip_if_unchanged = !jl_is_nil(val);
        }
    }
    if jl.failed  return jl_nil(jl);

    meta := ipc_forward(jl, "__cu-capture-grab", args);
    if jl.failed || jl_is_nil(meta)  return jl_nil(jl);

    token      := cast(u64) jl_to_number(jl, jl_next_arg(jl, *meta));
    path       := jl_to_string(jl, jl_next_arg(jl, *meta));
    w          := cast(s32) jl_to_number(jl, jl_next_arg(jl, *meta));
    h          := cast(s32) jl_to_number(jl, jl_next_arg(jl, *meta));
    scale      := jl_to_number(jl, jl_next_arg(jl, *meta));
    _          := jl_to_number(jl, jl_next_arg(jl, *meta));
    _          =  jl_to_number(jl, jl_next_arg(jl, *meta));
    target_key := jl_to_string(jl, jl_next_arg(jl, *meta));
    if jl.failed  return jl_nil(jl);

    found, job := cu_take_job(token);
    if !found {
        jl_fail(jl, "capture: internal job buffer missing");
        return jl_nil(jl);
    }
    defer array_reset(*job.pixels);

    swap_rb: bool;
    if job.format == {
        case DRM_FORMAT_ABGR8888; swap_rb = false;
        case DRM_FORMAT_XBGR8888; swap_rb = false;
        case DRM_FORMAT_ARGB8888; swap_rb = true;
        case DRM_FORMAT_XRGB8888; swap_rb = true;
        case;
            jl_fail(jl, "capture: unsupported readback format 0x%", formatInt(job.format, base = 16));
            return jl_nil(jl);
    }

    rgba: [..] u8;
    rgba.allocator = cu_allocator;
    defer array_reset(*rgba);
    array_resize(*rgba, cast(s64) job.width * cast(s64) job.height * 4);

    for y: 0..job.height - 1 {
        src_row := job.pixels.data + cast(s64) y * cast(s64) job.stride;
        dst_row := rgba.data       + cast(s64) y * cast(s64) job.width * 4;
        if swap_rb {
            for x: 0..job.width - 1 {
                si := x * 4;
                di := x * 4;
                dst_row[di + 0] = src_row[si + 2];
                dst_row[di + 1] = src_row[si + 1];
                dst_row[di + 2] = src_row[si + 0];
                dst_row[di + 3] = 255;
            }
        } else {
            for x: 0..job.width - 1 {
                si := x * 4;
                di := x * 4;
                dst_row[di + 0] = src_row[si + 0];
                dst_row[di + 1] = src_row[si + 1];
                dst_row[di + 2] = src_row[si + 2];
                dst_row[di + 3] = 255;
            }
        }
    }

    hash := cu_fnv1a(rgba);
    hash_key := ifx max_width > 0 then tprint("%:mw=%", target_key, max_width) else target_key;
    changed, seq := cu_record_hash(hash_key, hash);

    out_w := w;
    out_h := h;
    out_data := rgba.data;
    scaled: [..] u8;
    scaled.allocator = cu_allocator;
    defer array_reset(*scaled);

    skipped := skip_if_unchanged && !changed;
    if !skipped {
        if max_width > 0 && job.width > max_width {
            out_w = max_width;
            out_h = max(cast(s32) 1, cu_iround(cast(float64) job.height * cast(float64) out_w / cast(float64) job.width));
            cu_downscale_rgba(rgba.data, job.width, job.height, out_w, out_h, *scaled);
            out_data = scaled.data;
        }
        written := Stbi_Write.stbi_write_png(temp_c_string(path), out_w, out_h, 4, out_data, out_w * 4);
        if !written {
            jl_fail(jl, "capture: stbi_write_png failed for \"%\"", path);
            return jl_nil(jl);
        }
    } else if max_width > 0 && job.width > max_width {
        out_w = max_width;
        out_h = max(cast(s32) 1, cu_iround(cast(float64) job.height * cast(float64) out_w / cast(float64) job.width));
    }

    p := cu_plist(jl);
    cu_put(*p, "path",    jl_string(jl, path));
    cu_put(*p, "width",   jl_number(jl, cast(float64) out_w));
    cu_put(*p, "height",  jl_number(jl, cast(float64) out_h));
    cu_put(*p, "scale",   jl_number(jl, scale));
    cu_put(*p, "hash",    jl_string(jl, tprint("0x%", formatInt(hash, base = 16, minimum_digits = 16))));
    cu_put(*p, "seq",     jl_number(jl, cast(float64) seq));
    cu_put(*p, "changed", jl_bool(jl, changed));
    cu_put(*p, "skipped", jl_bool(jl, skipped));
    return cu_finish(*p);
}
