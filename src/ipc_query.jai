// What can be asked over IPC. Every answer is (key value ...), or a list of those, with
// nil for what is off or does not apply. Where `set`, `bind` or `monitor` take the same
// thing, the key and the value are what they take.

query_define :: (jl: *Jl) {
    jl_define(jl, "get",           native_get);
    jl_define(jl, "session",       native_session);
    jl_define(jl, "outputs",       native_outputs);
    jl_define(jl, "views",         native_views);
    jl_define(jl, "focused",       native_focused);
    jl_define(jl, "layers",        native_layers);
    jl_define(jl, "inputs",        native_inputs);
    jl_define(jl, "binds",         native_binds);
    jl_define(jl, "mouse-binds",   native_mouse_binds);
    jl_define(jl, "scroll-binds",  native_scroll_binds);
    jl_define(jl, "gestures",      native_gestures);
    jl_define(jl, "rules",         native_rules);
    jl_define(jl, "monitor-rules", native_monitor_rules);
}

#scope_file

// Every name `set` takes, and number-keys, which only (unbind-all) turns off.
SETTINGS := string.[
    "mod", "number-keys", "border-width", "gap", "master-factor", "master-count", "snap",
    "sloppy-focus", "allow-tearing", "root-color", "border-normal", "border-focused",
    "border-urgent", "fullscreen-color", "locked-color", "xkb-rules", "xkb-model", "xkb-layout",
    "xkb-variant", "xkb-options", "repeat-rate", "repeat-delay", "cursor-size", "tablet-output", "touch-output", "tag-count", "cursor-theme",
    "focus-on-activation",
    "touchpad", "mouse",
];

// (get 'gap), or (get) for all of them. Colors are 0xRRGGBBAA numbers, as `set` takes them.
native_get :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if jl_is_nil(args) {
        p := plist(jl);
        for SETTINGS  put(*p, it, setting(jl, it));
        return finish(*p);
    }
    name := jl_to_string(jl, jl_next_arg(jl, *args));
    if jl.failed  return jl_nil(jl);
    value := setting(jl, name);
    if !value  jl_fail(jl, "cannot get '%'", name);
    return ifx value then value else jl_nil(jl);
}

// Null for a name that is not a setting.
pointer_settings :: (jl: *Jl, s: *Pointer_Settings) -> *Jl_Object {
    p := plist(jl);
    put(*p, "tap-to-click",         s.tap_to_click);
    put(*p, "tap-and-drag",         s.tap_and_drag);
    put(*p, "drag-lock",            s.drag_lock);
    put(*p, "tap-button-map",       jl_string(jl, name_of(TAP_BUTTON_MAPS, xx s.tap_button_map)));
    put(*p, "natural-scroll",       s.natural_scroll);
    put(*p, "disable-while-typing", s.disable_while_typing);
    put(*p, "left-handed",          s.left_handed);
    put(*p, "middle-emulation",     s.middle_emulation);
    put(*p, "scroll-method",        jl_string(jl, name_of(SCROLL_METHODS, xx s.scroll_method)));
    put(*p, "click-method",         jl_string(jl, name_of(CLICK_METHODS, xx s.click_method)));
    put(*p, "send-events",          jl_string(jl, name_of(SEND_EVENTS, xx s.send_events)));
    put(*p, "accel-profile",        jl_string(jl, name_of(ACCEL_PROFILES, xx s.accel_profile)));
    put(*p, "accel-speed",          real(jl, s.accel_speed));
    return finish(*p);
}

