// What differs between xdg-shell and X11 windows (dwl's client.h).
// A View has exactly one of `toplevel` and `x11`.

view_surface :: (view: *View) -> *wlr_surface {
    if view.x11  return view.x11.surface;
    return view.toplevel.base.surface;
}

view_geometry :: (view: *View) -> wlr_box {
    if !view.x11  return view.toplevel.base.geometry;
    box: wlr_box;
    box.width  = view.x11.width;
    box.height = view.x11.height;
    return box;
}

view_title :: (view: *View) -> *u8 {
    if view.x11  return view.x11.title;
    return view.toplevel.title;
}

view_app_id :: (view: *View) -> *u8 {
    if view.x11  return view.x11.class;
    return view.toplevel.app_id;
}

view_parent :: (view: *View) -> *View {
    if !view.x11  return view_from_toplevel(view.toplevel.parent);
    if !view.x11.parent  return null;
    for server.views  if it.x11 == view.x11.parent  return it;
    return null;
}

view_close :: (view: *View) {
    if view.x11  wlr_xwayland_surface_close(view.x11);
    else         wlr_xdg_toplevel_send_close(view.toplevel);
}

view_activate :: (view: *View, activated: bool) {
    if view.x11 {
        if activated && view.x11.minimized  wlr_xwayland_surface_set_minimized(view.x11, false);
        wlr_xwayland_surface_activate(view.x11, activated);
    } else {
        wlr_xdg_toplevel_set_activated(view.toplevel, activated);
    }
}

view_tell_fullscreen :: (view: *View, fullscreen: bool) {
    if view.x11  wlr_xwayland_surface_set_fullscreen(view.x11, fullscreen);
    else         wlr_xdg_toplevel_set_fullscreen(view.toplevel, fullscreen);
}

view_wants_fullscreen :: (view: *View) -> bool {
    if view.x11  return view.x11.fullscreen;
    return view.toplevel.requested.fullscreen;
}

// 0 or less means no limit: wlroots uses -1 for X11 hints that are unset.
view_size_hints :: (view: *View) -> min_width: s32, min_height: s32, max_width: s32, max_height: s32 {
    if view.x11 {
        hints := view.x11.size_hints;
        if !hints  return 0, 0, 0, 0;
        return hints.min_width, hints.min_height, hints.max_width, hints.max_height;
    }
    state := view.toplevel.current;
    return state.min_width, state.min_height, state.max_width, state.max_height;
}

has_fixed_size :: (view: *View) -> bool {
    min_width, min_height, max_width, max_height := view_size_hints(view);
    return min_width > 0 && min_height > 0 && min_width == max_width && min_height == max_height;
}

wants_floating :: (view: *View) -> bool {
    if has_fixed_size(view)  return true;
    if !view.x11  return view.toplevel.parent != null;

    x11 := view.x11;
    if x11.parent || x11.modal  return true;
    types := wlr_xwayland_net_wm_window_type.[.DIALOG, .SPLASH, .TOOLBAR, .UTILITY];
    for types  if wlr_xwayland_surface_has_window_type(x11, it)  return true;
    return false;
}

// Asks the client for a new size (without borders). Nonzero if it has to redraw for it.
view_configure :: (view: *View, width: s32, height: s32, border: s32) -> serial: u32, changed: bool {
    if view.x11 {
        // X11 clients also need to know where they are, so this is sent even for a pure move.
        wlr_xwayland_surface_configure(view.x11, xx (view.rect.x + border), xx (view.rect.y + border),
                                       xx width, xx height);
        current := view.x11.surface.current;
        changed := width != current.width || height != current.height;
        return ifx changed then cast(u32) 1 else 0, changed;
    }
    // Asking for the same size again would leave us waiting for nothing.
    if width == view.toplevel.scheduled.width && height == view.toplevel.scheduled.height  return 0, false;
    return wlr_xdg_toplevel_set_size(view.toplevel, width, height), true;
}
