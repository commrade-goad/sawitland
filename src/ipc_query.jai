// What can be asked over IPC. Every answer is (key value ...), or a list of those, with
// nil for what is off or does not apply. Where `set` or `bind` take the same thing, the
// key and the value are what they take.

query_define :: (jl: *Jl) {
    jl_define(jl, "get",           native_get);
    jl_define(jl, "session",       native_session);
    jl_define(jl, "outputs",       native_outputs);
    jl_define(jl, "tags",          native_tags);
    jl_define(jl, "print-json",    native_print_json);
    jl_define(jl, "list-of",       native_list_of);
    jl_define(jl, "views",         native_views);
    jl_define(jl, "focused",       native_focused);
    jl_define(jl, "layers",        native_layers);
    jl_define(jl, "inputs",        native_inputs);
    jl_define(jl, "binds",         native_binds);
    jl_define(jl, "mouse-binds",   native_mouse_binds);
    jl_define(jl, "scroll-binds",  native_scroll_binds);
    jl_define(jl, "gestures",      native_gestures);
    jl_define(jl, "switch-binds",  native_switch_binds);
    jl_define(jl, "rules",         native_rules);
}

#scope_file

// (get KIND [selector ...] [:key]): what `set` comes to for that selector, all of it or
// one key. Colors are 0xRRGGBBAA numbers.
native_get :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if jl_is_nil(args) {
        jl_fail(jl, "get takes :wm, :output, :input, :window, :animation or :tag first");
        return jl_nil(jl);
    }
    kind := jl_to_key(jl, jl_next_arg(jl, *args));

    SELECTORS := string.["name", "type", "app-id", "title", "on", "id", "output"];
    allowed: [] string;
    if kind == {
        case "wm";
        case "output";  allowed = .["name"];
        case "input";   allowed = .["type", "name"];
        case "window";  allowed = .["app-id", "title"];
        case "animation";  allowed = .["on"];
        case "tag";     allowed = .["id", "output"];
        case;           jl_fail(jl, "get takes :wm, :output, :input, :window, :animation or :tag first, not :%", kind);
    }

    name, type, app_id, title, on, output, key: string;
    id := 0;
    while !jl_is_nil(args) && !jl.failed {
        word := jl_to_key(jl, jl_next_arg(jl, *args));
        if jl.failed  break;
        // A tag's name is what is asked for, not what picks the tag.
        if !array_find(SELECTORS, word) || (kind == "tag" && word == "name") {
            if !jl_is_nil(args)  jl_fail(jl, ":% is the key to get, nothing comes after it", word);
            key = word;
            break;
        }
        if !array_find(allowed, word)  jl_fail(jl, ":% does not select a :%", word, kind);
        given := jl_next_arg(jl, *args);
        if word == "id" {
            number := jl_to_number(jl, given);
            if !jl.failed && !(number >= 1 && number <= MAX_TAGS)  jl_fail(jl, "no tag %", number);
            if !jl.failed  id = xx number;
            continue;
        }
        value := jl_to_string(jl, given);
        if word == {
            case "name";    name   = value;
            case "type";    type   = value;
            case "app-id";  app_id = value;
            case "title";   title  = value;
            case "on";      on     = value;
            case "output";  output = value;
        }
    }
    if type && !array_find(INPUT_TYPES, type)  jl_fail(jl, "no input :type \"%\", there are %", type, INPUT_TYPES);
    if type && name  jl_fail(jl, "select an input by :type or by :name, not both");
    if on && !array_find(ANIMATION_EVENTS, on)  jl_fail(jl, "no animation :on \"%\", there are %", on, ANIMATION_EVENTS);
    if !jl.failed && kind == "tag" && !id  jl_fail(jl, "say which tag with :id");
    if jl.failed  return jl_nil(jl);

    p := plist(jl);
    if kind == {
        case "tag";
            put(*p, "name", optional(jl, tag_name(*config, output, id)));
        case "wm";
            for WM_KEYS  put(*p, it, wm_value(jl, it));
            put(*p, "number-keys", config.number_keys);  // Only (unbind-all) turns it off.
            #if COMPUTER_USE  put(*p, CU_CONFIG_KEY, config.allow_computer_use);
        case "output";
            _, s := output_settings(*config, name);
            for OUTPUT_KEYS  put(*p, it, output_value(jl, *s, it));
        case "input";
            identifier: string;
            // A connected device also gets what was said for its type.
            if name  for input_devices {
                device := it.device;
                if to_string(device.name) != name && input_identifier(device) != name  continue;
                type, name, identifier = input_type(device), to_string(device.name), input_identifier(device);
                break;
            }
            s := input_settings(type, name, identifier);
            for KEYBOARD_KEYS  if input_key_applies(type, it)  put(*p, it, input_value(jl, *s, it));
            for POINTER_KEYS   if input_key_applies(type, it)  put(*p, it, input_value(jl, *s, it));
            for SURFACE_KEYS   if input_key_applies(type, it)  put(*p, it, input_value(jl, *s, it));
        case "window";
            rule: Window_Rule;
            for config.windows {
                if (it.app_id && it.app_id != app_id) || (it.title && it.title != title)  continue;
                rule.given |= it.given;
                if it.given & .FLOATING      rule.floating     = it.floating;
                if it.given & .STICKY        rule.sticky       = it.sticky;
                if it.given & .TAG {
                    rule.tags           = it.tags;
                    rule.tag_names      = it.tag_names;
                    rule.tag_name_count = it.tag_name_count;
                }
                if it.given & .OUTPUT        rule.output       = it.output;
                if it.given & .BORDER_WIDTH  rule.border_width = it.border_width;
                if it.given & .INHIBIT_IDLE  rule.inhibit_idle = it.inhibit_idle;
                if it.given & .ANIMATE       rule.animate      = it.animate;
                if it.given & .OPEN_STYLE    rule.open_style   = it.open_style;
            }
            for WINDOW_KEYS  put(*p, it, window_value(jl, rule, it));
        case "animation";
            event := Animation_Event.DEFAULTS;
            known, index := array_find(ANIMATION_EVENTS, on);
            if known  event = cast(Animation_Event) (index + 1);
            settings := animation_settings(*config, event);
            for ANIMATION_KEYS {
                if it == "style" && event != .OPEN && event != .CLOSE && event != .TAGS  continue;
                if it == "scale" && event != .OPEN && event != .CLOSE  continue;
                put(*p, it, animation_value(jl, settings, it));
            }
    }

    result := finish(*p);
    if !key  return result;
    while result.type == .PAIR {
        if jl_to_key(jl, result.pair.car) == key  return jl_car(jl, result.pair.cdr);
        result = jl_cdr(jl, jl_cdr(jl, result));
    }
    jl_fail(jl, "no :% to get for :%", key, kind);
    return jl_nil(jl);
}

