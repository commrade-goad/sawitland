// What (set :window ...) said for one selector. Only the keys in `given` count.
Window_Rule :: struct {
    app_id:   string;
    title:    string;
    given:    Window_Keys;
    tags:     u32;
    floating: bool;
    sticky:   bool;    // Shown on every tag of its output.
    output:   string;
    inhibit_idle: Inhibit_Idle;
    border_width: s32;
    animate:      bool;
    open_style:   Animation_Style;
    // Those of `tag` given by name, looked up when a window opens.
    tag_names:      [MAX_RULE_TAG_NAMES] string;
    tag_name_count: int;
}

// NOTE: This is used only for the rule args so you can only define
//       up to MAX_RULE_TAG_NAMES on single set rule call on JLisp.
//       This is arbitary and can be refactored to use dynarray.
MAX_RULE_TAG_NAMES :: 8;

// In the order of WINDOW_KEYS.
Window_Keys :: enum_flags u32 { FLOATING; STICKY; TAG; OUTPUT; BORDER_WIDTH; INHIBIT_IDLE; ANIMATE; OPEN_STYLE; }

// sway's inhibit_idle. UNSET leaves what an earlier rule said.
Inhibit_Idle :: enum { UNSET; NONE; OPEN; VISIBLE; FOCUS; FULLSCREEN; }

// xdg_toplevel versions; these are C macros, so the bindings don't have them.
TILED_SINCE_VERSION           :: 2;
BOUNDS_SINCE_VERSION          :: 4;
WM_CAPABILITIES_SINCE_VERSION :: 5;
SUSPENDED_SINCE_VERSION       :: 6;

// What the rules have done to a window. A new title runs them again, and this keeps that from
// redoing what the user has since undone, as sway runs each rule only once.
Ruled :: struct {
    floating, sticky: bool;
    output:           *Output;  // Only compared, as it may be gone.
    tags:             u32;
}

View :: struct {
    #as using owner: Owner;

    toplevel:   *wlr_xdg_toplevel;      // Null for X11 windows.
    x11:        *wlr_xwayland_surface;  // Null for Wayland ones.
    unmanaged:  bool;                   // An X11 menu or tooltip: not tiled, not in server.views.
    decoration: *wlr_xdg_toplevel_decoration_v1;

    tree:         *wlr_scene_tree;  // Borders plus surface.
    surface:      *wlr_scene_tree;  // The xdg surface and its popups.
    borders:      [4] *wlr_scene_rect;
    border_color: [4] float;

    output:        *Output;
    tags:          u32;
    rect:          Rect;  // Outer rectangle, borders included.
    floating_rect: Rect;

    mapped, floating, fullscreen: bool;
    urgent:                       bool;
    sticky:                       bool;
    ruled:                        Ruled;

    inhibit_idle: Inhibit_Idle;  // From the rules; the client's own inhibitors are apart.
    border_width: s32 = -1;      // From the rules, -1 takes the setting.
    foreign:      *wlr_ext_foreign_toplevel_handle_v1;
    taskbar:      *Taskbar_Handle;

    // A scene holding only this window, for sharing it on its own.
    capture_scene:   *wlr_scene;
    capture_surface: *wlr_scene_tree;
    capture_source:  *wlr_ext_image_capture_source_v1;

    // Transaction state, see transaction.jai. `rect` is where the view is going.
    current:       Rect;             // What is on screen now.
    resize_serial: u32;              // Nonzero while waiting for a buffer with the new size.
    late_serial:   u32;              // One that was not waited for and may still be in flight.
    snapshot:      *wlr_scene_node;  // The old contents, shown in place of `surface`.
    on_screen:     bool;             // Whether the last transaction showed it.
    motion:        Motion;           // See animation.jai.

    map, unmap, commit, destroy:                                        Listener;
    request_move, request_resize, request_maximize, request_fullscreen: Listener;
    decoration_mode, decoration_destroy:                                Listener;
    set_title, set_app_id:                                              Listener;
    // X11 only.
    associate, dissociate, set_hints, set_geometry, request_activate:      Listener;
    request_configure, request_minimize, request_close, override_redirect: Listener;
}

