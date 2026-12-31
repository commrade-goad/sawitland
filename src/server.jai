Scene_Layer :: enum {
    BACKGROUND;
    BOTTOM;
    TILE;
    FLOAT;
    TOP;
    FULLSCREEN;
    UNMANAGED;  // X11 menus and tooltips.
    OVERLAY;
}

// First member of everything stored in a scene node's `data`.
Owner :: struct {
    kind: enum { VIEW; LAYER_SURFACE; UNMANAGED; };
}

Server :: struct {
    display:    *wl_display;
    event_loop: *wl_event_loop;
    backend:    *wlr_backend;
    session:    *wlr_session;
    renderer:   *wlr_renderer;
    allocator:  *wlr_allocator;

    scene:         *wlr_scene;
    scene_layout:  *wlr_scene_output_layout;
    output_layout: *wlr_output_layout;
    layers:        [#run enum_highest_value(Scene_Layer) + 1] *wlr_scene_tree;

    xdg_shell:   *wlr_xdg_shell;
    layer_shell: *wlr_layer_shell_v1;
    decorations: *wlr_xdg_decoration_manager_v1;
    virtual_keyboards: *wlr_virtual_keyboard_manager_v1;
    output_power:      *wlr_output_power_manager_v1;
    tearing:           *wlr_tearing_control_manager_v1;

    seat:        *wlr_seat;
    cursor:      *wlr_cursor;
    xcursor:     *wlr_xcursor_manager;

    outputs:     [..] *Output;
    views:       [..] *View;  // Tiling order; index 0 is the first master.
    focus_stack: [..] *View;  // Most recently focused first.

    selected_output: *Output;
    focused_layer:   *Layer_Surface;
    grab:            Grab;
    press:           Press;

    new_output, layout_change, output_power_mode: Listener;
    new_toplevel, new_popup, new_layer_surface, new_decoration: Listener;
    // Physical keyboards share this group, so the seat has a keymap even with none plugged in.
    keyboard_group: *wlr_keyboard_group;
    group_keyboard: *Keyboard;

    new_input, new_virtual_keyboard: Listener;
    cursor_motion, cursor_motion_absolute, cursor_button, cursor_axis, cursor_frame: Listener;
    request_cursor, request_selection, request_primary_selection: Listener;

    transaction_idle, transaction_timer: *wl_event_source;
    transaction_waiting: bool;
    status_idle: *wl_event_source;
    compositor:    *wlr_compositor;
    renderer_lost, backend_destroy: Listener;
    renderer_recreate: *wl_event_source;
    locked:        bool;  // A session lock is in place, see lock.jai.
    ghosts: [..] *wlr_scene_node;  // Snapshots of closed views, until the next apply.
}

server: Server;

server_init :: () -> bool {
    using server;

    sig: []s32 = [ Posix.SIGCHLD, Posix.SIGINT, Posix.SIGTERM, Posix.SIGPIPE ];
    sa : Posix_Signals.sigaction_t;
    sa.sa_flags = Posix.SA_RESTART;
    sa.sa_handler = handle_signal;
	Posix_Signals.sigemptyset(*sa.sa_mask);

    for sig {
        Posix_Signals.sigaction(xx it, *sa, null);
    }

    display    = wl_display_create();
    event_loop = wl_display_get_event_loop(display);

    backend = wlr_backend_autocreate(event_loop, *session);
    if !backend  return false;
    listen(*backend_destroy, *backend.events.destroy, *server, on_backend_destroy);

    chosen := Posix.getenv("WLR_RENDERER") != null;
    if !chosen  Posix.setenv("WLR_RENDERER", "vulkan", 1);
    renderer = wlr_renderer_autocreate(backend);
    if !renderer && !chosen {
        log_error("Vulkan did not start, falling back to the default renderer.");
        Posix.unsetenv("WLR_RENDERER");
        renderer = wlr_renderer_autocreate(backend);
    }
    if !renderer  return false;
    listen(*renderer_lost, *renderer.events.lost, *server, on_renderer_lost);
    wlr_renderer_init_wl_shm(renderer, display);

    allocator = wlr_allocator_autocreate(backend, renderer);
    if !allocator  return false;

    compositor = wlr_compositor_create(display, 6, renderer);
    wlr_subcompositor_create(display);
    wlr_data_device_manager_create(display);
    wlr_primary_selection_v1_device_manager_create(display);
    wlr_ext_data_control_manager_v1_create(display, 1);
    wlr_data_control_manager_v1_create(display);
    wlr_export_dmabuf_manager_v1_create(display);
    wlr_alpha_modifier_v1_create(display);
    wlr_server_decoration_manager_set_default_mode(wlr_server_decoration_manager_create(display),
                                                   xx wlr_server_decoration_manager_mode.SERVER);
    wlr_screencopy_manager_v1_create(display);
    wlr_viewporter_create(display);
    wlr_single_pixel_buffer_manager_v1_create(display);
    wlr_fractional_scale_manager_v1_create(display, 1);
    wlr_presentation_create(display, backend, 2);
    tearing = wlr_tearing_control_manager_v1_create(display, 1);

    // Screen sharing of whole outputs.
    wlr_ext_image_copy_capture_manager_v1_create(display, 1);
    wlr_ext_output_image_capture_source_manager_v1_create(display, 1);

    output_layout = wlr_output_layout_create(display);
    wlr_xdg_output_manager_v1_create(display, output_layout);
    listen(*layout_change, *output_layout.events.change, *server, on_layout_change);
    listen(*new_output,    *backend.events.new_output,   *server, on_new_output);

    scene        = wlr_scene_create();
    scene_layout = wlr_scene_attach_output_layout(scene, output_layout);
    for * layers  it.* = wlr_scene_tree_create(*scene.tree);

    // Buffers shared straight from the GPU, with explicit sync where the driver has it.
    if wlr_renderer_get_texture_formats(renderer, xx wlr_buffer_cap.WLR_BUFFER_CAP_DMABUF) {
        wlr_drm_create(display, renderer);
        wlr_scene_set_linux_dmabuf_v1(scene, wlr_linux_dmabuf_v1_create_with_renderer(display, 5, renderer));
    }
    drm_fd := wlr_renderer_get_drm_fd(renderer);
    if drm_fd >= 0 && renderer.features.timeline && backend.features.timeline {
        wlr_linux_drm_syncobj_manager_v1_create(display, 1, drm_fd);
    }
    wlr_scene_set_gamma_control_manager_v1(scene, wlr_gamma_control_manager_v1_create(display));

    xdg_shell = wlr_xdg_shell_create(display, 6);
    listen(*new_toplevel, *xdg_shell.events.new_toplevel, *server, on_new_toplevel);
    listen(*new_popup,    *xdg_shell.events.new_popup,    *server, on_new_popup);

    layer_shell = wlr_layer_shell_v1_create(display, 4);
    listen(*new_layer_surface, *layer_shell.events.new_surface, *server, on_new_layer_surface);

    decorations = wlr_xdg_decoration_manager_v1_create(display);
    listen(*new_decoration, *decorations.events.new_toplevel_decoration, *server, on_new_decoration);

    pointer_init();
    keyboard_init();
    ime_init();

    output_power = wlr_output_power_manager_v1_create(display);
    listen(*output_power_mode, *output_power.events.set_mode, *server, on_output_power_mode);
    pointer_listen_seat();
    lock_init();
    idle_init();
    gestures_init();
    touch_init();
    taskbar_init();
    workspace_init();
    tablets_init();
    color_init();
    output_manager_init();
    protocols_init();
    xwayland_init();
    config_watch_start();
    return true;
}

server_run :: (startup_command: string) {
    using server;

    socket := wl_display_add_socket_auto(display);
    if !socket {
        log_error("Could not open a Wayland socket.");
        return;
    }
    if !wlr_backend_start(backend) {
        log_error("Could not start the backend.");
        return;
    }

    Posix.setenv("WAYLAND_DISPLAY", socket, 1);
    log("sawitland running on %", to_string(socket));

    DESKTOP_NAME :: "sawitland";
    Posix.setenv("XDG_CURRENT_DESKTOP", temp_c_string(DESKTOP_NAME), 1);
    log("sawitland set XDG_CURRENT_DESKTOP = %", DESKTOP_NAME);

    ipc_init(to_string(socket));  // Before the startup command, which gets SAWITLAND_SOCKET.

    if startup_command  spawn_startup(startup_command);
    run_execs();

    wl_display_run(display);
}

server_finish :: () {
    using server;

    ipc_finish();
    config_watch_finish();
    xwayland_finish();
    wl_display_destroy_clients(display);
    spawn_finish();
    transaction_finish();
    status_finish();

    // wlroots asserts that no listener is left when an object is destroyed.
    unlisten(*new_toplevel, *new_popup, *new_layer_surface, *new_decoration);
    unlisten(*new_input, *new_virtual_keyboard);
    unlisten(*cursor_motion, *cursor_motion_absolute, *cursor_button, *cursor_axis, *cursor_frame);
    unlisten(*request_cursor, *request_selection, *request_primary_selection);
    unlisten(*new_output, *layout_change, *output_power_mode);
    ime_finish();
    pointer_finish();
    gestures_finish();
    touch_finish();
    tablets_finish();
    lock_finish();
    idle_finish();
    output_manager_finish();
    protocols_finish();
    workspace_finish();
    unlisten(*renderer_lost);

    remove_keyboard(group_keyboard);
    wlr_keyboard_group_destroy(keyboard_group);
    keyboard_group = null;  // Keyboards outside it go with the backend.
    wlr_xcursor_manager_destroy(xcursor);
    wlr_cursor_destroy(cursor);
    cursor = null;
    deinit(*output_backups);
    unlisten(*backend_destroy);
    if backend  wlr_backend_destroy(backend);
    // After the outputs, which own nodes, and before the renderer their textures came from.
    wlr_scene_node_destroy(*scene.tree.node);
    wlr_allocator_destroy(allocator);
    wlr_renderer_destroy(renderer);
    wl_display_destroy(display);
}

// wlroots destroys the backend itself when the session goes away (seatd stopping, say),
// and asserts that nothing is still listening to it.
on_backend_destroy :: (_: *Server, _: *void) {
    unlisten(*server.new_output, *server.new_input, *server.backend_destroy);
    server.backend = null;
    server.session = null;
    quit(Argument.{});
}

// The GPU reset, which loses everything the renderer held. The renderer is still emitting
// the signal here, so it can only be replaced afterwards.
on_renderer_lost :: (_: *Server, _: *void) {
    if !server.renderer_recreate {
        server.renderer_recreate = wl_event_loop_add_idle(server.event_loop, recreate_renderer, null);
    }
}

recreate_renderer :: (_: *void) #c_call {
    push_context callback_context {
        replace_renderer();
    }
}

