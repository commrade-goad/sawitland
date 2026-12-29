// Built-in IPC automation (Phase 1). Compiled only with `jaic first.jai - computer_use`.
// Runtime opt-in: (set :wm :i-know-what-i-am-doing-and-i-want-to-activate-computer-use-on-ipc t)

CU_CONFIG_KEY :: "i-know-what-i-am-doing-and-i-want-to-activate-computer-use-on-ipc";

COMPUTER_USE_FORMS :: string.[
    "reveal-view",
    "view-close",
    "view-set-tags",
    "cursor",
    "cursor-move",
    "cursor-down",
    "cursor-up",
    "cursor-click",
    "cursor-scroll",
    "key-press",
    "hotkey",
    "type-text",
    "release-all",
];

computer_use_define_host :: (jl: *Jl) {
    if !cu_initialized {
        cu_allocator = context.allocator;
        cu_jobs.allocator         = cu_allocator;
        cu_held_buttons.allocator = cu_allocator;
        cu_held_keys.allocator    = cu_allocator;
        Cu_Thread.init(*cu_mutex);
        cu_initialized = true;
    }

    jl_define(jl, "reveal-view",       cu_reveal_view);
    jl_define(jl, "view-close",        cu_view_close);
    jl_define(jl, "view-set-tags",     cu_view_set_tags);
    jl_define(jl, "cursor",            cu_cursor);
    jl_define(jl, "cursor-move",       cu_cursor_move);
    jl_define(jl, "cursor-down",       cu_cursor_down);
    jl_define(jl, "cursor-up",         cu_cursor_up);
    jl_define(jl, "cursor-click",      cu_cursor_click);
    jl_define(jl, "cursor-scroll",     cu_cursor_scroll);
    jl_define(jl, "key-press",         cu_key_press);
    jl_define(jl, "hotkey",            cu_hotkey);
    jl_define(jl, "type-text",         cu_type_text);
    jl_define(jl, "release-all",       cu_release_all);
    jl_define(jl, "__cu-capture-grab", cu_capture_grab);
}

computer_use_define_vm :: (jl: *Jl) {
    // Runs on vm_thread so pixel swizzling and PNG compression never stall frames or libinput.
    jl_define(jl, "capture", cu_capture_vm);
}

