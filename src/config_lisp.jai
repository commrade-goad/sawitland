CONFIG_MAX_STRING  :: 0;
CONFIG_MAX_STRINGS :: 0;

// The names `set` and the bindings take, also what ipc_query.jai prints.
Named :: struct { name: string; value: int; }

MODIFIERS := Named.[.{"Mod", cast(int) MOD}, .{"Ctrl", cast(int) CTRL}, .{"Alt", cast(int) ALT},
    .{"Super", cast(int) SUPER}, .{"Shift", cast(int) SHIFT}];

INHIBIT_IDLE := Named.[.{"none", cast(int) Inhibit_Idle.NONE}, .{"open", cast(int) Inhibit_Idle.OPEN},
    .{"visible", cast(int) Inhibit_Idle.VISIBLE}, .{"focus", cast(int) Inhibit_Idle.FOCUS},
    .{"fullscreen", cast(int) Inhibit_Idle.FULLSCREEN}];

LAYOUTS := Named.[.{"tile", cast(int) Layout.TILE}, .{"monocle", cast(int) Layout.MONOCLE},
    .{"floating", cast(int) Layout.FLOATING}];

TAP_BUTTON_MAPS := Named.[.{"lrm", cast(int) libinput_config_tap_button_map.LRM},
    .{"lmr", cast(int) libinput_config_tap_button_map.LMR}];

SCROLL_METHODS := Named.[.{"none", cast(int) libinput_config_scroll_method.NO_SCROLL},
    .{"2fg", cast(int) libinput_config_scroll_method._2FG}, .{"edge", cast(int) libinput_config_scroll_method.EDGE},
    .{"button", cast(int) libinput_config_scroll_method.ON_BUTTON_DOWN}];

CLICK_METHODS := Named.[.{"default", cast(int) CLICK_DEFAULT},
    .{"none", cast(int) libinput_config_click_method.NONE},
    .{"button-areas", cast(int) libinput_config_click_method.BUTTON_AREAS},
    .{"clickfinger", cast(int) libinput_config_click_method.CLICKFINGER}];

SEND_EVENTS := Named.[.{"enabled", cast(int) libinput_config_send_events_mode.ENABLED},
    .{"disabled", cast(int) libinput_config_send_events_mode.DISABLED},
    .{"disabled-on-external-mouse", cast(int) libinput_config_send_events_mode.DISABLED_ON_EXTERNAL_MOUSE}];

ACCEL_PROFILES := Named.[.{"adaptive", cast(int) libinput_config_accel_profile.ADAPTIVE},
    .{"flat", cast(int) libinput_config_accel_profile.FLAT}];

SUBPIXELS := Named.[.{"unknown", cast(int) wl_output_subpixel.UNKNOWN}, .{"none", cast(int) wl_output_subpixel.NONE},
    .{"rgb", cast(int) wl_output_subpixel.HORIZONTAL_RGB}, .{"bgr", cast(int) wl_output_subpixel.HORIZONTAL_BGR},
    .{"vrgb", cast(int) wl_output_subpixel.VERTICAL_RGB}, .{"vbgr", cast(int) wl_output_subpixel.VERTICAL_BGR}];

SCALE_FILTERS := Named.[.{"linear", cast(int) Scale_Filter.LINEAR}, .{"nearest", cast(int) Scale_Filter.NEAREST},
    .{"smart", cast(int) Scale_Filter.SMART}];

MOUSE_BUTTONS := Named.[.{"left", cast(int) BTN_LEFT}, .{"right", cast(int) BTN_RIGHT},
    .{"middle", cast(int) BTN_MIDDLE}, .{"side", cast(int) BTN_SIDE}, .{"extra", cast(int) BTN_EXTRA}];

SCROLL_DIRECTIONS := Named.[.{"up", cast(int) Scroll.UP}, .{"down", cast(int) Scroll.DOWN},
    .{"left", cast(int) Scroll.LEFT}, .{"right", cast(int) Scroll.RIGHT}];

GESTURES := Named.[.{"left", cast(int) Gesture.LEFT}, .{"right", cast(int) Gesture.RIGHT},
    .{"up", cast(int) Gesture.UP}, .{"down", cast(int) Gesture.DOWN},
    .{"in", cast(int) Gesture.IN}, .{"out", cast(int) Gesture.OUT}];

DIRECTIONS := Named.[.{"left", cast(int) wlr_direction.LEFT}, .{"right", cast(int) wlr_direction.RIGHT},
    .{"up", cast(int) wlr_direction.UP}, .{"down", cast(int) wlr_direction.DOWN}];

name_of :: (table: [] Named, value: int) -> string {
    for table  if it.value == value  return it.name;
    return "";
}

Action :: #type (argument: Argument);

Power :: enum { OFF; ON; TOGGLE; }

TOOL_MODES := Named.[.{"absolute", cast(int) Tool_Mode.ABSOLUTE}, .{"relative", cast(int) Tool_Mode.RELATIVE}];

INPUT_TYPES := string.["keyboard", "touchpad", "mouse", "tablet", "touch"];

// The keys (set KIND ...) takes, in the order `get` and `rules` give them.
WM_KEYS        := string.["mod", "border-width", "gap", "snap", "sloppy-focus", "focus-on-activation",
                          "allow-tearing", "tag-count", "master-factor", "master-count", "root-color", "border-normal",
                          "border-focused", "border-urgent", "fullscreen-color", "locked-color", "cursor-size", "cursor-theme"];
OUTPUT_KEYS    := string.["enabled", "scale", "position", "transform", "flipped", "mode", "custom-mode",
                          "modeline", "adaptive-sync", "hdr", "icc", "subpixel", "scale-filter", "mirror", "layout",
                          "master-factor", "master-count"];
KEYBOARD_KEYS  := string.["xkb-rules", "xkb-model", "xkb-layout", "xkb-variant", "xkb-options",
                          "repeat-rate", "repeat-delay"];
POINTER_KEYS   := string.["tap-to-click", "tap-and-drag", "drag-lock", "tap-button-map", "natural-scroll",
                          "disable-while-typing", "left-handed", "middle-emulation", "scroll-method", "click-method",
                          "send-events", "accel-profile", "accel-speed", "scroll-factor"];
SURFACE_KEYS   := string.["map-to-output", "map-to-region", "calibration-matrix", "map-from-region", "tool-mode"];
TABLET_KEYS    := string.["map-from-region", "tool-mode"];
WINDOW_KEYS    := string.["floating", "sticky", "tag", "output", "border-width", "inhibit-idle", "animate", "open-style"];
ANIMATION_KEYS := string.["enabled", "duration", "curve", "style", "scale"];

