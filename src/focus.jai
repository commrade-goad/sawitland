focused_view :: () -> *View {
    output := server.selected_output;
    for server.focus_stack  if view_visible(it, output)  return it;
    return null;
}

focus_view :: (view: *View) {
    if !view || !view.mapped  return;

    server.selected_output = view.output;
    view.urgent = false;
    array_ordered_remove_by_value(*server.focus_stack, view);
    array_insert_at(*server.focus_stack, view, 0);
    wlr_scene_node_raise_to_top(*view.tree.node);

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

// Focuses the most recently used view that is still visible.
focus_top :: () {
    view := focused_view();
    if view {
        focus_view(view);
    } else if !server.focused_layer && !server.locked {
        unfocus();
    }
    print_status();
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
    for view.borders  wlr_scene_rect_set_color(it, *color);
}

send_keyboard_enter :: (surface: *wlr_surface) {
    wlr := wlr_seat_get_keyboard(server.seat);
    keyboard := keyboard_from_wlr(wlr);
    if wlr && keyboard {
        wlr_seat_keyboard_notify_enter(server.seat, surface, keyboard.seat_keys.data,
                                       xx keyboard.seat_keys.count, *wlr.modifiers);
    } else if wlr {
        wlr_seat_keyboard_notify_enter(server.seat, surface, wlr.keycodes.data,
                                       wlr.num_keycodes, *wlr.modifiers);
    } else {
        wlr_seat_keyboard_notify_enter(server.seat, surface, null, 0, null);
    }
}

deactivate :: (surface: *wlr_surface) {
    x11 := wlr_xwayland_surface_try_from_wlr_surface(surface);
    if x11 {
        wlr_xwayland_surface_activate(x11, false);
        return;
    }
    toplevel := wlr_xdg_toplevel_try_from_wlr_surface(surface);
    if !toplevel  return;
    close_popups(toplevel.base);
    if toplevel.base.initialized  wlr_xdg_toplevel_set_activated(toplevel, false);
}

// An open menu holds a keyboard grab, so this has to happen before the next keyboard enter.
close_popups :: (surface: *wlr_xdg_surface) {
    // wlr_container_of is a C macro. Destroying a popup unlinks it from the list.
    probe: wlr_xdg_popup = ---;
    link_offset := cast(*u8) *probe.link - cast(*u8) *probe;
    while surface.popups.next != *surface.popups {
        wlr_xdg_popup_destroy(cast(*wlr_xdg_popup) (cast(*u8) surface.popups.next - link_offset));
    }
}
