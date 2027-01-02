// What (set :output ...) comes to for one of them.
Output_Settings :: struct {
    enabled       := true;
    master_factor: float = -1;  // -1 takes the :wm one.
    master_count:  int   = -1;  // The same.
    scale:     float = 1;
    layout:    Layout = .TILE;
    rotation:  s32;  // Degrees.
    flipped:   bool;
    transform: wl_output_transform = .NORMAL;  // From the two above.
    x: s32 = -1;
    y: s32 = -1;
    mirror: string;  // Name of the output to show instead of having its own picture.

    // See modes.jai. width 0 and modeline.clock 0 leave the mode to the monitor.
    width, height: s32;
    refresh:       s32;  // mHz, 0 for the fastest.
    custom_mode:   bool;
    modeline:      drmModeModeInfo;
    subpixel:      wl_output_subpixel;  // UNKNOWN leaves the monitor's own.
    scale_filter:  Scale_Filter;
    adaptive_sync: bool;
    hdr:           bool;    // See color.jai.
    icc:           string;  // Path of a color profile, see picture.jai.
}

View_Backup :: struct {
    view:          *View;  // Null once destroyed.
    tags:          u32;
    floating_rect: Rect;
}

Output_Backup :: struct {
    name:            string;  // Owns the table key, wlr frees its own with the output.
    tags:            u32    = 1;
    layout:          Layout;
    previous_tags:   u32    = 1;
    previous_layout: Layout = .FLOATING;
    mfact:           float;
    nmaster:         int;
    views:           [..] View_Backup;
}

Output :: struct {
    wlr:          *wlr_output;
    scene_output: *wlr_scene_output;
    background:   *wlr_scene_rect;
    fullscreen_background: *wlr_scene_rect;

    area:   Rect;  // Whole output, in layout coordinates.
    usable: Rect;  // What layer-shell exclusive zones leave over.

    tags:            u32    = 1;
    shown_tags:      u32;  // What the last transaction showed, to tell a tag switch.
    layout:          Layout;
    previous_tags:   u32    = 1;
    previous_layout: Layout = .FLOATING;
    mfact:           float;
    nmaster:         int;

    layer_surfaces:    [..] *Layer_Surface;
    lock_surface:      *wlr_session_lock_surface_v1;
    asleep:            bool;  // Turned off by output power management, but still in the layout.
    rule_stale:        bool;  // Its settings changed while it was off.
    power_off_timer:   *wl_event_source;
    power_off_pending: bool;
    mirror:            Mirror;
    scale_filter:      Scale_Filter;
    color_transform:   *wlr_color_transform;  // From the rule's ICC profile.
    workspaces:        Output_Workspaces;

    frame, request_state, destroy: Listener;
}

on_new_output :: (_: *Server, data: *void) {
    wlr := cast(*wlr_output) data;
    // A VR headset: it is lent to whoever asks, never used as a screen.
    if wlr.non_desktop {
        offer_for_lease(wlr);
        return;
    }
    if !wlr_output_init_render(wlr, server.allocator, server.renderer) {
        log_error("Could not set up rendering on output %.", to_string(wlr.name));
        return;
    }

    _, rule := output_settings(*config, to_string(wlr.name));
    // Some monitors disconnect when turned off and reconnect shortly after: leave those off.
    off := !rule.enabled || output_is_off(to_string(wlr.name));
    if !off  enable_output(wlr);

    output := New(Output);
    output.wlr = wlr;
    wlr.data   = output;
    // So that (dpms "on") finds it again.
    output.asleep = output_powered_off(to_string(wlr.name));

    output.mfact   = rule.master_factor;
    output.nmaster = rule.master_count;
    output.layout  = rule.layout;
    output.scale_filter = rule.scale_filter;
    output.previous_layout = ifx rule.layout == .FLOATING then Layout.TILE else Layout.FLOATING;

    color := config.root_color;
    output.background = wlr_scene_rect_create(server.layers[Scene_Layer.BACKGROUND], 0, 0, *color);

    black := config.fullscreen_color;
    output.fullscreen_background = wlr_scene_rect_create(server.layers[Scene_Layer.FULLSCREEN], 0, 0, *black);
    wlr_scene_node_lower_to_bottom(*output.fullscreen_background.node);
    wlr_scene_node_set_enabled(*output.fullscreen_background.node, false);

    listen(*output.frame,         *wlr.events.frame,         output, on_output_frame);
    listen(*output.request_state, *wlr.events.request_state, output, on_output_request_state);
    listen(*output.destroy,       *wlr.events.destroy,       output, on_output_destroy);

    array_add(*server.outputs, output);
    output.scene_output = wlr_scene_output_create(server.scene, wlr);
    // One that is still off joins the layout when it is turned on.
    if !off  add_to_layout(output);
    if rule.icc  set_color_profile(output, rule.icc);
    update_mirrors();
}

