Argument :: struct {
    i: int;
    f: float;
    command: string;
}

Key_Binding :: struct {
    mods:     u32;
    sym:      xkb_keysym_t;
    action:   (argument: Argument);
    argument: Argument;
}

Switch_Trigger :: enum { OFF; ON; TOGGLE; }  // OFF and ON are numbered as in wlr_switch_state.

Switch_Binding :: struct {
    switch_type: wlr_switch_type;
    trigger:     Switch_Trigger;
    action:      (argument: Argument);
    argument:    Argument;
}

keyboards: [..] *Keyboard;
group_settings: Keyboard_Settings;  // What the group was last set up with.

keyboard_from_wlr :: (wlr: *wlr_keyboard) -> *Keyboard {
    if !wlr  return null;
    for keyboards  if it.wlr == wlr  return it;
    return null;
}

Keyboard :: struct {
    wlr: *wlr_keyboard;
    // Keep releases routed to the same destination as their presses.
    seat_keys: [..] u32;
    ime_keys:  [..] u32;

    repeat_timer: *wl_event_source;
    repeat_code:  u32;

    modifiers, key, destroy: Listener;
}

keyboard_init :: () {
    server.seat = wlr_seat_create(server.display, "seat0");

    listen(*server.new_input, *server.backend.events.new_input, *server, on_new_input);

    server.virtual_keyboards = wlr_virtual_keyboard_manager_v1_create(server.display);
    listen(*server.new_virtual_keyboard, *server.virtual_keyboards.events.new_virtual_keyboard,
           *server, on_new_virtual_keyboard);

    listen(*server.request_selection, *server.seat.events.request_set_selection, *server, on_request_selection);
    listen(*server.request_primary_selection, *server.seat.events.request_set_primary_selection,
           *server, on_request_primary_selection);

    server.keyboard_group = wlr_keyboard_group_create();
    group := *server.keyboard_group.keyboard;
    group_settings = input_settings("keyboard").keyboard;
    configure_keyboard(group, group_settings);
    server.group_keyboard = add_keyboard(group);
    wlr_seat_set_keyboard(server.seat, group);

    // Virtual keyboards can appear later, so the capability is advertised from the start.
    advertise_capabilities();
}

// Keyboards set up like keyboards in general share one group, the others stand alone.
reconfigure_input :: () {
    general := input_settings("keyboard").keyboard;
    group_changed := !same_keyboard(group_settings, general);
    for input_devices {
        before := it.settings;
        it.settings = device_settings(it.device);
        if it.device.type == .POINTER  configure_pointer(it);
        if it.device.type == .KEYBOARD && (group_changed || !same_keyboard(before.keyboard, it.settings.keyboard)) {
            detach_keyboard(it);
            it.rejoin = true;
        }
    }
    if group_changed  configure_keyboard(*server.keyboard_group.keyboard, general);
    group_settings = general;
    for input_devices {
        if it.rejoin  attach_keyboard(it);
        it.rejoin = false;
    }
}

advertise_capabilities :: () {
    capabilities := wl_seat_capability.POINTER | .KEYBOARD;
    for input_devices  if it.device.type == .TOUCH  capabilities |= .TOUCH;
    wlr_seat_set_capabilities(server.seat, xx capabilities);
}

on_input_device_destroy :: (input: *Input_Device, _: *void) {
    array_unordered_remove_by_value(*input_devices, input);
    advertise_capabilities();
    unlisten(*input.switch_toggle);
    unlisten(*input.destroy);
    free(input);
}

// A binding for the new state wins over a :toggle one.
on_switch_toggle :: (_: *Input_Device, data: *void) {
    event := cast(*wlr_switch_toggle_event) data;
    idle_activity();

    found: *Switch_Binding;
    for * config.switches {
        if it.switch_type != event.switch_type  continue;
        if it.trigger == cast(Switch_Trigger) event.switch_state {
            found = it;
            break;
        }
        if it.trigger == .TOGGLE  found = it;
    }
    // Closing the lid of a locked laptop should still turn the screen off.
    if found && (!server.locked || found.action == dpms)  found.action(found.argument);
}