setting :: (jl: *Jl, name: string) -> *Jl_Object {
    if name == {
        case "mod";            return jl_string(jl, to_lower_copy(name_of(MODIFIERS, xx config.mod),, temp));
        case "number-keys";    return jl_bool(jl, config.number_keys);
        case "border-width";   return jl_number(jl, xx config.border_width);
        case "gap";            return jl_number(jl, xx config.gap);
        case "master-factor";  return real(jl, config.master_factor);
        case "master-count";   return jl_number(jl, xx config.master_count);
        case "snap";           return jl_number(jl, xx config.snap);
        case "sloppy-focus";   return jl_bool(jl, config.sloppy_focus);
        case "allow-tearing";  return jl_bool(jl, config.allow_tearing);

        case "root-color";        return color_number(jl, config.root_color);
        case "border-normal";     return color_number(jl, config.border_normal);
        case "border-focused";    return color_number(jl, config.border_focused);
        case "border-urgent";     return color_number(jl, config.border_urgent);
        case "fullscreen-color";  return color_number(jl, config.fullscreen_color);
        case "locked-color";      return color_number(jl, config.locked_color);

        case "xkb-rules";     return jl_string(jl, config.xkb_rules);
        case "xkb-model";     return jl_string(jl, config.xkb_model);
        case "xkb-layout";    return jl_string(jl, config.xkb_layout);
        case "xkb-variant";   return jl_string(jl, config.xkb_variant);
        case "xkb-options";   return jl_string(jl, config.xkb_options);
        case "repeat-rate";   return jl_number(jl, xx config.repeat_rate);
        case "repeat-delay";  return jl_number(jl, xx config.repeat_delay);
        case "cursor-size";   return jl_number(jl, xx config.cursor_size);


        case "touchpad";  return pointer_settings(jl, *config.touchpad);
        case "mouse";     return pointer_settings(jl, *config.mouse);

        case "tablet-output";  return jl_string(jl, config.tablet_output);
        case "tag-count";               return jl_number(jl, xx config.tag_count);
        case "cursor-theme";            return jl_string(jl, config.cursor_theme);
        case "focus-on-activation";     return jl_bool(jl, config.focus_on_activation);
        case "touch-output";   return jl_string(jl, config.touch_output);
    }
    return null;
}

native_session :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    p := plist(jl);
    put(*p, "locked",    server.locked);
    put(*p, "vt-active", !server.session || server.session.active);
    put(*p, "wayland-display",  jl_string(jl, environment("WAYLAND_DISPLAY")));
    put(*p, "xwayland-display", jl_string(jl, environment("DISPLAY")));
    put(*p, "socket",           jl_string(jl, environment("SAWITLAND_SOCKET")));

    output := jl_nil(jl);
    if server.selected_output  output = text(jl, server.selected_output.wlr.name);
    put(*p, "focused-output", output);
    layer := jl_nil(jl);
    if server.focused_layer  layer = text(jl, server.focused_layer.wlr.namespace);
    put(*p, "focused-layer", layer);
    put(*p, "cursor-x", real(jl, server.cursor.x));
    put(*p, "cursor-y", real(jl, server.cursor.y));

    keyboard := *server.keyboard_group.keyboard;
    layouts := jl_nil(jl);
    active  := jl_nil(jl);
    if keyboard.keymap {
        for < 0..cast(int) xkb_keymap_num_layouts(keyboard.keymap) - 1 {
            name := text(jl, xkb_keymap_layout_get_name(keyboard.keymap, xx it));
            layouts = jl_cons(jl, name, layouts);
            if keyboard.modifiers.group == xx it  active = name;
        }
    }
    put(*p, "keyboard-layouts", layouts);
    put(*p, "keyboard-layout",  active);
    return finish(*p);
}

native_outputs :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    result := jl_nil(jl);
    for < server.outputs  result = jl_cons(jl, describe_output(jl, it), result);
    return result;
}

