// Default wm config value

MAX_TAGS :: 31;  // Tags are bits, see `tag-count` for how many view-step visits.

SHIFT :: cast(u32) wlr_keyboard_modifier.SHIFT;
CTRL  :: cast(u32) wlr_keyboard_modifier.CTRL;
ALT   :: cast(u32) wlr_keyboard_modifier.ALT;
SUPER :: cast(u32) wlr_keyboard_modifier.LOGO;
MOD   :: cast(u32) 0x8000_0000;  // Stands for config.mod in a binding.

Exec :: struct {
    command: string;
    once:    bool;  // Not again on a reload.
}

// Not libinput's: leaves it to the device, which for some touchpads is clickfinger.
CLICK_DEFAULT :: cast(libinput_config_click_method) 0x7fff_ffff;

// Two corners, in fractions of the tablet or in millimeters.
Tablet_Region :: struct {
    x1, y1, x2, y2: float64;
    mm:  bool;
    set: bool;
}

// The first two rows of libinput's 3x3 matrix.
Calibration :: struct {
    values: [6] float32;
    set:    bool;
}

// What libinput is told, once for touchpads and once for everything else that points.
// A device ignores what it cannot do.
Pointer_Settings :: struct {
    tap_to_click          := true;
    tap_and_drag          := true;
    drag_lock             := false;
    tap_button_map        := libinput_config_tap_button_map.LRM;
    natural_scroll        := true;
    disable_while_typing  := true;
    left_handed           := false;
    middle_emulation      := false;  // Left and right together click middle.
    scroll_method         := libinput_config_scroll_method._2FG;
    click_method          := CLICK_DEFAULT;
    send_events           := libinput_config_send_events_mode.ENABLED;
    accel_profile         := libinput_config_accel_profile.ADAPTIVE;
    accel_speed: float64   = 0;
    scroll_factor: float64 = 1;  // Scroll speed, applied by us and not by libinput.
}

// Empty takes XKB_DEFAULT_LAYOUT and friends from the environment.
Keyboard_Settings :: struct {
    xkb_rules, xkb_model, xkb_layout, xkb_variant, xkb_options: string;
    repeat_rate:  s32 = 35;
    repeat_delay: s32 = 250;
}

Tool_Mode :: enum { ABSOLUTE; RELATIVE; }

// Where a pointer, touchscreen or tablet lands.
Surface_Settings :: struct {
    map_to_output:      string;         // "" leaves it to the device.
    map_to_region:      wlr_box;        // In the layout, and over the output. Unset with no width.
    map_from_region:    Tablet_Region;  // Tablets only.
    tool_mode:          Tool_Mode;      // Tablets only.
    calibration_matrix: Calibration;
}

// Everything a single device can be told.
Input_Settings :: struct {
    using pointer:  Pointer_Settings;
    using keyboard: Keyboard_Settings;
    using surface:  Surface_Settings;
}

// One key from (set :input ...). `value` has only the field behind it filled in.
Input_Rule :: struct {
    type:  string;  // "" for any.
    name:  string;  // A device's name or identifier, "" for any.
    key:   string;
    value: Input_Settings;
}

// One key from (set :output ...), the same way.
Output_Rule :: struct {
    name:  string;  // "" for every output.
    key:   string;
    value: Output_Settings;
}

// One (set :tag ...).
Tag_Name :: struct {
    tag:    int;
    output: string;  // "" for every output; one for an output wins over it there.
    name:   string;
}

// "" if the tag was given no name.
tag_name :: (c: *Config, output: string, tag: int) -> string {
    result: string;
    for c.tag_names {
        if it.tag != tag  continue;
        if output && it.output == output  return it.name;
        if !it.output  result = it.name;
    }
    return result;
}

// The lowest tag going by `name` on that output, 0 if none does.
tag_by_name :: (c: *Config, output: string, name: string) -> int {
    for 1..MAX_TAGS  if tag_name(c, output, it) == name  return it;
    return 0;
}

Config :: struct {
    mod: u32 = ALT;
    number_keys := true;  // The built in tag bindings on 1 to 9.

    border_width:  s32   = 2;
    gap:           s32   = 6;
    master_factor: float = 0.55;
    master_count:  int   = 1;
    tag_count:     int   = 9;
    focus_on_activation := false;  // Jump to a window that asks for attention.
    snap:          s32   = 32;
    sloppy_focus        := true;
    allow_tearing       := true;  // Only for a fullscreen window that asks for it.

    #if COMPUTER_USE  allow_computer_use := false;

    root_color:       [4] float = float.[0.11, 0.11, 0.13, 1.0];
    border_normal:    [4] float = float.[0.27, 0.27, 0.30, 1.0];
    border_focused:   [4] float = float.[0.36, 0.55, 0.80, 1.0];
    border_urgent:    [4] float = float.[0.80, 0.30, 0.30, 1.0];
    fullscreen_color: [4] float = float.[0.0, 0.0, 0.0, 1.0];
    locked_color:     [4] float = float.[0.10, 0.10, 0.10, 1.0];  // Under the lock client.

    cursor_size:  u32 = 24;
    cursor_theme: string;  // "" takes XCURSOR_THEME, or "default".

    execs:         [..] Exec;
    windows:       [..] Window_Rule;
    tag_names:     [..] Tag_Name;
    animation:     [6]  Animation_Rule;  // By Animation_Event.
    outputs:       [..] Output_Rule;
    keys:          [..] Key_Binding;
    locked_keys:   [..] Key_Binding;  // From bind-locked.
    buttons:       [..] Button_Binding;
    axes:          [..] Axis_Binding;
    gestures:      [..] Gesture_Binding;
    switches:      [..] Switch_Binding;
    inputs:        [..] Input_Rule;

    strings: [..] string;  // Copies owned by this config.
}