// For these nil means no. For any other output, input or window key it takes back what was set.
BOOLEAN_KEYS := string.["animate", "enabled", "flipped", "custom-mode", "adaptive-sync", "hdr", "tap-to-click",
                        "tap-and-drag", "drag-lock", "natural-scroll", "disable-while-typing", "left-handed",
                        "middle-emulation", "floating", "sticky"];

// Whether a selector with this :type, or "" for none, may be told `key`.
input_key_applies :: (type: string, key: string) -> bool {
    if !type                           return true;
    if array_find(KEYBOARD_KEYS, key)  return type == "keyboard";
    if array_find(POINTER_KEYS, key)   return type == "touchpad" || type == "mouse";
    if array_find(TABLET_KEYS, key)    return type == "tablet";
    return                             type != "keyboard";
}

POWER_STATES := Named.[.{"off", cast(int) Power.OFF}, .{"on", cast(int) Power.ON},
    .{"toggle", cast(int) Power.TOGGLE}];

Kind :: enum { NONE; COMMAND; STEP; AMOUNT; LAYOUT; VIEW_TAG; TAG; DIRECTION; POWER; }

Action_Info :: struct {
    name:      string;
    action:    Action;
    kind:      Kind;
    for_mouse: bool;  // Only works with (mouse ...).
}

ACTIONS := Action_Info.[
    .{"spawn",                    spawn_action,             .COMMAND,   false},
    .{"quit",                     quit,                     .NONE,      false},
    .{"close",                    close_focused,            .NONE,      false},
    .{"focus-next",               focus_next,               .STEP,      false},
    .{"move-in-stack",            move_in_stack,            .STEP,      false},
    .{"toggle-sticky",            toggle_sticky,            .NONE,      false},
    .{"zoom",                     zoom,                     .NONE,      false},
    .{"master-factor",            change_mfact,             .AMOUNT,    false},
    .{"master-count",             change_nmaster,           .STEP,      false},
    .{"move-x",                   move_x,                   .AMOUNT,    false},
    .{"move-y",                   move_y,                   .AMOUNT,    false},
    .{"resize-width",             resize_width,             .AMOUNT,    false},
    .{"resize-height",            resize_height,            .AMOUNT,    false},
    .{"layout",                   set_layout,               .LAYOUT,    false},
    .{"toggle-shortcuts-inhibit", toggle_shortcuts_inhibit, .NONE,      false},
    .{"toggle-floating",          toggle_floating,          .NONE,      false},
    .{"toggle-fullscreen",        toggle_fullscreen,        .NONE,      false},
    .{"dpms",                     dpms,                     .POWER,     false},
    .{"view",                     view_tags,                .VIEW_TAG,  false},
    .{"tag",                      tag_focused,              .TAG,       false},
    .{"toggle-view",              toggle_view_tags,         .TAG,       false},
    .{"toggle-tag",               toggle_focused_tag,       .TAG,       false},
    .{"focus-output",             focus_output,             .DIRECTION, false},
    .{"move-to-output",           move_to_output,           .DIRECTION, false},
    .{"view-step",                view_step,                .STEP,      false},
    .{"view-occupied",            view_occupied,            .STEP,      false},
    .{"move",                     move_window,              .NONE,      true},
    .{"resize",                   resize_window,            .NONE,      true},
];

// Evaluates `path` and whatever it requires on top of `target`. A missing main file is
// fine. Every file looked at is added to `watch`, before it is read.
config_load :: (path: string, target: *Config, watch: *Config_Watch) -> success: bool, error: string {
    watch_file(watch, path);
    if !file_exists(path)  return true, "";

    loader := Loader.{config = target, watch = watch};
    loader.loaded.allocator = temp;

    jl: Jl;
    jl.max_string  = CONFIG_MAX_STRING;
    jl.max_strings = CONFIG_MAX_STRINGS;
    jl_init(*jl);
    defer jl_deinit(*jl);
    jl_define(*jl, "set",         native_set,          *loader);
    jl_define(*jl, "bind",        native_bind,         *loader);
    jl_define(*jl, "bind-locked", native_bind_locked,  *loader);
    jl_define(*jl, "unbind",      native_unbind,       *loader);
    jl_define(*jl, "bindswitch",  native_bindswitch,   *loader);
    jl_define(*jl, "unbindswitch",native_unbindswitch, *loader);
    jl_define(*jl, "unbind-all",  native_unbind_all,   *loader);
    jl_define(*jl, "mouse",       native_mouse,        *loader);
    jl_define(*jl, "scroll",      native_scroll,       *loader);
    jl_define(*jl, "require",     native_require,      *loader);
    jl_define(*jl, "exec",        native_exec,         *loader);
    jl_define(*jl, "exec-once",   native_exec_once,    *loader);
    jl_define(*jl, "gesture",     native_gesture,      *loader);

    load_file(*jl, *loader, path);
    if !jl.failed  return true, "";
    return false, tprint("%: %", loader.error_file, jl.error);
}

// Defines the forms that add to or change the running settings, for ipc.jai.
config_define_running :: (jl: *Jl) {
    running_loader.config = *config;
    jl_define(jl, "set",        native_set_running);
    jl_define(jl, "bind",       native_bind,            *running_loader);
    jl_define(jl, "bind-locked", native_bind_locked,    *running_loader);
    jl_define(jl, "unbind",     native_unbind,          *running_loader);
    jl_define(jl, "bindswitch", native_bindswitch,      *running_loader);
    jl_define(jl, "unbindswitch", native_unbindswitch,  *running_loader);
    jl_define(jl, "unbind-all", native_unbind_all,      *running_loader);
    jl_define(jl, "mouse",      native_mouse,           *running_loader);
    jl_define(jl, "scroll",     native_scroll,          *running_loader);
    jl_define(jl, "gesture",    native_gesture,         *running_loader);
}

// Runs the action `name`, taking what a binding would.
config_run_action :: (jl: *Jl, name: *Jl_Object, args: *Jl_Object) {
    rest := jl_cons(jl, name, args);
    action, argument := parse_action(jl, null, *rest, false);
    if !jl.failed && !jl_is_nil(rest)  jl_fail(jl, "too many arguments");
    if !jl.failed  action(argument);
}

#scope_file