describe_output :: (jl: *Jl, output: *Output) -> *Jl_Object {
    wlr := output.wlr;
    occupied, urgent: u32;
    for server.views {
        if it.output != output  continue;
        occupied |= it.tags;
        if it.urgent  urgent |= it.tags;
    }
    mirror := jl_nil(jl);
    if output.mirror.source  mirror = text(jl, output.mirror.source.wlr.name);

    // wl_list_for_each is a C macro.
    probe: wlr_output_mode = ---;
    link_offset := cast(*u8) *probe.link - cast(*u8) *probe;
    modes := jl_nil(jl);
    link  := wlr.modes.prev;
    while link != *wlr.modes {
        mode := cast(*wlr_output_mode) (cast(*u8) link - link_offset);
        link = link.prev;
        m := plist(jl);
        put(*m, "width",     cast(int) mode.width);
        put(*m, "height",    cast(int) mode.height);
        put(*m, "refresh",   real(jl, cast(float64) mode.refresh / 1000));
        put(*m, "preferred", mode.preferred);
        put(*m, "current",   mode == wlr.current_mode);
        modes = jl_cons(jl, finish(*m), modes);
    }

    usable := plist(jl);
    put_rect(*usable, output.usable);

    transform := cast(int) wlr.transform;
    p := plist(jl);
    put(*p, "name",            text(jl, wlr.name));
    put(*p, "description",     text(jl, wlr.description));
    put(*p, "make",            text(jl, wlr.make));
    put(*p, "model",           text(jl, wlr.model));
    put(*p, "serial",          text(jl, wlr.serial));
    put(*p, "physical-width",  cast(int) wlr.phys_width);   // mm
    put(*p, "physical-height", cast(int) wlr.phys_height);
    put(*p, "non-desktop",     wlr.non_desktop);

    put(*p, "enabled", wlr.enabled);
    put(*p, "asleep",  output.asleep);
    put(*p, "focused", output == server.selected_output);
    put_rect(*p, output.area);
    put(*p, "usable",  finish(*usable));

    // The pixels actually sent, which a nested or custom mode has without being in `modes`.
    put(*p, "mode-width",  cast(int) wlr.width);
    put(*p, "mode-height", cast(int) wlr.height);
    put(*p, "refresh",     real(jl, cast(float64) wlr.refresh / 1000));
    put(*p, "modes",       modes);

    put(*p, "scale",          real(jl, wlr.scale));
    put(*p, "scale-filter",   jl_string(jl, name_of(SCALE_FILTERS, xx output.scale_filter)));
    put(*p, "transform",      (transform & 3) * 90);
    put(*p, "flipped",        (transform & 4) != 0);
    put(*p, "subpixel",       jl_string(jl, name_of(SUBPIXELS, xx wlr.subpixel)));
    put(*p, "adaptive-sync",  wlr.adaptive_sync_status == .ENABLED);
    put(*p, "adaptive-sync-supported", wlr.adaptive_sync_supported);
    put(*p, "hdr",            wlr.image_description != null);
    put(*p, "color-profile",  output.color_transform != null);
    put(*p, "wants-tearing",  config.allow_tearing && output_wants_tearing(output));
    put(*p, "mirror",         mirror);

    put(*p, "tags",            tag_list(jl, output.tags));
    put(*p, "previous-tags",   tag_list(jl, output.previous_tags));
    put(*p, "occupied",        tag_list(jl, occupied));
    put(*p, "urgent",          tag_list(jl, urgent));
    put(*p, "layout",          jl_string(jl, name_of(LAYOUTS, xx output.layout)));
    put(*p, "previous-layout", jl_string(jl, name_of(LAYOUTS, xx output.previous_layout)));
    put(*p, "mfact",           real(jl, output.mfact));
    put(*p, "nmaster",         output.nmaster);
    return finish(*p);
}

native_views :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    result := jl_nil(jl);
    for < server.views  result = jl_cons(jl, describe_view(jl, it), result);
    return result;
}

native_focused :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    view := focused_view();
    return ifx view then describe_view(jl, view) else jl_nil(jl);
}

view_id :: (jl: *Jl, view: *View) -> *Jl_Object {
    if !view || !view.foreign  return jl_nil(jl);
    return text(jl, view.foreign.identifier);
}