wm_value :: (jl: *Jl, key: string) -> *Jl_Object {
    if key == {
        case "mod";            return jl_string(jl, to_lower_copy(name_of(MODIFIERS, xx config.mod),, temp));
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

        case "cursor-size";          return jl_number(jl, xx config.cursor_size);
        case "cursor-theme";         return jl_string(jl, config.cursor_theme);
        case "tag-count";            return jl_number(jl, xx config.tag_count);
        case "focus-on-activation";  return jl_bool(jl, config.focus_on_activation);
    }
    return jl_nil(jl);
}

output_value :: (jl: *Jl, s: *Output_Settings, key: string) -> *Jl_Object {
    if key == {
        case "enabled";        return jl_bool(jl, s.enabled);
        case "scale";          return real(jl, s.scale);
        case "position";
            if s.x == -1 && s.y == -1  return jl_nil(jl);
            return jl_cons(jl, jl_number(jl, xx s.x), jl_cons(jl, jl_number(jl, xx s.y), jl_nil(jl)));
        case "transform";      return jl_number(jl, xx s.rotation);
        case "flipped";        return jl_bool(jl, s.flipped);
        case "mode";
            if !s.width  return jl_nil(jl);
            size := tprint("%x%", s.width, s.height);
            return jl_string(jl, ifx s.refresh then tprint("%@%", size, cast(float64) s.refresh / 1000) else size);
        case "custom-mode";    return jl_bool(jl, s.custom_mode);
        case "modeline";       return modeline_text(jl, s.modeline);
        case "adaptive-sync";  return jl_bool(jl, s.adaptive_sync);
        case "hdr";            return jl_bool(jl, s.hdr);
        case "icc";            return optional(jl, s.icc);
        case "subpixel";       return jl_string(jl, name_of(SUBPIXELS, xx s.subpixel));
        case "scale-filter";   return jl_string(jl, name_of(SCALE_FILTERS, xx s.scale_filter));
        case "mirror";         return optional(jl, s.mirror);
        case "layout";         return jl_string(jl, name_of(LAYOUTS, xx s.layout));
        case "master-factor";  return ifx s.master_factor >= 0 then real(jl, s.master_factor) else jl_nil(jl);
        case "master-count";   return ifx s.master_count >= 0 then jl_number(jl, xx s.master_count) else jl_nil(jl);
    }
    return jl_nil(jl);
}