on_new_input :: (_: *Server, data: *void) {
    device := cast(*wlr_input_device) data;
    input: *Input_Device;
    if device.type == .KEYBOARD || device.type == .POINTER || device.type == .TOUCH ||
       device.type == .TABLET || device.type == .TABLET_PAD || device.type == .SWITCH {
        input = New(Input_Device);
        input.device   = device;
        input.settings = device_settings(device);
        array_add(*input_devices, input);
        listen(*input.destroy, *device.events.destroy, input, on_input_device_destroy);
    }
    if device.type == {
        case .KEYBOARD;
            attach_keyboard(input);
        case .POINTER;
            configure_pointer(input);
            wlr_cursor_attach_input_device(server.cursor, device);
            map_input_device(input);
        case .TOUCH;
            wlr_cursor_attach_input_device(server.cursor, device);
            map_input_device(input);
        case .TABLET;
            wlr_cursor_attach_input_device(server.cursor, device);
            tablet_add(device);
            map_input_device(input);
        case .TABLET_PAD;
            tablet_pad_add(device);
        case .SWITCH;
            switch_device := wlr_switch_from_input_device(device);
            listen(*input.switch_toggle, *switch_device.events.toggle, input, on_switch_toggle);
    }
    advertise_capabilities();
}

on_new_virtual_keyboard :: (_: *Server, data: *void) {
    virtual := cast(*wlr_virtual_keyboard_v1) data;
    add_keyboard(*virtual.keyboard);
}

attach_keyboard :: (input: *Input_Device) {
    wlr := wlr_keyboard_from_input_device(input.device);
    if same_keyboard(input.settings.keyboard, group_settings) {
        group := *server.keyboard_group.keyboard;
        wlr_keyboard_set_keymap(wlr, group.keymap);
        wlr_keyboard_set_repeat_info(wlr, group.repeat_info.rate, group.repeat_info.delay);
        wlr_keyboard_group_add_keyboard(server.keyboard_group, wlr);
    } else {
        configure_keyboard(wlr, input.settings.keyboard);
        add_keyboard(wlr);
    }
}

detach_keyboard :: (input: *Input_Device) {
    wlr := wlr_keyboard_from_input_device(input.device);
    if wlr.group {
        wlr_keyboard_group_remove_keyboard(server.keyboard_group, wlr);
        return;
    }
    keyboard := keyboard_from_wlr(wlr);
    if !keyboard  return;
    // Its releases would no longer be heard.
    release_keyboard_keys(keyboard);
    remove_keyboard(keyboard);
    wlr_seat_set_keyboard(server.seat, *server.keyboard_group.keyboard);
}

same_keyboard :: (a: Keyboard_Settings, b: Keyboard_Settings) -> bool {
    return a.xkb_rules == b.xkb_rules && a.xkb_model == b.xkb_model && a.xkb_layout == b.xkb_layout &&
           a.xkb_variant == b.xkb_variant && a.xkb_options == b.xkb_options &&
           a.repeat_rate == b.repeat_rate && a.repeat_delay == b.repeat_delay;
}

configure_keyboard :: (wlr: *wlr_keyboard, settings: Keyboard_Settings) {
    xkb   := xkb_context_new(.FLAGS);
    names: xkb_rule_names;
    names.rules   = temp_c_string(settings.xkb_rules);
    names.model   = temp_c_string(settings.xkb_model);
    names.layout  = temp_c_string(settings.xkb_layout);
    names.variant = temp_c_string(settings.xkb_variant);
    names.options = temp_c_string(settings.xkb_options);
    keymap := xkb_keymap_new_from_names(xkb, *names, .XKB_KEYMAP_COMPILE_NO_FLAGS);
    if !keymap {
        log_error("Bad XKB settings in the config, using the defaults.");
        keymap = xkb_keymap_new_from_names(xkb, null, .XKB_KEYMAP_COMPILE_NO_FLAGS);
    }
    if keymap {
        wlr_keyboard_set_keymap(wlr, keymap);
        xkb_keymap_unref(keymap);
    }
    xkb_context_unref(xkb);
    wlr_keyboard_set_repeat_info(wlr, settings.repeat_rate, settings.repeat_delay);
}