Loader :: struct {
    config: *Config;
    watch:  *Config_Watch;
    loaded: [..] string;  // Each file runs once, which also ends require cycles.
    directory:  string;   // Of the file being run; `require` is relative to it.
    error_file: string;
}

running_loader: Loader;

// `set` over the socket: applied at once, or not at all.
native_set_running :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    old     := config;
    changed := config;
    // `old` still needs the lists as they were.
    changed.inputs    = [..] Input_Rule.{};
    changed.outputs   = [..] Output_Rule.{};
    changed.windows   = [..] Window_Rule.{};
    changed.tag_names = [..] Tag_Name.{};
    for config.inputs     array_add(*changed.inputs, it);
    for config.outputs    array_add(*changed.outputs, it);
    for config.windows    array_add(*changed.windows, it);
    for config.tag_names  array_add(*changed.tag_names, it);

    loader := Loader.{config = *changed};
    native_set(jl, args, *loader);
    config.strings = changed.strings;  // May have moved, and owns the new copies either way.
    if jl.failed {
        array_reset(*changed.inputs);
        array_reset(*changed.outputs);
        array_reset(*changed.windows);
        array_reset(*changed.tag_names);
    } else {
        config = changed;
        apply_config(*old);
        array_reset(*old.inputs);
        array_reset(*old.outputs);
        array_reset(*old.windows);
        array_reset(*old.tag_names);
    }
    return jl_nil(jl);
}

load_file :: (jl: *Jl, loader: *Loader, path: string) {
    for loader.loaded  if it == path  return;
    array_add(*loader.loaded, copy_string(path,, temp));

    watch_file(loader.watch, path);
    source, ok := read_entire_file(path, log_errors = false);
    if !ok {
        jl_fail(jl, "cannot read %", path);
        if !loader.error_file  loader.error_file = copy_string(path,, temp);
        return;
    }
    defer free(source);

    previous := loader.directory;
    loader.directory = directory_of(path);
    defer loader.directory = previous;

    reader := Jl_Reader.{text = source};
    save   := jl_save(jl);
    while !jl.failed {
        jl_restore(jl, save);
        jl.line = reader.line;
        expression := jl_read(jl, *reader);
        if !expression  break;
        jl_eval(jl, expression);
    }
    jl_restore(jl, save);
    if jl.failed && !loader.error_file  loader.error_file = copy_string(path,, temp);
}

// (require "keys.jlisp"): relative to the requiring file; "~/" is the home directory.
native_require :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    loader := cast(*Loader) data;
    name := jl_to_string(jl, jl_next_arg(jl, *args));
    if jl.failed || !name  return jl_nil(jl);

    path: string;
    if begins_with(name, "~/")     path = tprint("%/%", environment("HOME"), slice(name, 2, name.count - 2));
    else if name[0] == #char "/"   path = copy_string(name,, temp);
    else                           path = tprint("%/%", loader.directory, name);

    line := jl.line;
    load_file(jl, loader, path);
    jl.line = line;
    return jl_nil(jl);
}

// (exec "cmd") and (exec-once "cmd"). Only noted here: they run once the whole file has
// loaded, see run_execs.
native_exec :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    add_exec(jl, args, data, false);
    return jl_nil(jl);
}

native_exec_once :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    add_exec(jl, args, data, true);
    return jl_nil(jl);
}

add_exec :: (jl: *Jl, args: *Jl_Object, data: *void, once: bool) {
    c := (cast(*Loader) data).config;
    rest := args;
    command := jl_to_string(jl, jl_next_arg(jl, *rest));
    if !jl.failed && !jl_is_nil(rest)  jl_fail(jl, "one command string, the shell splits it");
    if !jl.failed  array_add(*c.execs, .{keep(c, command), once});
}

// (set KIND [selector ...] :key value ...). Selectors and settings are both keywords;
// leaving the selector out means all of that kind.
native_set :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    c := (cast(*Loader) data).config;
    if jl_is_nil(args) {
        jl_fail(jl, "set takes :wm, :output, :input, :window, :animation or :tag first");
        return jl_nil(jl);
    }
    kind := jl_to_key(jl, jl_next_arg(jl, *args));
    if !jl.failed && kind != "wm" && kind != "output" && kind != "input" && kind != "window" && kind != "animation" && kind != "tag" {
        jl_fail(jl, "set takes :wm, :output, :input, :window, :animation or :tag first, not :%", kind);
    }

    pairs: [..] Pair;
    pairs.allocator = temp;
    while !jl_is_nil(args) && !jl.failed {
        key   := jl_to_key(jl, jl_next_arg(jl, *args));
        value := jl_next_arg(jl, *args);
        array_add(*pairs, .{key, value});
    }
    if jl.failed  return jl_nil(jl);

    if kind == {
        case "wm";        for pairs  set_wm(jl, c, it.key, it.value);
        case "output";    set_output(jl, c, pairs);
        case "input";     set_input(jl, c, pairs);
        case "window";    set_window(jl, c, pairs);
        case "animation"; set_animation(jl, c, pairs);
        case "tag";       set_tag(jl, c, pairs);
    }
    return jl_nil(jl);
}

Pair :: struct {
    key:   string;
    value: *Jl_Object;
}

// The value of a selector, "" if it was not given.
selector :: (jl: *Jl, pairs: [] Pair, name: string) -> string {
    for pairs  if it.key == name {
        text := jl_to_string(jl, it.value);
        if !jl.failed && !text  jl_fail(jl, ":% cannot be empty, leave it out for all", name);
        return text;
    }
    return "";
}

set_tag :: (jl: *Jl, c: *Config, pairs: [] Pair) {
    tag := 0;
    value: *Jl_Object;
    output := selector(jl, pairs, "output");
    for pairs {
        if jl.failed  return;
        if it.key == {
            case "id";      tag = xx number(jl, it.value, 1, MAX_TAGS);
            case "output";
            case "name";    value = it.value;
            case;           jl_fail(jl, "unknown :tag setting :%", it.key);
        }
    }
    if !jl.failed && !tag    jl_fail(jl, "say which tag with :id");
    if !jl.failed && !value  jl_fail(jl, "nothing to set");
    if jl.failed  return;

    name: string;
    if !jl_is_nil(value) {
        name = jl_to_string(jl, value);
        if !jl.failed && (!name || name == "all")  jl_fail(jl, "a tag cannot be called \"%\", nil takes a name back", name);
        if jl.failed  return;
    }
    for c.tag_names  if it.tag == tag && it.output == output  remove it;
    if name  array_add(*c.tag_names, .{tag, keep(c, output), keep(c, name)});
}

