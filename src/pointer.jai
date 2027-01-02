Grab :: struct {
    mode: enum { NONE; MOVE; RESIZE; };
    view: *View;
    edges: u32;
    start_x, start_y: float64;
    start_rect: Rect;
}

// Layout position of the surface a button was pressed on.
Press :: struct {
    x, y: float64;
}

// Bindings for mouse buttons and the scroll wheel, listed in config.jai.
Button_Binding :: struct {
    mods:     u32;
    button:   u32;
    action:   (argument: Argument);
    argument: Argument;
}

Scroll :: enum { UP; DOWN; LEFT; RIGHT; }

Axis_Binding :: struct {
    mods:      u32;
    direction: Scroll;
    action:    (argument: Argument);
    argument:  Argument;
}

pointer_init :: () {
    server.cursor = wlr_cursor_create();
    wlr_cursor_attach_output_layout(server.cursor, server.output_layout);
    load_cursor_theme();

    cursor := server.cursor;
    listen(*server.cursor_motion,          *cursor.events.motion,          *server, on_motion);
    listen(*server.cursor_motion_absolute, *cursor.events.motion_absolute, *server, on_motion_absolute);
    listen(*server.cursor_button,          *cursor.events.button,          *server, on_button);
    listen(*server.cursor_axis,            *cursor.events.axis,            *server, on_axis);
    listen(*server.cursor_frame,           *cursor.events.frame,           *server, on_frame);

    relative_pointers = wlr_relative_pointer_manager_v1_create(server.display);
    constraints       = wlr_pointer_constraints_v1_create(server.display);
    listen(*new_constraint, *constraints.events.new_constraint, *server, on_new_constraint);

    drag_icons = wlr_scene_tree_create(*server.scene.tree);
}

inherited_theme: string;

// Also used when cursor-size changes.
load_cursor_theme :: () {
    old := server.xcursor;
    // wlroots does not read XCURSOR_THEME itself. Kept from before we first set it.
    if !old && Posix.getenv("XCURSOR_THEME")  inherited_theme = copy_string(to_string(Posix.getenv("XCURSOR_THEME")));
    theme := config.cursor_theme;
    if !theme  theme = inherited_theme;
    name: *u8;
    if theme {
        name = temp_c_string(theme);
        Posix.setenv("XCURSOR_THEME", name, 1);
    } else {
        Posix.unsetenv("XCURSOR_THEME");
    }
    server.xcursor = wlr_xcursor_manager_create(name, config.cursor_size);
    Posix.setenv("XCURSOR_SIZE", to_c_string(tprint("%", config.cursor_size),, temp), 1);  // So clients match.
    if old {
        wlr_cursor_set_xcursor(server.cursor, server.xcursor, "default");
        wlr_xcursor_manager_destroy(old);
        xwayland_set_cursor();
    }
}

pointer_finish :: () {
    unlisten(*new_constraint, *request_start_drag, *start_drag);
}

// Virtual pointers are not in the list, and count as mice.
pointer_settings_for :: (device: *wlr_input_device) -> Pointer_Settings {
    input := input_for(device);
    return ifx input then input.settings.pointer else input_settings("mouse").pointer;
}

