// Drawing tablets (tablet-v2), after sway. Applications that speak the protocol get the pen
// with pressure and tilt, and the pad's buttons. Elsewhere, or with the mod key held, the
// pen is a pointer: the tip is the left button, the pen's buttons the right one.

tablets_init :: () {
    manager = wlr_tablet_v2_create(server.display);
    cursor := server.cursor;
    listen(*axis,      *cursor.events.tablet_tool_axis,      *server, on_tool_axis);
    listen(*proximity, *cursor.events.tablet_tool_proximity, *server, on_tool_proximity);
    listen(*tip,       *cursor.events.tablet_tool_tip,       *server, on_tool_tip);
    listen(*button,    *cursor.events.tablet_tool_button,    *server, on_tool_button);
    listen(*focus,     *server.seat.keyboard_state.events.focus_change, *server, on_pad_focus);
}

tablets_finish :: () {
    unlisten(*axis, *proximity, *tip, *button, *focus);
}

tablet_add :: (device: *wlr_input_device) {
    tablet := New(Tablet);
    tablet.device = device;
    tablet.v2     = wlr_tablet_create(manager, server.seat, device);
    array_add(*tablets, tablet);
    listen(*tablet.destroy, *device.events.destroy, tablet, on_tablet_destroy);
    for pads  if pad_group_matches(it.device, device)  attach_pad(it, tablet);
}

tablet_pad_add :: (device: *wlr_input_device) {
    pad := New(Pad);
    pad.device = device;
    pad.v2     = wlr_tablet_pad_create(manager, server.seat, device);
    pad.wlr    = wlr_tablet_pad_from_input_device(device);
    array_add(*pads, pad);
    listen(*pad.destroy, *device.events.destroy,        pad, on_pad_destroy);
    listen(*pad.attach,  *pad.wlr.events.attach_tablet, pad, on_pad_attach);
    listen(*pad.button,  *pad.wlr.events.button,        pad, on_pad_button);
    listen(*pad.ring,    *pad.wlr.events.ring,          pad, on_pad_ring);
    listen(*pad.strip,   *pad.wlr.events.strip,         pad, on_pad_strip);
    for tablets  if pad_group_matches(device, it.device) { attach_pad(pad, it); break; }
    pad_enter(pad, server.seat.keyboard_state.focused_surface);
}

#scope_file

Tablet :: struct {
    device:  *wlr_input_device;
    v2:      *wlr_tablet_v2_tablet;
    destroy: Listener;
}

Tool :: struct {
    v2:     *wlr_tablet_v2_tablet_tool;
    tablet: *Tablet;
    x, y:   float64;            // Last position, 0 to 1.
    tilt_x, tilt_y: float64;
    mouse: bool;                // A puck or lens, which always moves like a mouse.
    origin_x, origin_y: float64;  // Of the surface being drawn on, in the layout.
    pointing: bool;             // The tip is holding the left button.
    clicking: int;              // Pen buttons holding the right button.
    destroy, set_cursor: Listener;
}

Pad :: struct {
    device:  *wlr_input_device;
    wlr:     *wlr_tablet_pad;
    v2:      *wlr_tablet_v2_tablet_pad;
    tablet:  *Tablet;        // Null until known.
    surface: *wlr_surface;  // The one it has entered.
    destroy, attach, button, ring, strip, surface_destroy: Listener;
}

manager: *wlr_tablet_manager_v2;
tablets: [..] *Tablet;
pads:    [..] *Pad;
axis, proximity, tip, button, focus: Listener;

tool_for :: (wlr: *wlr_tablet_tool, base: *wlr_input_device) -> *Tool {
    tablet: *Tablet;
    for tablets  if it.device == base  tablet = it;
    if !tablet  return null;

    // One pen can be used on several tablets, so this is not fixed when it is first seen.
    if wlr.data {
        tool := cast(*Tool) wlr.data;
        tool.tablet = tablet;
        return tool;
    }
    tool := New(Tool);
    tool.tablet = tablet;
    tool.mouse  = wlr.type == .WLR_TABLET_TOOL_TYPE_MOUSE || wlr.type == .WLR_TABLET_TOOL_TYPE_LENS;
    tool.v2     = wlr_tablet_tool_create(manager, server.seat, wlr);
    wlr.data    = tool;
    listen(*tool.destroy,    *wlr.events.destroy,        wlr,  on_tool_destroy);
    listen(*tool.set_cursor, *tool.v2.events.set_cursor, tool, on_tool_set_cursor);
    return tool;
}

