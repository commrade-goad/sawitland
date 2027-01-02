// Animations, done on the scene graph alone: live windows are moved, stretched and faded, and
// a closed one leaves a copy that is. Layout never waits for one.

Animation_Event :: enum { DEFAULTS; OPEN; CLOSE; MOVE; RESIZE; TAGS; }
Animation_Style :: enum { ZOOM; FADE; SLIDE; SLIDE_VERTICAL; }
Animation_Given :: enum_flags u32 { ENABLED; DURATION; CURVE; STYLE; SCALE; }

// One (set :animation ...) form; DEFAULTS is the one without :on.
Animation_Rule :: struct {
    given:    Animation_Given;
    enabled:  bool;
    duration: s32;        // Milliseconds.
    curve:    [4] float;  // A cubic bezier from (0,0) to (1,1), as in CSS.
    style:    Animation_Style;
    scale:    float;      // What "zoom" starts from on open and ends at on close.
}

ANIMATION_EVENTS := string.["open", "close", "move", "resize", "tags"];  // After DEFAULTS.
ANIMATION_STYLES := Named.[.{"zoom", cast(int) Animation_Style.ZOOM}, .{"fade", cast(int) Animation_Style.FADE},
    .{"slide", cast(int) Animation_Style.SLIDE}, .{"slide-vertical", cast(int) Animation_Style.SLIDE_VERTICAL}];
ANIMATION_CURVES := string.["linear", "ease-in", "ease-out", "ease-in-out", "overshoot"];
CURVE_POINTS := ([4] float).[
    .[0, 0, 1, 1], .[0.42, 0, 1, 1], .[0, 0, 0.58, 1], .[0.42, 0, 0.58, 1], .[0.34, 1.56, 0.64, 1],
];

// What an event comes to: its own form, then the defaults, then what is built in.
animation_settings :: (c: *Config, event: Animation_Event) -> Animation_Rule {
    result := Animation_Rule.{
        duration = 180,
        curve    = CURVE_POINTS[2],
        style    = ifx event == .TAGS then Animation_Style.SLIDE else .ZOOM,
        scale    = 0.9,
    };
    for Animation_Event.[.DEFAULTS, event] {
        rule := c.animation[cast(int) it];
        if rule.given & .ENABLED   result.enabled  = rule.enabled;
        if rule.given & .DURATION  result.duration = rule.duration;
        if rule.given & .CURVE     result.curve    = rule.curve;
        if rule.given & .STYLE     result.style    = rule.style;
        if rule.given & .SCALE     result.scale    = rule.scale;
    }
    // Off until the global switch says otherwise; an event can only opt out.
    global := c.animation[0];
    own    := c.animation[cast(int) event];
    result.enabled = (global.given & .ENABLED) && global.enabled;
    if event != .DEFAULTS && (own.given & .ENABLED)  result.enabled &&= own.enabled;
    return result;
}

Tween :: struct {
    start:    float64;  // Seconds on the monotonic clock.
    duration: float64;  // 0 is already there.
    curve:    [4] float;
}

// One node of a closed window's copy, as it was when copied.
Part :: struct {
    node: *wlr_scene_node;
    x, y, width, height: s32;  // Relative to the root of the copy.
    opacity: float;
    color:   [4] float;
    source:  wlr_fbox;
}

// A window on its way to a new rectangle, part of View.
Motion :: struct {
    active: bool;
    from, to, shown: Rect;
    move, size: Tween;
    altered: bool;  // The surfaces are not as wlroots laid them out.
}

Pose :: struct {
    dx, dy: float;
    scale:  float = 1;
    alpha:  float = 1;
}

// An opening window, or one a tag switch brings in or takes away.
Transition :: struct {
    view:     *View;
    from, to: Pose;
    tween:    Tween;
    t:        float;
    leaving:  bool;  // Shown although its tag no longer is.
    clip:     Rect;  // Kept inside this, unless empty: a slide must not spill onto the next monitor.
}

// The copy of a closed window.
Stand_In :: struct {
    output: *Output;
    tree:  *wlr_scene_tree;
    parts: [..] Part;
    x, y, width, height: s32;
    to:    Pose;
    tween: Tween;
    clip:  Rect;
}

