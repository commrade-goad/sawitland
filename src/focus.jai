focused_view :: () -> *View {
    output := server.selected_output;
    for server.focus_stack  if view_visible(it, output)  return it;
    return null;
}

// Hovering passes raise = false, or a big floating window would cover its own dialog.
focus_view :: (view: *View, raise := true) {
    if !view || !view.mapped  return;

    server.selected_output = view.output;
    view.urgent = false;
    array_ordered_remove_by_value(*server.focus_stack, view);
    array_insert_at(*server.focus_stack, view, 0);
    if raise  raise_view(view);

    // The border follows the focus stack, even while a launcher holds the keyboard.
    for server.views  set_border_color(it, it == view);
    check_idle_inhibitors();  // For the rules that go by focus or by what is on top.
    print_status();

    if server.locked  return;

    layer := server.focused_layer;
    if layer && layer.wlr.current.keyboard_interactive == .EXCLUSIVE  return;
    server.focused_layer = null;

    surface  := view_surface(view);
    previous := server.seat.keyboard_state.focused_surface;
    if previous == surface  return;
    if previous  deactivate(previous);

    view_activate(view, true);
    send_keyboard_enter(surface);
}

focus_layer :: (layer: *Layer_Surface) {
    if server.locked  return;

    previous := server.seat.keyboard_state.focused_surface;
    if previous  deactivate(previous);

    server.focused_layer = layer;
    send_keyboard_enter(layer.wlr.surface);
}

// Dialogs stay above the window they belong to, the last used one on top.
raise_view :: (view: *View) {
    wlr_scene_node_raise_to_top(*view.tree.node);
    for < server.focus_stack  if it != view && view_parent(it) == view  raise_view(it);
}

top_interactive_layer :: (output: *Output) -> *Layer_Surface {
    if !output  return null;
    for layer: zwlr_layer_shell_v1_layer.[.OVERLAY, .TOP] {
        for < output.layer_surfaces {
            if it.wlr.current.layer == layer && it.wlr.surface.mapped &&
               it.wlr.current.keyboard_interactive == .EXCLUSIVE {
                return it;
            }
        }
    }
    return null;
}

// Focuses the most recently used view that is still visible.
focus_top :: () {
    if server.locked  return;

    if !server.focused_layer {
        layer := top_interactive_layer(server.selected_output);
        if layer {
            focus_layer(layer);
            print_status();
            return;
        }
    }

    view := focused_view();
    if view {
        focus_view(view);
    } else if !server.focused_layer && !server.locked {
        unfocus();
    }
    print_status();
}

is_x11_menu :: (surface: *wlr_surface) -> bool {
    if !surface  return false;
    x11 := wlr_xwayland_surface_try_from_wlr_surface(surface);
    return x11 != null && x11.override_redirect;
}

// Takes the keyboard away from whatever has it.
unfocus :: () {
    previous := server.seat.keyboard_state.focused_surface;
    if previous  deactivate(previous);
    wlr_seat_keyboard_notify_clear_focus(server.seat);
}

set_border_color :: (view: *View, focused: bool) {
    color := config.border_normal;
    if focused           color = config.border_focused;
    else if view.urgent  color = config.border_urgent;

    view.border_color = color;
    for view.borders  wlr_scene_rect_set_color(it, *color);
}

send_keyboard_enter :: (surface: *wlr_surface, include_keys := true) {
    wlr := wlr_seat_get_keyboard(server.seat);
    keyboard := keyboard_from_wlr(wlr);
    if wlr && include_keys && keyboard {
        wlr_seat_keyboard_notify_enter(server.seat, surface, keyboard.seat_keys.data,
                                       xx keyboard.seat_keys.count, *wlr.modifiers);
    } else if wlr && include_keys {
        wlr_seat_keyboard_notify_enter(server.seat, surface, wlr.keycodes.data,
                                       wlr.num_keycodes, *wlr.modifiers);
    } else {
        wlr_seat_keyboard_notify_enter(server.seat, surface, null, 0, ifx wlr then *wlr.modifiers else null);
    }
}

deactivate :: (surface: *wlr_surface) {
    x11 := wlr_xwayland_surface_try_from_wlr_surface(surface);
    if x11 {
        if x11.override_redirect {
            // X never counts a menu as focused, so it is the window under it that has to
            // lose focus. Only the one that has it is affected.
            for server.views  if it.x11  wlr_xwayland_surface_activate(it.x11, false);
        } else {
            wlr_xwayland_surface_activate(x11, false);
        }
        return;
    }
    toplevel := wlr_xdg_toplevel_try_from_wlr_surface(surface);
    if !toplevel  return;
    close_popups(toplevel.base);
    if toplevel.base.initialized  wlr_xdg_toplevel_set_activated(toplevel, false);
}

// An open menu holds a keyboard grab, so this has to happen before the next keyboard enter.
close_popups :: (surface: *wlr_xdg_surface) {
    probe: wlr_xdg_popup = ---;
    link_offset := cast(*u8) *probe.link - cast(*u8) *probe;
    while surface.popups.next != *surface.popups {
        wlr_xdg_popup_destroy(cast(*wlr_xdg_popup) (cast(*u8) surface.popups.next - link_offset));
    }
}