describe_view :: (jl: *Jl, view: *View) -> *Jl_Object {
    output := jl_nil(jl);
    if view.output  output = text(jl, view.output.wlr.name);

    pid: pid_t;
    instance, role := jl_nil(jl), jl_nil(jl);
    if view.x11 {
        pid      = view.x11.pid;
        instance = text(jl, view.x11.instance);
        role     = text(jl, view.x11.role);
    } else {
        uid: uid_t;
        gid: gid_t;
        surface := view.toplevel.base.surface;
        wl_client_get_credentials(wl_resource_get_client(surface.resource), *pid, *uid, *gid);
    }

    focus_order := jl_nil(jl);  // 0 is the most recently focused.
    for server.focus_stack  if it == view  focus_order = jl_number(jl, xx it_index);

    floating := plist(jl);
    put_rect(*floating, view.floating_rect);

    hint := wlr_tearing_control_manager_v1_surface_hint_from_surface(server.tearing, view_surface(view));

    p := plist(jl);
    put(*p, "id",            view_id(jl, view));  // As in ext-foreign-toplevel-list.
    put(*p, "title",         text(jl, view_title(view)));
    put(*p, "app-id",        text(jl, view_app_id(view)));
    put(*p, "shell",         jl_string(jl, ifx view.x11 then "x11" else "xdg"));
    put(*p, "pid",           cast(int) pid);
    put(*p, "instance",      instance);
    put(*p, "role",          role);
    put(*p, "parent",        view_id(jl, view_parent(view)));
    put(*p, "output",        output);
    put(*p, "tags",          tag_list(jl, view.tags));
    put(*p, "visible",       view.output != null && view_visible(view, view.output));
    put(*p, "focused",       view == focused_view());
    put(*p, "focus-order",   focus_order);
    put(*p, "floating",      view.floating);
    put(*p, "fullscreen",    view.fullscreen);
    put(*p, "inhibit-idle",  optional(jl, name_of(INHIBIT_IDLE, xx view.inhibit_idle)));
    put(*p, "urgent",        view.urgent);
    put(*p, "wants-tearing", hint == xx wp_tearing_control_v1_presentation_hint.ASYNC);
    put_rect(*p, view.rect);
    put(*p, "floating-rect", finish(*floating));
    return finish(*p);
}

native_layers :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    result := jl_nil(jl);
    for < output: server.outputs {
        for < output.layer_surfaces  result = jl_cons(jl, describe_layer(jl, it), result);
    }
    return result;
}

describe_layer :: (jl: *Jl, layer: *Layer_Surface) -> *Jl_Object {
    state := *layer.wlr.current;
    output := jl_nil(jl);
    if layer.output  output = text(jl, layer.output.wlr.name);

    // zwlr_layer_surface_v1.anchor bits.
    anchor := jl_nil(jl);
    names := string.["top", "bottom", "left", "right"];
    for < names  if state.anchor & (cast(u32) 1 << cast(u32) it_index)  anchor = jl_cons(jl, jl_string(jl, it), anchor);

    margin := plist(jl);
    put(*margin, "top",    cast(int) state.margin.top);
    put(*margin, "right",  cast(int) state.margin.right);
    put(*margin, "bottom", cast(int) state.margin.bottom);
    put(*margin, "left",   cast(int) state.margin.left);

    level: string;
    if state.layer == {
        case .BACKGROUND;  level = "background";
        case .BOTTOM;      level = "bottom";
        case .TOP;         level = "top";
        case;              level = "overlay";
    }
    keyboard: string;
    if cast(int) state.keyboard_interactive == {
        case 0;  keyboard = "none";
        case 1;  keyboard = "exclusive";
        case;    keyboard = "on-demand";
    }

    p := plist(jl);
    put(*p, "namespace",      text(jl, layer.wlr.namespace));
    put(*p, "output",         output);
    put(*p, "layer",          jl_string(jl, level));
    put(*p, "mapped",         layer.mapped);
    put(*p, "focused",        layer == server.focused_layer);
    put(*p, "anchor",         anchor);
    put(*p, "exclusive-zone", cast(int) state.exclusive_zone);
    put(*p, "margin",         finish(*margin));
    put(*p, "keyboard",       jl_string(jl, keyboard));
    put(*p, "x",              cast(int) layer.scene.tree.node.x);
    put(*p, "y",              cast(int) layer.scene.tree.node.y);
    put(*p, "width",          cast(int) state.actual_width);
    put(*p, "height",         cast(int) state.actual_height);
    return finish(*p);
}

// Real devices only: virtual keyboards and pointers are not listed.
native_inputs :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    result := jl_nil(jl);
    for < input_devices  result = jl_cons(jl, describe_input(jl, it.device), result);
    return result;
}