configure_pointer :: (input: *Input_Device) {
    device := input.device;
    if !wlr_input_device_is_libinput(device)  return;  // Nested and headless backends.
    handle := wlr_libinput_get_device_handle(device);

    settings := input.settings.pointer;
    touchpad := input_type(device) == "touchpad";

    apply :: (setting: string, status: libinput_config_status, caller := #scope_caller) #expand {
        if status != .SUCCESS {
            log_error("Could not set libinput % on %: %.", setting, to_string(caller.device.name),
                      to_string(libinput_config_status_to_str(status)));
        }
    }

    if touchpad {
        apply("tap-to-click", libinput_device_config_tap_set_enabled(handle, xx ifx settings.tap_to_click then 1 else 0));
        apply("tap-and-drag", libinput_device_config_tap_set_drag_enabled(handle, xx ifx settings.tap_and_drag then 1 else 0));
        apply("drag-lock", libinput_device_config_tap_set_drag_lock_enabled(handle, xx ifx settings.drag_lock then 1 else 0));
        apply("tap-button-map", libinput_device_config_tap_set_button_map(handle, settings.tap_button_map));
    }
    if libinput_device_config_scroll_has_natural_scroll(handle) {
        apply("natural-scroll", libinput_device_config_scroll_set_natural_scroll_enabled(handle, xx ifx settings.natural_scroll then 1 else 0));
    }
    if libinput_device_config_dwt_is_available(handle) {
        apply("disable-while-typing", libinput_device_config_dwt_set_enabled(handle, xx ifx settings.disable_while_typing then 1 else 0));
    }
    if libinput_device_config_left_handed_is_available(handle) {
        apply("left-handed", libinput_device_config_left_handed_set(handle, xx ifx settings.left_handed then 1 else 0));
    }
    if libinput_device_config_middle_emulation_is_available(handle) {
        apply("middle-emulation", libinput_device_config_middle_emulation_set_enabled(handle, xx ifx settings.middle_emulation then 1 else 0));
    }
    if libinput_device_config_scroll_get_methods(handle) != xx libinput_config_scroll_method.NO_SCROLL {
        apply("scroll-method", libinput_device_config_scroll_set_method(handle, settings.scroll_method));
    }
    if libinput_device_config_click_get_methods(handle) != xx libinput_config_click_method.NONE {
        method := settings.click_method;
        if method == CLICK_DEFAULT  method = libinput_device_config_click_get_default_method(handle);
        apply("click-method", libinput_device_config_click_set_method(handle, method));
    }
    if libinput_device_config_send_events_get_modes(handle) {
        apply("send-events", libinput_device_config_send_events_set_mode(handle, xx settings.send_events));
    }
    if libinput_device_config_accel_is_available(handle) {
        apply("accel-profile", libinput_device_config_accel_set_profile(handle, settings.accel_profile));
        apply("accel-speed", libinput_device_config_accel_set_speed(handle, settings.accel_speed));
    }
}

// The seat does not exist yet when pointer_init runs.
pointer_listen_seat :: () {
    listen(*server.request_cursor, *server.seat.events.request_set_cursor, *server, on_request_cursor);
    listen(*request_start_drag, *server.seat.events.request_start_drag, *server, on_request_start_drag);
    listen(*start_drag,         *server.seat.events.start_drag,         *server, on_start_drag);
}

on_motion :: (_: *Server, data: *void) {
    event := cast(*wlr_pointer_motion_event) data;
    motion(event.time_msec, *event.pointer.base, event.delta_x, event.delta_y, event.unaccel_dx, event.unaccel_dy);
}

// Nested compositors and tablets report positions. Turned into a delta so constraints apply too.
on_motion_absolute :: (_: *Server, data: *void) {
    event := cast(*wlr_pointer_motion_absolute_event) data;
    x, y: float64;
    wlr_cursor_absolute_to_layout_coords(server.cursor, *event.pointer.base, event.x, event.y, *x, *y);
    dx := x - server.cursor.x;
    dy := y - server.cursor.y;
    motion(event.time_msec, *event.pointer.base, dx, dy, dx, dy);
}

motion :: (time: u32, device: *wlr_input_device, dx: float64, dy: float64, unaccel_dx: float64, unaccel_dy: float64) {
    idle_activity();
    // Sent even when the pointer is locked: it is what games read.
    wlr_relative_pointer_manager_v1_send_relative_motion(relative_pointers, server.seat, cast(u64) time * 1000,
                                                         dx, dy, unaccel_dx, unaccel_dy);
    constrain_focused();

    move_x, move_y := dx, dy;
    state := *server.seat.pointer_state;
    if active_constraint && server.grab.mode == .NONE && active_constraint.surface == state.focused_surface {
        if active_constraint.type == xx wlr_pointer_constraint_v1_type.WLR_POINTER_CONSTRAINT_V1_LOCKED  return;

        x, y: float64;
        if wlr_region_confine(*active_constraint.region, state.sx, state.sy, state.sx + dx, state.sy + dy, *x, *y) {
            move_x = x - state.sx;
            move_y = y - state.sy;
        }
    }

    wlr_cursor_move(server.cursor, device, move_x, move_y);
    process_motion(time);
}