window_value :: (jl: *Jl, rule: Window_Rule, key: string) -> *Jl_Object {
    _, flag := array_find(WINDOW_KEYS, key);
    if !(rule.given & cast(Window_Keys) (cast(u32) 1 << cast(u32) flag))  return jl_nil(jl);
    if key == {
        case "floating";      return jl_bool(jl, rule.floating);
        case "sticky";        return jl_bool(jl, rule.sticky);
        case "tag";
            result := jl_nil(jl);
            for < 0..rule.tag_name_count - 1  result = jl_cons(jl, jl_string(jl, rule.tag_names[it]), result);
            for < 0..MAX_TAGS - 1  if rule.tags & (1 << cast(u32) it)  result = jl_cons(jl, jl_number(jl, xx (it + 1)), result);
            return list_of(jl, result);
        case "output";        return jl_string(jl, rule.output);
        case "border-width";  return jl_number(jl, xx rule.border_width);
        case "inhibit-idle";  return jl_string(jl, name_of(INHIBIT_IDLE, xx rule.inhibit_idle));
        case "animate";       return jl_bool(jl, rule.animate);
        case "open-style";    return jl_string(jl, name_of(ANIMATION_STYLES, xx rule.open_style));
    }
    return jl_nil(jl);
}

animation_value :: (jl: *Jl, rule: Animation_Rule, key: string) -> *Jl_Object {
    if key == {
        case "enabled";   return jl_bool(jl, rule.enabled);
        case "duration";  return jl_number(jl, xx rule.duration);
        case "style";     return jl_string(jl, name_of(ANIMATION_STYLES, xx rule.style));
        case "scale";     return real(jl, rule.scale);
        case "curve";
            for CURVE_POINTS {
                if it[0] == rule.curve[0] && it[1] == rule.curve[1] && it[2] == rule.curve[2] && it[3] == rule.curve[3] {
                    return jl_string(jl, ANIMATION_CURVES[it_index]);
                }
            }
            list := jl_nil(jl);
            for < rule.curve  list = jl_cons(jl, real(jl, it), list);
            return list;
    }
    return jl_nil(jl);
}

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
    put(*p, "scroll-factor",        real(jl, s.scroll_factor));
    return finish(*p);
}

input_value :: (jl: *Jl, s: *Input_Settings, name: string) -> *Jl_Object {
    result := jl_nil(jl);
    if name == {
        case "xkb-rules";      return jl_string(jl, s.xkb_rules);
        case "xkb-model";      return jl_string(jl, s.xkb_model);
        case "xkb-layout";     return jl_string(jl, s.xkb_layout);
        case "xkb-variant";    return jl_string(jl, s.xkb_variant);
        case "xkb-options";    return jl_string(jl, s.xkb_options);
        case "repeat-rate";    return jl_number(jl, xx s.repeat_rate);
        case "repeat-delay";   return jl_number(jl, xx s.repeat_delay);
        case "map-to-output";  return optional(jl, s.map_to_output);
        case "tool-mode";      return jl_string(jl, name_of(TOOL_MODES, xx s.tool_mode));
        case "map-to-region";
            b := s.map_to_region;
            if b.width  for < s32.[b.x, b.y, b.width, b.height]  result = jl_cons(jl, jl_number(jl, xx it), result);
            return result;
        case "map-from-region";
            r := s.map_from_region;
            if !r.set  return result;
            if r.mm  result = jl_cons(jl, jl_symbol(jl, ":mm"), result);
            for < float64.[r.x1, r.y1, r.x2, r.y2]  result = jl_cons(jl, real(jl, it), result);
            return result;
        case "calibration-matrix";
            if s.calibration_matrix.set  for < s.calibration_matrix.values  result = jl_cons(jl, real(jl, it), result);
            return result;
        case;
            list := pointer_settings(jl, *s.pointer);
            while list.type == .PAIR {
                if jl_to_string(jl, list.pair.car) == name  return jl_car(jl, list.pair.cdr);
                list = jl_cdr(jl, list.pair.cdr);
            }
    }
    return result;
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
    put(*p, "keyboard-layouts", list_of(jl, layouts));
    put(*p, "keyboard-layout",  active);
    return finish(*p);
}