describe_input :: (jl: *Jl, device: *wlr_input_device) -> *Jl_Object {
    p := plist(jl);
    put(*p, "name", text(jl, device.name));

    type: string;
    if device.type == {
        case .KEYBOARD;    type = "keyboard";
        case .POINTER;     type = "pointer";
        case .TOUCH;       type = "touch";
        case .TABLET;      type = "tablet";
        case .TABLET_PAD;  type = "tablet-pad";
        case;              type = "other";
    }
    put(*p, "type", jl_string(jl, type));

    if device.type == {
        case .TOUCH;
            touch := wlr_touch_from_input_device(device);
            put(*p, "output-name",     text(jl, touch.output_name));
            put(*p, "physical-width",  real(jl, touch.width_mm));
            put(*p, "physical-height", real(jl, touch.height_mm));
        case .TABLET;
            tablet := wlr_tablet_from_input_device(device);
            put(*p, "physical-width",  real(jl, tablet.width_mm));
            put(*p, "physical-height", real(jl, tablet.height_mm));
        case .TABLET_PAD;
            pad := wlr_tablet_pad_from_input_device(device);
            put(*p, "buttons", cast(int) pad.button_count);
            put(*p, "rings",   cast(int) pad.ring_count);
            put(*p, "strips",  cast(int) pad.strip_count);
    }

    if wlr_input_device_is_libinput(device)  put_libinput(*p, wlr_libinput_get_device_handle(device));
    return finish(*p);
}

// What the device is set to now. Settings it does not have are left out.
put_libinput :: (p: *Plist, handle: *libinput_device) {
    jl := p.jl;
    put(p, "vendor",  cast(int) libinput_device_get_id_vendor(handle));
    put(p, "product", cast(int) libinput_device_get_id_product(handle));

    if libinput_device_config_send_events_get_modes(handle) {
        put(p, "send-events", jl_string(jl, name_of(SEND_EVENTS, xx libinput_device_config_send_events_get_mode(handle))));
    }
    if libinput_device_config_tap_get_finger_count(handle) {
        put(p, "tap-to-click",   cast(int) libinput_device_config_tap_get_enabled(handle) != 0);
        put(p, "tap-and-drag",   cast(int) libinput_device_config_tap_get_drag_enabled(handle) != 0);
        put(p, "drag-lock",      cast(int) libinput_device_config_tap_get_drag_lock_enabled(handle) != 0);
        put(p, "tap-button-map", jl_string(jl, name_of(TAP_BUTTON_MAPS, xx libinput_device_config_tap_get_button_map(handle))));
    }
    if libinput_device_config_scroll_has_natural_scroll(handle) {
        put(p, "natural-scroll", libinput_device_config_scroll_get_natural_scroll_enabled(handle) != 0);
    }
    if libinput_device_config_dwt_is_available(handle) {
        put(p, "disable-while-typing", cast(int) libinput_device_config_dwt_get_enabled(handle) != 0);
    }
    if libinput_device_config_left_handed_is_available(handle) {
        put(p, "left-handed", libinput_device_config_left_handed_get(handle) != 0);
    }
    if libinput_device_config_middle_emulation_is_available(handle) {
        put(p, "middle-emulation", cast(int) libinput_device_config_middle_emulation_get_enabled(handle) != 0);
    }
    if libinput_device_config_scroll_get_methods(handle) != xx libinput_config_scroll_method.NO_SCROLL {
        put(p, "scroll-method", jl_string(jl, name_of(SCROLL_METHODS, xx libinput_device_config_scroll_get_method(handle))));
    }
    if libinput_device_config_click_get_methods(handle) != xx libinput_config_click_method.NONE {
        put(p, "click-method", jl_string(jl, name_of(CLICK_METHODS, xx libinput_device_config_click_get_method(handle))));
    }
    if libinput_device_config_accel_is_available(handle) {
        put(p, "accel-profile", jl_string(jl, name_of(ACCEL_PROFILES, xx libinput_device_config_accel_get_profile(handle))));
        put(p, "accel-speed",   real(jl, libinput_device_config_accel_get_speed(handle)));
    }
}

