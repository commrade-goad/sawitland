// Output mirroring, as sway's `output mirror` does it: a mirror leaves the layout, so it
// has no windows, and shows its source's finished frames scaled to fit.

Mirror :: struct {
    source: *Output;
    // The source's latest frame, what to wait for before reading it, and how it is laid out.
    buffer:    *wlr_buffer;
    timeline:  *wlr_drm_syncobj_timeline;
    point:     u64;
    transform: wl_output_transform;
    width, height: s32;
    needs_frame: bool;
    commit: Listener;
}

// Brings every output in line with its settings and with what is connected.
update_mirrors :: () {
    for server.outputs {
        if it.mirror.source && it.mirror.source != wanted_source(it)  stop_mirroring(it, true);
    }
    // Includes the ones whose source has just gone.
    for server.outputs {
        if it.mirror.source || output_is_off(to_string(it.wlr.name))  continue;
        _, settings := output_settings(*config, to_string(it.wlr.name));
        if !settings.enabled  continue;
        if !wlr_output_layout_get(server.output_layout, it.wlr)  add_to_layout(it);
    }
    for server.outputs {
        source := wanted_source(it);
        if source && !it.mirror.source  start_mirroring(it, source);
        if it.mirror.source  schedule_mirror(it);
    }
    output_manager_update();
    print_status();
    for server.outputs  apply_hdr(it);  // Every path that changes an output ends here.
}

// `restore` is false for an output on its way out, which needs nothing back.
stop_mirroring :: (output: *Output, restore: bool) {
    source := output.mirror.source;
    if !source  return;

    wlr_output_lock_attach_render(source.wlr, false);
    wlr_output_lock_software_cursors(source.wlr, false);
    unlisten(*output.mirror.commit);
    drop_frame(output);
    output.mirror.source = null;
    if restore  output.scene_output = wlr_scene_output_create(server.scene, output.wlr);
}

mirror_repaint :: (output: *Output) {
    output.mirror.needs_frame = false;

    state: wlr_output_state;
    wlr_output_state_init(*state);
    defer wlr_output_state_finish(*state);
    if !mirror_build_state(output, *state, null)  return;
    if !wlr_output_commit_state(output.wlr, *state) {
        log_error("Could not show a frame on mirror %.", to_string(output.wlr.name));
    }
}

// Draws the stored frame into `state`, centred, with black bars where the shapes differ.
mirror_build_state :: (output: *Output, state: *wlr_output_state, swapchain: *wlr_swapchain) -> bool {
    wlr := output.wlr;
    enabled := wlr.enabled;
    if state.committed & cast(u32) wlr_output_state_field.WLR_OUTPUT_STATE_ENABLED  enabled = state.enabled;
    if !enabled  return true;

    if !swapchain {
        if !wlr_output_configure_primary_swapchain(wlr, state, *wlr.swapchain)  return false;
        swapchain = wlr.swapchain;
    }
    buffer := wlr_swapchain_acquire(swapchain);
    if !buffer  return false;
    defer wlr_buffer_unlock(buffer);

    pass_options: wlr_buffer_pass_options;
    pass_options.color_transform = output.color_transform;
    pass := wlr_renderer_begin_buffer_pass(server.renderer, buffer, *pass_options);
    if !pass  return false;

    background: wlr_render_rect_options;
    background.box        = .{0, 0, buffer.width, buffer.height};
    background.color.a    = 1;
    background.blend_mode = .WLR_RENDER_BLEND_MODE_NONE;
    wlr_render_pass_add_rect(pass, *background);

    mirror := *output.mirror;
    texture: *wlr_texture;
    if mirror.buffer  texture = wlr_texture_from_buffer(server.renderer, mirror.buffer);
    defer if texture  wlr_texture_destroy(texture);

    if texture && mirror.width > 0 && mirror.height > 0 {
        transform := wlr.transform;
        if state.committed & cast(u32) wlr_output_state_field.WLR_OUTPUT_STATE_TRANSFORM  transform = state.transform;

        // The mirror's size the way up it is seen.
        width, height := buffer.width, buffer.height;
        if (cast(u32) transform) & 1  width, height = height, width;  // The quarter turns are odd.

        fit := min(cast(float64) width / mirror.width, cast(float64) height / mirror.height);
        box: wlr_box;
        box.width  = min(cast(s32) (mirror.width  * fit + 0.5), width);
        box.height = min(cast(s32) (mirror.height * fit + 0.5), height);
        box.x = (width  - box.width)  / 2;
        box.y = (height - box.height) / 2;

        options: wlr_render_texture_options;
        options.texture = texture;
        // An HDR source's frames are PQ, which has to be said for them to be converted.
        bt2020: wlr_color_primaries;
        if output.mirror.source.wlr.image_description {
            wlr_color_primaries_from_named(*bt2020, .WLR_COLOR_NAMED_PRIMARIES_BT2020);
            options.transfer_function = .WLR_COLOR_TRANSFER_FUNCTION_ST2084_PQ;
            options.primaries         = *bt2020;
        }
        wlr_box_transform(*options.dst_box, *box, wlr_output_transform_invert(transform), width, height);
        // The frame has the source's transform applied: undone first, then ours.
        options.transform   = wlr_output_transform_compose(wlr_output_transform_invert(mirror.transform), transform);
        options.filter_mode = ifx output.scale_filter == .NEAREST
            then wlr_scale_filter_mode.WLR_SCALE_FILTER_NEAREST else .WLR_SCALE_FILTER_BILINEAR;
        options.blend_mode  = .WLR_RENDER_BLEND_MODE_NONE;
        if server.renderer.features.timeline {
            options.wait_timeline = mirror.timeline;
            options.wait_point    = mirror.point;
        }
        wlr_render_pass_add_texture(pass, *options);
    }

    if !wlr_render_pass_submit(pass)  return false;
    wlr_output_state_set_buffer(state, buffer);
    return true;
}

