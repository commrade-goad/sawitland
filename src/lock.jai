// ext-session-lock, for swaylock and friends. The screen stays locked until the lock
// client says otherwise, even if it crashes; another one can then take over.

// How long the desktop may stay up while waiting for the lock client to draw.
LOCK_DRAW_TIMEOUT_MS :: cast(s32) 1000;

lock_init :: () {
    tree = wlr_scene_tree_create(*server.scene.tree);  // Created last, so above everything.
    color := config.locked_color;
    background = wlr_scene_rect_create(tree, 0, 0, *color);
    wlr_scene_node_set_enabled(*background.node, false);

    manager := wlr_session_lock_manager_v1_create(server.display);
    listen(*new_lock, *manager.events.new_lock, *server, on_new_lock);
}

lock_set_color :: () {
    wlr_scene_rect_set_color(background, *config.locked_color);
}

lock_finish :: () {
    if draw_timer  wl_event_source_remove(draw_timer);
    draw_timer = null;
    unlisten(*new_lock);
}

lock_layout_changed :: () {
    box: wlr_box;
    wlr_output_layout_get_box(server.output_layout, null, *box);
    wlr_scene_node_set_position(*background.node, box.x, box.y);
    wlr_scene_rect_set_size(background, box.width, box.height);

    for server.outputs  if it.lock_surface  place_lock_surface(it, it.lock_surface);
}

// Where to look for what is under the pointer. Until the screen is covered the desktop
// still shows while locked, and it must not get input.
input_root :: () -> *wlr_scene_node {
    return ifx server.locked then *tree.node else *server.scene.tree.node;
}

#scope_file

Session_Lock :: struct {
    wlr:  *wlr_session_lock_v1;
    tree: *wlr_scene_tree;
    new_surface, unlock, destroy: Listener;
    covered: bool;  // The desktop is hidden and the client has been told so.
}

Lock_Surface :: struct {
    wlr: *wlr_session_lock_surface_v1;
    commit, destroy: Listener;
}

tree:       *wlr_scene_tree;
background: *wlr_scene_rect;
current:    *Session_Lock;
new_lock:   Listener;
draw_timer: *wl_event_source;

on_new_lock :: (_: *Server, data: *void) {
    wlr := cast(*wlr_session_lock_v1) data;
    if current {
        wlr_session_lock_v1_destroy(wlr);
        return;
    }

    // A menu's or a drag's grab would keep the keyboard where it is.
    wlr_seat_keyboard_end_grab(server.seat);
    unfocus();
    server.focused_layer = null;
    server.grab   = .{};
    server.locked = true;
    pointer_refocus();
    check_idle_inhibitors();

    current      = New(Session_Lock);
    current.wlr  = wlr;
    current.tree = wlr_scene_tree_create(tree);
    listen(*current.new_surface, *wlr.events.new_surface, current, on_new_lock_surface);
    listen(*current.unlock,      *wlr.events.unlock,      current, on_unlock);
    listen(*current.destroy,     *wlr.events.destroy,     current, on_lock_destroy);

    if !draw_timer  draw_timer = wl_event_loop_add_timer(server.event_loop, on_draw_timeout, null);
    wl_event_source_timer_update(draw_timer, LOCK_DRAW_TIMEOUT_MS);
}

cover_desktop :: () {
    if !current || current.covered  return;
    current.covered = true;
    wl_event_source_timer_update(draw_timer, 0);
    wlr_scene_node_set_enabled(*background.node, true);
    wlr_session_lock_v1_send_locked(current.wlr);
}

cover_desktop_if_drawn :: () {
    for server.outputs {
        if !it.wlr.enabled  continue;
        if !it.lock_surface || !it.lock_surface.surface.mapped  return;
    }
    cover_desktop();
}

on_draw_timeout :: (_: *void) -> s32 #c_call {
    push_context callback_context {
        cover_desktop();
    }
    return 0;
}

place_lock_surface :: (output: *Output, wlr: *wlr_session_lock_surface_v1) {
    node := cast(*wlr_scene_tree) wlr.data;
    wlr_scene_node_set_position(*node.node, output.area.x, output.area.y);
    wlr_session_lock_surface_v1_configure_(wlr, xx output.area.width, xx output.area.height);
}

on_new_lock_surface :: (lock: *Session_Lock, data: *void) {
    wlr := cast(*wlr_session_lock_surface_v1) data;

    surface := New(Lock_Surface);
    surface.wlr = wlr;
    listen(*surface.commit,  *wlr.surface.events.commit, surface, on_lock_surface_commit);
    listen(*surface.destroy, *wlr.events.destroy,        surface, on_lock_surface_destroy);

    wlr.data = wlr_scene_subsurface_tree_create(lock.tree, wlr.surface);
    output := cast(*Output) wlr.output.data;
    if !output  return;
    output.lock_surface = wlr;
    place_lock_surface(output, wlr);

    if output == server.selected_output || !server.seat.keyboard_state.focused_surface {
        send_keyboard_enter(wlr.surface, include_keys = false);
    }
}

on_lock_surface_commit :: (_: *Lock_Surface, _: *void) {
    pointer_refocus();  // It may just have appeared under the pointer.
    cover_desktop_if_drawn();
}

on_lock_surface_destroy :: (surface: *Lock_Surface, _: *void) {
    wlr := surface.wlr;
    unlisten(*surface.commit, *surface.destroy);
    free(surface);

    // Looked up by pointer: the output itself may be what is going away.
    for server.outputs  if it.lock_surface == wlr  it.lock_surface = null;

    if server.seat.keyboard_state.focused_surface != wlr.surface  return;
    if !server.locked {
        focus_top();
        return;
    }
    for server.outputs {
        if it.lock_surface {
            send_keyboard_enter(it.lock_surface.surface, include_keys = false);
            return;
        }
    }
    wlr_seat_keyboard_notify_clear_focus(server.seat);
}

on_unlock :: (lock: *Session_Lock, _: *void) {
    server.locked = false;
    check_idle_inhibitors();
    wlr_scene_node_set_enabled(*background.node, false);
    wlr_scene_node_set_enabled(*lock.tree.node, false);
    wlr_seat_keyboard_notify_clear_focus(server.seat);

    // A launcher that had the keyboard to itself gets it back.
    for output: server.outputs {
        for output.layer_surfaces {
            state := it.wlr.current;
            if it.mapped && state.keyboard_interactive == .EXCLUSIVE &&
               cast(u32) state.layer >= cast(u32) zwlr_layer_shell_v1_layer.TOP {
                focus_layer(it);
            }
        }
    }
    focus_top();
    pointer_refocus();
    finish_lock(lock);
}

// Without an unlock first, the lock client died: stay locked.
on_lock_destroy :: (lock: *Session_Lock, _: *void) {
    if server.locked  wlr_scene_node_set_enabled(*background.node, true);
    finish_lock(lock);
}

finish_lock :: (lock: *Session_Lock) {
    if draw_timer  wl_event_source_timer_update(draw_timer, 0);
    unlisten(*lock.new_surface, *lock.unlock, *lock.destroy);
    wlr_scene_node_destroy(*lock.tree.node);
    free(lock);
    current = null;
}