// What (outputs), (views) and (tags) can be narrowed by: a monitor's name as a string, or
// "focused" for the focused one ("" is all of them), a tag's number, and the symbols in `flags`.
Filter :: struct {
    monitor:  string;
    tag:      int;
    tag_name: string;
    flags:    u32;  // A bit for each name in the `flags` that were allowed.
}

parse_filter :: (jl: *Jl, args: *Jl_Object, flags: [] string, takes_tag := false) -> Filter {
    filter: Filter;
    while !jl_is_nil(args) && !jl.failed {
        value := jl_next_arg(jl, *args);
        if value.type == .STRING {
            filter.monitor = value.text;
        } else if value.type == .NUMBER && takes_tag {
            number := cast(int) value.number;
            if number < 1 || number > MAX_TAGS  jl_fail(jl, "no tag %", number);
            else                                filter.tag = number;
        } else if value.type == .SYMBOL {
            flag := jl_to_key(jl, value);
            if jl.failed  break;
            found := false;
            for flags  if it == flag {
                filter.flags |= cast(u32) 1 << cast(u32) it_index;
                found = true;
            }
            if !found  jl_fail(jl, "no filter '%'", value.symbol.name);
        } else {
            jl_fail(jl, "cannot filter by that");
        }
    }
    if filter.monitor && filter.monitor != "focused" {
        found := false;
        for server.outputs  if to_string(it.wlr.name) == filter.monitor  found = true;
        // Where a tag's number would do, its name does too.
        if !found && takes_tag  for config.tag_names  if it.name == filter.monitor {
            filter.tag_name = filter.monitor;
            filter.monitor  = "";
            return filter;
        }
        if !found  jl_fail(jl, "no output named %", filter.monitor);
    }
    return filter;
}

wanted :: (filter: Filter, output: *Output) -> bool {
    if !filter.monitor  return true;
    if !output  return false;
    if filter.monitor == "focused"  return output == server.selected_output;
    return to_string(output.wlr.name) == filter.monitor;
}

list_of :: (jl: *Jl, list: *Jl_Object) -> *Jl_Object {
    return ifx jl_is_nil(list) then jl_empty_list(jl) else list;
}

native_list_of :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    return list_of(jl, jl_next_arg(jl, *args));
}

native_outputs :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    filter := parse_filter(jl, args, .[]);
    result := jl_nil(jl);
    if jl.failed  return result;
    for < server.outputs  if wanted(filter, it)  result = jl_cons(jl, describe_output(jl, it), result);
    return list_of(jl, result);
}

TAG_FLAGS :: string.["active", "occupied", "urgent", "merged"];

Tag_State :: struct {
    active, focused, urgent: bool;
    windows: int;
}

