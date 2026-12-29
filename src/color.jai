// Color management and HDR, after sway. Both need the Vulkan renderer.

// Lets applications say what color space their surfaces are in (color-management-v1 and
// color-representation-v1); wlr_scene does the conversion.
color_init :: () {
    wlr_color_representation_manager_v1_create_with_renderer(server.display, 1, server.renderer);
    if !server.renderer.features.input_color_transform  return;

    intents := wp_color_manager_v1_render_intent.[.WP_COLOR_MANAGER_V1_RENDER_INTENT_PERCEPTUAL];
    options: wlr_color_manager_v1_options;
    options.features.parametric = true;
    options.features.set_mastering_display_primaries = true;
    options.render_intents     = intents.data;
    options.render_intents_len = intents.count;

    transfers_len, primaries_len: u64;
    transfers := wlr_color_manager_v1_transfer_function_list_from_renderer(server.renderer, *transfers_len);
    primaries := wlr_color_manager_v1_primaries_list_from_renderer(server.renderer, *primaries_len);
    options.transfer_functions     = transfers;
    options.transfer_functions_len = transfers_len;
    options.primaries              = primaries;
    options.primaries_len          = primaries_len;

    manager := wlr_color_manager_v1_create(server.display, 2, *options);
    color_free(transfers);
    color_free(primaries);
    if manager  wlr_scene_set_color_manager_v1(server.scene, manager);
    else        log_error("Could not set up color management.");
}

// Puts the output into HDR (BT.2020, PQ, 10 bit) or takes it out, to match its rule.
apply_hdr :: (output: *Output) {
    if !output.scene_output || !output.wlr.enabled  return;
    _, rule := output_settings(*config, to_string(output.wlr.name));
    want := rule.hdr && !rule.icc;  // A profile describes the screen in SDR.
    if want == (output.wlr.image_description != null)  return;

    if want && !((output.wlr.supported_primaries & xx wlr_color_named_primaries.WLR_COLOR_NAMED_PRIMARIES_BT2020) &&
                 (output.wlr.supported_transfer_functions & xx wlr_color_transfer_function.WLR_COLOR_TRANSFER_FUNCTION_ST2084_PQ) &&
                 server.renderer.features.output_color_transform) {
        log_error("% cannot do HDR: it needs an HDR monitor on DRM and the Vulkan renderer.", to_string(output.wlr.name));
        return;
    }

    // Everything has to be drawn again in the new color space.
    wlr_scene_node_set_enabled(*output.background.node, false);
    wlr_scene_node_set_enabled(*output.background.node, output.area.width != 0);

    // 10 bits, or 8 where that is refused.
    for format: u32.[ifx want then DRM_FORMAT_XRGB2101010 else DRM_FORMAT_XRGB8888, DRM_FORMAT_XRGB8888] {
        state: wlr_output_state;
        wlr_output_state_init(*state);
        defer wlr_output_state_finish(*state);

        description: wlr_output_image_description;
        description.primaries         = .WLR_COLOR_NAMED_PRIMARIES_BT2020;
        description.transfer_function = .WLR_COLOR_TRANSFER_FUNCTION_ST2084_PQ;
        wlr_output_state_set_image_description(*state, ifx want then *description else null);
        wlr_output_state_set_render_format(*state, format);

        // Built through the scene, so that it sets up the conversion.
        options := scene_options(output);
        if wlr_scene_output_build_state(output.scene_output, *state, *options) &&
           wlr_output_commit_state(output.wlr, *state)  return;
    }
    log_error("Could not change HDR on %.", to_string(output.wlr.name));
}

#scope_file

DRM_FORMAT_XRGB8888    :: cast(u32) 0x3432_5258;  // "XR24"
DRM_FORMAT_XRGB2101010 :: cast(u32) 0x3033_5258;  // "XR30"

color_libc :: #system_library "libc";
color_free :: (memory: *void) -> void #foreign color_libc "free";
