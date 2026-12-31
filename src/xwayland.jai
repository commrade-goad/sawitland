// X11 windows, through Xwayland.

// XCB_ICCCM_WM_HINT_X_URGENCY is a C macro.
WM_HINT_URGENCY :: 1 << 8;

xwayland_init :: () {
    // Otherwise a nested sawitland would hand its clients the host's X server.
    Posix.unsetenv("DISPLAY");

    xwayland = wlr_xwayland_create(server.display, server.compositor, true);
    if !xwayland {
        log_error("Could not set up Xwayland, continuing without it.");
        return;
    }
    listen(*xwayland_ready,       *xwayland.events.ready,       *server, on_xwayland_ready);
    listen(*new_xwayland_surface, *xwayland.events.new_surface, *server, on_new_xwayland_surface);
    Posix.setenv("DISPLAY", xwayland.display_name, 1);
}

xwayland_finish :: () {
    if !xwayland  return;
    unlisten(*xwayland_ready, *new_xwayland_surface);
    wlr_xwayland_destroy(xwayland);
    xwayland = null;
}

// The cursor X11 windows get unless they set their own. Again when the theme changes.
xwayland_set_cursor :: () {
    if !xwayland  return;
    // The theme has to be loaded at this scale first, or there is no cursor to get.
    if !wlr_xcursor_manager_load(server.xcursor, 1)  return;
    xcursor := wlr_xcursor_manager_get_xcursor(server.xcursor, "default", 1);
    if !xcursor  return;
    image := xcursor.images[0];
    wlr_xwayland_set_cursor(xwayland, wlr_xcursor_image_get_buffer(image),
                            xx image.hotspot_x, xx image.hotspot_y);
}

#scope_file

xwayland: *wlr_xwayland;
xwayland_ready, new_xwayland_surface: Listener;

on_xwayland_ready :: (_: *Server, _: *void) {
    wlr_xwayland_set_seat(xwayland, server.seat);
    xwayland_set_cursor();
    xwayland_allow_local_root();
}

on_new_xwayland_surface :: (_: *Server, data: *void) {
    x11 := cast(*wlr_xwayland_surface) data;

    view := New(View);
    view.kind = .VIEW;
    view.x11  = x11;
    x11.data  = view;

    listen(*view.associate,   *x11.events.associate,          view, on_associate);
    listen(*view.dissociate,  *x11.events.dissociate,         view, on_dissociate);
    listen(*view.destroy,     *x11.events.destroy,            view, on_view_destroy);
    listen(*view.set_title,   *x11.events.set_title,          view, on_view_renamed);
    listen(*view.set_app_id,  *x11.events.set_class,          view, on_view_renamed);
    listen(*view.set_hints,   *x11.events.set_hints,          view, on_set_hints);
    listen(*view.set_geometry,       *x11.events.set_geometry,       view, on_set_geometry);
    listen(*view.request_activate,   *x11.events.request_activate,   view, on_x11_activate);
    listen(*view.request_configure,  *x11.events.request_configure,  view, on_x11_configure);
    listen(*view.request_fullscreen, *x11.events.request_fullscreen, view, on_x11_fullscreen);
    listen(*view.request_move,       *x11.events.request_move,       view, on_request_move);
    listen(*view.request_resize,     *x11.events.request_resize,     view, on_x11_resize);
    listen(*view.request_minimize,   *x11.events.request_minimize,   view, on_x11_minimize);
    listen(*view.request_close,      *x11.events.request_close,      view, on_x11_close);
    listen(*view.override_redirect,  *x11.events.set_override_redirect, view, on_x11_override_redirect);
}

on_x11_resize :: (view: *View, data: *void) {
    event := cast(*wlr_xwayland_resize_event) data;
    if view.mapped && !view.unmanaged && !view.fullscreen && is_floating(view) {
        begin_grab(view, .RESIZE, event.edges);
    }
}

// A taskbar or pager inside X11 asking, with _NET_CLOSE_WINDOW.
on_x11_close :: (view: *View, _: *void) {
    if view.mapped  view_close(view);
}

// Nothing is ever hidden, but some games stall until the request is answered.
on_x11_minimize :: (view: *View, data: *void) {
    event := cast(*wlr_xwayland_minimize_event) data;
    if !view.mapped || view.unmanaged  return;
    wlr_xwayland_surface_set_minimized(view.x11, view != focused_view() && event.minimize);
}

// A window turning into a menu or back while shown is mapped again as what it now is.
on_x11_override_redirect :: (view: *View, _: *void) {
    if !view.mapped || view.x11.override_redirect == view.unmanaged  return;
    on_view_unmap(view, null);
    on_view_map(view, null);
}

// The wl_surface only exists between these two.
on_associate :: (view: *View, _: *void) {
    surface := view.x11.surface;
    listen(*view.map,    *surface.events.map,    view, on_view_map);
    listen(*view.unmap,  *surface.events.unmap,  view, on_view_unmap);
    listen(*view.commit, *surface.events.commit, view, on_x11_commit);
}