window_leaving :: (view: *View) -> bool {
    for transitions  if it.view == view  return it.leaving;
    return false;
}

// Puts a window where view.rect says, getting there over time if that is wanted.
animate_geometry :: (view: *View, from: Rect, animate: bool) {
    motion := *view.motion;
    to     := view.rect;

    if motion.active && animate && rect_equal(motion.to, to) {
        view_draw(view);
        return;
    }

    move := animation_settings(*config, .MOVE);
    size := animation_settings(*config, .RESIZE);
    moves := move.enabled && move.duration > 0 && (from.x != to.x || from.y != to.y);
    grows := size.enabled && size.duration > 0 && (from.width != to.width || from.height != to.height);

    if !animate || !can_animate(view) || !view.tree.node.enabled || from.width <= 0 || (!moves && !grows) {
        stop_motion(view);
        view_draw(view);
        return;
    }

    now := monotonic_seconds();
    if !motion.active  array_add(*moving, view);
    motion.active = true;
    motion.from   = from;
    motion.to     = to;
    motion.shown  = from;
    motion.move   = .{now, ifx moves then move.duration / 1000.0 else 0.0, move.curve};
    motion.size   = .{now, ifx grows then size.duration / 1000.0 else 0.0, size.curve};

    step_motion(view, now);
    view_draw(view);
    schedule_frame(view.output);
}

// A window shown for the first time.
animate_open :: (view: *View) {
    settings := animation_settings(*config, .OPEN);
    if !settings.enabled || settings.duration <= 0 || !can_animate(view)  return;
    rule := window_settings(view);
    if rule.given & .OPEN_STYLE  settings.style = rule.open_style;

    away := away_pose(view.output, settings);
    clip: Rect;
    if settings.style == .SLIDE || settings.style == .SLIDE_VERTICAL  clip = view.output.area;
    start_transition(.{view = view, from = away, clip = clip}, settings);
}

// A window that a tag switch is about to hide (`leaving`) or has just shown.
animate_tags :: (view: *View, leaving: bool) {
    settings := animation_settings(*config, .TAGS);
    if !settings.enabled || settings.duration <= 0 || !can_animate(view)  return;

    output := view.output;
    // Higher tags are to the right, or below.
    forward := (output.tags & (~output.tags + 1)) > (output.shown_tags & (~output.shown_tags + 1));
    sign: float = ifx forward != leaving then 1.0 else -1.0;

    away: Pose;
    if settings.style == {
        case .SLIDE;           away.dx = sign * output.area.width;
        case .SLIDE_VERTICAL;  away.dy = sign * output.area.height;
        case;                  away.alpha = 0;
    }
    transition := Transition.{view = view, leaving = leaving, clip = output.area};
    if leaving  transition.to   = away;
    else        transition.from = away;
    start_transition(transition, settings);
}

// Takes over the copy left behind by a window that has closed.
animate_close :: (node: *wlr_scene_node, output: *Output) {
    settings := animation_settings(*config, .CLOSE);
    if !output_runs(output) || !settings.enabled || settings.duration <= 0 || server.locked {
        wlr_scene_node_destroy(node);
        return;
    }
    stand_in := New(Stand_In);
    stand_in.output = output;
    stand_in.tree = wlr_scene_tree_from_node(node);
    collect_parts(node, *stand_in.parts);
    stand_in.x, stand_in.y = node.x, node.y;
    stand_in.width, stand_in.height = parts_extent(stand_in.parts);
    stand_in.to = away_pose(output, settings);
    stand_in.tween = .{0, settings.duration / 1000.0, settings.curve};
    if settings.style == .SLIDE || settings.style == .SLIDE_VERTICAL  stand_in.clip = output.area;
    wlr_scene_node_raise_to_top(node);
    stand_in.tween.start = monotonic_seconds();
    array_add(*stand_ins, stand_in);
    schedule_frame(output);
}

// Ends whatever is going on for a window, leaving it where it is headed.
stop_animations :: (view: *View) {
    stop_motion(view);
    for transitions {
        if it.view != view  continue;
        remove it;
        end_transition(view);
    }
}

