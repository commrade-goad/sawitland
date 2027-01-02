Layer_Surface :: struct {
    #as using owner: Owner;

    wlr:    *wlr_layer_surface_v1;
    scene:  *wlr_scene_layer_surface_v1;
    popups: *wlr_scene_tree;
    output: *Output;
    mapped: bool;

    commit, map, unmap, destroy: Listener;
}

on_new_layer_surface :: (_: *Server, data: *void) {
    wlr := cast(*wlr_layer_surface_v1) data;
    if !wlr.output {
        if !server.selected_output {
            wlr_layer_surface_v1_destroy(wlr);
            return;
        }
        wlr.output = server.selected_output.wlr;
    }

    layer := New(Layer_Surface);
    layer.kind   = .LAYER_SURFACE;
    layer.wlr    = wlr;
    layer.output = cast(*Output) wlr.output.data;
    wlr.data     = layer;  // Popups find their parent tree through this.

    parent := server.layers[scene_layer_of(wlr.pending.layer)];
    layer.scene  = wlr_scene_layer_surface_v1_create(parent, wlr);
    layer.popups = wlr_scene_tree_create(popup_layer_of(wlr.pending.layer));
    layer.scene.tree.node.data = layer;
    layer.popups.node.data     = layer;

    listen(*layer.commit,    *wlr.surface.events.commit, layer, on_layer_commit);
    listen(*layer.map,       *wlr.surface.events.map,    layer, on_layer_map);
    listen(*layer.unmap,     *wlr.surface.events.unmap,  layer, on_layer_unmap);
    listen(*layer.destroy,   *wlr.events.destroy,        layer, on_layer_destroy);

    array_add(*layer.output.layer_surfaces, layer);
}

scene_layer_of :: (layer: zwlr_layer_shell_v1_layer) -> Scene_Layer {
    if layer == {
        case .BACKGROUND; return .BACKGROUND;
        case .BOTTOM;     return .BOTTOM;
        case .TOP;        return .TOP;
    }
    return .OVERLAY;
}

// Popups of surfaces below the windows still have to open above them.
popup_layer_of :: (layer: zwlr_layer_shell_v1_layer) -> *wlr_scene_tree {
    if layer == .BACKGROUND || layer == .BOTTOM  return server.layers[Scene_Layer.TOP];
    return server.layers[scene_layer_of(layer)];
}

// Exclusive surfaces go first so the others fit into what remains.
arrange_layer_surfaces :: (output: *Output) {
    full: wlr_box;
    full.x      = output.area.x;
    full.y      = output.area.y;
    full.width  = output.area.width;
    full.height = output.area.height;
    usable := full;

    for exclusive: bool.[true, false] {
        for layer: zwlr_layer_shell_v1_layer.[.OVERLAY, .TOP, .BOTTOM, .BACKGROUND] {
            for output.layer_surfaces {
                if !it.wlr.initialized || it.wlr.current.layer != layer  continue;
                if (it.wlr.current.exclusive_zone > 0) != exclusive      continue;

                wlr_scene_layer_surface_v1_configure(it.scene, *full, *usable);
                wlr_scene_node_set_position(*it.popups.node, it.scene.tree.node.x, it.scene.tree.node.y);
            }
        }
    }
    output.usable = .{usable.x, usable.y, usable.width, usable.height};
}

on_layer_commit :: (layer: *Layer_Surface, _: *void) {
    if !layer.output  return;

    if !layer.wlr.initial_commit && !layer.wlr.current.committed  return;

    parent := server.layers[scene_layer_of(layer.wlr.current.layer)];
    if layer.scene.tree.node.parent != parent {
        wlr_scene_node_reparent(*layer.scene.tree.node, parent);
        wlr_scene_node_reparent(*layer.popups.node, popup_layer_of(layer.wlr.current.layer));
    }

    old_layout := layer.output.usable;
    arrange_layer_surfaces(layer.output);
    if layer.output.usable != old_layout {
        arrange(layer.output);
    }

    if server.focused_layer == layer && layer.wlr.current.keyboard_interactive == .NONE {
        server.focused_layer = null;
        focus_top();
    }
}

on_layer_map :: (layer: *Layer_Surface, _: *void) {
    layer.mapped = true;
    current := layer.wlr.current;
    if current.keyboard_interactive == .EXCLUSIVE && cast(u32) current.layer >= cast(u32) zwlr_layer_shell_v1_layer.TOP {
        if top_interactive_layer(layer.output) == layer  focus_layer(layer);
    }
    arrange_layer_surfaces(layer.output);
    arrange(layer.output);
    pointer_refocus();
}

on_layer_unmap :: (layer: *Layer_Surface, _: *void) {
    layer.mapped = false;

    // Arrange the others without it: wlroots forgets its configures on unmap.
    output := layer.output;
    if output {
        index := -1;
        for output.layer_surfaces  if it == layer  index = it_index;
        if index >= 0 {
            array_ordered_remove_by_index(*output.layer_surfaces, index);
            arrange_layer_surfaces(output);
            arrange(layer.output);
            array_insert_at(*output.layer_surfaces, layer, index);
        }
    }

    if server.focused_layer == layer {
        server.focused_layer = null;
        focus_top();
    }
    pointer_refocus();
}

on_layer_destroy :: (layer: *Layer_Surface, _: *void) {
    unlisten(*layer.commit, *layer.map, *layer.unmap, *layer.destroy);
    wlr_scene_node_destroy(*layer.popups.node);

    output := layer.output;
    if output {
        array_ordered_remove_by_value(*output.layer_surfaces, layer);
        arrange_layer_surfaces(output);
        arrange(output);
    }
    free(layer);
}

#scope_file

operator == :: (a: Rect, b: Rect) -> bool {
    return a.x == b.x && a.y == b.y && a.width == b.width && a.height == b.height;
}