// (tags), (tags "eDP-1" :active), ... Every tag up to tag-count, and any beyond it with a
// window. Flags other than 'merged keep the tags that are any of them.
native_tags :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    filter := parse_filter(jl, args, TAG_FLAGS);
    if jl.failed  return jl_nil(jl);

    ACTIVE   :: cast(u32) 1;
    OCCUPIED :: cast(u32) 2;
    URGENT   :: cast(u32) 4;
    MERGED   :: cast(u32) 8;
    keep   := filter.flags & ~MERGED;
    merged := (filter.flags & MERGED) != 0;

    result := jl_nil(jl);
    emit :: (tag: int, state: Tag_State, monitor: *u8, caller := #scope_caller) #expand {
        occupied := state.windows > 0;
        if (tag < cast(int) config.tag_count + 1 || occupied) &&
           (!caller.keep || (caller.keep & caller.ACTIVE && state.active) || (caller.keep & caller.OCCUPIED && occupied) || (caller.keep & caller.URGENT && state.urgent)) {
            p := plist(caller.jl);
            put(*p, "id",       tag);
            name := tag_name(*config, ifx monitor then to_string(monitor) else "", tag);
            put(*p, "name",     jl_string(caller.jl, ifx name then name else tprint("%", tag)));
            put(*p, "output",   text(caller.jl, monitor));
            put(*p, "active",   state.active);
            put(*p, "focused",  state.focused);
            put(*p, "occupied", occupied);
            put(*p, "urgent",   state.urgent);
            put(*p, "windows",  state.windows);
            caller.result = jl_cons(caller.jl, finish(*p), caller.result);
        }
    }

    total: [MAX_TAGS] Tag_State;
    // Backwards, as each entry goes in front of the ones before it.
    for < output: server.outputs {
        if output.mirror.source || !wanted(filter, output)  continue;
        for < index: 0..MAX_TAGS - 1 {
            bit := cast(u32) 1 << cast(u32) index;
            state: Tag_State;
            state.active  = (output.tags & bit) != 0;
            state.focused = state.active && output == server.selected_output;
            for server.views {
                if it.output != output || !(it.tags & bit)  continue;
                state.windows += 1;
                state.urgent ||= it.urgent;
            }
            if merged {
                total[index].active  ||= state.active;
                total[index].focused ||= state.focused;
                total[index].urgent  ||= state.urgent;
                total[index].windows += state.windows;
            } else {
                emit(index + 1, state, output.wlr.name);
            }
        }
    }
    if merged  for < 0..MAX_TAGS - 1  emit(it + 1, total[it], null);
    return list_of(jl, result);
}

// (print-json value): a list of (key value ...) is an object, any other list an array.
native_print_json :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    value := jl_next_arg(jl, *args);
    if jl.failed  return jl_nil(jl);

    builder: String_Builder;
    builder.allocator = jl.allocator;
    defer free_buffers(*builder);
    if !write_json(*builder, jl, value, 0) {
        jl_fail(jl, "too big or too deep to write as JSON");
        return jl_nil(jl);
    }
    append(*builder, "\n");
    json := builder_to_string(*builder, allocator = jl.allocator);
    defer free(json,, jl.allocator);
    jl.output(json);
    return jl_nil(jl);
}

// False once past what a reply holds, which a list that loops back on itself would reach.
write_json :: (builder: *String_Builder, jl: *Jl, value: *Jl_Object, depth: int) -> bool {
    if depth > 32 || builder_string_length(builder) > IPC_MAX_REPLY  return false;

    if value.type == {
        case .NIL;
            if jl_is_false(jl, value)            append(builder, "false");
            else if jl_is_empty_list(jl, value)  append(builder, "[]");
            else                                 append(builder, "null");
        case .NUMBER;
            jl_write(builder, value);
        case .STRING;
            write_json_string(builder, value.text);
        case .SYMBOL;
            if value == jl_bool(jl, true)  append(builder, "true");
            else {
                name := ifx value.keyword then
                        slice(value.symbol.name, 1, value.symbol.name.count - 1)
                        else value.symbol.name;
                write_json_string(builder, name);
            }
        case .PAIR;
            object := is_plist(jl, value);
            append(builder, ifx object then "{" else "[");
            index := 0;
            list  := value;
            while list.type == .PAIR {
                if index  append(builder, ifx object && index & 1 then ":" else ",");
                if !write_json(builder, jl, list.pair.car, depth + 1)  return false;
                list = list.pair.cdr;
                index += 1;
            }
            append(builder, ifx object then "}" else "]");
        case;
            append(builder, "null");
    }
    return true;
}

is_plist :: (jl: *Jl, list: *Jl_Object) -> bool {
    length := 0;
    while list.type == .PAIR && length <= 1024 {
        if !(length & 1) {
            key := list.pair.car;
            if key.type != .SYMBOL || key == jl_bool(jl, true)  return false;
        }
        list = list.pair.cdr;
        length += 1;
    }
    return !(length & 1);
}