on_new_toplevel :: (_: *Server, data: *void) {
    toplevel := cast(*wlr_xdg_toplevel) data;

    view := New(View);
    view.kind     = .VIEW;
    view.toplevel = toplevel;

    view.border_color        = config.border_normal;
    view.tree                = wlr_scene_tree_create(server.layers[Scene_Layer.TILE]);
    for * view.borders  it.* = wlr_scene_rect_create(view.tree, 0, 0, *view.border_color);
    view.surface             = wlr_scene_xdg_surface_create(view.tree, toplevel.base);
    view.tree.node.data      = view;
    toplevel.base.data       = view.surface;  // Popups look up their parent tree here.


    wlr_scene_node_set_enabled(*view.tree.node, false);

    surface := toplevel.base.surface;
    listen(*view.map,     *surface.events.map,     view, on_view_map);
    listen(*view.unmap,   *surface.events.unmap,   view, on_view_unmap);
    listen(*view.commit,  *surface.events.commit,  view, on_view_commit);
    listen(*view.destroy, *toplevel.events.destroy, view, on_view_destroy);

    listen(*view.set_title,  *toplevel.events.set_title,  view, on_view_renamed);
    listen(*view.set_app_id, *toplevel.events.set_app_id, view, on_view_renamed);

    listen(*view.request_move,       *toplevel.events.request_move,       view, on_request_move);
    listen(*view.request_resize,     *toplevel.events.request_resize,     view, on_request_resize);
    listen(*view.request_maximize,   *toplevel.events.request_maximize,   view, on_request_maximize);
    listen(*view.request_fullscreen, *toplevel.events.request_fullscreen, view, on_request_fullscreen);
}

on_view_commit :: (view: *View, _: *void) {
    if view.toplevel.base.initial_commit {
        // A guess at where the view will map, so its first buffer already has the right scale.
        output := initial_output(view);
        if output {
            surface := view.toplevel.base.surface;
            wlr_fractional_scale_v1_notify_scale(surface, output.wlr.scale);
            wlr_surface_set_preferred_buffer_scale(surface, cast(s32) ceil(output.wlr.scale));
            set_bounds(view, output);
        }
        if !initial_floating(view, output)  set_tiled(view, true);

        wlr_xdg_toplevel_set_wm_capabilities(view.toplevel, xx wlr_xdg_toplevel_wm_capabilities.FULLSCREEN);
        set_server_side_decoration(view);
        wlr_xdg_toplevel_set_size(view.toplevel, 0, 0);
        return;
    }
    if !view.mapped  return;

    serial := view.toplevel.base.current.configure_serial;
    if view.late_serial && serial >= view.late_serial {
        // What is under the pointer may change once the scene has handled this commit.
        view.late_serial = 0;
        wl_event_loop_add_idle(server.event_loop, on_refocus_idle, null);
    }
    transaction_commit(view, view.resize_serial && serial >= view.resize_serial);

    // Nothing is pending, so the commit can be shown as it is.
    if view.resize_serial || view.snapshot || !rect_equal(view.rect, view.current)  return;

    if is_floating(view) && !view.fullscreen && !view.late_serial && server.grab.view != view {
        // Floating clients choose their own size.
        geometry := view.toplevel.base.geometry;
        view.rect.width  = geometry.width  + 2 * border_width_of(view);
        view.rect.height = geometry.height + 2 * border_width_of(view);
        view.floating_rect.width  = view.rect.width;
        view.floating_rect.height = view.rect.height;
    }
    view_apply(view, animate = !(is_floating(view) && !view.fullscreen));
}