// Commits a mode along with the scale, transform and subpixel of the matching rule.
enable_output :: (wlr: *wlr_output) -> bool {
    state: wlr_output_state;
    wlr_output_state_init(*state);
    found, rule := output_settings(*config, to_string(wlr.name));
    output := cast(*Output) wlr.data;  // Null the first time.
    stale  := output && output.rule_stale;
    if found || stale {
        wlr_output_state_set_scale(*state, rule.scale);
        wlr_output_state_set_transform(*state, rule.transform);
        if rule.subpixel != .UNKNOWN  wlr_output_state_set_subpixel(*state, rule.subpixel);
    }
    wlr_output_state_set_enabled(*state, true);
    // Waking keeps the mode in use, unless the rule changed meanwhile.
    if !wlr.current_mode || stale {
        preferred := wlr_output_preferred_mode(wlr);
        // A mode the monitor refuses must not leave the screen black.
        if !(set_rule_mode(*state, wlr, rule) && wlr_output_test_state(wlr, *state)) && preferred {
            wlr_output_state_set_mode(*state, preferred);
            if !wlr_output_test_state(wlr, *state)  set_working_mode(*state, wlr, preferred);
        }
    }
    if stale || (found && rule.adaptive_sync)  set_adaptive_sync(*state, wlr, rule.adaptive_sync);
    committed := wlr_output_commit_state(wlr, *state);
    wlr_output_state_finish(*state);
    if committed && output  output.rule_stale = false;
    if !committed  log_error("Could not apply settings to output %.", to_string(wlr.name));
    return committed;
}

// As sway does when the preferred mode is refused, for one over a slow cable or dock, say:
// the first that works, else the preferred one stays.
set_working_mode :: (state: *wlr_output_state, wlr: *wlr_output, preferred: *wlr_output_mode) {
    // wl_list_for_each is a C macro.
    probe: wlr_output_mode = ---;
    link_offset := cast(*u8) *probe.link - cast(*u8) *probe;
    link := wlr.modes.next;
    while link != *wlr.modes {
        mode := cast(*wlr_output_mode) (cast(*u8) link - link_offset);
        link = link.next;
        wlr_output_state_set_mode(state, mode);
        if wlr_output_test_state(wlr, state)  return;
    }
    wlr_output_state_set_mode(state, preferred);
}

// The defaults, then what was set for every output, then for this one. `found` if
// anything was set at all.
output_settings :: (c: *Config, name: string) -> found: bool, settings: Output_Settings {
    found := false;
    s: Output_Settings;
    for level: 0..1 {
        if level && !name  break;
        wanted := ifx level then name else "";
        for c.outputs {
            if it.name != wanted  continue;
            found = true;
            if it.key == {
                case "position";   s.x, s.y = it.value.x, it.value.y;
                case "transform";  s.rotation = it.value.rotation;
                case "mode";       s.width, s.height, s.refresh, s.modeline = it.value.width, it.value.height, it.value.refresh, .{};
                case "modeline";   s.modeline, s.width = it.value.modeline, 0;
                case;              copy_field(*s, *it.value, replace(it.key, "-", "_",, temp));
            }
        }
    }
    s.transform = xx (s.rotation / 90 + (ifx s.flipped then 4 else 0));
    if s.master_factor < 0  s.master_factor = c.master_factor;
    if s.master_count < 0   s.master_count  = c.master_count;
    return found, s;
}