config: Config;

default_config :: () -> Config {
    c: Config;

    // array_add(*c.windows, .{app_id="Gimp", given=.FLOATING, floating=true});

    terminal :: "alacritty";
    editor   :: "emacs";
    launcher :: "tmenu_runner";

    array_add(*c.keys,
        .{MOD,         XKB_KEY_Return, spawn_action,      .{command=terminal}},
        .{MOD,         XKB_KEY_p,      spawn_action,      .{command=launcher}},
        .{MOD,         XKB_KEY_e,      spawn_action,      .{command=editor}},
        .{MOD,         XKB_KEY_j,      focus_next,        .{i=+1}},
        .{MOD,         XKB_KEY_k,      focus_next,        .{i=-1}},
        .{MOD|SHIFT,   XKB_KEY_j,      move_in_stack,     .{i=+1}},
        .{MOD|SHIFT,   XKB_KEY_k,      move_in_stack,     .{i=-1}},
        .{MOD,         XKB_KEY_h,      resize_width,      .{f=-0.05}},
        .{MOD,         XKB_KEY_l,      resize_width,      .{f=+0.05}},
        .{MOD|SHIFT,   XKB_KEY_h,      resize_height,     .{f=-0.05}},
        .{MOD|SHIFT,   XKB_KEY_l,      resize_height,     .{f=+0.05}},
        .{MOD,         XKB_KEY_Left,   move_x,            .{f=-0.05}},
        .{MOD,         XKB_KEY_Right,  move_x,            .{f=+0.05}},
        .{MOD,         XKB_KEY_Up,     move_y,            .{f=-0.05}},
        .{MOD,         XKB_KEY_Down,   move_y,            .{f=+0.05}},
        .{MOD,         XKB_KEY_i,      change_nmaster,    .{i=+1}},
        .{MOD,         XKB_KEY_d,      change_nmaster,    .{i=-1}},
        .{MOD|SHIFT,   XKB_KEY_Return, zoom,              .{}},
        .{MOD|SHIFT,   XKB_KEY_c,      close_focused,     .{}},
        .{MOD,         XKB_KEY_t,      set_layout,        .{i=xx Layout.TILE}},
        .{MOD,         XKB_KEY_m,      set_layout,        .{i=xx Layout.MONOCLE}},
        .{MOD,         XKB_KEY_f,      set_layout,        .{i=xx Layout.FLOATING}},
        .{MOD|SHIFT,   XKB_KEY_space,  toggle_floating,   .{}},
        .{MOD|SHIFT,   XKB_KEY_Escape, toggle_shortcuts_inhibit, .{}},
        .{MOD,         XKB_KEY_space,  set_layout,        .{i=-1}},
        .{MOD,         XKB_KEY_Tab,    view_tags,         .{}},
        .{MOD|SHIFT,   XKB_KEY_f,      toggle_fullscreen, .{}},
        .{MOD,         XKB_KEY_comma,  focus_output,      .{i=xx wlr_direction.LEFT}},
        .{MOD,         XKB_KEY_period, focus_output,      .{i=xx wlr_direction.RIGHT}},
        .{MOD|SHIFT,   XKB_KEY_comma,  move_to_output,    .{i=xx wlr_direction.LEFT}},
        .{MOD|SHIFT,   XKB_KEY_period, move_to_output,    .{i=xx wlr_direction.RIGHT}},
        .{MOD,         XKB_KEY_0,      view_tags,         .{i=(1 << MAX_TAGS) - 1}},
        .{MOD|SHIFT,   XKB_KEY_0,      tag_focused,       .{i=(1 << MAX_TAGS) - 1}},
        .{MOD|SHIFT,   XKB_KEY_q,      quit,              .{}},
        .{CTRL|ALT,    XKB_KEY_BackSpace, quit,           .{}});

    array_add(*c.buttons,
        .{MOD, BTN_LEFT,   move_window,     .{}},
        .{MOD, BTN_MIDDLE, toggle_floating, .{}},
        .{MOD, BTN_RIGHT,  resize_window,   .{}});
    return c;
}

destroy_config :: (c: *Config) {
    for c.strings  free(it);
    array_reset(*c.strings);
    array_reset(*c.execs);
    array_reset(*c.windows);
    array_reset(*c.tag_names);
    array_reset(*c.outputs);
    array_reset(*c.keys);
    array_reset(*c.locked_keys);
    array_reset(*c.buttons);
    array_reset(*c.axes);
    array_reset(*c.gestures);
    array_reset(*c.switches);
    array_reset(*c.inputs);
}
