// Input methods such as fcitx5 and ibus: relays between the application (text-input-v3)
// and the input method (input-method-v2). This is dwl's ime.h.

ime_init :: () {
    display := server.display;
    relay.popup_tree = wlr_scene_tree_create(*server.scene.tree);  // Above every layer.

    text_inputs   := wlr_text_input_manager_v3_create(display);
    input_methods := wlr_input_method_manager_v2_create(display);
    listen(*relay.new_text_input,   *text_inputs.events.new_text_input,     *relay, on_new_text_input);
    listen(*relay.new_input_method, *input_methods.events.new_input_method, *relay, on_new_input_method);
    listen(*relay.focus_change, *server.seat.keyboard_state.events.focus_change, *relay, on_focus_change);
}

ime_finish :: () {
    unlisten(*relay.new_text_input, *relay.new_input_method, *relay.focus_change);
}

// While the input method grabs the keyboard, keys go to it instead of the application.
input_method_forward_key :: (keyboard: *Keyboard, event: *wlr_keyboard_key_event) -> bool {
    grab := keyboard_grab(keyboard);
    if !grab  return false;
    wlr_input_method_keyboard_grab_v2_set_keyboard(grab, keyboard.wlr);
    wlr_input_method_keyboard_grab_v2_send_key(grab, event.time_msec, event.keycode, xx event.state);
    return true;
}

input_method_forward_modifiers :: (keyboard: *Keyboard) -> bool {
    grab := keyboard_grab(keyboard);
    if !grab  return false;
    wlr_input_method_keyboard_grab_v2_set_keyboard(grab, keyboard.wlr);
    wlr_input_method_keyboard_grab_v2_send_modifiers(grab, *keyboard.wlr.modifiers);
    return true;
}

#scope_file

Text_Input :: struct {
    wlr: *wlr_text_input_v3;
    enable, commit, disable, destroy: Listener;
}

IM_Popup :: struct {
    wlr:  *wlr_input_popup_surface_v2;
    tree: *wlr_scene_tree;
    commit, destroy: Listener;
}

Relay :: struct {
    text_inputs:  [..] *Text_Input;
    popups:       [..] *IM_Popup;
    input_method: *wlr_input_method_v2;

    focused_surface: *wlr_surface;
    active:          *Text_Input;
    popup_tree:      *wlr_scene_tree;

    new_text_input, new_input_method, focus_change: Listener;
    commit, grab_keyboard, new_popup, destroy, grab_destroy: Listener;
}

relay: Relay;

// As in sway: every keyboard goes through the input method, other programs' virtual ones
// (wtype, on-screen keyboards) too, except the one it types back on itself.
keyboard_grab :: (keyboard: *Keyboard) -> *wlr_input_method_keyboard_grab_v2 {
    if !relay.input_method || !relay.input_method.keyboard_grab  return null;
    grab    := relay.input_method.keyboard_grab;
    virtual := wlr_input_device_get_virtual_keyboard(*keyboard.wlr.base);
    if virtual && wl_resource_get_client(virtual.resource) == wl_resource_get_client(grab.resource)  return null;
    return grab;
}

on_focus_change :: (_: *Relay, data: *void) {
    event := cast(*wlr_seat_keyboard_focus_change_event) data;
    relay.focused_surface = event.new_surface;
    update_text_input_focus();
    update_active_text_input();
}

// A text input is entered when its client has the keyboard and there is an input method.
update_text_input_focus :: () {
    for relay.text_inputs {
        input := it.wlr;
        surface: *wlr_surface;
        if relay.input_method && relay.focused_surface &&
           wl_resource_get_client(input.resource) == wl_resource_get_client(relay.focused_surface.resource) {
            surface = relay.focused_surface;
        }
        if input.focused_surface == surface  continue;
        if input.focused_surface {
            wlr_text_input_v3_send_leave(input);
            // Another surface of the same client must not inherit what was half typed.
            if relay.active == it && relay.input_method {
                wlr_input_method_v2_send_deactivate(relay.input_method);
                wlr_input_method_v2_send_done(relay.input_method);
                relay.active = null;
            }
        }
        if surface                wlr_text_input_v3_send_enter(input, surface);
    }
}

update_active_text_input :: () {
    active: *Text_Input;
    if relay.input_method {
        for relay.text_inputs {
            if it.wlr.focused_surface && it.wlr.current_enabled { active = it; break; }
        }
        if relay.active != active {
            if active  wlr_input_method_v2_send_activate(relay.input_method);
            else       wlr_input_method_v2_send_deactivate(relay.input_method);
            wlr_input_method_v2_send_done(relay.input_method);
        }
    }
    relay.active = active;
}