// Moves along what is on this output. Called for every frame of it.
animations_step :: (output: *Output) {
    if !moving && !transitions && !stand_ins  return;
    now := monotonic_seconds();

    more := false;
    for moving {
        view := it;
        if !steps(output, view.output)  continue;
        if step_motion(view, now) {
            view.motion.active = false;
            remove it;
        } else {
            more = true;
        }
        view_draw(view);
    }

    for * transitions {
        if !steps(output, it.view.output)  continue;
        t, done := progress(it.tween, now);
        it.t = t;
        view := it.view;
        if done {
            remove it;
            end_transition(view);
        } else {
            more = true;
            view_draw(view);
        }
    }

    for stand_ins {
        if !steps(output, it.output)  continue;
        t, done := progress(it.tween, now);
        if done {
            free_stand_in(it);
            remove it;
            continue;
        }
        more = true;
        pose_stand_in(it, t);
    }

    // Only here: asking an output for a frame makes it redraw even if nothing on it changed.
    if more  schedule_frame(output);
}

can_animate :: (view: *View) -> bool {
    if server.locked || view.unmanaged || server.grab.view == view  return false;
    if !view.output || !view.output.wlr.enabled  return false;
    if view.fullscreen && config.allow_tearing && view_asks_tearing(view)  return false;
    rule := window_settings(view);
    return !(rule.given & .ANIMATE) || rule.animate;
}

#scope_file

moving:      [..] *View;
transitions: [..] Transition;
stand_ins:   [..] *Stand_In;

monotonic_seconds :: () -> float64 {
    now: Posix.timespec;
    Posix.clock_gettime(Posix.CLOCK_MONOTONIC, *now);
    return now.tv_sec + now.tv_nsec / 1_000_000_000.0;
}

output_runs :: (output: *Output) -> bool {
    return array_find(server.outputs, output) && output.wlr.enabled;
}

// Whether frames of `output` move something along that is on `target`. What is on an output
// that draws no more is moved along by any other, so that it still ends.
steps :: (output: *Output, target: *Output) -> bool {
    return target == output || !output_runs(target);
}

schedule_frame :: (output: *Output) {
    if output_runs(output)  wlr_output_schedule_frame(output.wlr);
}

// The eased progress, which overshooting curves take past 1.
progress :: (tween: Tween, now: float64) -> float, bool {
    if tween.duration <= 0  return 1, true;
    x := cast(float) ((now - tween.start) / tween.duration);
    if x >= 1  return 1, true;
    x = max(x, 0);

    bezier :: (a: float, b: float, s: float) -> float {
        r := 1 - s;
        return 3*r*r*s*a + 3*r*s*s*b + s*s*s;
    }
    // The curve gives time and progress both by a parameter, so find the one for this time.
    low, high: float = 0, 1;
    for 1..20 {
        middle := (low + high) / 2;
        if bezier(tween.curve[0], tween.curve[2], middle) < x  low = middle;
        else                                                 high = middle;
    }
    return bezier(tween.curve[1], tween.curve[3], low), false;
}

mix :: (a: float, b: float, t: float) -> float { return a + (b - a) * t; }

rounded :: (value: float) -> s32 { return cast(s32) floor(value + 0.5); }

step_motion :: (view: *View, now: float64) -> done: bool {
    motion := *view.motion;
    moved, move_done := progress(motion.move, now);
    sized, size_done := progress(motion.size, now);

    from, to := motion.from, motion.to;
    shown: Rect;
    shown.x      = rounded(mix(xx from.x, xx to.x, moved));
    shown.y      = rounded(mix(xx from.y, xx to.y, moved));
    shown.width  = max(rounded(mix(xx from.width,  xx to.width,  sized)), 1);
    shown.height = max(rounded(mix(xx from.height, xx to.height, sized)), 1);
    motion.shown = shown;
    return move_done && size_done;
}

