TRANSACTION_TIMEOUT_MS :: cast(s32) 100;  // A slow client delays the others by this much at most.

transaction_schedule :: () {
    if !server.transaction_idle {
        server.transaction_idle = wl_event_loop_add_idle(server.event_loop, on_transaction_idle, null);
    }
}

transaction_commit :: (view: *View, ready: bool) {
    if view.resize_serial && ready {
        view.resize_serial = 0;
        transaction_schedule();
    } else if view.snapshot {
        send_frame_done(view);  // This buffer is not shown, let the client draw again.
    }
}

transaction_apply :: () {
    if server.transaction_timer  wl_event_source_timer_update(server.transaction_timer, 0);
    server.transaction_waiting = false;

    for server.ghosts  animate_close(it, cast(*Output) it.data);
    server.ghosts.count = 0;

    for server.views {
        if it.resize_serial  it.late_serial = it.resize_serial;
        it.resize_serial = 0;
        if !it.output  continue;

        was, now := it.on_screen, view_visible(it, it.output);
        switched := it.output.shown_tags && it.output.shown_tags != it.output.tags;
        first    := !it.current.width;
        if now && window_leaving(it)  stop_animations(it);
        wlr_scene_node_set_enabled(*it.tree.node, now || window_leaving(it));
        view_apply(it, animate = was && now);
        if switched && was && !now        animate_tags(it, leaving = true);
        else if now && first              animate_open(it);
        else if switched && !was && now   animate_tags(it, leaving = false);
        it.on_screen = now;
    }
    for server.outputs  it.shown_tags = it.tags;

    // Hides whatever is underneath a fullscreen view that is transparent or too small.
    for output: server.outputs {
        covered := false;
        for server.views  if it.fullscreen && view_visible(it, output)  covered = true;
        wlr_scene_node_set_enabled(*output.fullscreen_background.node, covered);
    }

    pointer_refocus();
    check_idle_inhibitors();
}

transaction_finish :: () {
    if server.transaction_idle   wl_event_source_remove(server.transaction_idle);
    if server.transaction_timer  wl_event_source_remove(server.transaction_timer);
    server.transaction_idle  = null;
    server.transaction_timer = null;
}

// Copies what a scene subtree shows, holding on to the buffers so they outlive the client's next commit.
snapshot :: (node: *wlr_scene_node, parent: *wlr_scene_tree) -> *wlr_scene_node {
    if !node.enabled  return null;

    copy: *wlr_scene_node;
    if node.type == {
        case .TREE;
            tree := wlr_scene_tree_create(parent);
            source := wlr_scene_tree_from_node(node);

            // wl_list_for_each is a C macro.
            probe: wlr_scene_node = ---;
            link_offset := cast(*u8) *probe.link - cast(*u8) *probe;
            link := source.children.next;
            while link != *source.children {
                snapshot(cast(*wlr_scene_node) (cast(*u8) link - link_offset), tree);
                link = link.next;
            }
            copy = *tree.node;
        case .RECT;
            rect := wlr_scene_rect_from_node(node);
            copy = *wlr_scene_rect_create(parent, rect.width, rect.height, *rect.color).node;
        case .BUFFER;
            source := wlr_scene_buffer_from_node(node);
            buffer := wlr_scene_buffer_create(parent, null);
            wlr_scene_buffer_set_dest_size(buffer, source.dst_width, source.dst_height);
            wlr_scene_buffer_set_opaque_region(buffer, *source.opaque_region);
            wlr_scene_buffer_set_opacity(buffer, source.opacity);
            wlr_scene_buffer_set_filter_mode(buffer, source.filter_mode);
            wlr_scene_buffer_set_transfer_function(buffer, source.transfer_function);
            wlr_scene_buffer_set_primaries(buffer, source.primaries);
            wlr_scene_buffer_set_color_encoding(buffer, source.color_encoding);
            wlr_scene_buffer_set_color_range(buffer, source.color_range);
            wlr_scene_buffer_set_source_box(buffer, *source.src_box);
            wlr_scene_buffer_set_transform(buffer, source.transform);
            wlr_scene_buffer_set_buffer(buffer, source.buffer);
            copy = *buffer.node;
    }
    if !copy  return null;

    wlr_scene_node_set_position(copy, node.x, node.y);
    if node.parent == parent  wlr_scene_node_place_above(copy, node);
    return copy;
}

drop_snapshot :: (view: *View) {
    if !view.snapshot  return;
    wlr_scene_node_destroy(view.snapshot);
    view.snapshot = null;
    wlr_scene_node_set_enabled(*view.surface.node, true);
}

send_frame_done :: (view: *View) {
    now: Posix.timespec;
    Posix.clock_gettime(Posix.CLOCK_MONOTONIC, *now);
    wlr_surface_for_each_surface(view_surface(view), frame_done_iterator, *now);
}

rect_equal :: (a: Rect, b: Rect) -> bool {
    return a.x == b.x && a.y == b.y && a.width == b.width && a.height == b.height;
}

on_refocus_idle :: (_: *void) #c_call {
    push_context callback_context {
        pointer_refocus();
    }
}

#scope_file

frame_done_iterator :: (surface: *wlr_surface, sx: s32, sy: s32, data: *void) #c_call {
    wlr_surface_send_frame_done(surface, xx data);
}

// Idle sources remove themselves once they have run.
on_transaction_idle :: (_: *void) #c_call {
    push_context callback_context {
        server.transaction_idle = null;

        // Hidden views don't have to redraw before the layout is shown.
        for server.views {
            if !it.resize_serial || !view_visible(it, it.output) || !it.output.wlr.enabled  continue;

            // The timer is not restarted for later changes, so the delay is bounded.
            if !server.transaction_waiting {
                if !server.transaction_timer {
                    server.transaction_timer = wl_event_loop_add_timer(server.event_loop, on_transaction_timeout, null);
                }
                wl_event_source_timer_update(server.transaction_timer, TRANSACTION_TIMEOUT_MS);
                server.transaction_waiting = true;
            }
            return;
        }
        transaction_apply();
    }
}

on_transaction_timeout :: (_: *void) -> s32 #c_call {
    push_context callback_context {
        transaction_apply();
    }
    return 0;
}
