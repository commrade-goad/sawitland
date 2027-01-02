WLROOTS_HEADERS :: string.[
    "wlr/backend.h",
    "wlr/backend/session.h",
    "wlr/backend/drm.h",
    "xf86drmMode.h",
    "wlr/backend/libinput.h",
    "wlr/render/allocator.h",
    "wlr/render/drm_syncobj.h",
    "wlr/render/swapchain.h",
    "wlr/render/wlr_renderer.h",
    "wlr/types/wlr_compositor.h",
    "wlr/types/wlr_content_type_v1.h",
    "wlr/types/wlr_alpha_modifier_v1.h",
    "wlr/types/wlr_cursor.h",
    "wlr/types/wlr_export_dmabuf_v1.h",
    "wlr/types/wlr_ext_data_control_v1.h",
    "wlr/types/wlr_ext_workspace_v1.h", // workspace
    "wlr/types/wlr_gamma_control_v1.h",
    "wlr/types/wlr_server_decoration.h",
    "wlr/types/wlr_data_control_v1.h",
    "wlr/types/wlr_data_device.h",
    "wlr/types/wlr_cursor_shape_v1.h",
    "wlr/types/wlr_drm.h",
    "wlr/types/wlr_drm_lease_v1.h",
    "wlr/types/wlr_ext_foreign_toplevel_list_v1.h",
    "wlr/types/wlr_ext_image_capture_source_v1.h",
    "wlr/types/wlr_ext_image_copy_capture_v1.h",
    "wlr/types/wlr_idle_inhibit_v1.h",
    "wlr/types/wlr_idle_notify_v1.h",
    "wlr/types/wlr_linux_dmabuf_v1.h",
    "wlr/types/wlr_linux_drm_syncobj_v1.h",
    "wlr/types/wlr_output_management_v1.h",
    "wlr/types/wlr_output_swapchain_manager.h",
    "wlr/types/wlr_session_lock_v1.h",
    "wlr/types/wlr_tearing_control_v1.h",
    "wlr/types/wlr_virtual_pointer_v1.h",
    "wlr/types/wlr_xdg_activation_v1.h",
    "wlr/types/wlr_fractional_scale_v1.h",
    "wlr/types/wlr_input_device.h",
    "wlr/types/wlr_switch.h",
    "wlr/types/wlr_input_method_v2.h",
    "wlr/types/wlr_text_input_v3.h",
    "wlr/types/wlr_output_power_management_v1.h",
    "wlr/types/wlr_keyboard.h",
    "wlr/types/wlr_keyboard_group.h",
    "wlr/types/wlr_keyboard_shortcuts_inhibit_v1.h",
    "wlr/types/wlr_layer_shell_v1.h",
    "wlr/types/wlr_output.h",
    "wlr/types/wlr_output_layout.h",
    "wlr/types/wlr_pointer.h",
    "wlr/types/wlr_pointer_constraints_v1.h",
    "wlr/types/wlr_relative_pointer_v1.h",
    "wlr/types/wlr_presentation_time.h",
    "wlr/types/wlr_primary_selection.h",
    "wlr/types/wlr_primary_selection_v1.h",
    "wlr/types/wlr_scene.h",
    "wlr/types/wlr_screencopy_v1.h",
    "wlr/types/wlr_security_context_v1.h",
    "wlr/types/wlr_seat.h",
    "wlr/types/wlr_single_pixel_buffer_v1.h",
    "wlr/types/wlr_subcompositor.h",
    "wlr/types/wlr_viewporter.h",
    "wlr/types/wlr_virtual_keyboard_v1.h",
    "wlr/types/wlr_xcursor_manager.h",
    "wlr/types/wlr_xdg_decoration_v1.h",
    "wlr/types/wlr_xdg_foreign_registry.h",
    "wlr/types/wlr_xdg_foreign_v1.h",
    "wlr/types/wlr_xdg_foreign_v2.h",
    "wlr/types/wlr_xdg_output_v1.h",
    "wlr/types/wlr_xdg_shell.h",
    "wlr/types/wlr_foreign_toplevel_management_v1.h",
    "wlr/types/wlr_pointer_gestures_v1.h",
    "wlr/types/wlr_touch.h",
    "wlr/render/color.h",
    "wlr/types/wlr_tablet_v2.h",
    "wlr/types/wlr_tablet_tool.h",
    "wlr/types/wlr_tablet_pad.h",
    "wlr/types/wlr_color_management_v1.h",
    "wlr/types/wlr_color_representation_v1.h",
    "wlr/util/box.h",
    "wlr/util/edges.h",
    "wlr/util/log.h",
    "wlr/util/region.h",
    "wlr/util/transform.h",
    "wlr/xcursor.h",
    "wlr/xwayland/xwayland.h",
];

SYSTEM_HEADERS :: string.[
    "wayland-server-core.h",
    "wayland-server-protocol.h",
    "wayland-util.h",
    "xkbcommon/xkbcommon.h",
    "xkbcommon/xkbcommon-keysyms.h",
    "linux/input-event-codes.h",
    "libinput.h",
];

generate_wlroots_bindings :: () -> bool {
    options: Generate_Bindings_Options;

    include_dirs: [..] string;
    array_add(*include_dirs, tprint("%generated", #run get_project_root()));
    flags := pkg_config("--cflags-only-I", WLROOTS_PKG, "wayland-server", "xkbcommon", "pixman-1", "libdrm", "libinput");
    for split(flags, " ") {
        if begins_with(it, "-I")  array_add(*include_dirs, slice(it, 2, it.count-2));
    }
    array_add(*include_dirs, "/usr/include");
    for include_dirs  if it != "/usr/include"  array_add(*options.include_paths, it);

    for WLROOTS_HEADERS  array_add(*options.source_files, find_header(include_dirs, it));
    for SYSTEM_HEADERS   array_add(*options.source_files, find_header(include_dirs, it));

    array_add(*options.path_fragments_to_treat_as_non_system_paths,
              "wayland-server", "xkbcommon", "input-event-codes", "libinput.h");
    array_add(*options.extra_clang_arguments, "-DWLR_USE_UNSTABLE", "-std=c11", "-D_POSIX_C_SOURCE=200809L");

    for library_dirs()  array_add(*options.system_library_search_paths, it);
    // wlroots goes last: a symbol is assigned to the first library that resolves it, and
    // looking one up in wlroots also searches its dependencies.
    for string.["wayland-server", "xkbcommon", "input", WLROOTS_PKG] {
        array_add(*options.system_libraries, .{filename=tprint("lib%", it)});
    }

    options.bind_referenced_system_types = true;
    options.log_stripped_declarations    = false;

    return generate_bindings(options, "modules/Wlroots/bindings.jai");
}

find_header :: (dirs: [] string, header: string) -> string {
    for dirs {
        path := tprint("%/%", it, header);
        print("CHECK: %\n", path);
        if file_exists(path)  return path;
    }
    compiler_report(tprint("Header not found: %", header));
    return "";
}

get_project_root :: () -> string {
    path := #filepath;
    return slice(path, 0, path.count - "modules/Wlroots/".count);
}