computer_use_finish :: () {
    if !cu_initialized  return;

    if cu_restore_timer {
        wl_event_source_remove(cu_restore_timer);
        cu_restore_timer = null;
    }
    cu_cleared_focus = false;

    Cu_Thread.lock(*cu_mutex);
    for * cu_jobs  array_reset(*it.pixels);
    array_reset(*cu_jobs);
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

CU_MAX_DIM        : s32 : 16384;
CU_FOCUS_DELAY_MS : s32 : 10;

DRM_XRGB8888 : u32 : 0x34325258;
DRM_ARGB8888 : u32 : 0x34325241;
DRM_XBGR8888 : u32 : 0x34324258;
DRM_ABGR8888 : u32 : 0x34324241;

Cu_Capture_Job :: struct {
    token:  u64;
    width:  s32;
    height: s32;
    stride: u32;
    format: u32;
    pixels: [..] u8;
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

cu_initialized:   bool;
cu_allocator:     Allocator;
cu_mutex:         Cu_Thread.Mutex;
cu_next_token:    u64 = 1;
cu_jobs:          [..] Cu_Capture_Job;

cu_restore_timer: *wl_event_source;
cu_cleared_focus: bool;

cu_held_buttons:  [..] u32;
cu_held_keys:     [..] u32;
cu_held_mods:     u32;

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

// --- Windows (by ext-foreign-toplevel string ID from `(views)`) ---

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

// --- Pointer ---

cu_parse_button :: (jl: *Jl, obj: *Jl_Object) -> u32 {
    name := jl_to_key(jl, obj);
    if jl.failed  return 0;
    for MOUSE_BUTTONS  if it.name == name  return xx it.value;
    jl_fail(jl, "unknown button :%", name);
    return 0;
}

cu_hit_surface :: (x: float64, y: float64) -> surface: *wlr_surface, view: *View, sx: float64, sy: float64 {
    sx, sy: float64;
    node := wlr_scene_node_at(*server.scene.tree.node, x, y, *sx, *sy);
    if !node  return null, null, 0, 0;

    surface: *wlr_surface;
    if node.type == .BUFFER {
        sb := wlr_scene_buffer_from_node(node);
        ss := wlr_scene_surface_try_from_buffer(sb);
        if ss  surface = ss.surface;
    }

    view: *View;
    cursor := node;
    while cursor {
        if cursor.data {
            owner := cast(*Owner) cursor.data;
            if owner.kind == .VIEW  view = cast(*View) owner;
            break;
        }
        if cursor.parent  cursor = *cursor.parent.node;
        else              break;
    }
    return surface, view, sx, sy;
}

cu_pointer_motion :: (time_msec: u32) -> *View {
    surface, view, sx, sy := cu_hit_surface(server.cursor.x, server.cursor.y);
    if !surface {
        wlr_seat_pointer_clear_focus(server.seat);
        return null;
    }
    if server.seat.pointer_state.focused_surface != surface {
        wlr_seat_pointer_notify_enter(server.seat, surface, sx, sy);
    }
    wlr_seat_pointer_notify_motion(server.seat, time_msec, sx, sy);
    wlr_seat_pointer_notify_frame(server.seat);
    return view;
}

cu_pointer_button :: (button: u32, pressed: bool) {
    t := cu_now_ms();
    view := cu_pointer_motion(t);
    if pressed && view  focus_view(view);
    state := ifx pressed then wl_pointer_button_state.PRESSED else wl_pointer_button_state.RELEASED;
    wlr_seat_pointer_notify_button(server.seat, t, button, state);
    wlr_seat_pointer_notify_frame(server.seat);

    if pressed {
        if !array_find(cu_held_buttons, button)  array_add(*cu_held_buttons, button);
    } else {
        for cu_held_buttons  if it == button  remove it;
    }
}

cu_cursor :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    p := cu_plist(jl);
    cu_put(*p, "x", jl_number(jl, cu_round6(server.cursor.x)));
    cu_put(*p, "y", jl_number(jl, cu_round6(server.cursor.y)));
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

cu_cursor_click :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    btn := ifx jl_is_nil(args) then cast(u32) BTN_LEFT else cu_parse_button(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "cursor-click takes one button");
    if jl.failed  return jl_nil(jl);

    cu_pointer_button(btn, true);
    cu_pointer_button(btn, false);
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

cu_send_mods :: (depressed: u32) {
    wlr := cu_ensure_keyboard();
    if !wlr  return;
    mods := wlr.modifiers;
    mods.depressed |= depressed;
    wlr_seat_keyboard_notify_modifiers(server.seat, *mods);
}

cu_send_key :: (evdev_kc: u32, pressed: bool) {
    cu_ensure_keyboard();
    wlr_seat_keyboard_notify_key(server.seat, cu_now_ms(), evdev_kc, ifx pressed then cast(u32) 1 else cast(u32) 0);
    if pressed {
        if !array_find(cu_held_keys, evdev_kc)  array_add(*cu_held_keys, evdev_kc);
    } else {
        for cu_held_keys  if it == evdev_kc  remove it;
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

cu_tap_sym :: (sym: xkb_keysym_t) -> bool {
    ok, kc, needs_shift := cu_find_keycode(sym);
    if !ok  return false;

    added_shift := false;
    shift_kc: u32;
    if needs_shift && !(cu_held_mods & SHIFT) {
        _, shift_kc = cu_mod_keycode(SHIFT);
        cu_send_key(shift_kc, true);
        cu_held_mods |= SHIFT;
        cu_send_mods(cu_held_mods);
        added_shift = true;
    }
    cu_send_key(kc, true);
    cu_send_key(kc, false);
    if added_shift {
        cu_send_key(shift_kc, false);
        cu_held_mods &= ~SHIFT;
        cu_send_mods(cu_held_mods);
    }
    return true;
}

cu_key_press :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
    name := jl_to_string(jl, jl_next_arg(jl, *args));
    if !jl.failed && !jl_is_nil(args)  jl_fail(jl, "key-press takes one keysym name");
    if jl.failed  return jl_nil(jl);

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
            bit := cu_parse_mod(name);
            if bit {
                _, kc := cu_mod_keycode(bit);
                if !(cu_held_mods & bit) {
                    cu_send_key(kc, true);
                    cu_held_mods |= bit;
                    cu_send_mods(cu_held_mods);
                    array_add(*held, .{bit, kc});
                }
            } else {
                sym := cu_key_name_to_sym(name);
                ok, kc, _ := ifx sym then cu_find_keycode(sym) else false, 0, false;
                if !ok {
                    for < held {
                        cu_send_key(it.kc, false);
                        if it.bit  cu_held_mods &= ~it.bit;
                    }
                    cu_send_mods(cu_held_mods);
                    jl_fail(jl, "unknown modifier or key \"%\"", name);
                    return jl_nil(jl);
                }
                cu_send_key(xx kc, true);
                array_add(*held, .{0, xx kc});
            }
        }
    }

    final_name := parts[parts.count - 1];
    sym := cu_key_name_to_sym(final_name);
    tapped := sym != 0 && cu_tap_sym(sym);

    for < held {
        cu_send_key(it.kc, false);
        if it.bit  cu_held_mods &= ~it.bit;
    }
    cu_send_mods(cu_held_mods);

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

cu_release_all :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if !cu_ready(jl)  return jl_nil(jl);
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
            wlr_seat_keyboard_notify_key(server.seat, t, it, 0);
        }
        cu_held_keys.count = 0;
    }
    if cu_held_mods {
        cu_held_mods = 0;
        cu_send_mods(0);
    }
    return jl_bool(jl, true);
}

