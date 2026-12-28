// Small protocols: activation (urgency), cursor shapes, virtual pointers, the toplevel list,
// shortcut inhibiting, sandboxes, DRM leases, content type and xdg-foreign.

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

    shortcuts = wlr_keyboard_shortcuts_inhibit_v1_create(server.display);
    listen(*new_shortcuts_inhibitor, *shortcuts.events.new_inhibitor, *server, on_new_shortcuts_inhibitor);

    // Sandboxed applications (flatpak) connect through this, which is how they are told apart.
    security = wlr_security_context_manager_v1_create(server.display);
    wl_display_set_global_filter(server.display, filter_global, null);

    lease = wlr_drm_lease_v1_manager_create(server.display, server.backend);  // Null without DRM.
    if lease  listen(*lease_request, *lease.events.request, *server, on_lease_request);

    wlr_content_type_manager_v1_create(server.display, 1);

    // Lets a sandboxed application's file dialog be a child of its window.
    registry := wlr_xdg_foreign_registry_create(server.display);
    wlr_xdg_foreign_v1_create(server.display, registry);
    wlr_xdg_foreign_v2_create(server.display, registry);
}

protocols_finish :: () {
    unlisten(*request_activate, *request_shape, *new_virtual_pointer, *capture_request);
    unlisten(*new_shortcuts_inhibitor, *lease_request);
}

foreign_toplevel_create :: (view: *View) {
    state := toplevel_state(view);
    view.foreign = wlr_ext_foreign_toplevel_handle_v1_create(toplevel_list, *state);
    view.foreign.data = view;
    create_capture_scene(view);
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
    destroy_capture_scene(view);
}

// A capture source keeps the renderer it was made with and can't be given another, so
// after a GPU reset they are dropped. Whoever was watching is told, and can ask again.
reset_captures :: () {
    for server.views {
        if !it.capture_source  continue;
        destroy_capture_scene(it);
        create_capture_scene(it);
    }
    transaction_schedule();  // Clips the new copies.
}

being_captured :: (view: *View) -> bool {
    source := view.capture_source;
    return source != null && source.resources.next != *source.resources;
}

offer_for_lease :: (output: *wlr_output) {
    if lease  wlr_drm_lease_v1_manager_offer_output(lease, output);
}

// Whether the focused window has asked for the compositor's bindings to be passed to it.
shortcuts_inhibited :: () -> bool {
    inhibitor := focused_inhibitor();
    return inhibitor != null && inhibitor.active;
}

// The way out of, and back into, a virtual machine or remote desktop that took the bindings.
toggle_shortcuts_inhibit :: (argument: Argument) {
    inhibitor := focused_inhibitor();
    if !inhibitor  return;
    if inhibitor.active  wlr_keyboard_shortcuts_inhibitor_v1_deactivate(inhibitor);
    else                 wlr_keyboard_shortcuts_inhibitor_v1_activate(inhibitor);
}

#scope_file

shortcuts: *wlr_keyboard_shortcuts_inhibit_manager_v1;
security:  *wlr_security_context_manager_v1;
lease:     *wlr_drm_lease_v1_manager;
new_shortcuts_inhibitor, lease_request: Listener;

focused_inhibitor :: () -> *wlr_keyboard_shortcuts_inhibitor_v1 {
    if !shortcuts || server.locked  return null;
    surface := server.seat.keyboard_state.focused_surface;
    if !surface  return null;

    // wl_list_for_each is a C macro.
    probe: wlr_keyboard_shortcuts_inhibitor_v1 = ---;
    link_offset := cast(*u8) *probe.link - cast(*u8) *probe;
    link := shortcuts.inhibitors.next;
    while link != *shortcuts.inhibitors {
        inhibitor := cast(*wlr_keyboard_shortcuts_inhibitor_v1) (cast(*u8) link - link_offset);
        link = link.next;
        if inhibitor.surface == surface && inhibitor.seat == server.seat  return inhibitor;
    }
    return null;
}

on_new_shortcuts_inhibitor :: (_: *Server, data: *void) {
    wlr_keyboard_shortcuts_inhibitor_v1_activate(cast(*wlr_keyboard_shortcuts_inhibitor_v1) data);
}

on_lease_request :: (_: *Server, data: *void) {
    request := cast(*wlr_drm_lease_request_v1) data;
    if !wlr_drm_lease_request_v1_grant(request)  wlr_drm_lease_request_v1_reject(request);
}

// What a sandboxed client may not see: these read the screen or other windows, fake input,
// or change the desktop. The same ones as sway.
PRIVILEGED_GLOBALS :: string.[
    "ext_data_control_manager_v1",
    "ext_foreign_toplevel_image_capture_source_manager_v1",
    "ext_foreign_toplevel_list_v1",
    "ext_image_copy_capture_manager_v1",
    "ext_output_image_capture_source_manager_v1",
    "ext_session_lock_manager_v1",
    "wp_drm_lease_device_v1",
    "wp_security_context_manager_v1",
    "zwlr_data_control_manager_v1",
    "zwlr_export_dmabuf_manager_v1",
    "zwlr_foreign_toplevel_manager_v1",
    "zwlr_gamma_control_manager_v1",
    "zwlr_layer_shell_v1",
    "zwlr_output_manager_v1",
    "zwlr_output_power_manager_v1",
    "zwlr_screencopy_manager_v1",
    "zwlr_virtual_pointer_manager_v1",
    "zwp_input_method_manager_v2",
    "zwp_keyboard_shortcuts_inhibit_manager_v1",
    "zwp_virtual_keyboard_manager_v1",
    "zxdg_output_manager_v1",
];

filter_global :: (client: *wl_client, global: *wl_global, data: *void) -> bool #c_call {
    push_context callback_context {
        if !wlr_security_context_manager_v1_lookup_client(security, client)  return true;
        name := to_string(wl_global_get_interface(global).name);
        for PRIVILEGED_GLOBALS  if it == name  return false;
    }
    return true;
}

toplevel_list: *wlr_ext_foreign_toplevel_list_v1;
request_activate, request_shape, new_virtual_pointer, capture_request: Listener;

create_capture_scene :: (view: *View) {
    view.capture_scene = wlr_scene_create();
    view.capture_scene.restack_xwayland_surfaces = false;  // Only the real scene orders X11 windows.
    root := *view.capture_scene.tree;
    if view.x11  view.capture_surface = wlr_scene_subsurface_tree_create(root, view.x11.surface);
    else         view.capture_surface = wlr_scene_xdg_surface_create(root, view.toplevel.base);
}

// The capture source goes with its scene.
destroy_capture_scene :: (view: *View) {
    wlr_scene_node_destroy(*view.capture_scene.tree.node);
    view.capture_scene   = null;
    view.capture_surface = null;
    view.capture_source  = null;
}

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