// Puts a window on screen as its animations have it at this moment.
view_draw :: (view: *View) {
    motion := *view.motion;
    to     := ifx motion.active then motion.to    else view.current;
    shown  := ifx motion.active then motion.shown else view.current;
    alpha: float = 1;
    clip: Rect;
    for transitions {
        if it.view != view  continue;
        shown, alpha = posed(shown, it.from, it.to, it.t);
        clip = it.clip;
        break;
    }

    changed := !rect_equal(shown, to) || alpha != 1 || clip.width > 0;
    dress := changed || motion.altered;
    // fit_contents lays the surfaces out itself; doing it here too would be once too often.
    view_place(view, shown, clip_surfaces = !dress);
    if !dress  return;
    motion.altered = changed;
    dress_borders(view, shown, alpha, clip);
    fit_contents(view, to, shown, alpha, clip);
}

// `rect` part way between two poses, and how opaque.
posed :: (rect: Rect, from: Pose, to: Pose, t: float) -> Rect, float {
    scale := max(mix(from.scale, to.scale, t), 0.01);
    result: Rect;
    result.x      = rect.x + rounded(mix(from.dx, to.dx, t) + rect.width  * (1 - scale) / 2);
    result.y      = rect.y + rounded(mix(from.dy, to.dy, t) + rect.height * (1 - scale) / 2);
    result.width  = max(rounded(rect.width  * scale), 1);
    result.height = max(rounded(rect.height * scale), 1);
    return result, clamp(mix(from.alpha, to.alpha, t), 0, 1);
}

// What of a box at layout coordinates is inside `clip`, all of it if that is empty.
clipped :: (x: s32, y: s32, width: s32, height: s32, clip: Rect) -> l: s32, t: s32, r: s32, b: s32 {
    l, t, r, b := x, y, x + width, y + height;
    if clip.width > 0 {
        l = max(l, clip.x);
        t = max(t, clip.y);
        r = min(r, clip.x + clip.width);
        b = min(b, clip.y + clip.height);
    }
    return l, t, r, b;
}

dress_borders :: (view: *View, shown: Rect, alpha: float, clip: Rect) {
    color := view.border_color;  // Premultiplied.
    for * color  it.* *= alpha;
    for view.borders {
        x, y := shown.x + it.node.x, shown.y + it.node.y;
        l, t, r, b := clipped(x, y, it.width, it.height, clip);
        wlr_scene_node_set_enabled(*it.node, r > l && b > t);
        wlr_scene_rect_set_color(it, *color);
        if r <= l || b <= t  continue;
        wlr_scene_node_set_position(*it.node, l - shown.x, t - shown.y);
        wlr_scene_rect_set_size(it, r - l, b - t);
    }
}

// Stretches the live window, laid out for `to`, over `shown`. wlroots puts a surface back
// to its own size whenever the client commits, so this is redone for every frame.
fit_contents :: (view: *View, to: Rect, shown: Rect, alpha: float, clip_to: Rect) {
    border   := view_border(view);
    geometry := view_geometry(view);
    clip     := content_clip(view, to, border);
    sx := cast(float) max(shown.width  - 2*border, 1) / clip.width;
    sy := cast(float) max(shown.height - 2*border, 1) / clip.height;

    surfaces: [..] Surface_Node;
    surfaces.allocator = temp;
    collect_surfaces(*view.surface.node, view_surface(view), *surfaces);

    // Moving a subsurface's node is the one thing setting the clip does not undo.
    for surfaces {
        subsurface := wlr_subsurface_try_from_wlr_surface(it.surface);
        if subsurface  wlr_scene_node_set_position(*it.node.parent.node, subsurface.current.x, subsurface.current.y);
    }
    // The clip has to change for wlroots to lay the surfaces out again.
    wlr_scene_subsurface_tree_set_clip(content_node(view), null);
    wlr_scene_subsurface_tree_set_clip(content_node(view), *clip);
    if sx == 1 && sy == 1 && alpha == 1 && !clip_to.width  return;

    for surfaces {
        subsurface := wlr_subsurface_try_from_wlr_surface(it.surface);
        x, y := it.node.x, it.node.y;
        // Positions in the window's own surface are relative to its geometry, as in CSD shadows.
        if !subsurface {
            x = geometry.x + rounded((x - geometry.x) * sx);
            y = geometry.y + rounded((y - geometry.y) * sy);
        } else {
            x = rounded(x * sx);
            y = rounded(y * sy);
            tree := *it.node.parent.node;
            ox := ifx subsurface.parent == view_surface(view) then geometry.x else 0;
            oy := ifx subsurface.parent == view_surface(view) then geometry.y else 0;
            wlr_scene_node_set_position(tree, ox + rounded((tree.x - ox) * sx), oy + rounded((tree.y - oy) * sy));
        }
        wlr_scene_node_set_position(it.node, x, y);
        buffer := wlr_scene_buffer_from_node(it.node);
        wlr_scene_buffer_set_opacity(buffer, buffer.opacity * alpha);
        if buffer.dst_width <= 0 || buffer.dst_height <= 0  continue;
        width  := max(rounded(buffer.dst_width  * sx), 1);
        height := max(rounded(buffer.dst_height * sy), 1);

        left, top: s32;
        wlr_scene_node_coords(it.node, *left, *top);
        l, t, r, b := clipped(left, top, width, height, clip_to);
        if r <= l || b <= t {
            wlr_scene_node_set_enabled(it.node, false);
            continue;
        }
        // The source box is in buffer space, so turned buffers are left uncut.
        if (r - l != width || b - t != height) && buffer.transform == .NORMAL && buffer.src_box.width > 0 {
            source := buffer.src_box;
            source.x     += source.width  * (l - left) / width;
            source.y     += source.height * (t - top)  / height;
            source.width  = source.width  * (r - l) / width;
            source.height = source.height * (b - t) / height;
            wlr_scene_buffer_set_source_box(buffer, *source);
            wlr_scene_node_set_position(it.node, x + l - left, y + t - top);
            width, height = r - l, b - t;
        }
        wlr_scene_buffer_set_dest_size(buffer, width, height);
    }
}