write_json_string :: (builder: *String_Builder, text: string) {
    append(builder, "\"");
    for text {
        if it == {
            case #char "\"";  append(builder, "\\\"");
            case #char "\\";  append(builder, "\\\\");
            case #char "\n";  append(builder, "\\n");
            case #char "\t";  append(builder, "\\t");
            case;
                if it < 32  print_to_builder(builder, "\\u%", formatInt(it, base = 16, minimum_digits = 4));
                else        append(builder, it);
        }
    }
    append(builder, "\"");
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
    put(*p, "modes",       list_of(jl, modes));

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
    put(*p, "master-factor",   real(jl, output.mfact));
    put(*p, "master-count",    output.nmaster);
    return finish(*p);
}

// (views "focused" 3), (views :visible): see Filter.
native_views :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    filter := parse_filter(jl, args, .["visible"], takes_tag = true);
    result := jl_nil(jl);
    if jl.failed  return result;
    for < server.views {
        if !wanted(filter, it.output)  continue;
        if filter.tag && !(it.tags & (cast(u32) 1 << cast(u32) (filter.tag - 1)))  continue;
        if filter.tag_name {
            tag := tag_by_name(*config, ifx it.output then to_string(it.output.wlr.name) else "", filter.tag_name);
            if !tag || !(it.tags & (cast(u32) 1 << cast(u32) (tag - 1)))  continue;
        }
        if filter.flags && !(it.output && view_visible(it, it.output))  continue;
        result = jl_cons(jl, describe_view(jl, it), result);
    }
    return list_of(jl, result);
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
    put(*p, "border-width",  cast(int) border_width_of(view));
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
    return list_of(jl, result);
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
// (inputs), or (inputs "tablet") and (inputs "name or identifier") for some of them.
native_inputs :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    target: string;
    if !jl_is_nil(args)  target = jl_to_string(jl, jl_next_arg(jl, *args));

    result := jl_nil(jl);
    for < input_devices {
        if target && target != input_type(it.device) && target != to_string(it.device.name) &&
           target != input_identifier(it.device)  continue;
        result = jl_cons(jl, describe_input(jl, it), result);
    }
    return list_of(jl, result);
}

describe_input :: (jl: *Jl, input: *Input_Device) -> *Jl_Object {
    device := input.device;
    p := plist(jl);
    put(*p, "name",       text(jl, device.name));
    put(*p, "identifier", jl_string(jl, input_identifier(device)));
    put(*p, "type",       jl_string(jl, input_type(device)));

    s := *input.settings;
    if device.type == .KEYBOARD  for KEYBOARD_KEYS  put(*p, it, input_value(jl, s, it));
    if device.type == .POINTER   put(*p, "scroll-factor", input_value(jl, s, "scroll-factor"));
    if device.type == .POINTER || device.type == .TOUCH || device.type == .TABLET {
        for SURFACE_KEYS  if device.type == .TABLET || (it != "map-from-region" && it != "tool-mode") {
            put(*p, it, input_value(jl, s, it));
        }
    }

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
                if argument.command  value = jl_string(jl, argument.command);
                else if argument.i == (1 << MAX_TAGS) - 1           value = jl_string(jl, "all");
                else for 0..MAX_TAGS - 1  if argument.i == 1 << it  value = jl_number(jl, xx (it + 1));
        }
        break;
    }

    #if COMPUTER_USE {
        if jl_is_nil(name) && action == cu_kill_action  name = jl_string(jl, "computer-use-kill");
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
    return list_of(jl, result);
}

native_mouse_binds :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    result := jl_nil(jl);
    for < config.buttons {
        name := name_of(MOUSE_BUTTONS, xx it.button);
        result = jl_cons(jl, describe_bind(jl, it.mods, name, it.action, it.argument), result);
    }
    return list_of(jl, result);
}

native_scroll_binds :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    result := jl_nil(jl);
    for < config.axes {
        name := name_of(SCROLL_DIRECTIONS, xx it.direction);
        result = jl_cons(jl, describe_bind(jl, it.mods, name, it.action, it.argument), result);
    }
    return list_of(jl, result);
}

native_gestures :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    result := jl_nil(jl);
    for < config.gestures {
        name := tprint("%+%", it.fingers, name_of(GESTURES, xx it.gesture));
        result = jl_cons(jl, describe_bind(jl, it.mods, name, it.action, it.argument), result);
    }
    return list_of(jl, result);
}

