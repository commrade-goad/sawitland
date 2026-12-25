// Touchscreens, after sway. An application that takes touch gets real touch events. For the
// others, and for bare desktop, the first finger drives the pointer and holds its button.

touch_init :: () {
    cursor := server.cursor;
    listen(*down,   *cursor.events.touch_down,   *server, on_touch_down);
    listen(*up,     *cursor.events.touch_up,     *server, on_touch_up);
    listen(*motion, *cursor.events.touch_motion, *server, on_touch_motion);
    listen(*cancel, *cursor.events.touch_cancel, *server, on_touch_cancel);
    listen(*frame,  *cursor.events.touch_frame,  *server, on_touch_frame);
}

touch_finish :: () {
    unlisten(*down, *up, *motion, *cancel, *frame);
}

// A touchscreen belongs to one monitor: the one it names, or else the one in `touch-output`.
map_touch_device :: (device: *wlr_input_device) {
    name := config.touch_output;
    if !name {
        touch := wlr_touch_from_input_device(device);
        if touch.output_name  name = to_string(touch.output_name);
    }
    found: *wlr_output;
    if name  for server.outputs  if to_string(it.wlr.name) == name  found = it.wlr;
    wlr_cursor_map_input_to_output(server.cursor, device, found);
}

#scope_file

// Where each finger's surface was when it went down, so it can be followed off the edge.
Touch_Point :: struct {
    id: s32;
    x, y: float64;
}

points: [..] Touch_Point;
down, up, motion, cancel, frame: Listener;

emulating:   bool;  // A finger is being the pointer.
emulated_id: s32;

// Moves the pointer under the finger.
emulate_motion :: (device: *wlr_input_device, x: float64, y: float64, time: u32) {
    wlr_cursor_warp_closest(server.cursor, device, x, y);
    process_motion(time);
}

emulate_button :: (time: u32, pressed: bool) {
    handle_button(time, BTN_LEFT, ifx pressed then wl_pointer_button_state.PRESSED else .RELEASED);
    wlr_seat_pointer_notify_frame(server.seat);
}

// The finger of a drag and drop takes its icon along.
move_drag_icon :: (x: float64, y: float64) {
    wlr_scene_node_set_position(*drag_icons.node, xx x, xx y);
}

on_touch_down :: (_: *Server, data: *void) {
    event := cast(*wlr_touch_down_event) data;
    idle_activity();
    x, y: float64;
    wlr_cursor_absolute_to_layout_coords(server.cursor, *event.touch.base, event.x, event.y, *x, *y);

    sx, sy: float64;
    surface, owner := hit_test(x, y, *sx, *sy);
    if !surface || !wlr_surface_accepts_touch(surface, server.seat) {
        // Other fingers are ignored meanwhile.
        if !emulating {
            emulating   = true;
            emulated_id = event.touch_id;
            emulate_motion(*event.touch.base, x, y, event.time_msec);
            emulate_button(event.time_msec, true);
        }
        return;
    }

    output := output_at(x, y);
    if output  server.selected_output = output;
    if !server.locked && owner {
        if owner.kind == .LAYER_SURFACE {
            layer := cast(*Layer_Surface) owner;
            if layer.wlr.current.keyboard_interactive != .NONE  focus_layer(layer);
        } else {
            focus_view(cast(*View) owner);
        }
    }

    array_add(*points, .{event.touch_id, x - sx, y - sy});
    wlr_seat_touch_notify_down(server.seat, surface, event.time_msec, event.touch_id, sx, sy);
}

on_touch_motion :: (_: *Server, data: *void) {
    event := cast(*wlr_touch_motion_event) data;
    idle_activity();
    x, y: float64;
    wlr_cursor_absolute_to_layout_coords(server.cursor, *event.touch.base, event.x, event.y, *x, *y);
    if emulating && event.touch_id == emulated_id {
        emulate_motion(*event.touch.base, x, y, event.time_msec);
        wlr_seat_pointer_notify_frame(server.seat);
        return;
    }
    for points {
        if it.id != event.touch_id  continue;
        if server.seat.drag {
            // A drop goes to whatever is under the finger, not where it started.
            move_drag_icon(x, y);
            sx, sy: float64;
            surface := hit_test(x, y, *sx, *sy);
            if surface {
                wlr_seat_touch_point_focus(server.seat, surface, event.time_msec, event.touch_id, sx, sy);
                wlr_seat_touch_notify_motion(server.seat, event.time_msec, event.touch_id, sx, sy);
            } else {
                wlr_seat_touch_point_clear_focus(server.seat, event.time_msec, event.touch_id);
            }
            return;
        }
        wlr_seat_touch_notify_motion(server.seat, event.time_msec, event.touch_id, x - it.x, y - it.y);
        return;
    }
}

forget :: (id: s32) -> bool {
    for points {
        if it.id != id  continue;
        remove it;
        return true;
    }
    return false;
}

on_touch_up :: (_: *Server, data: *void) {
    event := cast(*wlr_touch_up_event) data;
    idle_activity();
    if emulating && event.touch_id == emulated_id {
        emulating = false;
        emulate_button(event.time_msec, false);
        return;
    }
    if forget(event.touch_id)  wlr_seat_touch_notify_up(server.seat, event.time_msec, event.touch_id);
}

on_touch_cancel :: (_: *Server, data: *void) {
    event := cast(*wlr_touch_cancel_event) data;
    if emulating && event.touch_id == emulated_id {
        emulating = false;
        emulate_button(event.time_msec, false);
        return;
    }
    if !forget(event.touch_id)  return;
    point := wlr_seat_touch_get_point(server.seat, event.touch_id);
    if point  wlr_seat_touch_notify_cancel(server.seat, point.client);
}

on_touch_frame :: (_: *Server, _: *void) {
    wlr_seat_touch_notify_frame(server.seat);
}