add_to_layout :: (output: *Output) {
    found, rule := output_settings(*config, to_string(output.wlr.name));
    manual := found && !(rule.x == -1 && rule.y == -1);
    place_output(output, manual, rule.x, rule.y);
}

// (set :output :enabled ...) changed.
set_output_enabled :: (output: *Output, enabled: bool) {
    if enabled {
        cancel_power_off_timer(output);
        output.asleep = false;
        set_output_off(to_string(output.wlr.name), false);
        output.rule_stale = true;  // Everything may have changed while it was off.
        if enable_output(output.wlr) && !wlr_output_layout_get(server.output_layout, output.wlr)  add_to_layout(output);
        return;
    }

    state: wlr_output_state;
    wlr_output_state_init(*state);
    wlr_output_state_set_enabled(*state, false);
    committed := wlr_output_commit_state(output.wlr, *state);
    wlr_output_state_finish(*state);
    if !committed {
        log_error("Could not disable output %.", to_string(output.wlr.name));
        return;
    }

    cancel_power_off_timer(output);
    output.asleep = false;
    set_output_off(to_string(output.wlr.name), false);
    if output.mirror.source  stop_mirroring(output, true);
    if wlr_output_layout_get(server.output_layout, output.wlr)  disable_output(output);
    output_manager_update();
}

// Adds an output to the layout, at a position of its own or wherever there is room.
place_output :: (output: *Output, manual: bool, x: s32, y: s32) {
    if !server.selected_output  server.selected_output = output;
    wlr_scene_node_set_enabled(*output.background.node, true);

    // Adding to the layout emits `change`, which places everything.
    layout_output: *wlr_output_layout_output;
    if manual  layout_output = wlr_output_layout_add(server.output_layout, output.wlr, x, y);
    else       layout_output = wlr_output_layout_add_auto(server.output_layout, output.wlr);
    wlr_scene_output_layout_add_output(server.scene_layout, layout_output, output.scene_output);
    on_layout_change(*server, null);

    // Views that lost their output while there was none.
    for server.views  if !it.output  view_set_output(it, output);
    restore_output_backup(output);
    arrange(output);
}

// Takes an output out of the layout, and everything on it somewhere else.
disable_output :: (output: *Output) {
    output.area   = .{};
    output.usable = .{};
    wlr_scene_node_set_enabled(*output.background.node, false);
    wlr_scene_node_set_enabled(*output.fullscreen_background.node, false);
    wlr_output_layout_remove(server.output_layout, output.wlr);
    move_off(output, true);
}

// Turns outputs on and off for wlopm and swayidle. They keep their place and their windows.
on_output_power_mode :: (_: *Server, data: *void) {
    event := cast(*wlr_output_power_v1_set_mode_event) data;
    output := cast(*Output) event.output.data;
    if !output  return;

    set_output_power(output, cast(u32) event.mode != 0);
}

// DPMS: the monitor goes dark and everything on it stays where it was.
set_output_power :: (output: *Output, on: bool) {
    if on {
        was_pending := output.power_off_pending;
        cancel_power_off_timer(output);
        if was_pending && !output.asleep && output.wlr.enabled {
            restore_dpms_focus();
            return;
        }
        if !enable_output(output.wlr)  return;
        finish_output_power(output, true);
        restore_dpms_focus();
        return;
    }

    if !output.wlr.enabled || output.power_off_pending  return;
    if !output.power_off_timer {
        output.power_off_timer = wl_event_loop_add_timer(server.event_loop, on_power_off_timer, output);
    }
    if !output.power_off_timer {
        commit_output_off(output);
        return;
    }
    output.power_off_pending = true;
    wl_event_source_timer_update(output.power_off_timer, DPMS_OFF_DELAY_MS);
}