on_view_map :: (view: *View, _: *void) {
    view.mapped = true;
    if view.x11 {
        x11_create_nodes(view);
        if view.unmanaged {
            x11_map_unmanaged(view);
            return;
        }
    }
    view.output = server.selected_output;
    view.tags   = ifx view.output then view.output.tags else 1;

    parent := view_parent(view);
    if parent {
        view.output = parent.output;
        view.tags   = parent.tags;
    }
    view.floating = wants_floating(view);
    if !parent  apply_rules(view);
    apply_border_rules(view);
    // A player or game started on a particular monitor, which wins over the rules.
    if view.toplevel && view.toplevel.requested.fullscreen {
        target := fullscreen_target(view.toplevel.requested.fullscreen_output);
        if target && target != view.output {
            view.output = target;
            view.tags   = target.tags;
        }
    }

    geometry := view_geometry(view);
    width    := geometry.width  + 2 * border_width_of(view);
    height   := geometry.height + 2 * border_width_of(view);
    area: Rect;
    if view.output  area = view.output.usable;
    view.floating_rect = .{area.x + (area.width - width) / 2, area.y + (area.height - height) / 2, width, height};
    view.rect = view.floating_rect;

    for server.views {
        if it != parent && it.fullscreen && view_visible(it, view.output) && (it.tags & view.tags) {
            view_set_fullscreen(it, false);
        }
    }

    array_insert_at(*server.views, view, 0);
    array_add(*server.focus_stack, view);
    foreign_toplevel_create(view);
    taskbar_add(view);
    // The node stays disabled until the transaction shows it at its new size.
    if view_wants_fullscreen(view) {
        view.fullscreen = true;
        view_tell_fullscreen(view, true);
    }

    // A rule may have sent it to a tag that is not on screen.
    if view_visible(view, view.output)  focus_view(view);
    arrange(view.output);
}

// Unlike the other rules these reach dialogs too, which is where an unwanted border shows.
apply_border_rules :: (view: *View) {
    rule := window_settings(view);
    view.border_width = ifx rule.given & .BORDER_WIDTH then rule.border_width else -1;
}

// What the window has outside fullscreen.
border_width_of :: (view: *View) -> s32 {
    return ifx view.border_width >= 0 then view.border_width else config.border_width;
}

// What is around it now.
view_border :: (view: *View) -> s32 {
    return ifx view.fullscreen then 0 else border_width_of(view);
}

// Every matching rule, a later one winning over an earlier one key by key.
window_settings :: (view: *View) -> Window_Rule {
    result: Window_Rule;
    for config.windows {
        if !rule_matches(it, view)  continue;
        result.given |= it.given;
        if it.given & .FLOATING      result.floating     = it.floating;
        if it.given & .STICKY        result.sticky       = it.sticky;
        if it.given & .TAG {
            result.tags           = it.tags;
            result.tag_names      = it.tag_names;
            result.tag_name_count = it.tag_name_count;
        }
        if it.given & .OUTPUT        result.output       = it.output;
        if it.given & .BORDER_WIDTH  result.border_width = it.border_width;
        if it.given & .INHIBIT_IDLE  result.inhibit_idle = it.inhibit_idle;
        if it.given & .ANIMATE       result.animate      = it.animate;
        if it.given & .OPEN_STYLE    result.open_style   = it.open_style;
    }
    return result;
}

// True if the window was moved or changed in a way that needs arranging.
apply_rules :: (view: *View) -> bool {
    rule   := window_settings(view);
    before := view.ruled;
    view.inhibit_idle = rule.inhibit_idle;

    if rule.floating && !view.ruled.floating {
        view.ruled.floating = true;
        if !view.floating {
            view.floating = true;
            if !view.fullscreen  view.floating_rect = view.rect;
        }
    }
    if rule.sticky && !view.ruled.sticky {
        view.ruled.sticky = true;
        view.sticky       = true;
    }

    moved  := false;
    output := rule_output(rule);
    if output && output != view.ruled.output {
        view.ruled.output = output;
        moved = output != view.output;
        if moved  view_set_output(view, output);
    }

    tags := rule.tags;
    name := ifx view.output then to_string(view.output.wlr.name) else "";
    for 0..rule.tag_name_count - 1 {
        tag := tag_by_name(*config, name, rule.tag_names[it]);
        if tag  tags |= cast(u32) 1 << cast(u32) (tag - 1);
    }
    // Moving resets the tags, so they are set again then.
    if rule.given & .TAG && tags && (moved || tags != view.ruled.tags) {
        view.ruled.tags = tags;
        view.tags       = tags;
    }

    return view.ruled.floating != before.floating || view.ruled.sticky != before.sticky ||
           view.ruled.output != before.output || view.ruled.tags != before.tags;
}

// Null if the rule names none, or one that cannot hold windows.
rule_output :: (rule: Window_Rule) -> *Output {
    if !(rule.given & .OUTPUT)  return null;
    for server.outputs  if to_string(it.wlr.name) == rule.output && !it.mirror.source  return it;
    return null;
}