on_tool_destroy :: (wlr: *wlr_tablet_tool, _: *void) {
    tool := cast(*Tool) wlr.data;
    unlisten(*tool.destroy, *tool.set_cursor);
    wlr.data = null;
    free(tool);
}

on_tablet_destroy :: (tablet: *Tablet, _: *void) {
    for pads  if it.tablet == tablet {
        pad_leave(it);
        it.tablet = null;
    }
    array_unordered_remove_by_value(*tablets, tablet);
    unlisten(*tablet.destroy);
    free(tablet);
}

on_tool_set_cursor :: (tool: *Tool, data: *void) {
    event := cast(*wlr_tablet_v2_event_cursor) data;
    surface := tool.v2.focused_surface;
    if surface && server.grab.mode == .NONE &&
       wl_resource_get_client(surface.resource) == event.seat_client.client {
        wlr_cursor_set_surface(server.cursor, event.surface, event.hotspot_x, event.hotspot_y);
    }
}

mod_held :: () -> bool {
    keyboard := wlr_seat_get_keyboard(server.seat);
    return keyboard != null && (clean_mods(keyboard) & config.mod) != 0;
}

click :: (time: u32, button_code: u32, pressed: bool) {
    handle_button(time, button_code, ifx pressed then wl_pointer_button_state.PRESSED else .RELEASED);
    wlr_seat_pointer_notify_frame(server.seat);
}

settings_of :: (device: *wlr_input_device) -> Surface_Settings {
    input := input_for(device);
    return ifx input then input.settings.surface else Surface_Settings.{};
}

// Stretches the part of the tablet in use over the whole range.
from_region :: (device: *wlr_input_device, x: float64, y: float64) -> float64, float64 {
    r := settings_of(device).map_from_region;
    if !r.set  return x, y;
    if r.mm {
        tablet := wlr_tablet_from_input_device(device);
        if tablet.width_mm == 0 || tablet.height_mm == 0  return x, y;
        r.x1 /= tablet.width_mm;   r.x2 /= tablet.width_mm;
        r.y1 /= tablet.height_mm;  r.y2 /= tablet.height_mm;
    }
    return (x - r.x1) / (r.x2 - r.x1), (y - r.y1) / (r.y2 - r.y1);
}

// Sends the pen's position to the surface under it, or moves the pointer there instead.
// dx and dy only matter to a tool that moves like a mouse.
move :: (tool: *Tool, time: u32, dx: float64 = 0, dy: float64 = 0) {
    if tool.mouse || settings_of(tool.tablet.device).tool_mode == .RELATIVE {
        wlr_cursor_move(server.cursor, tool.tablet.device, dx, dy);
    } else {
        wlr_cursor_warp_absolute(server.cursor, tool.tablet.device, tool.x, tool.y);
    }
    cursor := server.cursor;
    idle_activity();

    // While drawing, the stroke stays with its surface.
    if wlr_tablet_tool_v2_has_implicit_grab(tool.v2) {
        wlr_tablet_v2_tablet_tool_notify_motion(tool.v2, cursor.x - tool.origin_x, cursor.y - tool.origin_y);
        return;
    }

    sx, sy: float64;
    surface := hit_test(cursor.x, cursor.y, *sx, *sy);
    if !tool.pointing && !tool.clicking && server.grab.mode == .NONE &&
       surface && wlr_surface_accepts_tablet_v2(surface, tool.tablet.v2) {
        if tool.v2.focused_surface != surface {
            wlr_seat_pointer_clear_focus(server.seat);
            wlr_tablet_v2_tablet_tool_notify_proximity_in(tool.v2, tool.tablet.v2, surface);
        }
        tool.origin_x, tool.origin_y = cursor.x - sx, cursor.y - sy;
        wlr_tablet_v2_tablet_tool_notify_motion(tool.v2, sx, sy);
    } else {
        if tool.v2.focused_surface  wlr_tablet_v2_tablet_tool_notify_proximity_out(tool.v2);
        process_motion(time);
        wlr_seat_pointer_notify_frame(server.seat);
    }
}