// --- Capture (GPU grab on host thread, swizzle + PNG encode on vm_thread) ---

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
    } else {
        if !(rw > 0 && rh > 0) {
            jl_fail(jl, "capture: region width and height must be positive");
            return jl_nil(jl);
        }
        scale = cu_pick_scale(rx, ry, rw, rh);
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

    fmt := wlr_drm_format_set_get(formats, DRM_XRGB8888); // XRGB8888
    if !fmt {
        fmt = wlr_drm_format_set_get(formats, DRM_ARGB8888); // ARGB8888
    }

    if !fmt {
        jl_fail(jl, "capture: no supported XRGB8888 or ARGB8888 format");
        return jl_nil(jl);
    }

    // Cancel client-side key repeat before GPU render/readback can stall the event loop.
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

cu_capture_vm :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    meta := ipc_forward(jl, "__cu-capture-grab", args);
    if jl.failed || jl_is_nil(meta)  return jl_nil(jl);

    token := cast(u64) jl_to_number(jl, jl_next_arg(jl, *meta));
    path  := jl_to_string(jl, jl_next_arg(jl, *meta));
    w     := cast(s32) jl_to_number(jl, jl_next_arg(jl, *meta));
    h     := cast(s32) jl_to_number(jl, jl_next_arg(jl, *meta));
    scale := jl_to_number(jl, jl_next_arg(jl, *meta));
    _     := jl_to_number(jl, jl_next_arg(jl, *meta));
    _     =  jl_to_number(jl, jl_next_arg(jl, *meta));
    if jl.failed  return jl_nil(jl);

    found, job := cu_take_job(token);
    if !found {
        jl_fail(jl, "capture: internal job buffer missing");
        return jl_nil(jl);
    }
    defer array_reset(*job.pixels);

    swap_rb: bool;
    if job.format == {
        case DRM_ABGR8888; swap_rb = false;
        case DRM_XBGR8888; swap_rb = false;
        case DRM_ARGB8888; swap_rb = true;
        case DRM_XRGB8888; swap_rb = true;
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

    written := Stbi_Write.stbi_write_png(temp_c_string(path), job.width, job.height, 4, rgba.data, job.width * 4);
    if !written {
        jl_fail(jl, "capture: stbi_write_png failed for \"%\"", path);
        return jl_nil(jl);
    }

    p := cu_plist(jl);
    cu_put(*p, "path",   jl_string(jl, path));
    cu_put(*p, "width",  jl_number(jl, cast(float64) w));
    cu_put(*p, "height", jl_number(jl, cast(float64) h));
    cu_put(*p, "scale",  jl_number(jl, scale));
    return cu_finish(*p);
}