on_view_unmap :: (view: *View, _: *void) {
    view.mapped = false;
    if view.unmanaged {
        x11_unmap_unmanaged(view);
        return;
    }
    if server.grab.view == view  end_grab();
    foreign_toplevel_destroy(view);
    taskbar_remove(view);

    // Keep showing the view until the others have redrawn into its space.
    stop_animations(view);
    // wlroots has already hidden the surface, which would leave only the borders to copy.
    if !view.snapshot  wlr_scene_node_set_enabled(content_node(view), true);
    ghost := snapshot(*view.tree.node, view.tree.node.parent);
    if ghost {
        ghost.data = ifx can_animate(view) then cast(*void) view.output else null;
        array_add(*server.ghosts, ghost);
    }
    view.on_screen = false;
    drop_snapshot(view);
    view.resize_serial = 0;
    view.late_serial   = 0;
    view.current       = .{};

    array_ordered_remove_by_value(*server.views,       view);
    array_ordered_remove_by_value(*server.focus_stack, view);
    wlr_scene_node_set_enabled(*view.tree.node, false);
    // An X11 window can get another surface later, so its nodes are made again on map.
    if view.x11  destroy_nodes(view);

    focus_top();
    arrange(view.output);
}

on_view_destroy :: (view: *View, _: *void) {
    unlisten(*view.map, *view.unmap, *view.commit, *view.destroy);
    unlisten(*view.request_move, *view.request_resize, *view.request_maximize, *view.request_fullscreen);
    unlisten(*view.decoration_mode, *view.decoration_destroy);
    unlisten(*view.set_title, *view.set_app_id);
    unlisten(*view.associate, *view.dissociate, *view.set_hints, *view.set_geometry,
             *view.request_activate, *view.request_configure);
    unlisten(*view.request_minimize, *view.request_close, *view.override_redirect);
    if view.x11  view.x11.data = null;

    for * output_backups  for *it.views  if it.view == view  it.view = null;

    destroy_nodes(view);
    free(view);
}

on_view_renamed :: (view: *View, _: *void) {
    if !view.mapped  return;
    if !view.unmanaged {
        previous := view.output;
        border   := view.border_width;
        changed  := !view_parent(view) && apply_rules(view);
        apply_border_rules(view);
        if changed || border != view.border_width {
            if previous != view.output  arrange(previous);
            arrange(view.output);
            focus_top();
        }
    }
    foreign_toplevel_update(view);
    taskbar_rename(view);
    print_status();
}

view_from_toplevel :: (toplevel: *wlr_xdg_toplevel) -> *View {
    if !toplevel  return null;
    for server.views  if it.toplevel == toplevel  return it;
    return null;
}

view_visible :: (view: *View, output: *Output) -> bool {
    return output != null && view.output == output && (view.sticky || (view.tags & output.tags) != 0);
}

is_floating :: (view: *View) -> bool {
    return view.floating || (view.output != null && view.output.layout == .FLOATING);
}

view_set_output :: (view: *View, output: *Output) {
    view.output = output;
    if !output  return;
    view.tags = output.tags;
    // A fullscreen view takes its size from the output; this is what it goes back to.
    if output.usable.width > 0 && output.usable.height > 0 {
        view.floating_rect.width  = min(view.floating_rect.width,  output.usable.width);
        view.floating_rect.height = min(view.floating_rect.height, output.usable.height);
    }
    view.floating_rect.x = output.usable.x + (output.usable.width  - view.floating_rect.width)  / 2;
    view.floating_rect.y = output.usable.y + (output.usable.height - view.floating_rect.height) / 2;
}

initial_output :: (view: *View) -> *Output {
    parent := view_from_toplevel(view.toplevel.parent);
    if parent  return parent.output;

    output := rule_output(window_settings(view));
    return ifx output then output else server.selected_output;
}

initial_floating :: (view: *View, output: *Output) -> bool {
    if view.toplevel.parent || has_fixed_size(view)  return true;
    if output && output.layout == .FLOATING  return true;
    rule := window_settings(view);
    return rule.given & .FLOATING && rule.floating;
}

rule_matches :: (rule: Window_Rule, view: *View) -> bool {
    if rule.app_id && !contains(to_string(view_app_id(view)), rule.app_id)  return false;
    if rule.title  && !contains(to_string(view_title(view)),  rule.title)   return false;
    return true;
}