on_tool_axis :: (_: *Server, data: *void) {
    event := cast(*wlr_tablet_tool_axis_event) data;
    tool := tool_for(event.tool, *event.tablet.base);
    if !tool  return;

    axes := event.updated_axes;
    AXIS :: wlr_tablet_tool_axes;
    x, y := from_region(tool.tablet.device, event.x, event.y);
    dx, dy: float64;
    if axes & xx AXIS.WLR_TABLET_TOOL_AXIS_X  tool.x, dx = x, event.dx;
    if axes & xx AXIS.WLR_TABLET_TOOL_AXIS_Y  tool.y, dy = y, event.dy;
    if axes & xx (AXIS.WLR_TABLET_TOOL_AXIS_X | .WLR_TABLET_TOOL_AXIS_Y)  move(tool, event.time_msec, dx, dy);

    if axes & xx AXIS.WLR_TABLET_TOOL_AXIS_PRESSURE  wlr_tablet_v2_tablet_tool_notify_pressure(tool.v2, event.pressure);
    if axes & xx AXIS.WLR_TABLET_TOOL_AXIS_DISTANCE  wlr_tablet_v2_tablet_tool_notify_distance(tool.v2, event.distance);
    if axes & xx AXIS.WLR_TABLET_TOOL_AXIS_TILT_X    tool.tilt_x = event.tilt_x;
    if axes & xx AXIS.WLR_TABLET_TOOL_AXIS_TILT_Y    tool.tilt_y = event.tilt_y;
    if axes & xx (AXIS.WLR_TABLET_TOOL_AXIS_TILT_X | .WLR_TABLET_TOOL_AXIS_TILT_Y) {
        wlr_tablet_v2_tablet_tool_notify_tilt(tool.v2, tool.tilt_x, tool.tilt_y);
    }
    if axes & xx AXIS.WLR_TABLET_TOOL_AXIS_ROTATION  wlr_tablet_v2_tablet_tool_notify_rotation(tool.v2, event.rotation);
    if axes & xx AXIS.WLR_TABLET_TOOL_AXIS_SLIDER    wlr_tablet_v2_tablet_tool_notify_slider(tool.v2, event.slider);
    if axes & xx AXIS.WLR_TABLET_TOOL_AXIS_WHEEL     wlr_tablet_v2_tablet_tool_notify_wheel(tool.v2, event.wheel_delta, 0);
}

on_tool_proximity :: (_: *Server, data: *void) {
    event := cast(*wlr_tablet_tool_proximity_event) data;
    tool := tool_for(event.tool, *event.tablet.base);
    if !tool  return;

    if event.state == .WLR_TABLET_TOOL_PROXIMITY_OUT {
        // Lifted away without releasing: nothing may stay pressed.
        if tool.pointing  click(event.time_msec, BTN_LEFT, false);
        if tool.clicking  click(event.time_msec, BTN_RIGHT, false);
        tool.pointing, tool.clicking = false, 0;
        wlr_tablet_v2_tablet_tool_notify_proximity_out(tool.v2);
        return;
    }
    tool.x, tool.y = from_region(tool.tablet.device, event.x, event.y);
    move(tool, event.time_msec);
}

on_tool_tip :: (_: *Server, data: *void) {
    event := cast(*wlr_tablet_tool_tip_event) data;
    tool := tool_for(event.tool, *event.tablet.base);
    if !tool  return;
    idle_activity();

    if event.state == .WLR_TABLET_TOOL_TIP_UP {
        if tool.pointing {
            tool.pointing = false;
            click(event.time_msec, BTN_LEFT, false);
        } else {
            wlr_tablet_v2_tablet_tool_notify_up(tool.v2);
        }
        return;
    }

    if tool.v2.focused_surface && !mod_held() {
        sx, sy: float64;
        _, owner := hit_test(server.cursor.x, server.cursor.y, *sx, *sy);
        if !server.locked && owner && owner.kind == .VIEW  focus_view(cast(*View) owner);
        wlr_tablet_v2_tablet_tool_notify_down(tool.v2);
        wlr_tablet_tool_v2_start_implicit_grab(tool.v2);
    } else {
        tool.pointing = true;
        if tool.v2.focused_surface  wlr_tablet_v2_tablet_tool_notify_proximity_out(tool.v2);
        process_motion(event.time_msec);
        click(event.time_msec, BTN_LEFT, true);
    }
}