on_output_frame :: (output: *Output, _: *void) {
    animations_step(output);
    if output.mirror.source {
        if output.mirror.needs_frame && output.wlr.enabled  mirror_repaint(output);
        reset_temporary_storage();
        return;
    }
    apply_scale_filter(output);
    if config.allow_tearing && output_wants_tearing(output)  commit_tearing(output);
    else {
        options := scene_options(output);
        if !wlr_scene_output_commit(output.scene_output, *options)  log_commit_failure(output);
    }

    // Sent even if nothing was drawn: a commit leaves no frame needed, and clients wait for this.
    now: Posix.timespec;
    Posix.clock_gettime(Posix.CLOCK_MONOTONIC, *now);
    wlr_scene_output_send_frame_done(output.scene_output, xx *now);

    reset_temporary_storage();
}

output_wants_tearing :: (output: *Output) -> bool {
    for server.views {
        if it.output != output || !it.fullscreen || !view_visible(it, output)  continue;
        if view_asks_tearing(it)  return true;
    }
    return false;
}

view_asks_tearing :: (view: *View) -> bool {
    hint := wlr_tearing_control_manager_v1_surface_hint_from_surface(server.tearing, view_surface(view));
    return hint == xx wp_tearing_control_v1_presentation_hint.ASYNC;
}

commit_tearing :: (output: *Output) {
    if !wlr_scene_output_needs_frame(output.scene_output)  return;

    state: wlr_output_state;
    wlr_output_state_init(*state);
    defer wlr_output_state_finish(*state);
    options := scene_options(output);
    if !wlr_scene_output_build_state(output.scene_output, *state, *options)  return;

    // Drivers refuse tearing for some commits, such as ones that also move a cursor plane.
    state.tearing_page_flip = true;
    if !wlr_output_test_state(output.wlr, *state)  state.tearing_page_flip = false;
    if !wlr_output_commit_state(output.wlr, *state)  log_commit_failure(output);
}

log_commit_failure :: (output: *Output) {
    log_error("Could not commit a frame on output %.", to_string(output.wlr.name));
}

// Nested backends resize their window through this.
on_output_request_state :: (output: *Output, data: *void) {
    event := cast(*wlr_output_event_request_state) data;
    if !wlr_output_commit_state(output.wlr, event.state) {
        log_error("Could not apply the requested state to output %.", to_string(output.wlr.name));
        return;
    }
    on_layout_change(*server, null);
}

on_output_destroy :: (output: *Output, _: *void) {
    if output.power_off_timer {
        wl_event_source_remove(output.power_off_timer);
        output.power_off_timer = null;
    }
    output.power_off_pending = false;
    unlisten(*output.frame, *output.request_state, *output.destroy);
    if output.scene_output {
        wlr_scene_output_destroy(output.scene_output);
        output.scene_output = null;
    }
    workspace_output_destroy(output); // from the ext-workspace-v1
    array_ordered_remove_by_value(*server.outputs, output);

    stop_mirroring(output, false);
    for server.outputs  if it.mirror.source == output  stop_mirroring(it, true);
    move_off(output, backup = output.area.width > 0);

    wlr_scene_node_destroy(*output.background.node);
    wlr_scene_node_destroy(*output.fullscreen_background.node);
    wlr_output_layout_remove(server.output_layout, output.wlr);
    array_reset(*output.layer_surfaces);
    if output.color_transform  wlr_color_transform_unref(output.color_transform);
    free(output);
    update_mirrors();
}