// Both of these need a client new enough to understand them.
set_tiled :: (view: *View, tiled: bool) {
    if view.x11 {
        // X11 has no tiled state; maximized is the closest.
        if view.x11.maximized_horz != tiled || view.x11.maximized_vert != tiled {
            wlr_xwayland_surface_set_maximized(view.x11, tiled, tiled);
        }
        return;
    }
    edges: u32;
    if tiled  edges = xx (wlr_edges.TOP | .BOTTOM | .LEFT | .RIGHT);

    if wl_resource_get_version(view.toplevel.resource) >= TILED_SINCE_VERSION {
        if view.toplevel.scheduled.tiled != edges  wlr_xdg_toplevel_set_tiled(view.toplevel, edges);
    } else if view.toplevel.scheduled.maximized != tiled {
        // Old clients only drop their rounded corners when maximized.
        wlr_xdg_toplevel_set_maximized(view.toplevel, tiled);
    }
}

// Lets hidden clients stop drawing.
set_suspended :: (view: *View, suspended: bool) {
    if view.x11  return;
    if wl_resource_get_version(view.toplevel.resource) < SUSPENDED_SINCE_VERSION  return;
    if view.toplevel.scheduled.suspended != suspended  wlr_xdg_toplevel_set_suspended(view.toplevel, suspended);
}

// The largest window geometry that fits on the output.
set_bounds :: (view: *View, output: *Output) {
    if view.x11  return;
    if wl_resource_get_version(view.toplevel.resource) < BOUNDS_SINCE_VERSION  return;

    width  := max(output.usable.width  - 2*border_width_of(view), 0);
    height := max(output.usable.height - 2*border_width_of(view), 0);
    bounds := view.toplevel.scheduled.bounds;
    if bounds.width != width || bounds.height != height {
        wlr_xdg_toplevel_set_bounds(view.toplevel, width, height);
    }
}

// Respects the client's size hints and keeps the window reachable inside `area`.
apply_bounds :: (view: *View, rect: Rect, area: Rect) -> Rect {
    r := rect;
    border := view_border(view);
    // wlroots asserts on a negative size, and 0 would let the client pick its own.
    r.width  = max(r.width,  1 + 2*border);
    r.height = max(r.height, 1 + 2*border);

    if !view.fullscreen {
        min_width, min_height, max_width, max_height := view_size_hints(view);
        r.width  = max(r.width,  min_width  + 2*border);
        r.height = max(r.height, min_height + 2*border);
        // Compared this way round because some clients set INT_MAX.
        if max_width  > 0 && max_width  < r.width  - 2*border  r.width  = max_width  + 2*border;
        if max_height > 0 && max_height < r.height - 2*border  r.height = max_height + 2*border;
    }

    if r.x >= area.x + area.width    r.x = area.x + area.width  - r.width;
    if r.y >= area.y + area.height   r.y = area.y + area.height - r.height;
    if r.x + r.width  <= area.x      r.x = area.x;
    if r.y + r.height <= area.y      r.y = area.y;
    return r;
}

// Asks for a new geometry. It reaches the screen through a transaction,
// except while the view is being dragged, where waiting would lag the pointer.
view_set_rect :: (view: *View, rect: Rect) {
    interactive := server.grab.view == view;

    area: Rect;
    if interactive {
        box: wlr_box;
        wlr_output_layout_get_box(server.output_layout, null, *box);
        area = .{box.x, box.y, box.width, box.height};
    } else if view.output {
        area = view.output.usable;
    }
    view.rect = apply_bounds(view, rect, area);

    border := view_border(view);
    width  := view.rect.width  - 2*border;
    height := view.rect.height - 2*border;
    serial, changed := view_configure(view, width, height, border);
    if changed  view.resize_serial = serial;
    else if view.x11  view.resize_serial = 0;

    if interactive || (!view.resize_serial && rect_equal(view.rect, view.current)) {
        if view.resize_serial  view.late_serial = view.resize_serial;
        view.resize_serial = 0;
        view_apply(view);
        return;
    }

    if view.resize_serial {
        // Show the old contents until then, not new buffers at the old position.
        if !view.snapshot && view.tree.node.enabled {
            view.snapshot = snapshot(*view.surface.node, view.tree);
            if view.snapshot  wlr_scene_node_set_enabled(*view.surface.node, false);
        }
        // The scene sends no frame events to hidden surfaces, and the client may need one to redraw.
        send_frame_done(view);
    }
    transaction_schedule();
}

