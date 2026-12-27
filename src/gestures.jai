// pointer-gestures: swipes and pinches go to the application, unless config.jlisp binds
// that number of fingers, in which case sawitland keeps the whole gesture.

Gesture :: enum { LEFT; RIGHT; UP; DOWN; IN; OUT; }  // IN and OUT are pinches.

Gesture_Binding :: struct {
    mods:     u32;
    fingers:  u32;
    gesture:  Gesture;
    action:   (argument: Argument);
    argument: Argument;
}

SWIPE_DISTANCE :: 50.0;  // Shorter swipes do nothing.

gestures_init :: () {
    manager = wlr_pointer_gestures_v1_create(server.display);
    cursor := server.cursor;
    listen(*swipe_begin,  *cursor.events.swipe_begin,  *server, on_swipe_begin);
    listen(*swipe_update, *cursor.events.swipe_update, *server, on_swipe_update);
    listen(*swipe_end,    *cursor.events.swipe_end,    *server, on_swipe_end);
    listen(*pinch_begin,  *cursor.events.pinch_begin,  *server, on_pinch_begin);
    listen(*pinch_update, *cursor.events.pinch_update, *server, on_pinch_update);
    listen(*pinch_end,    *cursor.events.pinch_end,    *server, on_pinch_end);
    listen(*hold_begin,   *cursor.events.hold_begin,   *server, on_hold_begin);
    listen(*hold_end,     *cursor.events.hold_end,     *server, on_hold_end);
}

gestures_finish :: () {
    unlisten(*swipe_begin, *swipe_update, *swipe_end, *pinch_begin, *pinch_update, *pinch_end,
             *hold_begin, *hold_end);
}

#scope_file

manager: *wlr_pointer_gestures_v1;
swipe_begin, swipe_update, swipe_end, pinch_begin, pinch_update, pinch_end, hold_begin, hold_end: Listener;

// The gesture sawitland has taken, if any.
taken_swipe, taken_pinch: bool;
taken_fingers, taken_mods: u32;
moved_x, moved_y, pinch_scale: float64;

// Whether to keep a gesture that is starting.
take :: (fingers: u32, pinch: bool) -> bool {
    if server.locked  return false;
    keyboard := wlr_seat_get_keyboard(server.seat);
    mods: u32;
    if keyboard  mods = clean_mods(keyboard);
    for config.gestures {
        if it.fingers == fingers && (it.gesture == .IN || it.gesture == .OUT) == pinch && mods_match(it.mods, mods) {
            taken_fingers = fingers;
            taken_mods    = mods;
            return true;
        }
    }
    return false;
}

run :: (gesture: Gesture) {
    if server.locked  return;
    for config.gestures {
        if it.fingers == taken_fingers && it.gesture == gesture && mods_match(it.mods, taken_mods) {
            it.action(it.argument);
            return;
        }
    }
}

on_swipe_begin :: (_: *Server, data: *void) {
    event := cast(*wlr_pointer_swipe_begin_event) data;
    idle_activity();
    taken_swipe = take(event.fingers, false);
    moved_x, moved_y = 0, 0;
    if !taken_swipe  wlr_pointer_gestures_v1_send_swipe_begin(manager, server.seat, event.time_msec, event.fingers);
}

on_swipe_update :: (_: *Server, data: *void) {
    event := cast(*wlr_pointer_swipe_update_event) data;
    idle_activity();
    if taken_swipe {
        moved_x += event.dx;
        moved_y += event.dy;
    } else {
        wlr_pointer_gestures_v1_send_swipe_update(manager, server.seat, event.time_msec, event.dx, event.dy);
    }
}

on_swipe_end :: (_: *Server, data: *void) {
    event := cast(*wlr_pointer_swipe_end_event) data;
    if !taken_swipe {
        wlr_pointer_gestures_v1_send_swipe_end(manager, server.seat, event.time_msec, event.cancelled);
        return;
    }
    taken_swipe = false;
    if event.cancelled || max(abs(moved_x), abs(moved_y)) < SWIPE_DISTANCE  return;
    if abs(moved_x) > abs(moved_y)  run(ifx moved_x < 0 then Gesture.LEFT else .RIGHT);
    else                            run(ifx moved_y < 0 then Gesture.UP   else .DOWN);
}

on_pinch_begin :: (_: *Server, data: *void) {
    event := cast(*wlr_pointer_pinch_begin_event) data;
    idle_activity();
    taken_pinch = take(event.fingers, true);
    pinch_scale = 1;
    if !taken_pinch  wlr_pointer_gestures_v1_send_pinch_begin(manager, server.seat, event.time_msec, event.fingers);
}

on_pinch_update :: (_: *Server, data: *void) {
    event := cast(*wlr_pointer_pinch_update_event) data;
    idle_activity();
    if taken_pinch {
        pinch_scale = event.scale;  // Relative to the start of the gesture.
    } else {
        wlr_pointer_gestures_v1_send_pinch_update(manager, server.seat, event.time_msec,
                                                  event.dx, event.dy, event.scale, event.rotation);
    }
}

on_pinch_end :: (_: *Server, data: *void) {
    event := cast(*wlr_pointer_pinch_end_event) data;
    if !taken_pinch {
        wlr_pointer_gestures_v1_send_pinch_end(manager, server.seat, event.time_msec, event.cancelled);
        return;
    }
    taken_pinch = false;
    if event.cancelled  return;
    if      pinch_scale < 0.8   run(.IN);
    else if pinch_scale > 1.25  run(.OUT);
}

on_hold_begin :: (_: *Server, data: *void) {
    event := cast(*wlr_pointer_hold_begin_event) data;
    wlr_pointer_gestures_v1_send_hold_begin(manager, server.seat, event.time_msec, event.fingers);
}

on_hold_end :: (_: *Server, data: *void) {
    event := cast(*wlr_pointer_hold_end_event) data;
    wlr_pointer_gestures_v1_send_hold_end(manager, server.seat, event.time_msec, event.cancelled);
}