// Time 0 means the scene moved under a still pointer, which must not change focus.
process_motion :: (time: u32) {
    cursor := server.cursor;
    grab   := *server.grab;

    wlr_scene_node_set_position(*drag_icons.node, xx cursor.x, xx cursor.y);

    if grab.mode != .NONE {
        dx := cast(s32) (cursor.x - grab.start_x);
        dy := cast(s32) (cursor.y - grab.start_y);
        rect := grab.start_rect;
        if grab.mode == .MOVE {
            rect.x += dx;
            rect.y += dy;
            output := server.selected_output;
            if output {
                area := output.usable;
                if abs(rect.x - area.x) < config.snap  rect.x = area.x;
                else if abs(rect.x + rect.width - (area.x + area.width)) < config.snap  rect.x = area.x + area.width - rect.width;
                if abs(rect.y - area.y) < config.snap  rect.y = area.y;
                else if abs(rect.y + rect.height - (area.y + area.height)) < config.snap  rect.y = area.y + area.height - rect.height;
            }
        } else {
            MINIMUM :: 40;
            if grab.edges & xx wlr_edges.RIGHT   rect.width  = max(rect.width  + dx, MINIMUM);
            if grab.edges & xx wlr_edges.BOTTOM  rect.height = max(rect.height + dy, MINIMUM);
            if grab.edges & xx wlr_edges.LEFT {
                rect.width = max(rect.width - dx, MINIMUM);
                rect.x = grab.start_rect.x + grab.start_rect.width - rect.width;
            }
            if grab.edges & xx wlr_edges.TOP {
                rect.height = max(rect.height - dy, MINIMUM);
                rect.y = grab.start_rect.y + grab.start_rect.height - rect.height;
            }
        }
        grab.view.floating_rect = rect;
        view_set_rect(grab.view, rect);
        return;
    }

    if time {
        output := output_at(cursor.x, cursor.y);
        if output && output != server.selected_output {
            server.selected_output = output;
            print_status();
        }
    }

    sx, sy: float64;
    surface: *wlr_surface;
    owner: *Owner;

    // While a button is held, events stay with the surface it was pressed on.
    held := server.seat.pointer_state.focused_surface;
    // Not during drag and drop, where the surface under the pointer is the target.
    if held && server.seat.pointer_state.button_count && !server.seat.drag && !server.locked {
        surface = held;
        sx = cursor.x - server.press.x;
        sy = cursor.y - server.press.y;
    } else {
        surface, owner = hit_test(cursor.x, cursor.y, *sx, *sy);
    }

    if config.sloppy_focus && time && owner && owner.kind == .VIEW {
        view := cast(*View) owner;
        // Not to take the keyboard from an X11 menu while over the window it belongs to.
        if view != focused_view() || !is_x11_menu(server.seat.keyboard_state.focused_surface)  focus_view(view, raise = false);
    }

    if surface {
        wlr_seat_pointer_notify_enter(server.seat, surface, sx, sy);
        if time  wlr_seat_pointer_notify_motion(server.seat, time, sx, sy);
    } else {
        if !server.seat.drag  wlr_cursor_set_xcursor(cursor, server.xcursor, "default");
        wlr_seat_pointer_clear_focus(server.seat);
    }
    constrain_focused();
}

pointer_refocus :: () {
    if server.seat  process_motion(0);
}

hit_test :: (x: float64, y: float64, sx: *float64, sy: *float64) -> *wlr_surface, *Owner {
    node := wlr_scene_node_at(input_root(), x, y, sx, sy);
    if !node  return null, null;

    surface: *wlr_surface;
    if node.type == .BUFFER {
        scene_surface := wlr_scene_surface_try_from_buffer(wlr_scene_buffer_from_node(node));
        if scene_surface  surface = scene_surface.surface;
    }

    tree := node.parent;
    while tree && !tree.node.data  tree = tree.node.parent;
    owner := ifx tree then cast(*Owner) tree.node.data else null;
    if owner && owner.kind == .VIEW && window_leaving(cast(*View) owner)  return null, null;
    return surface, owner;
}

on_button :: (_: *Server, data: *void) {
    idle_activity();
    event := cast(*wlr_pointer_button_event) data;
    handle_button(event.time_msec, event.button, event.state);
}