// Puts the layer, borders and clip on screen according to view.rect.
view_apply :: (view: *View, animate := true) {
    layer: Scene_Layer = .TILE;
    parent := view_parent(view);
    if view.fullscreen || (parent && parent.fullscreen)  layer = .FULLSCREEN;
    else if is_floating(view)                            layer = .FLOAT;
    tree := server.layers[layer];
    if view.tree.node.parent != tree  wlr_scene_node_reparent(*view.tree.node, tree);

    from := ifx view.motion.active then view.motion.shown else view.current;
    view.current = view.rect;
    old := view.snapshot;
    if old {
        view.snapshot = null;
        wlr_scene_node_destroy(old);
        wlr_scene_node_set_enabled(*view.surface.node, true);
    }

    if view.capture_surface {
        clip := content_clip(view, view.rect, view_border(view));
        wlr_scene_subsurface_tree_set_clip(*view.capture_surface.node, *clip);
    }
    animate_geometry(view, from, animate);
}

content_clip :: (view: *View, r: Rect, border: s32) -> wlr_box {
    geometry := view_geometry(view);
    clip: wlr_box;
    clip.x      = geometry.x;
    clip.y      = geometry.y;
    clip.width  = max(r.width  - 2*border, 1);
    clip.height = max(r.height - 2*border, 1);
    return clip;
}

// Where the window is drawn, which during an animation is not yet view.rect.
view_place :: (view: *View, r: Rect, clip_surfaces := true) {
    border := view_border(view);

    wlr_scene_node_set_position(*view.tree.node, r.x, r.y);
    wlr_scene_node_set_position(*view.surface.node, border, border);

    edges := Rect.[
        .{0,                0,                 r.width, border},
        .{0,                r.height - border, r.width, border},
        .{0,                border,            border,  r.height - 2*border},
        .{r.width - border, border,            border,  r.height - 2*border},
    ];
    for view.borders {
        e := edges[it_index];
        wlr_scene_node_set_position(*it.node, e.x, e.y);
        wlr_scene_rect_set_size(it, max(e.width, 0), max(e.height, 0));
    }

    if clip_surfaces {
        clip := content_clip(view, r, border);
        wlr_scene_subsurface_tree_set_clip(content_node(view), *clip);
    }
}

// The window's own surfaces. Popups are beside them in `surface`, and clipping that would cut them too.
content_node :: (view: *View) -> *wlr_scene_node {
    if view.x11  return *view.surface.node;
    // An xdg surface tree has its surface as the first child, and popups are added after it.
    probe: wlr_scene_node = ---;
    link_offset := cast(*u8) *probe.link - cast(*u8) *probe;
    return cast(*wlr_scene_node) (cast(*u8) view.surface.children.next - link_offset);
}

view_set_fullscreen :: (view: *View, fullscreen: bool) {
    view.fullscreen = fullscreen;
    view_tell_fullscreen(view, fullscreen);
    arrange(view.output);
}

on_request_fullscreen :: (view: *View, _: *void) {
    if !view.toplevel.base.initialized  return;
    requested := *view.toplevel.requested;
    if !view.mapped               wlr_xdg_surface_schedule_configure(view.toplevel.base);
    else if requested.fullscreen  fullscreen_on(view, requested.fullscreen_output);
    else                          view_set_fullscreen(view, false);
}

// Fullscreen on the monitor a client or panel names, moving the window there as sway does.
fullscreen_on :: (view: *View, wlr: *wlr_output) {
    target := fullscreen_target(wlr);
    if target && target != view.output {
        previous := view.output;
        focused  := view == focused_view();
        view_set_output(view, target);
        if focused  focus_view(view);
        arrange(previous);
    }
    view_set_fullscreen(view, true);
}

// Null if none was named, or it can't hold windows.
fullscreen_target :: (wlr: *wlr_output) -> *Output {
    if !wlr  return null;
    output := cast(*Output) wlr.data;
    if !output || output.mirror.source || !output.area.width  return null;
    return output;
}