set_wm :: (jl: *Jl, c: *Config, key: string, value: *Jl_Object) {
    if jl.failed  return;
    if key == {
        case "mod";
            mod := parse_modifier(jl_to_string(jl, value));
            if mod && mod != MOD  c.mod = mod;
            else                  jl_fail(jl, "mod must be \"alt\", \"super\", \"ctrl\" or \"shift\"");
        case "border-width";   c.border_width  = xx number(jl, value, 0, 100);
        case "gap";            c.gap           = xx number(jl, value, 0, 500);
        case "master-factor";  c.master_factor = xx number(jl, value, 0.1, 0.9);
        case "master-count";   c.master_count  = xx number(jl, value, 0, 100);
        case "snap";           c.snap          = xx number(jl, value, 0, 500);
        case "sloppy-focus";   c.sloppy_focus  = !jl_is_nil(value);
        case "allow-tearing";  c.allow_tearing = !jl_is_nil(value);

        case "root-color";        c.root_color       = color(jl, value);
        case "border-normal";     c.border_normal    = color(jl, value);
        case "border-focused";    c.border_focused   = color(jl, value);
        case "border-urgent";     c.border_urgent    = color(jl, value);
        case "fullscreen-color";  c.fullscreen_color = color(jl, value);
        case "locked-color";      c.locked_color     = color(jl, value);

        case "cursor-size";  c.cursor_size  = xx number(jl, value, 8, 256);
        case "cursor-theme"; c.cursor_theme = keep(c, jl_to_string(jl, value));
        case "tag-count";    c.tag_count    = xx number(jl, value, 1, MAX_TAGS);
        case "focus-on-activation";  c.focus_on_activation = !jl_is_nil(value);
        case;
            #if COMPUTER_USE {
                if key == CU_CONFIG_KEY {
                    c.allow_computer_use = !jl_is_nil(value);
                    return;
                }
            }
            jl_fail(jl, "unknown :wm setting :%", key);
    }
}

set_output :: (jl: *Jl, c: *Config, pairs: [] Pair) {
    name := selector(jl, pairs, "name");
    settings := 0;
    for pairs {
        if jl.failed  return;
        if it.key == "name"  continue;
        settings += 1;
        if !array_find(OUTPUT_KEYS, it.key) {
            jl_fail(jl, "unknown :output setting :%", it.key);
            return;
        }

        key := it.key;
        index := -1;
        for c.outputs  if it.name == name && it.key == key  index = it_index;
        if jl_is_nil(it.value) && !array_find(BOOLEAN_KEYS, key) {
            if index >= 0  array_ordered_remove_by_index(*c.outputs, index);
            continue;
        }
        value := output_setting(jl, c, key, it.value);
        if jl.failed  return;
        // Both say what the mode is, so the last one has to be alone.
        other := ifx key == "mode" then "modeline" else ifx key == "modeline" then "mode" else "";
        if other  for c.outputs  if it.name == name && it.key == other  remove it;
        index = -1;
        for c.outputs  if it.name == name && it.key == key  index = it_index;
        if index >= 0  c.outputs[index].value = value;
        else           array_add(*c.outputs, .{keep(c, name), keep(c, key), value});
    }
    if !settings  jl_fail(jl, "nothing to set");
}

// Only the fields behind `key` are filled in.
output_setting :: (jl: *Jl, c: *Config, key: string, value: *Jl_Object) -> Output_Settings {
    s: Output_Settings;
    if key == {
        case "enabled";        s.enabled       = !jl_is_nil(value);
        case "mirror";         s.mirror        = keep(c, jl_to_string(jl, value));
        case "master-factor";  s.master_factor = xx number(jl, value, 0.1, 0.9);
        case "master-count";   s.master_count  = xx number(jl, value, 0, 100);
        case "scale";          s.scale         = xx number(jl, value, 0.25, 8);
        case "position";
            v: [2] float64;
            rest := numbers(jl, value, v, -100000, 100000);
            if !jl.failed && !jl_is_nil(rest)  jl_fail(jl, "a position is x and y");
            s.x, s.y = xx v[0], xx v[1];
        case "flipped";        s.flipped       = !jl_is_nil(value);
        case "mode";
            text := jl_to_string(jl, value);
            ok, width, height, refresh := parse_mode(text);
            if !ok  jl_fail(jl, "a mode looks like \"1920x1080@60\", not '%'", text);
            s.width, s.height, s.refresh = width, height, refresh;
        case "hdr";            s.hdr           = !jl_is_nil(value);
        case "adaptive-sync";  s.adaptive_sync = !jl_is_nil(value);
        case "icc";            s.icc           = keep(c, jl_to_string(jl, value));
        case "custom-mode";    s.custom_mode   = !jl_is_nil(value);
        case "modeline";
            ok, modeline := parse_modeline(jl_to_string(jl, value));
            if !ok  jl_fail(jl, "a modeline is: MHz, four horizontal and four vertical numbers, then flags");
            s.modeline = modeline;
        case "subpixel";       s.subpixel      = xx choice(jl, value, SUBPIXELS);
        case "scale-filter";   s.scale_filter  = xx choice(jl, value, SCALE_FILTERS);
        case "transform";
            degrees := cast(int) number(jl, value, 0, 270);
            if degrees % 90  jl_fail(jl, "transform is 0, 90, 180 or 270");
            s.rotation = xx degrees;
        case "layout";         s.layout        = xx choice(jl, value, LAYOUTS);
    }
    return s;
}

set_input :: (jl: *Jl, c: *Config, pairs: [] Pair) {
    type := selector(jl, pairs, "type");
    name := selector(jl, pairs, "name");
    if !jl.failed && type && name  jl_fail(jl, "select an input by :type or by :name, not both");
    if !jl.failed && type && !array_find(INPUT_TYPES, type)  jl_fail(jl, "no input :type \"%\", there are %", type, INPUT_TYPES);

    settings := 0;
    for pairs {
        if jl.failed  return;
        key := it.key;
        if key == "type" || key == "name"  continue;
        settings += 1;
        if !array_find(KEYBOARD_KEYS, key) && !array_find(POINTER_KEYS, key) && !array_find(SURFACE_KEYS, key) {
            jl_fail(jl, "unknown :input setting :%", key);
            return;
        }
        if !input_key_applies(type, key) {
            jl_fail(jl, ":% does not apply to \"%\"", key, type);
            return;
        }

        index := -1;
        for c.inputs  if it.type == type && it.name == name && it.key == key  index = it_index;
        if jl_is_nil(it.value) && !array_find(BOOLEAN_KEYS, key) {
            if index >= 0  array_ordered_remove_by_index(*c.inputs, index);
            continue;
        }
        value := input_setting(jl, c, key, it.value);
        if jl.failed  return;
        if index >= 0  c.inputs[index].value = value;
        else           array_add(*c.inputs, .{keep(c, type), keep(c, name), keep(c, key), value});
    }
    if !settings  jl_fail(jl, "nothing to set");
}

