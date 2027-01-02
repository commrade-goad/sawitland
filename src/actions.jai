spawn_action :: (argument: Argument) {
    spawn(argument.command);
}

// argument.i is a Power, argument.command an output's name or "" for all of them.
dpms :: (argument: Argument) {
    on := argument.i == xx Power.ON;
    if argument.i == xx Power.TOGGLE {
        // Off if anything named is lit, so that monitors in different states end up alike.
        on = true;
        for server.outputs  if (!argument.command || to_string(it.wlr.name) == argument.command) && it.wlr.enabled && !it.power_off_pending  on = false;
    }

    found := false;
    for server.outputs {
        if argument.command && to_string(it.wlr.name) != argument.command  continue;
        found = true;
        // Only wakes what was put to sleep: a disabled output stays disabled.
        if (on && (it.asleep || it.power_off_pending)) || (!on && it.wlr.enabled && !it.power_off_pending)  set_output_power(it, on);
    }
    if argument.command && !found  log_error("dpms: no output named %.", argument.command);
}

quit :: (argument: Argument) {
    wl_display_terminate(server.display);
}

close_focused :: (argument: Argument) {
    view := focused_view();
    if view  view_close(view);
}

focus_next :: (argument: Argument) {
    current := focused_view();
    if !current || current.fullscreen  return;
    next := neighbour(current, argument.i);
    if next  focus_view(next);
}

move_in_stack :: (argument: Argument) {
    current := focused_view();
    if !current  return;
    other := neighbour(current, argument.i);
    if !other  return;

    a := view_index(current);
    b := view_index(other);
    server.views[a], server.views[b] = server.views[b], server.views[a];
    arrange(current.output);
}

// Swaps the focused view into the master slot; on the master, promotes the next one.
zoom :: (argument: Argument) {
    view := focused_view();
    if !view || is_floating(view)  return;

    first, second: *View;
    for server.views {
        if !view_visible(it, view.output) || is_floating(it)  continue;
        if !first  first = it;
        else { second = it; break; }
    }
    if view == first  view = second;
    if !view  return;

    array_ordered_remove_by_value(*server.views, view);
    array_insert_at(*server.views, view, 0);
    focus_view(view);
    arrange(view.output);
}

change_mfact :: (argument: Argument) {
    output := server.selected_output;
    if !output  return;
    output.mfact = clamp(output.mfact + argument.f, 0.1, 0.9);
    arrange(output);
}

// argument.f is a fraction of the monitor, or of the master area for a tiled window.
resize_width :: (argument: Argument) {
    view := focused_view();
    if view && is_floating(view)  resize_floating(view, argument.f, 0);
    else  change_mfact(argument);
}

// Only floating windows: the tiled layout decides its own heights.
resize_height :: (argument: Argument) {
    view := focused_view();
    if view && is_floating(view)  resize_floating(view, 0, argument.f);
}

resize_floating :: (view: *View, dx: float, dy: float) {
    if view.fullscreen || !view.output  return;
    MINIMUM :: 40;
    area := view.output.usable;
    rect := view.rect;
    rect.width  = max(rect.width  + cast(type_of(rect.width))  (area.width  * dx), MINIMUM);
    rect.height = max(rect.height + cast(type_of(rect.height)) (area.height * dy), MINIMUM);
    view.floating_rect = rect;
    view_set_rect(view, rect);
    view.floating_rect = view.rect;
}

// argument.f is a fraction of the monitor. Only floating windows, as the layout places the rest.
move_x :: (argument: Argument) {
    move_floating(argument.f, 0);
}

move_y :: (argument: Argument) {
    move_floating(0, argument.f);
}

move_floating :: (dx: float, dy: float) {
    view := focused_view();
    if !view || !is_floating(view) || view.fullscreen || !view.output  return;
    area := view.output.usable;
    rect := view.rect;
    // Stops at the monitor's edges. A window already past one is not pulled back.
    x := rect.x + cast(s32) (area.width  * dx);
    y := rect.y + cast(s32) (area.height * dy);
    rect.x = clamp(x, min(rect.x, area.x), max(rect.x, area.x + area.width  - rect.width));
    rect.y = clamp(y, min(rect.y, area.y), max(rect.y, area.y + area.height - rect.height));
    view.floating_rect = rect;
    view_set_rect(view, rect);
    view.floating_rect = view.rect;
}

change_nmaster :: (argument: Argument) {
    output := server.selected_output;
    if !output  return;
    output.nmaster = max(output.nmaster + argument.i, 0);
    arrange(output);
}

set_layout :: (argument: Argument) {
    output := server.selected_output;
    if !output  return;
    // -1 goes back to the previous layout.
    if argument.i == cast(int) output.layout  return;
    output.layout, output.previous_layout = output.previous_layout, output.layout;
    if argument.i >= 0  output.layout = xx argument.i;
    arrange(output);
}

toggle_floating :: (argument: Argument) {
    view := focused_view();
    if !view || view.fullscreen  return;
    view.floating = !view.floating;
    if view.floating  view.floating_rect = view.rect;
    arrange(view.output);
}

toggle_fullscreen :: (argument: Argument) {
    view := focused_view();
    if view  view_set_fullscreen(view, !view.fullscreen);
}