stop_motion :: (view: *View) {
    if !view.motion.active  return;
    view.motion.active = false;
    array_unordered_remove_by_value(*moving, view);
    view_draw(view);
}

start_transition :: (transition: Transition, settings: Animation_Rule) {
    view := transition.view;
    for transitions  if it.view == view  remove it;
    added := transition;
    added.tween = .{monotonic_seconds(), settings.duration / 1000.0, settings.curve};
    array_add(*transitions, added);
    wlr_scene_node_set_enabled(*view.tree.node, true);
    view_draw(view);
    schedule_frame(view.output);
}

// The transition is already off the list.
end_transition :: (view: *View) {
    wlr_scene_node_set_enabled(*view.tree.node, view_visible(view, view.output));
    view_draw(view);
    wl_event_loop_add_idle(server.event_loop, on_refocus_idle, null);
}

// Where an opening window comes from and a closing one goes.
away_pose :: (output: *Output, settings: Animation_Rule) -> Pose {
    pose := Pose.{alpha = 0};
    if settings.style == {
        case .ZOOM;            pose.scale = settings.scale;
        case .SLIDE;           pose.dy = output.area.height / 8.0;
        case .SLIDE_VERTICAL;  pose.dy = output.area.height / 8.0;
    }
    return pose;
}

pose_stand_in :: (s: *Stand_In, t: float) {
    rect, alpha := posed(.{s.x, s.y, s.width, s.height}, .{}, s.to, t);
    sx := cast(float) rect.width  / max(s.width, 1);
    sy := cast(float) rect.height / max(s.height, 1);
    place_parts(s.parts, *s.tree.node, rect.x, rect.y, sx, sy, alpha, s.clip);
}

free_stand_in :: (stand_in: *Stand_In) {
    wlr_scene_node_destroy(*stand_in.tree.node);
    array_reset(*stand_in.parts);
    free(stand_in);
}

Surface_Node :: struct {
    node:    *wlr_scene_node;
    surface: *wlr_surface;
}

// The surfaces of a window and of its subsurfaces, leaving out popups.
collect_surfaces :: (node: *wlr_scene_node, root: *wlr_surface, found: *[..] Surface_Node) {
    if node.type == .TREE {
        tree := wlr_scene_tree_from_node(node);
        probe: wlr_scene_node = ---;
        link_offset := cast(*u8) *probe.link - cast(*u8) *probe;
        link := tree.children.next;
        while link != *tree.children {
            collect_surfaces(cast(*wlr_scene_node) (cast(*u8) link - link_offset), root, found);
            link = link.next;
        }
    } else if node.type == .BUFFER {
        scene_surface := wlr_scene_surface_try_from_buffer(wlr_scene_buffer_from_node(node));
        if scene_surface && wlr_surface_get_root_surface(scene_surface.surface) == root {
            array_add(found, .{node, scene_surface.surface});
        }
    }
}