send_state_to_input_method :: () {
    input  := relay.active.wlr;
    method := relay.input_method;
    if input.active_features & xx wlr_text_input_v3_features.WLR_TEXT_INPUT_V3_FEATURE_SURROUNDING_TEXT {
        surrounding := input.current.surrounding;
        wlr_input_method_v2_send_surrounding_text(method, surrounding.text, surrounding.cursor, surrounding.anchor);
    }
    wlr_input_method_v2_send_text_change_cause(method, input.current.text_change_cause);
    if input.active_features & xx wlr_text_input_v3_features.WLR_TEXT_INPUT_V3_FEATURE_CONTENT_TYPE {
        wlr_input_method_v2_send_content_type(method, input.current.content_type.hint, input.current.content_type.purpose);
    }
    wlr_input_method_v2_send_done(method);
}

on_new_text_input :: (_: *Relay, data: *void) {
    wlr := cast(*wlr_text_input_v3) data;
    if wlr.seat != server.seat  return;

    text_input := New(Text_Input);
    text_input.wlr = wlr;
    array_add(*relay.text_inputs, text_input);
    listen(*text_input.enable,  *wlr.events.enable,  text_input, on_text_input_enable);
    listen(*text_input.commit,  *wlr.events.commit,  text_input, on_text_input_commit);
    listen(*text_input.disable, *wlr.events.disable, text_input, on_text_input_disable);
    listen(*text_input.destroy, *wlr.events.destroy, text_input, on_text_input_destroy);
    update_text_input_focus();
}

// Sent again when an application moves to another field, and the input method has to
// hear each one so that it drops what was half typed in the last.
on_text_input_enable :: (text_input: *Text_Input, _: *void) {
    if !relay.input_method || !text_input.wlr.focused_surface  return;
    relay.active = text_input;
    wlr_input_method_v2_send_activate(relay.input_method);
    update_popup_positions();
    send_state_to_input_method();  // Ends with `done`.
}

on_text_input_commit :: (text_input: *Text_Input, _: *void) {
    if relay.active != text_input  return;
    update_popup_positions();
    send_state_to_input_method();
}

on_text_input_disable :: (_: *Text_Input, _: *void) {
    update_active_text_input();
}

on_text_input_destroy :: (text_input: *Text_Input, _: *void) {
    unlisten(*text_input.enable, *text_input.commit, *text_input.disable, *text_input.destroy);
    array_unordered_remove_by_value(*relay.text_inputs, text_input);
    update_active_text_input();
    free(text_input);
}

on_new_input_method :: (_: *Relay, data: *void) {
    method := cast(*wlr_input_method_v2) data;
    if method.seat != server.seat  return;
    if relay.input_method {
        wlr_input_method_v2_send_unavailable(method);
        return;
    }
    relay.input_method = method;
    listen(*relay.commit,        *method.events.commit,            *relay, on_input_method_commit);
    listen(*relay.grab_keyboard, *method.events.grab_keyboard,     *relay, on_grab_keyboard);
    listen(*relay.new_popup,     *method.events.new_popup_surface, *relay, on_new_im_popup);
    listen(*relay.destroy,       *method.events.destroy,           *relay, on_input_method_destroy);
    update_text_input_focus();
    update_active_text_input();
}

// Passes what the input method composed on to the application.
on_input_method_commit :: (_: *Relay, _: *void) {
    if !relay.active  return;
    input := relay.active.wlr;
    state := *relay.input_method.current;

    if state.preedit.text {
        wlr_text_input_v3_send_preedit_string(input, state.preedit.text,
                                              state.preedit.cursor_begin, state.preedit.cursor_end);
    }
    if state.commit_text  wlr_text_input_v3_send_commit_string(input, state.commit_text);
    if state.delete.before_length || state.delete.after_length {
        wlr_text_input_v3_send_delete_surrounding_text(input, state.delete.before_length, state.delete.after_length);
    }
    wlr_text_input_v3_send_done(input);
}

on_input_method_destroy :: (_: *Relay, _: *void) {
    unlisten(*relay.commit, *relay.grab_keyboard, *relay.new_popup, *relay.destroy, *relay.grab_destroy);
    relay.input_method = null;
    update_text_input_focus();
    update_active_text_input();
}