// (keys "Mod+Shift+j" action "move-in-stack" argument 1), for every kind of binding.
describe_bind :: (jl: *Jl, mods: u32, key: string, action: (argument: Argument), argument: Argument) -> *Jl_Object {
    auto_release_temp();
    keys: [..] string;
    keys.allocator = temp;
    for MODIFIERS  if mods & xx it.value  array_add(*keys, it.name);
    array_add(*keys, key);

    name  := jl_nil(jl);
    value := jl_nil(jl);
    for ACTIONS {
        if it.action != action  continue;
        name = jl_string(jl, it.name);
        if it.kind == {
            case .COMMAND;  value = jl_string(jl, argument.command);
            case .STEP;     value = jl_number(jl, xx argument.i);
            case .AMOUNT;   value = real(jl, argument.f);
            case .LAYOUT;   if argument.i >= 0  value = jl_string(jl, name_of(LAYOUTS, argument.i));
            case .DIRECTION;  value = jl_string(jl, name_of(DIRECTIONS, argument.i));
            case .POWER;
                value = jl_string(jl, name_of(POWER_STATES, argument.i));
                if argument.command  value = jl_cons(jl, value, jl_cons(jl, jl_string(jl, argument.command), jl_nil(jl)));
            case .VIEW_TAG; #through;
            case .TAG;
                if argument.i == (1 << MAX_TAGS) - 1  value = jl_string(jl, "all");
                else for 0..MAX_TAGS - 1  if argument.i == 1 << it  value = jl_number(jl, xx (it + 1));
        }
        break;
    }

    p := plist(jl);
    put(*p, "keys",     jl_string(jl, join(..keys, separator = "+",, temp)));
    put(*p, "action",   name);
    put(*p, "argument", value);
    return finish(*p);
}

native_binds :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    result := jl_nil(jl);
    for < config.keys {
        buffer: [64] u8;
        length := xkb_keysym_get_name(it.sym, buffer.data, buffer.count);
        name := ifx length > 0 then to_string(buffer.data) else "";
        result = jl_cons(jl, describe_bind(jl, it.mods, name, it.action, it.argument), result);
    }
    for < config.locked_keys {
        buffer: [64] u8;
        length := xkb_keysym_get_name(it.sym, buffer.data, buffer.count);
        name := ifx length > 0 then to_string(buffer.data) else "";
        result = jl_cons(jl, describe_bind(jl, it.mods, name, it.action, it.argument), result);
    }
    return result;
}

native_mouse_binds :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    result := jl_nil(jl);
    for < config.buttons {
        name := name_of(MOUSE_BUTTONS, xx it.button);
        result = jl_cons(jl, describe_bind(jl, it.mods, name, it.action, it.argument), result);
    }
    return result;
}

native_scroll_binds :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    result := jl_nil(jl);
    for < config.axes {
        name := name_of(SCROLL_DIRECTIONS, xx it.direction);
        result = jl_cons(jl, describe_bind(jl, it.mods, name, it.action, it.argument), result);
    }
    return result;
}

native_gestures :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    result := jl_nil(jl);
    for < config.gestures {
        name := tprint("%+%", it.fingers, name_of(GESTURES, xx it.gesture));
        result = jl_cons(jl, describe_bind(jl, it.mods, name, it.action, it.argument), result);
    }
    return result;
}

native_rules :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    result := jl_nil(jl);
    for < config.rules {
        p := plist(jl);
        put(*p, "app-id",   optional(jl, it.app_id));
        put(*p, "title",    optional(jl, it.title));
        put(*p, "tags",     tag_list(jl, it.tags));
        put(*p, "floating", it.floating);
        put(*p, "sticky",   it.sticky);
        index := jl_nil(jl);
        if it.output >= 0  index = jl_number(jl, xx it.output);
        put(*p, "output", index);
        put(*p, "inhibit-idle", optional(jl, name_of(INHIBIT_IDLE, xx it.inhibit_idle)));
        result = jl_cons(jl, finish(*p), result);
    }
    return result;
}