on_tool_button :: (_: *Server, data: *void) {
    event := cast(*wlr_tablet_tool_button_event) data;
    tool := tool_for(event.tool, *event.tablet.base);
    if !tool  return;
    idle_activity();
    pressed := event.state == .PRESSED;

    // A release goes the same way as its press.
    emulate := tool.clicking > 0 || (pressed && (!tool.v2.focused_surface || mod_held()));
    if !emulate {
        wlr_tablet_v2_tablet_tool_notify_button(tool.v2, event.button, xx event.state);
    } else if pressed {
        tool.clicking += 1;
        if tool.clicking == 1 {
            if tool.v2.focused_surface  wlr_tablet_v2_tablet_tool_notify_proximity_out(tool.v2);
            process_motion(event.time_msec);
            click(event.time_msec, BTN_RIGHT, true);
        }
    } else {
        tool.clicking -= 1;
        if !tool.clicking  click(event.time_msec, BTN_RIGHT, false);
    }
}

// A pad follows the keyboard focus, as it has no position of its own.
on_pad_focus :: (_: *Server, data: *void) {
    event := cast(*wlr_seat_keyboard_focus_change_event) data;
    for pads  pad_enter(it, event.new_surface);
}

pad_leave :: (pad: *Pad) {
    if !pad.surface  return;
    wlr_tablet_v2_tablet_pad_notify_leave(pad.v2, pad.surface);
    unlisten(*pad.surface_destroy);
    pad.surface = null;
}

pad_enter :: (pad: *Pad, surface: *wlr_surface) {
    if pad.surface == surface  return;
    pad_leave(pad);
    tablet := tablet_of(pad);
    if !surface || !tablet || !wlr_surface_accepts_tablet_v2(surface, tablet.v2)  return;
    wlr_tablet_v2_tablet_pad_notify_enter(pad.v2, tablet.v2, surface);
    pad.surface = surface;
    listen(*pad.surface_destroy, *surface.events.destroy, pad, on_pad_surface_destroy);
}

pad_group_matches :: (pad: *wlr_input_device, tablet: *wlr_input_device) -> bool {
    if !wlr_input_device_is_libinput(pad) || !wlr_input_device_is_libinput(tablet)  return false;
    pad_group := libinput_device_get_device_group(wlr_libinput_get_device_handle(pad));
    tablet_group := libinput_device_get_device_group(wlr_libinput_get_device_handle(tablet));
    return pad_group != null && pad_group == tablet_group;
}

attach_pad :: (pad: *Pad, tablet: *Tablet) {
    if pad.tablet == tablet  return;
    pad_leave(pad);
    pad.tablet = tablet;
    pad_enter(pad, server.seat.keyboard_state.focused_surface);
}

// Only the Wayland backend sends this; libinput's are paired by device group.
on_pad_attach :: (pad: *Pad, data: *void) {
    wlr := cast(*wlr_tablet_tool) data;
    if !wlr.data  return;
    tool := cast(*Tool) wlr.data;
    if array_find(tablets, tool.tablet)  attach_pad(pad, tool.tablet);
}

// With a single tablet there is nothing else an unpaired pad could belong to.
tablet_of :: (pad: *Pad) -> *Tablet {
    if pad.tablet  return pad.tablet;
    return ifx tablets.count == 1 then tablets[0] else null;
}

on_pad_surface_destroy :: (pad: *Pad, _: *void) {
    unlisten(*pad.surface_destroy);
    pad.surface = null;
}

on_pad_destroy :: (pad: *Pad, _: *void) {
    pad_leave(pad);
    array_unordered_remove_by_value(*pads, pad);
    unlisten(*pad.destroy, *pad.attach, *pad.button, *pad.ring, *pad.strip);
    free(pad);
}

on_pad_button :: (pad: *Pad, data: *void) {
    event := cast(*wlr_tablet_pad_button_event) data;
    idle_activity();
    wlr_tablet_v2_tablet_pad_notify_mode(pad.v2, event.group, event.mode, event.time_msec);
    wlr_tablet_v2_tablet_pad_notify_button(pad.v2, event.button, event.time_msec, xx event.state);
}

on_pad_ring :: (pad: *Pad, data: *void) {
    event := cast(*wlr_tablet_pad_ring_event) data;
    idle_activity();
    wlr_tablet_v2_tablet_pad_notify_ring(pad.v2, event.ring, event.position,
        event.source == .WLR_TABLET_PAD_RING_SOURCE_FINGER, event.time_msec);
}

on_pad_strip :: (pad: *Pad, data: *void) {
    event := cast(*wlr_tablet_pad_strip_event) data;
    idle_activity();
    wlr_tablet_v2_tablet_pad_notify_strip(pad.v2, event.strip, event.position,
        event.source == .WLR_TABLET_PAD_STRIP_SOURCE_FINGER, event.time_msec);
}