on_layout_change :: (_: *Server, _: *void) {
    for server.outputs {
        box: wlr_box;
        wlr_output_layout_get_box(server.output_layout, it.wlr, *box);
        if !box.width  continue;

        // Floating windows move with their output.
        dx := box.x - it.area.x;
        dy := box.y - it.area.y;
        if it.area.width && (dx || dy) {
            output := it;
            for server.views {
                if it.output != output  continue;
                it.floating_rect.x += dx;
                it.floating_rect.y += dy;
            }
        }

        it.area   = .{box.x, box.y, box.width, box.height};
        it.usable = it.area;

        wlr_scene_node_set_position(*it.background.node, box.x, box.y);
        wlr_scene_rect_set_size(it.background, box.width, box.height);
        wlr_scene_node_set_position(*it.fullscreen_background.node, box.x, box.y);
        wlr_scene_rect_set_size(it.fullscreen_background, box.width, box.height);

        arrange_layer_surfaces(it);
        arrange(it);
    }
    map_input_to_outputs();
    lock_layout_changed();
    output_manager_update();
}

output_at :: (x: float64, y: float64) -> *Output {
    wlr := wlr_output_layout_output_at(server.output_layout, x, y);
    return ifx wlr then cast(*Output) wlr.data else null;
}

// Remembers which outputs were turned off, to keep them that way across reconnects.
// `powered_off` for DPMS, as opposed to an output that was disabled.
set_output_off :: (name: string, off: bool, powered_off := false) {
    for * outputs_off {
        if it.name != name  continue;
        if off {
            it.powered_off = powered_off;
        } else {
            free(it.name);
            remove it;
        }
        return;
    }
    if off  array_add(*outputs_off, .{copy_string(name), powered_off});
}

output_is_off :: (name: string) -> bool {
    for outputs_off  if it.name == name  return true;
    return false;
}

output_powered_off :: (name: string) -> bool {
    for outputs_off  if it.name == name  return it.powered_off;
    return false;
}


arrange :: (output: *Output) {
    if !output  return;

    tiled: [..] *View;
    tiled.allocator = temp;

    for view: server.views {
        if view.output != output  continue;

        // Showing, hiding and layering happen when the transaction is applied.
        visible := view_visible(view, output);
        set_suspended(view, !visible && !being_captured(view));
        if !visible  continue;

        set_bounds(view, output);
        set_tiled(view, !is_floating(view));

        if view.fullscreen {
            view_set_rect(view, output.area);
        } else if is_floating(view) {
            view_set_rect(view, view.floating_rect);
        } else {
            array_add(*tiled, view);
        }
    }

    rects := NewArray(tiled.count, Rect,, temp);
    if output.layout == .MONOCLE  monocle(output.usable, rects, config.gap);
    else                          tile(output.usable, rects, output.nmaster, output.mfact, config.gap);

    for tiled  view_set_rect(it, rects[it_index]);

    transaction_schedule();
    print_status();
}


output_backups: Table(string, Output_Backup);

#scope_file

// Delay the blocking DRM off-commit so quick key taps deliver their release first.
DPMS_OFF_DELAY_MS : s32 : 250;
dpms_cleared_focus: bool;

cancel_power_off_timer :: (output: *Output) {
    output.power_off_pending = false;
    if output.power_off_timer  wl_event_source_timer_update(output.power_off_timer, 0);
}

on_power_off_timer :: (data: *void) -> s32 #c_call {
    push_context callback_context {
        output := cast(*Output) data;
        if output.power_off_pending {
            output.power_off_pending = false;
            if output.wlr.enabled  commit_output_off(output);
        }
        reset_temporary_storage();
    }
    return 0;
}

commit_output_off :: (output: *Output) {
    // Cancel client-side key repeat before a slow DRM power-off stalls the event loop.
    if !server.locked && server.seat.keyboard_state.focused_surface && any_seat_key_held() {
        wlr_seat_keyboard_notify_clear_focus(server.seat);
        wl_display_flush_clients(server.display);
        dpms_cleared_focus = true;
    }

    state: wlr_output_state;
    wlr_output_state_init(*state);
    wlr_output_state_set_enabled(*state, false);
    committed := wlr_output_commit_state(output.wlr, *state);
    wlr_output_state_finish(*state);
    if !committed {
        restore_dpms_focus();
        return;
    }
    finish_output_power(output, false);
}