add_keyboard :: (wlr: *wlr_keyboard) -> *Keyboard {
    keyboard := New(Keyboard);
    keyboard.wlr = wlr;

    keyboard.repeat_timer = wl_event_loop_add_timer(server.event_loop, on_key_repeat, keyboard);
    array_add(*keyboards, keyboard);

    listen(*keyboard.modifiers, *wlr.events.modifiers, keyboard, on_modifiers);
    listen(*keyboard.key,       *wlr.events.key,       keyboard, on_key);
    listen(*keyboard.destroy,   *wlr.base.events.destroy, keyboard, on_keyboard_destroy);

    return keyboard;
}

on_modifiers :: (keyboard: *Keyboard, _: *void) {
    if !keyboard.wlr.keymap  return;
    if input_method_forward_modifiers(keyboard)  return;
    wlr_seat_set_keyboard(server.seat, keyboard.wlr);
    wlr_seat_keyboard_notify_modifiers(server.seat, *keyboard.wlr.modifiers);
}

on_key :: (keyboard: *Keyboard, data: *void) {
    event := cast(*wlr_keyboard_key_event) data;
    pressed := event.state == .PRESSED;
    idle_activity();

    handled, repeatable := false, false;
    if pressed {
        handled, repeatable = run_binding(keyboard, event.keycode);
    }

    // Only continuous actions repeat; releases and one-shot bindings stop the timer.
    delay: s32;
    if pressed && handled && repeatable {
        keyboard.repeat_code = event.keycode;
        delay = keyboard.wlr.repeat_info.delay;
    }
    wl_event_source_timer_update(keyboard.repeat_timer, delay);

    if pressed {
        if handled  return;
        if server.locked && outputs_asleep()  return;
        if input_method_forward_key(keyboard, event) {
            array_add_if_unique(*keyboard.ime_keys, event.keycode);
            return;
        }
        if !keyboard.wlr.keymap  return;
        array_add_if_unique(*keyboard.seat_keys, event.keycode);
        wlr_seat_set_keyboard(server.seat, keyboard.wlr);
        wlr_seat_keyboard_notify_key(server.seat, event.time_msec, event.keycode, xx event.state);
        return;
    }

    // Route the release to the destination that received the press.
    if array_unordered_remove_by_value(*keyboard.ime_keys, event.keycode) > 0 {
        input_method_forward_key(keyboard, event);
    } else if array_unordered_remove_by_value(*keyboard.seat_keys, event.keycode) > 0 {
        if !keyboard.wlr.keymap  return;
        wlr_seat_set_keyboard(server.seat, keyboard.wlr);
        wlr_seat_keyboard_notify_key(server.seat, event.time_msec, event.keycode, xx event.state);
    }
}

on_key_repeat :: (data: *void) -> s32 #c_call {
    push_context callback_context {
        keyboard := cast(*Keyboard) data;
        rate := keyboard.wlr.repeat_info.rate;
        // Switching VT takes the keyboard mid-press, and the release never arrives.
        if server.locked || (server.session && !server.session.active)  return 0;
        handled, repeatable := run_binding(keyboard, keyboard.repeat_code);
        if rate > 0 && handled && repeatable {
            wl_event_source_timer_update(keyboard.repeat_timer, 1000 / rate);
        }
    }
    return 0;
}

run_binding :: (keyboard: *Keyboard, evdev_code: u32) -> handled: bool, repeatable: bool {
    wlr := keyboard.wlr;
    if !wlr.xkb_state  return false, false;
    code := evdev_code + 8;  // xkb keycodes are offset from evdev ones.

    // VT switching comes from the translated symbol (Ctrl+Alt+Fn).
    translated := xkb_state_key_get_one_sym(wlr.xkb_state, code);
    if server.session && translated >= XKB_KEY_XF86Switch_VT_1 && translated <= XKB_KEY_XF86Switch_VT_12 {
        wlr_session_change_vt(server.session, translated - XKB_KEY_XF86Switch_VT_1 + 1);
        return true, false;
    }

    // The unshifted symbol first, so Mod+Shift+1 can be written as "1" with SHIFT, then the
    // shifted one, for symbols and layouts (like AZERTY's digits) that only exist there.
    layout := xkb_state_key_get_layout(wlr.xkb_state, code);
    mods   := clean_mods(wlr);
    for level: 0..1 {
        syms: *xkb_keysym_t;
        count := xkb_keymap_key_get_syms_by_level(wlr.keymap, code, layout, xx level, *syms);
        if count == 1 {
            handled, repeatable := run_symbol(keyboard, syms.*, mods);
            if handled  return true, repeatable;
        }
    }
    return false, false;
}

