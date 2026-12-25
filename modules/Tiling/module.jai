// Layout math only; knows nothing about Wayland.

Rect :: struct {
    x, y, width, height: s32;
}

Layout :: enum {
    TILE;
    MONOCLE;
    FLOATING;
}

// Master area on the left, the rest stacked on the right.
tile :: (area: Rect, rects: [] Rect, nmaster: int, mfact: float, gap: s32) {
    count := rects.count;
    if !count  return;

    inner   := shrink(area, gap);
    masters := clamp(nmaster, 0, count);

    master_width: s32 = inner.width;
    if masters == 0              master_width = 0;
    else if count > masters      master_width = cast(s32) ((inner.width - gap) * mfact);

    stack_x: s32 = inner.x;
    if masters  stack_x += master_width + gap;

    column(.{inner.x, inner.y, master_width, inner.height}, array_view(rects, 0, masters), gap);
    column(.{stack_x, inner.y, inner.x + inner.width - stack_x, inner.height},
           array_view(rects, masters, count - masters), gap);
}

monocle :: (area: Rect, rects: [] Rect, gap: s32) {
    for * rects  it.* = shrink(area, gap);
}

shrink :: (r: Rect, amount: s32) -> Rect {
    return .{r.x + amount, r.y + amount, r.width - 2*amount, r.height - 2*amount};
}

#scope_file

column :: (area: Rect, rects: [] Rect, gap: s32) {
    y := area.y;
    for * rects {
        remaining := cast(s32) (rects.count - it_index);
        // Dividing what is left spreads the rounding pixels over the column.
        height := (area.y + area.height - y - (remaining - 1) * gap) / remaining;
        it.* = .{area.x, y, area.width, height};
        y += height + gap;
    }
}

clamp :: (value: int, low: int, high: int) -> int {
    return ifx value < low then low else ifx value > high then high else value;
}

array_view :: (array: [] $T, start: int, count: int) -> [] T {
    view: [] T = ---;
    view.data  = array.data + start;
    view.count = count;
    return view;
}
