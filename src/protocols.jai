// Small protocols: activation (urgency), cursor shapes, virtual pointers and the toplevel list.

protocols_init :: () {
    activation := wlr_xdg_activation_v1_create(server.display);
    listen(*request_activate, *activation.events.request_activate, *server, on_request_activate);

    shapes := wlr_cursor_shape_manager_v1_create(server.display, 1);
    listen(*request_shape, *shapes.events.request_set_shape, *server, on_request_shape);

    pointers := wlr_virtual_pointer_manager_v1_create(server.display);
    listen(*new_virtual_pointer, *pointers.events.new_virtual_pointer, *server, on_new_virtual_pointer);

    toplevel_list = wlr_ext_foreign_toplevel_list_v1_create(server.display, 1);

    captures := wlr_ext_foreign_toplevel_image_capture_source_manager_v1_create(server.display, 1);
    listen(*capture_request, *captures.events.new_request, *server, on_capture_request);
}

protocols_finish :: () {
    unlisten(*request_activate, *request_shape, *new_virtual_pointer, *capture_request);
}

foreign_toplevel_create :: (view: *View) {
    state := toplevel_state(view);
    view.foreign = wlr_ext_foreign_toplevel_handle_v1_create(toplevel_list, *state);
    view.foreign.data = view;

    view.capture_scene = wlr_scene_create();
    view.capture_scene.restack_xwayland_surfaces = false;  // Only the real scene orders X11 windows.
    root := *view.capture_scene.tree;
    if view.x11  view.capture_surface = wlr_scene_subsurface_tree_create(root, view.x11.surface);
    else         view.capture_surface = wlr_scene_xdg_surface_create(root, view.toplevel.base);
}

foreign_toplevel_update :: (view: *View) {
    if !view.foreign  return;
    state := toplevel_state(view);
    wlr_ext_foreign_toplevel_handle_v1_update_state(view.foreign, *state);
}

foreign_toplevel_destroy :: (view: *View) {
    if !view.foreign  return;
    wlr_ext_foreign_toplevel_handle_v1_destroy(view.foreign);
    view.foreign = null;

    // The capture source goes with its scene.
    wlr_scene_node_destroy(*view.capture_scene.tree.node);
    view.capture_scene   = null;
    view.capture_surface = null;
    view.capture_source  = null;
}

being_captured :: (view: *View) -> bool {
    source := view.capture_source;
    return source != null && source.resources.next != *source.resources;
}

#scope_file

toplevel_list: *wlr_ext_foreign_toplevel_list_v1;
request_activate, request_shape, new_virtual_pointer, capture_request: Listener;

toplevel_state :: (view: *View) -> wlr_ext_foreign_toplevel_handle_v1_state {
    state: wlr_ext_foreign_toplevel_handle_v1_state;
    state.title  = view_title(view);
    state.app_id = view_app_id(view);
    return state;
}

#scope_export

mark_urgent :: (view: *View) {
    view.urgent = true;
    set_border_color(view, false);
    print_status();
}

#scope_file

// A window asking for attention is marked, or with focus-on-activation brought up.
on_request_activate :: (_: *Server, data: *void) {
    event := cast(*wlr_xdg_activation_v1_request_activate_event) data;
    for server.views {
        if view_surface(it) != event.surface  continue;
        // Without a seat on the token, no user action is behind the request.
        if it != focused_view() && !(config.focus_on_activation && event.token.seat && reveal(it)) {
            mark_urgent(it);
        }
        return;
    }
}

on_capture_request :: (_: *Server, data: *void) {
    request := cast(*wlr_ext_foreign_toplevel_image_capture_source_manager_v1_request) data;
    view := cast(*View) request.toplevel_handle.data;
    if !view  return;

    if !view.capture_source {
        view.capture_source = wlr_ext_image_capture_source_v1_create_with_scene_node(
            *view.capture_scene.tree.node, server.event_loop, server.allocator, server.renderer);
        if !view.capture_source  return;
    }
    wlr_ext_foreign_toplevel_image_capture_source_manager_v1_request_accept(request, view.capture_source);
    set_suspended(view, false);  // It has to keep drawing, even on a hidden tag.
}

on_request_shape :: (_: *Server, data: *void) {
    event := cast(*wlr_cursor_shape_manager_v1_request_set_shape_event) data;
    // Any client can send this; only the one under the pointer is listened to.
    if server.grab.mode == .NONE && event.seat_client == server.seat.pointer_state.focused_client {
        wlr_cursor_set_xcursor(server.cursor, server.xcursor, wlr_cursor_shape_v1_name(event.shape));
    }
}

on_new_virtual_pointer :: (_: *Server, data: *void) {
    event := cast(*wlr_virtual_pointer_v1_new_pointer_event) data;
    device := *event.new_pointer.pointer.base;
    wlr_cursor_attach_input_device(server.cursor, device);
    if event.suggested_output  wlr_cursor_map_input_to_output(server.cursor, device, event.suggested_output);
}