// Also used by touchscreens and tablets standing in for the pointer.
handle_button :: (time: u32, button: u32, state: type_of(wlr_pointer_button_event.state)) {
    first_press := state == .PRESSED && !server.seat.pointer_state.button_count;

    if state == .RELEASED {
        if server.grab.mode != .NONE {
            end_grab();
            return;
        }
    } else {
        if server.grab.mode != .NONE  return;
        if server.locked {
            wlr_seat_pointer_notify_button(server.seat, time, button, xx state);
            return;
        }

        sx, sy: float64;
        _, owner := hit_test(server.cursor.x, server.cursor.y, *sx, *sy);
        if first_press  server.press = .{server.cursor.x - sx, server.cursor.y - sy};

        if owner && owner.kind == .LAYER_SURFACE {
            layer := cast(*Layer_Surface) owner;
            if layer.wlr.current.keyboard_interactive != .NONE  focus_layer(layer);
        } else if owner && owner.kind == .VIEW {
            focus_view(cast(*View) owner);
        } else if owner && owner.kind == .UNMANAGED {
            x11 := (cast(*View) owner).x11;
            if wlr_xwayland_surface_override_redirect_wants_focus(x11)  send_keyboard_enter(x11.surface);
        }

        keyboard := wlr_seat_get_keyboard(server.seat);
        mods: u32;
        if keyboard  mods = clean_mods(keyboard);
        for config.buttons {
            if it.button == button && mods_match(it.mods, mods) {
                it.action(it.argument);
                return;
            }
        }
    }

    wlr_seat_pointer_notify_button(server.seat, time, button, xx state);
    // The pointer may have been released over another surface.
    if state == .RELEASED  pointer_refocus();
}

move_window :: (argument: Argument) {
    view := view_to_drag();
    if view  begin_grab(view, .MOVE, 0);
}

resize_window :: (argument: Argument) {
    view := view_to_drag();
    if !view  return;
    // Start from the corner that will follow the pointer.
    wlr_cursor_warp_closest(server.cursor, null, xx (view.rect.x + view.rect.width), xx (view.rect.y + view.rect.height));
    begin_grab(view, .RESIZE, xx (wlr_edges.RIGHT | .BOTTOM));
}

// The view under the pointer, floated, since dragging a tiled one makes no sense.
view_to_drag :: () -> *View {
    sx, sy: float64;
    _, owner := hit_test(server.cursor.x, server.cursor.y, *sx, *sy);
    if !owner || owner.kind != .VIEW  return null;

    view := cast(*View) owner;
    if view.fullscreen || !view.output  return null;
    if !is_floating(view) {
        view.floating      = true;
        view.floating_rect = view.rect;
        arrange(view.output);
    }
    return view;
}

begin_grab :: (view: *View, mode: type_of(Grab.mode), edges: u32) {
    if server.locked  return;
    constrain(null);
    server.grab = .{mode, view, edges, server.cursor.x, server.cursor.y, view.rect};
    wlr_seat_pointer_clear_focus(server.seat);
    wlr_cursor_set_xcursor(server.cursor, server.xcursor, ifx mode == .MOVE then "grabbing".data else "se-resize".data);
}

end_grab :: () {
    view := server.grab.view;
    server.grab = .{};

    // A view dropped on another output moves there.
    output := output_at(server.cursor.x, server.cursor.y);
    if view && view.mapped && output && output != view.output {
        previous := view.output;
        view.output = output;
        view.tags   = output.tags;
        arrange(previous);
        arrange(output);
        focus_view(view);
    }
    wlr_cursor_set_xcursor(server.cursor, server.xcursor, "default");
    pointer_refocus();
}

on_axis :: (_: *Server, data: *void) {
    event := cast(*wlr_pointer_axis_event) data;

    idle_activity();

    // A delta of 0 ends a touchpad scroll and has no direction.
    if event.delta != 0 && !server.locked && !server.seat.pointer_state.button_count && server.grab.mode == .NONE {
        direction: Scroll;
        if event.orientation == .VERTICAL_SCROLL  direction = ifx event.delta > 0 then Scroll.DOWN  else Scroll.UP;
        else                                      direction = ifx event.delta > 0 then Scroll.RIGHT else Scroll.LEFT;

        keyboard := wlr_seat_get_keyboard(server.seat);
        mods: u32;
        if keyboard  mods = clean_mods(keyboard);
        for config.axes {
            if it.direction == direction && mods_match(it.mods, mods) {
                it.action(it.argument);
                return;
            }
        }
    }

    // As in sway: the clients are told of a longer or shorter scroll.
    factor   := pointer_settings_for(*event.pointer.base).scroll_factor;
    discrete := cast(float64) event.delta_discrete * factor;
    wlr_seat_pointer_notify_axis(server.seat, event.time_msec, event.orientation, event.delta * factor,
                                 cast(s32) (discrete + ifx discrete < 0 then -0.5 else 0.5), event.source, event.relative_direction);
}