on_grab_keyboard :: (_: *Relay, data: *void) {
    grab := cast(*wlr_input_method_keyboard_grab_v2) data;
    keyboard := wlr_seat_get_keyboard(server.seat);
    if keyboard  wlr_input_method_keyboard_grab_v2_set_keyboard(grab, keyboard);
    listen(*relay.grab_destroy, *grab.events.destroy, *relay, on_grab_destroy);
}

on_grab_destroy :: (_: *Relay, _: *void) {
    unlisten(*relay.grab_destroy);
    // The signal carries no data; the grab is still attached at this point.
    if !relay.input_method  return;
    grab := relay.input_method.keyboard_grab;
    if grab && grab.keyboard {
        wlr_seat_set_keyboard(server.seat, grab.keyboard);
        wlr_seat_keyboard_notify_modifiers(server.seat, *grab.keyboard.modifiers);
    }
}

// The candidate window of the input method.
on_new_im_popup :: (_: *Relay, data: *void) {
    wlr := cast(*wlr_input_popup_surface_v2) data;

    popup := New(IM_Popup);
    popup.wlr  = wlr;
    popup.tree = wlr_scene_tree_create(relay.popup_tree);
    wlr_scene_subsurface_tree_create(popup.tree, wlr.surface);
    array_add(*relay.popups, popup);
    listen(*popup.commit,  *wlr.surface.events.commit, popup, on_im_popup_commit);
    listen(*popup.destroy, *wlr.events.destroy,        popup, on_im_popup_destroy);
    update_popup_position(popup);
}

on_im_popup_commit :: (popup: *IM_Popup, _: *void) {
    update_popup_position(popup);
}

on_im_popup_destroy :: (popup: *IM_Popup, _: *void) {
    unlisten(*popup.commit, *popup.destroy);
    wlr_scene_node_destroy(*popup.tree.node);
    array_unordered_remove_by_value(*relay.popups, popup);
    free(popup);
}

update_popup_positions :: () {
    for relay.popups  update_popup_position(it);
}

// Below the text cursor, flipped above it when there is no room.
update_popup_position :: (popup: *IM_Popup) {
    if !relay.active || !relay.focused_surface || !popup.wlr.surface.mapped  return;
    input := relay.active.wlr;

    cursor: wlr_box;
    if input.current.features & xx wlr_text_input_v3_features.WLR_TEXT_INPUT_V3_FEATURE_CURSOR_RECTANGLE {
        found, x, y := surface_origin(relay.focused_surface);
        if found {
            cursor = input.current.cursor_rectangle;
            cursor.x += x;
            cursor.y += y;
        }
    }

    closest_x, closest_y: float64;
    wlr_output_layout_closest_point(server.output_layout, null, xx cursor.x, xx cursor.y, *closest_x, *closest_y);
    output := wlr_output_layout_output_at(server.output_layout, closest_x, closest_y);
    if !output || !output.enabled  return;
    output_box: wlr_box;
    wlr_output_layout_get_box(server.output_layout, output, *output_box);

    rules: wlr_xdg_positioner_rules;
    rules.anchor_rect = cursor;
    rules.anchor      = .BOTTOM_LEFT;
    rules.gravity     = .BOTTOM_RIGHT;
    rules.size.width  = popup.wlr.surface.current.width;
    rules.size.height = popup.wlr.surface.current.height;
    rules.constraint_adjustment = xx (xdg_positioner_constraint_adjustment.FLIP_Y | .SLIDE_X);

    box: wlr_box;
    wlr_xdg_positioner_rules_get_geometry(*rules, *box);
    wlr_xdg_positioner_rules_unconstrain_box(*rules, *output_box, *box);
    wlr_scene_node_set_position(*popup.tree.node, box.x, box.y);

    relative := cursor;
    relative.x -= box.x;
    relative.y -= box.y;
    wlr_input_popup_surface_v2_send_text_input_rectangle(popup.wlr, *relative);
}

// Where the top left corner of a window's, popup's or layer surface's buffer is in the layout.
surface_origin :: (surface: *wlr_surface) -> found: bool, x: s32, y: s32 {
    x, y: s32;
    xdg := wlr_xdg_surface_try_from_wlr_surface(surface);
    if xdg && xdg.data {
        tree := cast(*wlr_scene_tree) xdg.data;
        wlr_scene_node_coords(*tree.node, *x, *y);
        return true, x - xdg.geometry.x, y - xdg.geometry.y;
    }
    layer := wlr_layer_surface_v1_try_from_wlr_surface(surface);
    if layer && layer.data {
        wlr_scene_node_coords(*(cast(*Layer_Surface) layer.data).scene.tree.node, *x, *y);
        return true, x, y;
    }
    return false, 0, 0;
}