// Flattens a copy made by snapshot(), so that every leaf is placed from the root.
collect_parts :: (root: *wlr_scene_node, parts: *[..] Part) {
    walk :: (node: *wlr_scene_node, x: s32, y: s32, parts: *[..] Part) {
        part := Part.{node = node, x = x, y = y};
        if node.type == {
            case .TREE;
                // wl_list_for_each is a C macro.
                tree := wlr_scene_tree_from_node(node);
                probe: wlr_scene_node = ---;
                link_offset := cast(*u8) *probe.link - cast(*u8) *probe;
                link := tree.children.next;
                while link != *tree.children {
                    child := cast(*wlr_scene_node) (cast(*u8) link - link_offset);
                    walk(child, x + child.x, y + child.y, parts);
                    link = link.next;
                }
                wlr_scene_node_set_position(node, 0, 0);
                return;
            case .RECT;
                rect := wlr_scene_rect_from_node(node);
                part.width, part.height = rect.width, rect.height;
                part.color = rect.color;
            case .BUFFER;
                buffer := wlr_scene_buffer_from_node(node);
                if !buffer.buffer  return;
                part.width   = ifx buffer.dst_width  then buffer.dst_width  else buffer.buffer.width;
                part.height  = ifx buffer.dst_height then buffer.dst_height else buffer.buffer.height;
                part.opacity = buffer.opacity;
                part.source  = buffer.src_box;
                if part.source.width <= 0 || part.source.height <= 0 {
                    part.source = .{0, 0, xx buffer.buffer.width, xx buffer.buffer.height};
                }
        }
        array_add(parts, part);
    }
    parts.count = 0;
    x, y := root.x, root.y;
    walk(root, 0, 0, parts);
    wlr_scene_node_set_position(root, x, y);
}

parts_extent :: (parts: [] Part) -> s32, s32 {
    width, height: s32;
    for parts {
        width  = max(width,  it.x + it.width);
        height = max(height, it.y + it.height);
    }
    return width, height;
}

// Puts a copy's root at (x, y), scaled and faded, cut to `clip` unless that is empty.
place_parts :: (parts: [] Part, root: *wlr_scene_node, x: s32, y: s32, sx: float, sy: float, alpha: float, clip: Rect) {
    wlr_scene_node_set_position(root, x, y);
    for parts {
        left   := x + rounded(it.x * sx);
        top    := y + rounded(it.y * sy);
        width  := x + rounded((it.x + it.width)  * sx) - left;
        height := y + rounded((it.y + it.height) * sy) - top;

        l, t, r, b := clipped(left, top, width, height, clip);
        wlr_scene_node_set_enabled(it.node, r > l && b > t);
        if r <= l || b <= t  continue;
        wlr_scene_node_set_position(it.node, l - x, t - y);

        if it.node.type == {
            case .RECT;
                rect := wlr_scene_rect_from_node(it.node);
                color := it.color;  // Premultiplied.
                for * color  it.* *= alpha;
                wlr_scene_rect_set_size(rect, r - l, b - t);
                wlr_scene_rect_set_color(rect, *color);
            case .BUFFER;
                buffer := wlr_scene_buffer_from_node(it.node);
                source := it.source;
                // The source box is in buffer space, so turned buffers are left uncut.
                if buffer.transform == .NORMAL {
                    source.x      += it.source.width  * (l - left) / width;
                    source.y      += it.source.height * (t - top)  / height;
                    source.width   = it.source.width  * (r - l) / width;
                    source.height  = it.source.height * (b - t) / height;
                }
                wlr_scene_buffer_set_source_box(buffer, *source);
                wlr_scene_buffer_set_dest_size(buffer, r - l, b - t);
                wlr_scene_buffer_set_opacity(buffer, it.opacity * alpha);
        }
    }
}
