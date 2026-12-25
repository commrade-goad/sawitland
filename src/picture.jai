// Adaptive sync and ICC color profiles, per monitor.

// Asks for adaptive sync in `state`, or turns it off again if the output refuses.
set_adaptive_sync :: (state: *wlr_output_state, wlr: *wlr_output, on: bool) {
    wlr_output_state_set_adaptive_sync_enabled(state, on);
    if on && !wlr_output_test_state(wlr, state) {
        log_error("% does not do adaptive sync.", to_string(wlr.name));
        wlr_output_state_set_adaptive_sync_enabled(state, false);
    }
}

// Loads `path` for the output; "" removes the profile.
set_color_profile :: (output: *Output, path: string) {
    transform: *wlr_color_transform;
    if path {
        // wlroots 0.20 only applies these in its Vulkan renderer, and needs lcms2.
        if !server.renderer.features.output_color_transform {
            log_error("Color profiles need the Vulkan renderer (WLR_RENDERER=vulkan).");
        } else {
            full := path;
            if begins_with(path, "~/")  full = tprint("%/%", environment("HOME"), slice(path, 2, path.count - 2));
            data, ok := read_entire_file(full, log_errors = false);
            if ok {
                transform = wlr_color_transform_init_linear_to_icc(data.data, xx data.count);
                free(data);
            }
            if !transform  log_error("Could not load the color profile %.", full);
        }
    }

    if output.color_transform  wlr_color_transform_unref(output.color_transform);
    output.color_transform = transform;

    // Damages the whole output, so all of it is drawn again with the new profile.
    wlr_scene_node_set_enabled(*output.background.node, false);
    wlr_scene_node_set_enabled(*output.background.node, output.area.width != 0);
}

// What wlr_scene needs to know for this output's frames.
scene_options :: (output: *Output) -> wlr_scene_output_state_options {
    options: wlr_scene_output_state_options;
    options.color_transform = output.color_transform;
    return options;
}