// Only the field behind `key` is filled in.
input_setting :: (jl: *Jl, c: *Config, key: string, value: *Jl_Object) -> Input_Settings {
    s: Input_Settings;
    if key == {
        case "tap-to-click";          s.tap_to_click         = !jl_is_nil(value);
        case "tap-and-drag";          s.tap_and_drag         = !jl_is_nil(value);
        case "drag-lock";             s.drag_lock            = !jl_is_nil(value);
        case "natural-scroll";        s.natural_scroll       = !jl_is_nil(value);
        case "disable-while-typing";  s.disable_while_typing = !jl_is_nil(value);
        case "left-handed";           s.left_handed          = !jl_is_nil(value);
        case "middle-emulation";      s.middle_emulation     = !jl_is_nil(value);
        case "accel-speed";           s.accel_speed          = number(jl, value, -1, 1);
        case "scroll-factor";         s.scroll_factor        = number(jl, value, 0.1, 10);
        case "tap-button-map";        s.tap_button_map       = xx choice(jl, value, TAP_BUTTON_MAPS);
        case "scroll-method";         s.scroll_method        = xx choice(jl, value, SCROLL_METHODS);
        case "click-method";          s.click_method         = xx choice(jl, value, CLICK_METHODS);
        case "send-events";           s.send_events          = xx choice(jl, value, SEND_EVENTS);
        case "accel-profile";         s.accel_profile        = xx choice(jl, value, ACCEL_PROFILES);
        case "map-to-output";         s.map_to_output        = keep(c, jl_to_string(jl, value));
        case "map-to-region";         s.map_to_region        = layout_box(jl, value);
        case "map-from-region";       s.map_from_region      = tablet_region(jl, value);
        case "tool-mode";             s.tool_mode            = xx choice(jl, value, TOOL_MODES);
        case "calibration-matrix";    s.calibration_matrix   = calibration(jl, value);
        case "xkb-rules";             s.xkb_rules            = keep(c, jl_to_string(jl, value));
        case "xkb-model";             s.xkb_model            = keep(c, jl_to_string(jl, value));
        case "xkb-layout";            s.xkb_layout           = keep(c, jl_to_string(jl, value));
        case "xkb-variant";           s.xkb_variant          = keep(c, jl_to_string(jl, value));
        case "xkb-options";           s.xkb_options          = keep(c, jl_to_string(jl, value));
        case "repeat-rate";           s.repeat_rate          = xx number(jl, value, 0, 1000);
        case "repeat-delay";          s.repeat_delay         = xx number(jl, value, 1, 10000);
    }
    return s;
}

set_window :: (jl: *Jl, c: *Config, pairs: [] Pair) {
    app_id := selector(jl, pairs, "app-id");
    title  := selector(jl, pairs, "title");
    if jl.failed  return;

    index := -1;
    for c.windows  if it.app_id == app_id && it.title == title  index = it_index;
    rule: Window_Rule;
    if index >= 0  rule = c.windows[index];
    else           rule.app_id, rule.title = keep(c, app_id), keep(c, title);

    settings := 0;
    for pairs {
        if jl.failed  return;
        if it.key == "app-id" || it.key == "title"  continue;
        settings += 1;
        known, flag := array_find(WINDOW_KEYS, it.key);
        if !known {
            jl_fail(jl, "unknown :window setting :%", it.key);
            return;
        }
        bit := cast(Window_Keys) (cast(u32) 1 << cast(u32) flag);
        value := it.value;
        if jl_is_nil(value) && !array_find(BOOLEAN_KEYS, it.key) {
            rule.given &= ~bit;
            continue;
        }
        rule.given |= bit;
        if it.key == {
            case "floating";  rule.floating = !jl_is_nil(value);
            case "sticky";    rule.sticky   = !jl_is_nil(value);
            case "tag";       rule_tags(jl, c, *rule, value);
            case "output";    rule.output   = keep(c, jl_to_string(jl, value));
            case "border-width";  rule.border_width = xx number(jl, value, 0, 100);
            case "inhibit-idle";  rule.inhibit_idle = xx choice(jl, value, INHIBIT_IDLE);
            case "animate";       rule.animate      = !jl_is_nil(value);
            case "open-style";    rule.open_style   = animation_style(jl, value, .OPEN);
        }
    }
    if jl.failed  return;
    if !settings {
        jl_fail(jl, "nothing to set");
        return;
    }
    // The one without a selector stays in front, so that the others win over it.
    if index >= 0              c.windows[index] = rule;
    else if !app_id && !title  array_insert_at(*c.windows, rule, 0);
    else                       array_add(*c.windows, rule);
}

set_animation :: (jl: *Jl, c: *Config, pairs: [] Pair) {
    on := selector(jl, pairs, "on");
    if jl.failed  return;
    event := Animation_Event.DEFAULTS;
    if on {
        known, index := array_find(ANIMATION_EVENTS, on);
        if !known {
            jl_fail(jl, "no animation :on \"%\", there are %", on, ANIMATION_EVENTS);
            return;
        }
        event = cast(Animation_Event) (index + 1);
    }

    rule := c.animation[cast(int) event];
    settings := 0;
    for pairs {
        if jl.failed  return;
        if it.key == "on"  continue;
        settings += 1;
        known, index := array_find(ANIMATION_KEYS, it.key);
        if !known {
            jl_fail(jl, "unknown :animation setting :%", it.key);
            return;
        }
        if it.key == "style" && event != .OPEN && event != .CLOSE && event != .TAGS {
            jl_fail(jl, ":style goes with :on \"open\", \"close\" or \"tags\"");
            return;
        }
        if it.key == "scale" && event != .OPEN && event != .CLOSE {
            jl_fail(jl, ":scale goes with :on \"open\" or \"close\"");
            return;
        }

        bit := cast(Animation_Given) (cast(u32) 1 << cast(u32) index);
        value := it.value;
        if jl_is_nil(value) && it.key != "enabled" {
            rule.given &= ~bit;
            continue;
        }
        rule.given |= bit;
        if it.key == {
            case "enabled";   rule.enabled  = !jl_is_nil(value);
            case "duration";  rule.duration = xx number(jl, value, 0, 2000);
            case "curve";     rule.curve    = animation_curve(jl, value);
            case "style";     rule.style    = animation_style(jl, value, event);
            case "scale";     rule.scale    = xx number(jl, value, 0.1, 2);
        }
    }
    if !settings  jl_fail(jl, "nothing to set");
    if !jl.failed  c.animation[cast(int) event] = rule;
}