// Maximize does nothing here. Clients older than xdg-shell 5 still expect a configure
// in reply; newer ones are told through wm_capabilities not to ask.
on_request_maximize :: (view: *View, _: *void) {
    if view.toplevel.base.initialized && wl_resource_get_version(view.toplevel.resource) < WM_CAPABILITIES_SINCE_VERSION {
        wlr_xdg_surface_schedule_configure(view.toplevel.base);
    }
}

on_request_move :: (view: *View, _: *void) {
    if view.mapped && !view.unmanaged && !view.fullscreen && is_floating(view)  begin_grab(view, .MOVE, 0);
}

on_request_resize :: (view: *View, data: *void) {
    event := cast(*wlr_xdg_toplevel_resize_event) data;
    if view.mapped && is_floating(view)  begin_grab(view, .RESIZE, event.edges);
}

on_new_decoration :: (_: *Server, data: *void) {
    decoration := cast(*wlr_xdg_toplevel_decoration_v1) data;
    tree := cast(*wlr_scene_tree) decoration.toplevel.base.data;
    view := cast(*View) tree.node.parent.node.data;

    view.decoration = decoration;
    listen(*view.decoration_mode,    *decoration.events.request_mode, view, on_decoration_mode);
    listen(*view.decoration_destroy, *decoration.events.destroy,      view, on_decoration_destroy);
    set_server_side_decoration(view);
}

on_decoration_mode :: (view: *View, _: *void) {
    set_server_side_decoration(view);
}

on_decoration_destroy :: (view: *View, _: *void) {
    view.decoration = null;
    unlisten(*view.decoration_mode, *view.decoration_destroy);
}

// A configure can't be sent before the initial commit; on_view_commit calls this again then.
set_server_side_decoration :: (view: *View) {
    if view.decoration && view.toplevel.base.initialized {
        wlr_xdg_toplevel_decoration_v1_set_mode(view.decoration, .SERVER_SIDE);
    }
}

// xdg views get their nodes when they are created; X11 ones only once they have a surface.
x11_create_nodes :: (view: *View) {
    view.unmanaged           = view.x11.override_redirect;
    layer: Scene_Layer       = ifx view.unmanaged then Scene_Layer.UNMANAGED else .TILE;
    view.border_color        = config.border_normal;
    view.tree                = wlr_scene_tree_create(server.layers[layer]);
    for * view.borders  it.* = wlr_scene_rect_create(view.tree, 0, 0, *view.border_color);
    view.surface             = wlr_scene_subsurface_tree_create(view.tree, view.x11.surface);
    view.tree.node.data      = view;

    if view.unmanaged  return;
    wlr_scene_node_set_enabled(*view.tree.node, false);  // Until the first transaction.
}

destroy_nodes :: (view: *View) {
    if !view.tree  return;
    stop_animations(view);
    wlr_scene_node_destroy(*view.tree.node);
    view.tree    = null;
    view.surface = null;
    for * view.borders  it.* = null;
}

x11_map_unmanaged :: (view: *View) {
    // Not a kind hit_test treats as a window: it takes pointer events and nothing else.
    view.kind = .UNMANAGED;
    wlr_scene_node_set_position(*view.tree.node, view.x11.x, view.x11.y);

    if server.locked  return;
    if wlr_xwayland_surface_override_redirect_wants_focus(view.x11) &&
       wlr_xwayland_surface_icccm_input_model(view.x11) != .NONE {
        // The window underneath stays active: many applications close a menu when it isn't.
        send_keyboard_enter(view.x11.surface);
    }
}

x11_unmap_unmanaged :: (view: *View) {
    had_keyboard := server.seat.keyboard_state.focused_surface == view.x11.surface;
    destroy_nodes(view);
    view.kind = .VIEW;
    if had_keyboard && !server.locked {
        parent := view.x11.parent;
        if parent && parent.override_redirect && parent.surface && parent.surface.mapped &&
           wlr_xwayland_surface_override_redirect_wants_focus(parent) {
            send_keyboard_enter(parent.surface);  // A submenu closed, its menu is next.
        } else {
            focus_top();
        }
    }
    pointer_refocus();
}
