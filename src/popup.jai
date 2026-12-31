Popup :: struct {
    wlr:  *wlr_xdg_popup;
    tree: *wlr_scene_tree;
    commit, map, unmap, reposition, destroy: Listener;
}

// Covers popups of windows, of layer surfaces and of other popups. A layer surface's popup has
// no parent yet at this point, so everything waits for the initial commit.
on_new_popup :: (_: *Server, data: *void) {
    wlr := cast(*wlr_xdg_popup) data;

    popup := New(Popup);
    popup.wlr = wlr;
    listen(*popup.commit,  *wlr.base.surface.events.commit, popup, on_popup_commit);
    listen(*popup.destroy, *wlr.events.destroy,             popup, on_popup_destroy);
}

on_popup_commit :: (popup: *Popup, _: *void) {
    wlr := popup.wlr;
    if !wlr.base.initial_commit  return;

    parent := popup_parent_tree(wlr.parent);
    if !parent {
        wlr_xdg_popup_destroy(wlr);  // This also frees `popup`.
        return;
    }
    tree := wlr_scene_xdg_surface_create(parent, wlr.base);
    wlr.base.data = tree;  // Nested popups look up their parent tree here.
    unconstrain_popup(wlr, tree);
    wlr_xdg_surface_schedule_configure(wlr.base);

    popup.tree = tree;
    unlisten(*popup.commit);
    listen(*popup.map,        *wlr.base.surface.events.map,   popup, on_popup_map);
    listen(*popup.unmap,      *wlr.base.surface.events.unmap, popup, on_popup_unmap);
    listen(*popup.reposition, *wlr.events.reposition,         popup, on_popup_reposition);
}

// Menus that follow what they belong to ask to be placed again. wlroots sends the configure.
on_popup_reposition :: (popup: *Popup, _: *void) {
    unconstrain_popup(popup.wlr, popup.tree);
}

on_popup_map :: (popup: *Popup, _: *void) {
    wl_event_loop_add_idle(server.event_loop, on_refocus_idle, null);
}

on_popup_unmap :: (popup: *Popup, _: *void) {
    wl_event_loop_add_idle(server.event_loop, on_refocus_idle, null);
}

on_popup_destroy :: (popup: *Popup, _: *void) {
    unlisten(*popup.commit, *popup.map, *popup.unmap, *popup.reposition, *popup.destroy);
    free(popup);
    wl_event_loop_add_idle(server.event_loop, on_refocus_idle, null);
}

#scope_file

popup_parent_tree :: (surface: *wlr_surface) -> *wlr_scene_tree {
    if !surface  return null;

    xdg := wlr_xdg_surface_try_from_wlr_surface(surface);
    if xdg  return cast(*wlr_scene_tree) xdg.data;

    layer := wlr_layer_surface_v1_try_from_wlr_surface(surface);
    if layer && layer.data  return (cast(*Layer_Surface) layer.data).popups;
    return null;
}

// Keeps the popup on the output of the window or layer surface it belongs to.
unconstrain_popup :: (wlr: *wlr_xdg_popup, tree: *wlr_scene_tree) {
    node := tree.node.parent;
    while node && !node.node.data  node = node.node.parent;
    if !node  return;

    // The box is relative to the surface of that window or layer surface.
    owner := cast(*Owner) node.node.data;
    area: Rect;
    x, y: s32;
    if owner.kind == .VIEW {
        view := cast(*View) owner;
        if !view.output  return;
        area = view.output.usable;
        border := view_border(view);
        if view.fullscreen  area = view.output.area;
        geometry := view.toplevel.base.geometry;
        x = view.rect.x + border - geometry.x;
        y = view.rect.y + border - geometry.y;
    } else {
        layer := cast(*Layer_Surface) owner;
        if !layer.output  return;
        area = layer.output.area;
        x = layer.scene.tree.node.x;
        y = layer.scene.tree.node.y;
    }

    box: wlr_box;
    box.x      = area.x - x;
    box.y      = area.y - y;
    box.width  = area.width;
    box.height = area.height;
    wlr_xdg_popup_unconstrain_from_box(wlr, *box);
}