animation_style :: (jl: *Jl, value: *Jl_Object, event: Animation_Event) -> Animation_Style {
    style := cast(Animation_Style) choice(jl, value, ANIMATION_STYLES);
    if jl.failed  return style;
    fits := ifx event == .TAGS then style != .ZOOM else style != .SLIDE_VERTICAL;
    if !fits  jl_fail(jl, "that :style does not go with :on \"%\"", ANIMATION_EVENTS[cast(int) event - 1]);
    return style;
}

// A name, or the two control points of a cubic bezier.
animation_curve :: (jl: *Jl, value: *Jl_Object) -> [4] float {
    curve: [4] float;
    if value.type != .PAIR {
        name := jl_to_string(jl, value);
        known, index := array_find(ANIMATION_CURVES, name);
        if !known {
            jl_fail(jl, ":curve is [x1 y1 x2 y2] or one of %", ANIMATION_CURVES);
            return curve;
        }
        return CURVE_POINTS[index];
    }
    rest := value;
    for * curve {
        if jl_is_nil(rest) {
            jl_fail(jl, ":curve takes four numbers");
            return curve;
        }
        // The x of a control point is time, which cannot run backwards.
        low, high: float64 = 0, 1;
        if it_index & 1  low, high = -2, 3;
        it.* = xx number(jl, jl_next_arg(jl, *rest), low, high);
    }
    if !jl_is_nil(rest)  jl_fail(jl, ":curve takes four numbers");
    return curve;
}

// A tag's number or name, or a list of them.
rule_tags :: (jl: *Jl, c: *Config, rule: *Window_Rule, value: *Jl_Object) {
    rule.tags = 0;
    rule.tag_name_count = 0;
    rest := value;
    while !jl.failed {
        item := value;
        if value.type == .PAIR  item = jl_next_arg(jl, *rest);
        if item.type == .STRING {
            if rule.tag_name_count == MAX_RULE_TAG_NAMES {
                jl_fail(jl, "at most % tag names in a rule", MAX_RULE_TAG_NAMES);
                return;
            }
            rule.tag_names[rule.tag_name_count] = keep(c, item.text);
            rule.tag_name_count += 1;
        } else {
            rule.tags |= 1 << (cast(u32) number(jl, item, 1, MAX_TAGS) - 1);
        }
        if value.type != .PAIR || jl_is_nil(rest)  break;
    }
}

// (bind "Mod+Shift+Return" :zoom), (bind "Mod+p" :spawn "tmenu_run"). Replaces the same keys.
native_bind :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    c := (cast(*Loader) data).config;
    mods, key := combo(jl, jl_next_arg(jl, *args));
    action, argument := parse_action(jl, c, *args, false);
    sym := key_symbol(jl, key);
    if jl.failed  return jl_nil(jl);

    remove_key(c, mods, sym);
    array_add(*c.keys, .{mods, sym, action, argument});
    return jl_nil(jl);
}

// (bind-locked "XF86AudioMute" :spawn "..."): also works on the lock screen. Only for
// spawn and dpms, so that nobody can move windows about behind the lock.
native_bind_locked :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    c := (cast(*Loader) data).config;
    mods, key := combo(jl, jl_next_arg(jl, *args));
    action, argument := parse_action(jl, c, *args, false);
    sym := key_symbol(jl, key);
    #if COMPUTER_USE {
        if !jl.failed && action != spawn_action && action != dpms && action != cu_kill_action  jl_fail(jl, "bind-locked only takes 'spawn, 'dpms or 'computer-use-kill");
    } else {
        if !jl.failed && action != spawn_action && action != dpms  jl_fail(jl, "bind-locked only takes 'spawn or 'dpms");
    }
    if jl.failed  return jl_nil(jl);

    remove_key(c, mods, sym);
    array_add(*c.locked_keys, .{mods, sym, action, argument});
    return jl_nil(jl);
}

native_unbind :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    c := (cast(*Loader) data).config;
    mods, key := combo(jl, jl_next_arg(jl, *args));
    sym := key_symbol(jl, key);
    if !jl.failed  remove_key(c, mods, sym);
    return jl_nil(jl);
}

// (bindswitch "lid:on" :action), or "tablet:off" / "lid:toggle".
native_bindswitch :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    c := (cast(*Loader) data).config;
    switch_type, trigger := switch_combo(jl, jl_next_arg(jl, *args));
    action, argument := parse_action(jl, c, *args, false);
    if jl.failed  return jl_nil(jl);

    remove_switch(c, switch_type, trigger);
    array_add(*c.switches, .{switch_type, trigger, action, argument});
    return jl_nil(jl);
}

native_unbindswitch :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    c := (cast(*Loader) data).config;
    switch_type, trigger := switch_combo(jl, jl_next_arg(jl, *args));
    if !jl.failed  remove_switch(c, switch_type, trigger);
    return jl_nil(jl);
}

switch_combo :: (jl: *Jl, object: *Jl_Object) -> wlr_switch_type, Switch_Trigger {
    text := to_lower_copy(jl_to_string(jl, object),, temp);
    parts := split(text, ":",, temp);
    if jl.failed || parts.count != 2 {
        jl_fail(jl, "a switch binding is lid:on, lid:off, tablet:on, tablet:off or either :toggle");
        return .LID, .OFF;
    }

    switch_type: wlr_switch_type;
    if parts[0] == "lid"  switch_type = .LID;
    else if parts[0] == "tablet"  switch_type = .TABLET_MODE;
    else {
        jl_fail(jl, "switch type must be lid or tablet");
        return .LID, .OFF;
    }

    trigger: Switch_Trigger;
    if parts[1] == "on"  trigger = .ON;
    else if parts[1] == "off"  trigger = .OFF;
    else if parts[1] == "toggle"  trigger = .TOGGLE;
    else {
        jl_fail(jl, "switch state must be on, off or toggle");
        trigger = .OFF;
    }
    return switch_type, trigger;
}

