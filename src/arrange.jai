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