finish_output_power :: (output: *Output, on: bool) {
    set_output_off(to_string(output.wlr.name), !on, powered_off = true);
    output.asleep = !on;

    if output.mirror.source {
        wlr_output_schedule_frame(output.wlr);
        output.mirror.needs_frame = true;
    } else if on && !wlr_output_layout_get(server.output_layout, output.wlr) {
        add_to_layout(output);
    } else {
        on_layout_change(*server, null);
    }
    if on  apply_hdr(output);
}

any_seat_key_held :: () -> bool {
    for keyboards  if it.seat_keys.count > 0  return true;
    return false;
}

restore_dpms_focus :: () {
    if !dpms_cleared_focus  return;
    dpms_cleared_focus = false;
    if server.locked || server.seat.keyboard_state.focused_surface  return;
    if server.focused_layer {
        send_keyboard_enter(server.focused_layer.wlr.surface);
        return;
    }
    view := focused_view();
    if view && view.mapped  send_keyboard_enter(view_surface(view));
}

// The outputs that were turned off, kept while they are disconnected.
Output_Off :: struct { name: string; powered_off: bool; }
outputs_off: [..] Output_Off;

// Hands an output's surfaces and views over to another one.
move_off :: (output: *Output, backup := false) {
    if backup  save_output_backup(output);

    fallback: *Output;
    for server.outputs  if it != output && !it.mirror.source && it.area.width { fallback = it; break; }
    if !fallback {
        for server.outputs  if it != output && !it.mirror.source { fallback = it; break; }
    }
    if server.selected_output == output  server.selected_output = fallback;

    for output.layer_surfaces {
        it.output = null;
        wlr_layer_surface_v1_destroy(it.wlr);
    }
    output.layer_surfaces.count = 0;
    for server.views  if it.output == output  view_set_output(it, fallback);

    if fallback  arrange(fallback);
    focus_top();
}

save_output_backup :: (output: *Output) {
    name := to_string(output.wlr.name);
    found, old := table_find(*output_backups, name);
    backup := Output_Backup.{
        name            = ifx found then old.name else copy_string(name),
        tags            = output.tags,
        layout          = output.layout,
        previous_tags   = output.previous_tags,
        previous_layout = output.previous_layout,
        mfact           = output.mfact,
        nmaster         = output.nmaster,
    };
    if found  array_reset(*old.views);

    for view: server.views {
        // One that only visits, because its own output went away first, stays in that backup.
        if view.output != output || view_in_backup(view)  continue;
        array_add(*backup.views, .{view, view.tags, view.floating_rect});
    }
    table_set(*output_backups, backup.name, backup);
    log("saved % view(s) of %\n", backup.views.count, name);
}

// Call only once the output is in the layout.
restore_output_backup :: (output: *Output) {
    found, backup := table_find(*output_backups, to_string(output.wlr.name));
    if !found  return;
    table_remove(*output_backups, backup.name);

    output.tags            = backup.tags;
    output.layout          = backup.layout;
    output.previous_tags   = backup.previous_tags;
    output.previous_layout = backup.previous_layout;
    output.mfact           = backup.mfact;
    output.nmaster         = backup.nmaster;

    for backup.views {
        if !it.view  continue;
        view_set_output(it.view, output);
        it.view.tags          = it.tags;
        it.view.floating_rect = it.floating_rect;
    }
    log("restored % view(s) of %\n", backup.views.count, to_string(output.wlr.name));
    array_reset(*backup.views);
    free(backup.name);

    // The views may have come from another output.
    for server.outputs  arrange(it);
    focus_top();
}

view_in_backup :: (view: *View) -> bool {
    for output_backups  for saved: it.views  if saved.view == view  return true;
    return false;
}

#import "Hash_Table";