remove_switch :: (c: *Config, switch_type: wlr_switch_type, trigger: Switch_Trigger) {
    for c.switches  if it.switch_type == switch_type && it.trigger == trigger  remove it;
}

// Drops all bindings, the built-in number keys included.
native_unbind_all :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    c := (cast(*Loader) data).config;
    c.keys.count    = 0;
    c.locked_keys.count = 0;
    c.buttons.count = 0;
    c.axes.count    = 0;
    c.gestures.count = 0;
    c.switches.count = 0;
    c.number_keys   = false;
    return jl_nil(jl);
}

// (mouse "Mod+Left" :move)
native_mouse :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    c := (cast(*Loader) data).config;
    mods, name := combo(jl, jl_next_arg(jl, *args));
    action, argument := parse_action(jl, c, *args, true);
    if jl.failed  return jl_nil(jl);

    button: u32;
    for MOUSE_BUTTONS  if it.name == name  button = xx it.value;
    if !button {
        jl_fail(jl, "unknown mouse button '%'", name);
        return jl_nil(jl);
    }
    for c.buttons  if it.button == button && it.mods == mods  remove it;
    array_add(*c.buttons, .{mods, button, action, argument});
    return jl_nil(jl);
}

// (scroll "Mod+Up" :spawn "volume up")
native_scroll :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    c := (cast(*Loader) data).config;
    mods, name := combo(jl, jl_next_arg(jl, *args));
    action, argument := parse_action(jl, c, *args, false);
    if jl.failed  return jl_nil(jl);

    found := false;
    direction: Scroll;
    for SCROLL_DIRECTIONS  if it.name == name { direction = xx it.value; found = true; }
    if !found {
        jl_fail(jl, "unknown scroll direction '%'", name);
        return jl_nil(jl);
    }
    for c.axes  if it.direction == direction && it.mods == mods  remove it;
    array_add(*c.axes, .{mods, direction, action, argument});
    return jl_nil(jl);
}

// (gesture "3+Left" :view-step 1), (gesture "Mod+4+In" :close): modifiers, fingers, direction.
native_gesture :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    c := (cast(*Loader) data).config;
    text := to_lower_copy(jl_to_string(jl, jl_next_arg(jl, *args)),, temp);
    action, argument := parse_action(jl, c, *args, false);
    parts := split(text, "+",, temp);
    if jl.failed  return jl_nil(jl);
    if parts.count < 2 {
        jl_fail(jl, "a gesture is fingers and a direction, like \"3+left\"");
        return jl_nil(jl);
    }

    mods: u32;
    for 0..parts.count - 3 {
        mod := parse_modifier(parts[it]);
        if !mod  jl_fail(jl, "unknown modifier '%'", parts[it]);
        mods |= mod;
    }
    fingers, ok, rest := string_to_int(parts[parts.count - 2]);
    gesture := cast(Gesture) choice(jl, jl_string(jl, parts[parts.count - 1]), GESTURES);
    // libinput swipes with 3 fingers or more, and pinches with 2 or more.
    minimum := ifx gesture == .IN || gesture == .OUT then 2 else 3;
    if !ok || rest.count || fingers < minimum || fingers > 5  jl_fail(jl, "% fingers cannot do that", parts[parts.count - 2]);
    if jl.failed  return jl_nil(jl);

    for c.gestures  if it.mods == mods && it.fingers == xx fingers && it.gesture == gesture  remove it;
    array_add(*c.gestures, .{mods, xx fingers, gesture, action, argument});
    return jl_nil(jl);
}

// The action symbol and, for those that take one, its argument.
parse_action :: (jl: *Jl, c: *Config, args: **Jl_Object, for_mouse: bool) -> Action, Argument {
    action: Action;
    argument: Argument;
    kind := Kind.NONE;
    name := jl_to_key(jl, jl_next_arg(jl, args));
    if jl.failed  return action, argument;

    for ACTIONS {
        if it.name != name  continue;
        if it.for_mouse && !for_mouse  jl_fail(jl, "'%' only works with (mouse ...)", name);
        action, kind = it.action, it.kind;
    }
    #if COMPUTER_USE {
        if !action && name == "computer-use-kill" {
            action = cu_kill_action;
            kind   = .NONE;
        }
    }
    if !action {
        jl_fail(jl, "unknown action '%'", name);
        return action, argument;
    }

    // `view` and `layout` without one go back to the previous.
    has_value := !jl_is_nil(args.*);
    if kind == .LAYOUT  argument.i = -1;
    if kind == .NONE || (!has_value && (kind == .VIEW_TAG || kind == .LAYOUT)) {
        if has_value  jl_fail(jl, "'%' takes no argument", name);
        return action, argument;
    }
    value := jl_next_arg(jl, args);
    if jl.failed  return action, argument;

    // When `c` is null (one-shot IPC calls), borrow strings from JL and use live `tag_count`.
    tag_count := ifx c then c.tag_count else config.tag_count;
    if kind == {
        case .COMMAND;
            text := jl_to_string(jl, value);
            argument.command = ifx c then keep(c, text) else text;
        case .STEP;     argument.i = xx number(jl, value, -100, 100);
        case .AMOUNT;   argument.f = xx number(jl, value, -1, 1);
        case .LAYOUT;
            argument.i = choice(jl, value, LAYOUTS);
        case .VIEW_TAG; #through;
        case .TAG;
            if value.type == .NUMBER  argument.i = 1 << (cast(int) number(jl, value, 1, xx tag_count) - 1);
            else {
                text := jl_to_string(jl, value);
                if      text == "all"  argument.i = (1 << tag_count) - 1;
                else if !text          jl_fail(jl, "a tag is 1 to %, its name or \"all\"", tag_count);
                else if c              argument.command = keep(c, text);  // Looked up when used.
                else {
                    output := server.selected_output;
                    tag := tag_by_name(*config, ifx output then to_string(output.wlr.name) else "", text);
                    if tag  argument.i = 1 << (tag - 1);
                    else    jl_fail(jl, "no tag is called \"%\"", text);
                }
            }
        case .DIRECTION;
            argument.i = choice(jl, value, DIRECTIONS);
        case .POWER;
            argument.i = choice(jl, value, POWER_STATES);
            if !jl_is_nil(args.*) {
                text := jl_to_string(jl, jl_next_arg(jl, args));
                argument.command = ifx c then keep(c, text) else text;
            }
    }
    return action, argument;
}