// In the order they are tried: the first whose name is part of an output's wins.
native_monitor_rules :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    result := jl_nil(jl);
    for < config.monitor_rules {
        transform := cast(int) it.transform;
        x, y := jl_nil(jl), jl_nil(jl);
        if it.x != -1 || it.y != -1  x, y = jl_number(jl, xx it.x), jl_number(jl, xx it.y);
        mfact, nmaster := jl_nil(jl), jl_nil(jl);
        if it.mfact >= 0    mfact   = real(jl, it.mfact);
        if it.nmaster >= 0  nmaster = jl_number(jl, xx it.nmaster);

        mode := jl_nil(jl);
        if it.width {
            size := tprint("%x%", it.width, it.height);
            mode = jl_string(jl, ifx it.refresh then tprint("%@%", size, cast(float64) it.refresh / 1000) else size);
        }

        p := plist(jl);
        put(*p, "name",          optional(jl, it.name));
        put(*p, "mirror",        optional(jl, it.mirror));
        put(*p, "mfact",         mfact);
        put(*p, "nmaster",       nmaster);
        put(*p, "scale",         real(jl, it.scale));
        put(*p, "x",             x);
        put(*p, "y",             y);
        put(*p, "transform",     (transform & 3) * 90);
        put(*p, "flipped",       (transform & 4) != 0);
        put(*p, "layout",        jl_string(jl, name_of(LAYOUTS, xx it.layout)));
        put(*p, "mode",          mode);
        put(*p, "custom-mode",   it.custom_mode);
        put(*p, "modeline",      modeline_text(jl, it.modeline));
        put(*p, "subpixel",      jl_string(jl, name_of(SUBPIXELS, xx it.subpixel)));
        put(*p, "scale-filter",  jl_string(jl, name_of(SCALE_FILTERS, xx it.scale_filter)));
        put(*p, "adaptive-sync", it.adaptive_sync);
        put(*p, "hdr",           it.hdr);
        put(*p, "icc",           optional(jl, it.icc));
        result = jl_cons(jl, finish(*p), result);
    }
    return result;
}

modeline_text :: (jl: *Jl, m: Modeline) -> *Jl_Object {
    if !m.clock  return jl_nil(jl);
    line := tprint("% % % % % % % % %", cast(float64) m.clock / 1000, m.hdisplay, m.hsync_start, m.hsync_end, m.htotal,
                   m.vdisplay, m.vsync_start, m.vsync_end, m.vtotal);
    // The flag bits parse_modeline sets.
    flags := string.["+hsync", "-hsync", "+vsync", "-vsync", "interlace", "doublescan"];
    for flags  if m.flags & (cast(u32) 1 << cast(u32) it_index)  line = tprint("% %", line, it);
    return jl_string(jl, line);
}

// Collects (key value ...). The values are on JL's root stack already. Not in temporary
// storage, which a script asking in a loop would only ever fill.
Plist :: struct {
    jl:    *Jl;
    items: [..] *Jl_Object;
}

plist :: (jl: *Jl) -> Plist {
    return .{jl = jl};
}

put :: (p: *Plist, name: string, value: *Jl_Object) {
    array_add(*p.items, jl_symbol(p.jl, name), value);
}

put :: (p: *Plist, name: string, value: bool) {
    put(p, name, jl_bool(p.jl, value));
}

put :: (p: *Plist, name: string, value: int) {
    put(p, name, jl_number(p.jl, xx value));
}

put_rect :: (p: *Plist, rect: Rect) {
    put(p, "x",      cast(int) rect.x);
    put(p, "y",      cast(int) rect.y);
    put(p, "width",  cast(int) rect.width);
    put(p, "height", cast(int) rect.height);
}

finish :: (p: *Plist) -> *Jl_Object {
    result := jl_nil(p.jl);
    for < p.items  result = jl_cons(p.jl, it, result);
    array_reset(*p.items);
    return result;
}

// nil for a C string that is not there.
text :: (jl: *Jl, value: *u8) -> *Jl_Object {
    return ifx value then jl_string(jl, to_string(value)) else jl_nil(jl);
}

optional :: (jl: *Jl, value: string) -> *Jl_Object {
    return ifx value then jl_string(jl, value) else jl_nil(jl);
}

// Floats are 32 bit: without rounding 0.55 comes out as 0.550000011920929.
real :: (jl: *Jl, value: float64) -> *Jl_Object {
    return jl_number(jl, floor(value * 1000000 + 0.5) / 1000000);
}

// (1 3) for the tags in a bit mask.
tag_list :: (jl: *Jl, mask: u32) -> *Jl_Object {
    result := jl_nil(jl);
    for < 0..MAX_TAGS - 1  if mask & (1 << cast(u32) it)  result = jl_cons(jl, jl_number(jl, xx (it + 1)), result);
    return result;
}

// Back from the premultiplied alpha the scene wants.
color_number :: (jl: *Jl, color: [4] float) -> *Jl_Object {
    alpha := color[3];
    value: u32;
    for 0..2 {
        channel := ifx alpha > 0 then color[it] / alpha else 0;
        value = (value << 8) | cast(u32) (channel * 255 + 0.5);
    }
    value = (value << 8) | cast(u32) (alpha * 255 + 0.5);
    return jl_number(jl, xx value);
}
