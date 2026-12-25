// wlr-output-management, for wlr-randr and kanshi.

output_manager_init :: () {
    manager = wlr_output_manager_v1_create(server.display);
    listen(*apply, *manager.events.apply, *server, on_apply);
    listen(*test,  *manager.events.test,  *server, on_test);
}

output_manager_finish :: () {
    unlisten(*apply, *test);
}

// Tells clients what the outputs look like now.
output_manager_update :: () {
    if !manager  return;
    config := wlr_output_configuration_v1_create();
    for server.outputs {
        head := wlr_output_configuration_head_v1_create(config, it.wlr);
        head.state.enabled = it.wlr.enabled;
        if it.wlr.enabled {
            // A mirror is reported where the output it shows is.
            shown := ifx it.mirror.source then it.mirror.source else it;
            head.state.x = shown.area.x;
            head.state.y = shown.area.y;
        }
    }
    wlr_output_manager_v1_set_configuration(manager, config);
}

#scope_file

libc :: #system_library "libc";
c_free :: (memory: *void) -> void #foreign libc "free";

manager: *wlr_output_manager_v1;
apply, test: Listener;

on_apply :: (_: *Server, data: *void) {
    configure(cast(*wlr_output_configuration_v1) data, false);
}

on_test :: (_: *Server, data: *void) {
    configure(cast(*wlr_output_configuration_v1) data, true);
}

configure :: (config: *wlr_output_configuration_v1, only_test: bool) {
    count: u64;
    states := wlr_output_configuration_v1_build_state(config, *count);
    if !states {
        wlr_output_configuration_v1_send_failed(config);
        wlr_output_configuration_v1_destroy(config);
        return;
    }

    // An output that reconnected while off was never modeset, so enabling it asks for 0x0.
    for 0..cast(s64) count - 1 {
        state := *states[it].base;
        if state.enabled && state.mode_type == .WLR_OUTPUT_STATE_MODE_CUSTOM &&
           !state.custom_mode.width && !state.custom_mode.height {
            wlr_output_state_set_mode(state, wlr_output_preferred_mode(states[it].output));
        }
    }

    swapchains: wlr_output_swapchain_manager;
    wlr_output_swapchain_manager_init(*swapchains, server.backend);
    ok := wlr_output_swapchain_manager_prepare(*swapchains, states, count);

    if ok && !only_test {
        for 0..cast(s64) count - 1 {
            output := cast(*Output) states[it].output.data;
            if !output  continue;
            options: wlr_scene_output_state_options;
            options.swapchain = wlr_output_swapchain_manager_get_swapchain(*swapchains, states[it].output);
            options.color_transform = output.color_transform;
            if output.mirror.source {
                if !mirror_build_state(output, *states[it].base, options.swapchain)  ok = false;
            } else {
                if !wlr_scene_output_build_state(output.scene_output, *states[it].base, *options)  ok = false;
            }
        }
        ok = ok && wlr_backend_commit(server.backend, states, count);
        if ok {
            wlr_output_swapchain_manager_apply(*swapchains);
            place_outputs(config);
            update_mirrors();
        }
    }

    wlr_output_swapchain_manager_finish(*swapchains);
    for 0..cast(s64) count - 1  wlr_output_state_finish(*states[it].base);
    c_free(states);

    if ok  wlr_output_configuration_v1_send_succeeded(config);
    else   wlr_output_configuration_v1_send_failed(config);
    wlr_output_configuration_v1_destroy(config);

    on_layout_change(*server, null);
}

// Brings the layout in line with what was just committed.
place_outputs :: (config: *wlr_output_configuration_v1) {
    // wl_list_for_each is a C macro.
    probe: wlr_output_configuration_head_v1 = ---;
    link_offset := cast(*u8) *probe.link - cast(*u8) *probe;

    link := config.heads.next;
    while link != *config.heads {
        head := cast(*wlr_output_configuration_head_v1) (cast(*u8) link - link_offset);
        link = link.next;
        output := cast(*Output) head.state.output.data;
        if !output  continue;

        output.asleep = false;
        set_output_off(to_string(output.wlr.name), !head.state.enabled);
        if output.mirror.source {
            if head.state.enabled  continue;
            stop_mirroring(output, true);
        }
        if !head.state.enabled {
            disable_output(output);
        } else if !wlr_output_layout_get(server.output_layout, output.wlr) {
            place_output(output, true, head.state.x, head.state.y);
        } else if output.area.x != head.state.x || output.area.y != head.state.y {
            // Only when it moves: this marks the position as chosen by hand.
            wlr_output_layout_add(server.output_layout, output.wlr, head.state.x, head.state.y);
        }
    }
}