on_dissociate :: (view: *View, _: *void) {
    unlisten(*view.map, *view.unmap, *view.commit);
}

// There are no configure serials here: the redraw is done once the size matches.
on_x11_commit :: (view: *View, _: *void) {
    if !view.mapped || view.unmanaged  return;
    border := view_border(view);
    current := view.x11.surface.current;
    ready := current.width == view.rect.width - 2*border && current.height == view.rect.height - 2*border;
    transaction_commit(view, view.resize_serial && ready);
}

on_x11_configure :: (view: *View, data: *void) {
    event := cast(*wlr_xwayland_surface_configure_event) data;
    if !view.mapped || view.unmanaged || !view.output {
        wlr_xwayland_surface_configure(view.x11, event.x, event.y, event.width, event.height);
        return;
    }
    if view.fullscreen {
        view_set_rect(view, view.output.area);
    } else if is_floating(view) && server.grab.view != view {
        border := border_width_of(view);
        view.floating_rect = .{event.x - border, event.y - border,
                               event.width + 2*border, event.height + 2*border};
        view_set_rect(view, view.floating_rect);
    } else {
        arrange(view.output);  // Tiled windows are told their size again.
    }
}

// Menus and tooltips move themselves.
on_set_geometry :: (view: *View, _: *void) {
    if !view.unmanaged || !view.mapped  return;
    wlr_scene_node_set_position(*view.tree.node, view.x11.x, view.x11.y);
}

on_x11_activate :: (view: *View, _: *void) {
    if !view.mapped  return;
    if view.unmanaged {
        // Only the application that has focus may move it to its own menu.
        focused := focused_view();
        if !server.locked && focused && focused.x11 && focused.x11.pid == view.x11.pid {
            send_keyboard_enter(view.x11.surface);
        }
        return;
    }
    if view == focused_view()  view_activate(view, true);
    else if !(config.focus_on_activation && reveal(view))  mark_urgent(view);
}

on_set_hints :: (view: *View, _: *void) {
    hints := view.x11.hints;
    if !view.mapped || view.unmanaged || !hints || view == focused_view()  return;

    if hints.flags & WM_HINT_URGENCY {
        mark_urgent(view);
    } else if view.urgent {
        view.urgent = false;
        set_border_color(view, false);
        print_status();
    }
}

on_x11_fullscreen :: (view: *View, _: *void) {
    // Before mapping there is nothing to do: on_view_map reads the flag.
    if view.mapped && !view.unmanaged  view_set_fullscreen(view, view.x11.fullscreen);
}

// XCB for the xhost hack.... so your root x11 window can spawn

xcb_connection_t  :: struct {}
xcb_void_cookie_t :: struct { sequence: u32; }
xcb_generic_error_t :: struct {
    response_type: u8;
    error_code:    u8;
    sequence:      u16;
    resource_id:   u32;
    minor_code:    u16;
    major_code:    u8;
    pad0:          u8;
    pad:           [5] u32;
    full_sequence: u32;
}

XCB_HOST_MODE_INSERT           :: 0;
XCB_FAMILY_SERVER_INTERPRETED  :: 5;

xcb_connect              :: (displayname: *u8, screenp: *s32) -> *xcb_connection_t #c_call #foreign libxcb;
xcb_connection_has_error :: (c: *xcb_connection_t) -> s32 #c_call #foreign libxcb;
xcb_change_hosts_checked :: (c: *xcb_connection_t, mode: u8, family: u8, address_len: u16, address: *u8) -> xcb_void_cookie_t #c_call #foreign libxcb;
xcb_request_check        :: (c: *xcb_connection_t, cookie: xcb_void_cookie_t) -> *xcb_generic_error_t #c_call #foreign libxcb;
xcb_disconnect           :: (c: *xcb_connection_t) #c_call #foreign libxcb;
xwayland_libc            :: #system_library "libc";
xwayland_free            :: (memory: *void) -> void #c_call #foreign xwayland_libc "free";

xwayland_allow_local_root :: () {
    Posix.setenv("DISPLAY", xwayland.display_name, 1);
    conn := xcb_connect(xwayland.display_name, null);
    if !conn || xcb_connection_has_error(conn) {
        log_error("xwayland: xcb_connect failed for %", to_string(xwayland.display_name));
        if conn  xcb_disconnect(conn);
        return;
    }
    defer xcb_disconnect(conn);

    addr := "localuser\0root";
    cookie := xcb_change_hosts_checked(conn, XCB_HOST_MODE_INSERT, XCB_FAMILY_SERVER_INTERPRETED,
                                       xx addr.count, addr.data);
    err := xcb_request_check(conn, cookie);
    if err {
        log_error("xwayland: xcb_change_hosts failed with error code %", err.error_code);
        xwayland_free(err);
    } else {
        log("xwayland: allowed SI:localuser:root on %", to_string(xwayland.display_name));
    }
}

libxcb :: #library,system "libxcb";
