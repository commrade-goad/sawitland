// idle-notify and idle-inhibit, for swayidle and video players.

idle_init :: () {
    notifier   = wlr_idle_notifier_v1_create(server.display);
    inhibitors = wlr_idle_inhibit_v1_create(server.display);
    listen(*new_inhibitor, *inhibitors.events.new_inhibitor, *server, on_new_inhibitor);
}

idle_finish :: () {
    unlisten(*new_inhibitor);
}

idle_activity :: () {
    wlr_idle_notifier_v1_notify_activity(notifier, server.seat);
}

// Only a visible surface may keep the screen on. `exclude` is an inhibitor about to go.
check_idle_inhibitors :: (exclude: *wlr_surface = null) {
    if !inhibitors  return;

    // wl_list_for_each is a C macro.
    probe: wlr_idle_inhibitor_v1 = ---;
    link_offset := cast(*u8) *probe.link - cast(*u8) *probe;

    skip      := exclude;
    inhibited := false;
    link      := inhibitors.inhibitors.next;
    while link != *inhibitors.inhibitors {
        inhibitor := cast(*wlr_idle_inhibitor_v1) (cast(*u8) link - link_offset);
        link = link.next;
        if skip && inhibitor.surface == skip {
            skip = null;
            continue;
        }

        root := wlr_surface_get_root_surface(inhibitor.surface);
        tree: *wlr_scene_tree;
        xdg   := wlr_xdg_surface_try_from_wlr_surface(root);
        layer := wlr_layer_surface_v1_try_from_wlr_surface(root);
        if xdg                         tree = cast(*wlr_scene_tree) xdg.data;
        else if layer && layer.data    tree = (cast(*Layer_Surface) layer.data).scene.tree;

        x11 := wlr_xwayland_surface_try_from_wlr_surface(root);
        if x11 {
            view := cast(*View) x11.data;
            if !view || !view.tree  continue;
            tree = view.tree;
        }

        x, y: s32;
        if !tree || wlr_scene_node_coords(*tree.node, *x, *y) {
            inhibited = true;
            break;
        }
    }
    for server.views  inhibited ||= rule_inhibits(it);
    wlr_idle_notifier_v1_set_inhibited(notifier, inhibited);
}

#scope_file

rule_inhibits :: (view: *View) -> bool {
    if view.inhibit_idle == {
        case .OPEN;        return view.mapped;
        case .VISIBLE;     return on_screen(view);
        case .FOCUS;       return !server.locked && view == focused_view();
        case .FULLSCREEN;  return view.fullscreen && on_screen(view);
        case;              return false;
    }
}

on_screen :: (view: *View) -> bool {
    output := view.output;
    if server.locked || !view.mapped || !view_visible(view, output) || !output.wlr.enabled  return false;

    // Behind a fullscreen window, or in monocle behind the last used one.
    stacked := output.layout == .MONOCLE && !is_floating(view);
    for server.focus_stack {
        if !view_visible(it, output)  continue;
        if it.fullscreen  return it == view;
        if stacked && !is_floating(it)  return it == view;
    }
    return true;
}

Idle_Inhibitor :: struct {
    destroy: Listener;
}

notifier:      *wlr_idle_notifier_v1;
inhibitors:    *wlr_idle_inhibit_manager_v1;
new_inhibitor: Listener;

on_new_inhibitor :: (_: *Server, data: *void) {
    wlr := cast(*wlr_idle_inhibitor_v1) data;
    inhibitor := New(Idle_Inhibitor);
    listen(*inhibitor.destroy, *wlr.events.destroy, inhibitor, on_inhibitor_destroy);
    check_idle_inhibitors();
}

on_inhibitor_destroy :: (inhibitor: *Idle_Inhibitor, data: *void) {
    // `data` is the surface; the inhibitor is still in the list.
    check_idle_inhibitors(cast(*wlr_surface) data);
    unlisten(*inhibitor.destroy);
    free(inhibitor);
}