run_symbol :: (keyboard: *Keyboard, sym: xkb_keysym_t, mods: u32) -> handled: bool, repeatable: bool {
    // These work on the lock screen too, and are the only ones that do.
    for config.locked_keys {
        if it.sym == sym && mods_match(it.mods, mods) {
            it.action(it.argument);
            return true, is_repeatable_action(it.action);
        }
    }
    if server.locked  return false, false;

    inhibited := shortcuts_inhibited();
    for config.keys {
        if inhibited && it.action != toggle_shortcuts_inhibit  continue;
        if it.sym == sym && mods_match(it.mods, mods) {
            if keyboard.wlr.keymap  wlr_seat_set_keyboard(server.seat, keyboard.wlr);
            it.action(it.argument);
            return true, is_repeatable_action(it.action);
        }
    }

    if !inhibited && config.number_keys && sym >= XKB_KEY_1 && sym <= XKB_KEY_9 && (mods & config.mod) {
        argument: Argument;
        argument.i = 1 << (sym - XKB_KEY_1);
        extra := mods & ~config.mod;
        if extra == 0 || extra == SHIFT || extra == CTRL || extra == CTRL|SHIFT {
            if keyboard.wlr.keymap  wlr_seat_set_keyboard(server.seat, keyboard.wlr);
            if extra == 0           view_tags(argument);
            else if extra == SHIFT  tag_focused(argument);
            else if extra == CTRL   toggle_view_tags(argument);
            else                    toggle_focused_tag(argument);
            return true, false;
        }
    }
    return false, false;
}

is_repeatable_action :: (action: (argument: Argument)) -> bool {
    return action == focus_next || action == move_in_stack ||
           action == change_mfact || action == change_nmaster ||
           action == resize_width || action == resize_height ||
           action == move_x || action == move_y;
}

// Held modifiers, without the locks.
clean_mods :: (wlr: *wlr_keyboard) -> u32 {
    return wlr_keyboard_get_modifiers(wlr) & ~cast(u32) (wlr_keyboard_modifier.CAPS | .MOD2);
}

mods_match :: (wanted: u32, mods: u32) -> bool {
    expected := wanted;
    if expected & MOD  expected = (expected & ~MOD) | config.mod;
    return expected == mods;
}

outputs_asleep :: () -> bool {
    has_any := false;
    for server.outputs {
        if it.asleep || it.power_off_pending  has_any = true;
        if it.wlr.enabled && !it.asleep && !it.power_off_pending  return false;
    }
    return has_any;
}

release_keyboard_keys :: (keyboard: *Keyboard) {
    if !server.seat || !keyboard.seat_keys.count || !keyboard.wlr.keymap  return;
    wlr_seat_set_keyboard(server.seat, keyboard.wlr);
    for keyboard.seat_keys  wlr_seat_keyboard_notify_key(server.seat, 0, it, xx wl_keyboard_key_state.RELEASED);
    keyboard.seat_keys.count = 0;
}

on_keyboard_destroy :: (keyboard: *Keyboard, _: *void) {
    is_group := keyboard == server.group_keyboard;
    release_keyboard_keys(keyboard);
    remove_keyboard(keyboard);
    if is_group {
        server.group_keyboard = null;
    } else if server.keyboard_group && server.seat {
        wlr_seat_set_keyboard(server.seat, *server.keyboard_group.keyboard);
    }
}

remove_keyboard :: (keyboard: *Keyboard) {
    array_unordered_remove_by_value(*keyboards, keyboard);
    wl_event_source_remove(keyboard.repeat_timer);
    unlisten(*keyboard.modifiers, *keyboard.key, *keyboard.destroy);
    array_reset(*keyboard.seat_keys);
    array_reset(*keyboard.ime_keys);
    free(keyboard);
}

on_request_selection :: (_: *Server, data: *void) {
    event := cast(*wlr_seat_request_set_selection_event) data;
    wlr_seat_set_selection(server.seat, event.source, event.serial);
}

on_request_primary_selection :: (_: *Server, data: *void) {
    event := cast(*wlr_seat_request_set_primary_selection_event) data;
    wlr_seat_set_primary_selection(server.seat, event.source, event.serial);
}