toggle_sticky :: (argument: Argument) {
    view := focused_view();
    if !view  return;
    view.sticky = !view.sticky;
    arrange(view.output);
    focus_top();
}

// Shows the view's tags and focuses it. False if that cannot be done now.
reveal :: (view: *View) -> bool {
    if !view.output || server.locked  return false;
    server.selected_output = view.output;
    if !view_visible(view, view.output) {
        argument: Argument;
        argument.i = xx view.tags;
        view_tags(argument);
    }
    focus_view(view);
    return true;
}

// The tag `i` places along from the lowest one shown, wrapping around.
view_step :: (argument: Argument) {
    output := server.selected_output;
    if !output  return;
    current := 0;
    for < 0..MAX_TAGS - 1  if output.tags & (1 << cast(u32) it)  current = it;
    count := config.tag_count;
    next  := (current + argument.i % count + count) % count;
    step: Argument;
    step.i = 1 << next;
    view_tags(step);
}

// view_step over the tags that have windows, as sway's "workspace next" skips empty ones.
view_occupied :: (argument: Argument) {
    output := server.selected_output;
    if !output  return;
    current := 0;
    for < 0..MAX_TAGS - 1  if output.tags & (1 << cast(u32) it)  current = it;

    occupied: u32;
    for server.views  if it.output == output  occupied |= it.tags;
    occupied &= active_tag_mask();

    direction := ifx argument.i < 0 then -1 else 1;
    remaining := abs(argument.i);
    next      := current;
    for 1..MAX_TAGS * remaining {
        if !remaining  break;
        next = (next + direction + MAX_TAGS) % MAX_TAGS;
        if occupied & (cast(u32) 1 << cast(u32) next)  remaining -= 1;
    }
    if remaining  return;  // Nothing has a window.

    step: Argument;
    step.i = 1 << next;
    view_tags(step);
}

// The tags an action was given: argument.i, or the one called argument.command.
tag_argument :: (argument: Argument) -> u32, bool {
    if !argument.command  return cast(u32) argument.i, true;
    output := server.selected_output;
    tag    := tag_by_name(*config, ifx output then to_string(output.wlr.name) else "", argument.command);
    if !tag {
        log("No tag is called \"%\".", argument.command);
        return 0, false;
    }
    return cast(u32) 1 << cast(u32) (tag - 1), true;
}

view_tags :: (argument: Argument) {
    output := server.selected_output;
    if !output  return;
    // 0 goes back to the previous tags.
    raw, ok := tag_argument(argument);
    if !ok  return;
    mask := active_tag_mask();
    tags := ifx raw then raw & mask else output.previous_tags & mask;
    if !tags || tags == output.tags  return;
    output.tags, output.previous_tags = output.previous_tags, output.tags;
    output.tags = tags;
    refresh(output);
}

toggle_view_tags :: (argument: Argument) {
    output := server.selected_output;
    given, ok := tag_argument(argument);
    if !output || !ok  return;
    tags := output.tags ^ (given & active_tag_mask());
    if !tags || tags == output.tags  return;
    output.tags = tags;
    refresh(output);
}

tag_focused :: (argument: Argument) {
    view := focused_view();
    given, ok := tag_argument(argument);
    if !view || !ok  return;
    tags := given & active_tag_mask();
    if !tags  return;
    view.tags = tags;
    refresh(view.output);
}

toggle_focused_tag :: (argument: Argument) {
    view := focused_view();
    given, ok := tag_argument(argument);
    if !view || !ok  return;
    tags := view.tags ^ (given & active_tag_mask());
    if !tags || tags == view.tags  return;
    view.tags = tags;
    refresh(view.output);
}

focus_output :: (argument: Argument) {
    output := neighbour_output(argument.i);
    if !output  return;
    server.selected_output = output;
    focus_top();
}

move_to_output :: (argument: Argument) {
    view := focused_view();
    output := neighbour_output(argument.i);
    if !view || !output || output == view.output  return;

    previous := view.output;
    view_set_output(view, output);
    arrange(output);
    refresh(previous);
}

#scope_file

active_tag_mask :: () -> u32 {
    return (cast(u32) 1 << cast(u32) config.tag_count) - 1;
}

refresh :: (output: *Output) {
    arrange(output);
    focus_top();
}

view_index :: (view: *View) -> int {
    for server.views  if it == view  return it_index;
    return -1;
}

// The next visible view on the same output, in tiling order.
neighbour :: (view: *View, direction: int) -> *View {
    count := server.views.count;
    index := view_index(view);
    for 1..count-1 {
        other := server.views[((index + it * direction) % count + count) % count];
        if view_visible(other, view.output)  return other;
    }
    return null;
}

// The next output in that direction, wrapping around to the far side.
neighbour_output :: (direction: int) -> *Output {
    current := server.selected_output;
    if !current  return null;

    x := cast(float64) current.area.x;
    y := cast(float64) current.area.y;
    next := wlr_output_layout_adjacent_output(server.output_layout, xx direction, current.wlr, x, y);
    if !next {
        all := wlr_direction.UP | .DOWN | .LEFT | .RIGHT;
        opposite := cast(wlr_direction) (direction ^ cast(int) all);
        next = wlr_output_layout_farthest_output(server.output_layout, opposite, current.wlr, x, y);
    }
    return ifx next then cast(*Output) next.data else null;
}