on_frame :: (_: *Server, _: *void) {
    wlr_seat_pointer_notify_frame(server.seat);
}

on_request_cursor :: (_: *Server, data: *void) {
    event := cast(*wlr_seat_pointer_request_set_cursor_event) data;
    // Only the client under the pointer may set the cursor image.
    if server.grab.mode == .NONE && server.seat.pointer_state.focused_client == event.seat_client {
        wlr_cursor_set_surface(server.cursor, event.surface, event.hotspot_x, event.hotspot_y);
    }
}

drag_icons: *wlr_scene_tree;

#scope_file

Pointer_Constraint :: struct {
    wlr:     *wlr_pointer_constraint_v1;
    destroy: Listener;
}

Drag :: struct {
    destroy: Listener;
}

relative_pointers: *wlr_relative_pointer_manager_v1;
constraints:       *wlr_pointer_constraints_v1;
active_constraint: *wlr_pointer_constraint_v1;
new_constraint, request_start_drag, start_drag: Listener;

// Only the constraint of the surface with the pointer is active.
constrain_focused :: () {
    surface := server.seat.pointer_state.focused_surface;
    constrain(wlr_pointer_constraints_v1_constraint_for_surface(constraints, surface, server.seat));
}

constrain :: (constraint: *wlr_pointer_constraint_v1) {
    old := active_constraint;
    if old == constraint  return;
    // Set first: deactivating a one-shot constraint destroys it.
    active_constraint = constraint;
    if old         wlr_pointer_constraint_v1_send_deactivated(old);
    if constraint  wlr_pointer_constraint_v1_send_activated(constraint);
}

on_new_constraint :: (_: *Server, data: *void) {
    constraint := New(Pointer_Constraint);
    constraint.wlr = cast(*wlr_pointer_constraint_v1) data;
    listen(*constraint.destroy, *constraint.wlr.events.destroy, constraint, on_constraint_destroy);
    constrain_focused();
}

on_constraint_destroy :: (constraint: *Pointer_Constraint, _: *void) {
    wlr := constraint.wlr;
    if active_constraint == wlr {
        // A game that hid the cursor says where it should reappear.
        hint  := wlr.current.cursor_hint;
        state := *server.seat.pointer_state;
        if hint.enabled && state.focused_surface == wlr.surface {
            wlr_cursor_warp(server.cursor, null, server.cursor.x - state.sx + hint.x, server.cursor.y - state.sy + hint.y);
            wlr_seat_pointer_warp(server.seat, hint.x, hint.y);
        }
        active_constraint = null;
    }
    unlisten(*constraint.destroy);
    free(constraint);
}

on_request_start_drag :: (_: *Server, data: *void) {
    event := cast(*wlr_seat_request_start_drag_event) data;
    if wlr_seat_validate_pointer_grab_serial(server.seat, event.origin, event.serial) {
        wlr_seat_start_pointer_drag(server.seat, event.drag, event.serial);
        return;
    }
    point: *wlr_touch_point;
    if wlr_seat_validate_touch_grab_serial(server.seat, event.origin, event.serial, *point) {
        wlr_seat_start_touch_drag(server.seat, event.drag, event.serial, point);
    } else if event.drag.source {
        wlr_data_source_destroy(event.drag.source);
    }
}

on_start_drag :: (_: *Server, data: *void) {
    wlr := cast(*wlr_drag) data;
    drag := New(Drag);
    listen(*drag.destroy, *wlr.events.destroy, drag, on_drag_destroy);

    if wlr.icon {
        wlr_scene_drag_icon_create(drag_icons, wlr.icon);  // Goes away with the icon.
        wlr_scene_node_set_position(*drag_icons.node, xx server.cursor.x, xx server.cursor.y);
    }
}

// No keyboard enter is sent during a drag, so give focus to where it ended.
on_drag_destroy :: (drag: *Drag, _: *void) {
    unlisten(*drag.destroy);
    free(drag);

    sx, sy: float64;
    _, owner := hit_test(server.cursor.x, server.cursor.y, *sx, *sy);
    if config.sloppy_focus && owner && owner.kind == .VIEW  focus_view(cast(*View) owner, raise = false);
    else                                             focus_top();
    pointer_refocus();
}