replace_renderer :: () {
    server.renderer_recreate = null;  // Idle sources remove themselves once they have run.
    old_renderer  := server.renderer;
    old_allocator := server.allocator;

    server.renderer = wlr_renderer_autocreate(server.backend);
    assert(server.renderer != null, "Could not recreate the renderer.");
    server.allocator = wlr_allocator_autocreate(server.backend, server.renderer);
    assert(server.allocator != null, "Could not recreate the allocator.");

    unlisten(*server.renderer_lost);
    listen(*server.renderer_lost, *server.renderer.events.lost, *server, on_renderer_lost);
    wlr_compositor_set_renderer(server.compositor, server.renderer);
    for server.outputs  wlr_output_init_render(it.wlr, server.allocator, server.renderer);
    reset_captures();

    wlr_allocator_destroy(old_allocator);
    wlr_renderer_destroy(old_renderer);
}

handle_signal :: (signo: s32) #c_call {
    push_context {
	    if signo == Posix.SIGCHLD {
            while true {
                pid := Posix.waitpid(-1, null, Posix.WNOHANG);
                if pid <= 0  break;
                if pid == startup_pid  startup_pid = -1;  // The number may be reused.
            }
        } else if signo == Posix.SIGINT || signo == Posix.SIGTERM
		quit(Argument.{});
    }
}

#import "POSIX";