// "Mod+Shift+j" gives the modifiers and "j", lowercased.
combo :: (jl: *Jl, object: *Jl_Object) -> mods: u32, key: string {
    text := to_lower_copy(jl_to_string(jl, object),, temp);
    mods: u32;
    parts := split(text, "+",, temp);
    if jl.failed || !parts.count  return 0, "";
    for 0..parts.count - 2 {
        mod := parse_modifier(parts[it]);
        if !mod  jl_fail(jl, "unknown modifier '%'", parts[it]);
        mods |= mod;
    }
    return mods, parts[parts.count - 1];
}

parse_modifier :: (name: string) -> u32 {
    if name == {
        case "mod";      return MOD;
        case "shift";    return SHIFT;
        case "ctrl";     return CTRL;
        case "control";  return CTRL;
        case "alt";      return ALT;
        case "super";    return SUPER;
        case "logo";     return SUPER;
    }
    return 0;
}

// Any xkb keysym name: "j", "Return", "space", "comma", "XF86AudioMute".
key_symbol :: (jl: *Jl, name: string) -> xkb_keysym_t {
    sym: xkb_keysym_t;
    if name  sym = xkb_keysym_from_name(temp_c_string(name), .CASE_INSENSITIVE);
    if !sym  jl_fail(jl, "unknown key '%'", name);
    return sym;
}

remove_key :: (c: *Config, mods: u32, sym: xkb_keysym_t) {
    for c.keys         if it.sym == sym && it.mods == mods  remove it;
    for c.locked_keys  if it.sym == sym && it.mods == mods  remove it;
}

// JL's strings die with the interpreter.
keep :: (c: *Config, text: string) -> string {
    copy := copy_string(text);
    array_add(*c.strings, copy);
    return copy;
}

// Reads one number for each of `values` and returns what follows them.
numbers :: (jl: *Jl, list: *Jl_Object, values: [] float64, low: float64, high: float64) -> *Jl_Object {
    rest := list;
    if rest.type != .PAIR  jl_fail(jl, "expected a list of % numbers", values.count);
    for *values {
        value := jl_next_arg(jl, *rest);
        if jl.failed  break;
        it.* = number(jl, value, low, high);
    }
    return rest;
}

// [x1 y1 x2 y2] or [x1 y1 x2 y2 :mm]. nil is the whole tablet.
tablet_region :: (jl: *Jl, object: *Jl_Object) -> Tablet_Region {
    if jl_is_nil(object)  return .{};
    v: [4] float64;
    rest := numbers(jl, object, v, 0, 100000);
    mm := false;
    if !jl.failed && !jl_is_nil(rest) {
        unit := jl_to_key(jl, jl_next_arg(jl, *rest));
        if !jl.failed && (unit != "mm" || !jl_is_nil(rest))  jl_fail(jl, "only mm can follow the two corners");
        mm = true;
    }
    if !jl.failed && !mm && (v[2] > 1 || v[3] > 1)  jl_fail(jl, "fractions go from 0 to 1, or end the list with mm");
    if !jl.failed && (v[2] <= v[0] || v[3] <= v[1])  jl_fail(jl, "the second corner must be right of and below the first");
    if jl.failed  return .{};
    return .{v[0], v[1], v[2], v[3], mm, true};
}

// [x y width height] in the layout. nil is no region.
layout_box :: (jl: *Jl, object: *Jl_Object) -> wlr_box {
    if jl_is_nil(object)  return .{};
    v: [4] float64;
    rest := numbers(jl, object, v, -100000, 100000);
    if !jl.failed && !jl_is_nil(rest)  jl_fail(jl, "a region is x y width height");
    if !jl.failed && (v[2] < 1 || v[3] < 1)  jl_fail(jl, "a region needs a width and a height");
    if jl.failed  return .{};
    return .{x = xx v[0], y = xx v[1], width = xx v[2], height = xx v[3]};
}

// Six numbers, or nil for the device's own.
calibration :: (jl: *Jl, object: *Jl_Object) -> Calibration {
    result: Calibration;
    if jl_is_nil(object)  return result;
    v: [6] float64;
    rest := numbers(jl, object, v, -100000, 100000);
    if !jl.failed && !jl_is_nil(rest)  jl_fail(jl, "a matrix is six numbers");
    if jl.failed  return result;
    for v  result.values[it_index] = xx it;
    result.set = true;
    return result;
}

number :: (jl: *Jl, object: *Jl_Object, low: float64, high: float64) -> float64 {
    value := jl_to_number(jl, object);
    if jl.failed  return low;
    // Written this way round so that NaN fails too.
    if !(value >= low && value <= high) {
        jl_fail(jl, "% is outside % to %", value, low, high);
        return low;
    }
    return value;
}

choice :: (jl: *Jl, object: *Jl_Object, table: [] Named) -> int {
    if object.type == .SYMBOL && !object.keyword {
        jl_fail(jl, "expected string or keyword like :%, got %", object.symbol.name, object.symbol.name);
        return table[0].value;
    }
    name := jl_to_string(jl, object);
    for table  if it.name == name  return it.value;
    names: [..] string;
    names.allocator = temp;
    for table  array_add(*names, it.name);
    jl_fail(jl, "'%' is not one of %", name, names);
    return table[0].value;
}

// 0xRRGGBBAA, as in (set :border-focused 0x5b8cccff), or "5b8ccc" with an optional "#"
// and alpha, so that the same string can also go into a command.
color :: (jl: *Jl, object: *Jl_Object) -> [4] float {
    value: u32;
    if object.type == .STRING  value = hex_color(jl, object.text);
    else                       value = cast(u32) number(jl, object, 0, 0xffff_ffff);
    alpha := cast(float) (value & 0xff) / 255;
    result: [4] float;
    // The scene wants premultiplied alpha.
    for 0..2  result[it] = cast(float) ((value >> cast(u32) (24 - 8*it)) & 0xff) / 255 * alpha;
    result[3] = alpha;
    return result;
}

hex_color :: (jl: *Jl, text: string) -> u32 {
    digits := text;
    if begins_with(digits, "#")  advance(*digits);
    value, ok, rest := string_to_int(digits, base = 16);
    if !ok || rest.count || (digits.count != 6 && digits.count != 8) || digits[0] == #char "-" || digits[0] == #char "+" {
        jl_fail(jl, "a color is \"RRGGBB\" or \"RRGGBBAA\", not \"%\"", text);
        return 0;
    }
    if digits.count == 6  return cast(u32) (value << 8 | 0xff);
    return cast(u32) value;
}
