// scale_filter, as sway has it: how buffers are sampled when an output's scale does
// not match theirs. wlroots keeps the filter on the buffer, so it is set before each
// frame on the buffers that mostly show on that output.

apply_scale_filter :: (output: *Output) {
    nearest := output.scale_filter == .NEAREST ||
               (output.scale_filter == .SMART && floor(output.wlr.scale) == output.wlr.scale);
    pass := Filter_Pass.{output.scene_output,
        ifx nearest then wlr_scale_filter_mode.WLR_SCALE_FILTER_NEAREST else .WLR_SCALE_FILTER_BILINEAR};
    wlr_scene_node_for_each_buffer(*server.scene.tree.node, set_filter, *pass);
}

// wlr_output_drm, declared here since the bindings have no backend/drm.h.
drm_wlroots :: #library,system "libwlroots-0.20";
wlr_output_is_drm          :: (output: *wlr_output) -> bool #c_call #foreign drm_wlroots;
wlr_drm_connector_add_mode :: (output: *wlr_output, mode: *Modeline) -> *wlr_output_mode #c_call #foreign drm_wlroots;

#scope_file

Filter_Pass :: struct {
    output: *wlr_scene_output;
    filter: wlr_scale_filter_mode;
}

set_filter :: (buffer: *wlr_scene_buffer, sx: s32, sy: s32, data: *void) #c_call {
    pass := cast(*Filter_Pass) data;
    // Does nothing, and damages nothing, if it is the filter already.
    if buffer.primary_output == pass.output  wlr_scene_buffer_set_filter_mode(buffer, pass.filter);
}