native_switch_binds :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    result := jl_nil(jl);
    for < config.switches {
        switch_name := ifx it.switch_type == .LID then "lid" else "tablet";
        state_name := ifx it.trigger == .TOGGLE then "toggle" else ifx it.trigger == .ON then "on" else "off";
        result = jl_cons(jl, describe_bind(jl, 0, tprint("%:%", switch_name, state_name), it.action, it.argument), result);
    }
    return list_of(jl, result);
}

// (rules), or (rules :input) for one kind: what was set, one entry per selector, each
// shaped like the `set` that would say it.
native_rules :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    only: string;
    if !jl_is_nil(args)  only = jl_to_key(jl, jl_next_arg(jl, *args));
    if !jl.failed && only && only != "output" && only != "input" && only != "window" && only != "animation" && only != "tag" {
        jl_fail(jl, "rules takes :output, :input, :window, :animation or :tag");
    }
    result := jl_nil(jl);
    if jl.failed  return result;

    if !only || only == "tag" {
        for < config.tag_names {
            p := plist(jl);
            put(*p, "kind", jl_symbol(jl, ":tag"));
            put(*p, "id",   it.tag);
            if it.output  put(*p, "output", jl_string(jl, it.output));
            put(*p, "name", jl_string(jl, it.name));
            result = jl_cons(jl, finish(*p), result);
        }
    }
    if !only || only == "animation" {
        for < rule, index: config.animation {
            if !rule.given  continue;
            p := plist(jl);
            put(*p, "kind", jl_symbol(jl, ":animation"));
            if index  put(*p, "on", jl_string(jl, ANIMATION_EVENTS[index - 1]));
            for key, bit: ANIMATION_KEYS  if rule.given & cast(Animation_Given) (cast(u32) 1 << cast(u32) bit) {
                put(*p, key, animation_value(jl, rule, key));
            }
            result = jl_cons(jl, finish(*p), result);
        }
    }
    if !only || only == "window" {
        for < config.windows {
            p := plist(jl);
            put(*p, "kind", jl_symbol(jl, ":window"));
            if it.app_id  put(*p, "app-id", jl_string(jl, it.app_id));
            if it.title   put(*p, "title",  jl_string(jl, it.title));
            rule := it;
            for WINDOW_KEYS  if rule.given & cast(Window_Keys) (cast(u32) 1 << cast(u32) it_index) {
                put(*p, it, window_value(jl, rule, it));
            }
            result = jl_cons(jl, finish(*p), result);
        }
    }
    if !only || only == "input" {
        for < first, index: config.inputs {
            if seen_before(config.inputs, index)  continue;
            p := plist(jl);
            put(*p, "kind", jl_symbol(jl, ":input"));
            if first.type  put(*p, "type", jl_string(jl, first.type));
            if first.name  put(*p, "name", jl_string(jl, first.name));
            for config.inputs {
                if it.type != first.type || it.name != first.name  continue;
                s := it.value;
                put(*p, it.key, input_value(jl, *s, it.key));
            }
            result = jl_cons(jl, finish(*p), result);
        }
    }
    if !only || only == "output" {
        for < first, index: config.outputs {
            if seen_before(config.outputs, index)  continue;
            p := plist(jl);
            put(*p, "kind", jl_symbol(jl, ":output"));
            if first.name  put(*p, "name", jl_string(jl, first.name));
            for config.outputs {
                if it.name != first.name  continue;
                s := it.value;
                put(*p, it.key, output_value(jl, *s, it.key));
            }
            result = jl_cons(jl, finish(*p), result);
        }
    }
    return list_of(jl, result);
}

// Whether an earlier entry has the same selector.
seen_before :: (rules: [] Input_Rule, index: int) -> bool {
    for 0..index - 1  if rules[it].type == rules[index].type && rules[it].name == rules[index].name  return true;
    return false;
}

seen_before :: (rules: [] Output_Rule, index: int) -> bool {
    for 0..index - 1  if rules[it].name == rules[index].name  return true;
    return false;
}

modeline_text :: (jl: *Jl, m: drmModeModeInfo) -> *Jl_Object {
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
    buf: [64] u8 = ---;
    key: string = ---;
    if name.count < buf.count {
        buf[0] = #char ":";
        if name.count  memcpy(buf.data + 1, name.data, name.count);
        key = .{name.count + 1, buf.data};
    } else {
        key = tprint(":%", name);
    }
    array_add(*p.items, jl_symbol(p.jl, key), value);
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
    return list_of(jl, result);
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