#scope_file

// The output this one should mirror now, or null. There are no chains of mirrors.
wanted_source :: (output: *Output) -> *Output {
    if output_is_off(to_string(output.wlr.name))  return null;
    name := configured_source(output);
    if !name  return null;

    for server.outputs {
        if to_string(it.wlr.name) != name  continue;
        if configured_source(it) || !wlr_output_layout_get(server.output_layout, it.wlr)  break;
        return it;
    }
    return null;
}

// A setting for every output that mirrors one of them leaves that one alone.
configured_source :: (output: *Output) -> string {
    _, rule := output_settings(*config, to_string(output.wlr.name));
    if !rule.enabled || rule.mirror == to_string(output.wlr.name)  return "";
    return rule.mirror;
}

start_mirroring :: (output: *Output, source: *Output) {
    output.mirror.source = source;  // Set first, so its windows are not handed back to it.
    disable_output(output);
    // A mirror is drawn without color conversion, so it cannot stay in HDR.
    if output.wlr.enabled && output.wlr.image_description {
        state: wlr_output_state;
        wlr_output_state_init(*state);
        wlr_output_state_set_image_description(*state, null);
        wlr_output_commit_state(output.wlr, *state);
        wlr_output_state_finish(*state);
    }
    // It draws the source's frames, not the scene.
    wlr_scene_output_destroy(output.scene_output);
    output.scene_output = null;

    listen(*output.mirror.commit, *source.wlr.events.commit, output, on_source_commit);
    // Frames must be composited whole, cursor included: a scanned out client buffer may
    // not cover the output, and a hardware cursor is not part of the frame.
    wlr_output_lock_attach_render(source.wlr, true);
    wlr_output_lock_software_cursors(source.wlr, true);
    wlr_output_update_needs_frame(source.wlr);
}

schedule_mirror :: (output: *Output) {
    output.mirror.needs_frame = true;
    wlr_output_schedule_frame(output.wlr);
}

drop_frame :: (output: *Output) {
    mirror := *output.mirror;
    if mirror.buffer    wlr_buffer_unlock(mirror.buffer);
    if mirror.timeline  wlr_drm_syncobj_timeline_unref(mirror.timeline);
    mirror.buffer   = null;
    mirror.timeline = null;
}

on_source_commit :: (output: *Output, data: *void) {
    event := cast(*wlr_output_event_commit) data;
    state := event.state;

    // A source that is powered off shows nothing, and neither does its mirror.
    off := (state.committed & cast(u32) wlr_output_state_field.WLR_OUTPUT_STATE_ENABLED) && !state.enabled;
    if !off && !((state.committed & cast(u32) wlr_output_state_field.WLR_OUTPUT_STATE_BUFFER) && state.buffer)  return;

    drop_frame(output);
    if !off {
        mirror := *output.mirror;
        // Locked, the source's swapchain leaves it alone.
        mirror.buffer = wlr_buffer_lock(state.buffer);
        if (state.committed & cast(u32) wlr_output_state_field.WLR_OUTPUT_STATE_WAIT_TIMELINE) && state.wait_timeline {
            mirror.timeline = wlr_drm_syncobj_timeline_ref(state.wait_timeline);
            mirror.point    = state.wait_point;
        }
        mirror.transform = event.output.transform;
        wlr_output_effective_resolution(event.output, *mirror.width, *mirror.height);
    }
    schedule_mirror(output);
}
