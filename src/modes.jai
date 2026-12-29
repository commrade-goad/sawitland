// The monitor settings about the picture: mode, modeline, subpixel and scale filter.

Scale_Filter :: enum { LINEAR; NEAREST; SMART; }  // SMART is nearest at whole scales.

// drmModeModeInfo from libdrm, which is kernel ABI.
Modeline :: struct {
    clock: u32;  // kHz. 0 means there is no modeline.
    hdisplay, hsync_start, hsync_end, htotal, hskew: u16;
    vdisplay, vsync_start, vsync_end, vtotal, vscan: u16;
    vrefresh, flags, type: u32;
    name: [32] u8;
}

// Picks what the rule asks for. Returns false if it asks for nothing that can be had.
set_rule_mode :: (state: *wlr_output_state, wlr: *wlr_output, rule: Output_Settings) -> bool {
    if rule.modeline.clock {
        if !wlr_output_is_drm(wlr) {
            log_error("Modelines only work on real monitors, not %.", to_string(wlr.name));
            return false;
        }
        modeline := rule.modeline;
        mode := wlr_drm_connector_add_mode(wlr, *modeline);  // Adds each one only once.
        if !mode  return false;
        wlr_output_state_set_mode(state, mode);
        return true;
    }
    if !rule.width  return false;

    // wl_list_for_each is a C macro.
    probe: wlr_output_mode = ---;
    link_offset := cast(*u8) *probe.link - cast(*u8) *probe;
    best: *wlr_output_mode;
    link := wlr.modes.next;
    while link != *wlr.modes {
        mode := cast(*wlr_output_mode) (cast(*u8) link - link_offset);
        link = link.next;
        if mode.width != rule.width || mode.height != rule.height  continue;
        // Without a refresh rate the fastest, otherwise the closest.
        if !best                                                            best = mode;
        else if !rule.refresh                                             { if mode.refresh > best.refresh  best = mode; }
        else if abs(mode.refresh - rule.refresh) < abs(best.refresh - rule.refresh)  best = mode;
    }

    // Within 1 Hz, so that "60" finds 59.94.
    if best && (!rule.refresh || abs(best.refresh - rule.refresh) <= 1000) && !rule.custom_mode {
        wlr_output_state_set_mode(state, best);
        return true;
    }
    if rule.custom_mode {
        wlr_output_state_set_custom_mode(state, rule.width, rule.height, rule.refresh);
        return true;
    }
    log_error("% has no mode %x% at that rate. ('custom-mode t forces it.)", to_string(wlr.name), rule.width, rule.height);
    return false;
}

// "1920x1080" or "2560x1440@143.91"
parse_mode :: (text: string) -> ok: bool, width: s32, height: s32, refresh: s32 {
    parts := split(text, "@",, temp);
    if parts.count < 1 || parts.count > 2  return false, 0, 0, 0;
    size := split(parts[0], "x",, temp);
    if size.count != 2  return false, 0, 0, 0;

    width,  width_ok  := parse_whole(size[0]);
    height, height_ok := parse_whole(size[1]);
    hz: float64;
    hz_ok := true;
    if parts.count == 2  hz, hz_ok = parse_decimal(parts[1]);
    ok := width_ok && height_ok && hz_ok && width > 0 && width <= 16384 && height > 0 && height <= 16384 && hz >= 0 && hz <= 1000;
    if !ok  return false, 0, 0, 0;
    return true, xx width, xx height, cast(s32) (hz * 1000 + 0.5);
}

// The numbers cvt and xrandr print: "148.50 1920 2008 2052 2200 1080 1084 1089 1125 +hsync +vsync"
parse_modeline :: (text: string) -> ok: bool, modeline: Modeline {
    mode: Modeline;
    words: [..] string;
    words.allocator = temp;
    for split(text, " ",, temp)  if it  array_add(*words, it);
    if words.count < 9  return false, mode;

    mhz, clock_ok := parse_decimal(words[0]);
    if !clock_ok || !(mhz > 0 && mhz < 4000)  return false, mode;
    values: [8] int;
    for 0..7 {
        value, ok := parse_whole(words[it + 1]);
        if !ok || value <= 0 || value > 0xffff  return false, mode;
        values[it] = value;
    }
    for 0..7  if (it % 4) && values[it] < values[it - 1]  return false, mode;  // display <= sync <= total

    mode.clock       = cast(u32) (mhz * 1000 + 0.5);
    mode.hdisplay    = xx values[0];
    mode.hsync_start = xx values[1];
    mode.hsync_end   = xx values[2];
    mode.htotal      = xx values[3];
    mode.vdisplay    = xx values[4];
    mode.vsync_start = xx values[5];
    mode.vsync_end   = xx values[6];
    mode.vtotal      = xx values[7];
    for 9..words.count - 1 {
        flag := to_lower_copy(words[it],, temp);
        if flag == {
            case "+hsync";      mode.flags |= 1;
            case "-hsync";      mode.flags |= 2;
            case "+vsync";      mode.flags |= 4;
            case "-vsync";      mode.flags |= 8;
            case "interlace";   mode.flags |= 16;
            case "doublescan";  mode.flags |= 32;
            case;               return false, mode;
        }
    }
    refresh := cast(float64) mode.clock * 1000 / (cast(float64) mode.htotal * mode.vtotal);
    if mode.flags & 16  refresh *= 2;
    if mode.flags & 32  refresh /= 2;
    mode.vrefresh = cast(u32) (refresh + 0.5);
    mode.type     = 32;  // DRM_MODE_TYPE_USERDEF, the only kind that can be added.
    name := tprint("%x%", mode.hdisplay, mode.vdisplay);
    memcpy(mode.name.data, name.data, min(name.count, 31));
    return true, mode;
}

#scope_file

parse_whole :: (text: string) -> int, bool {
    value, ok, rest := string_to_int(text);
    return value, ok && !rest.count;
}

parse_decimal :: (text: string) -> float64, bool {
    value, ok, rest := string_to_float64(text);
    return value, ok && !rest.count;
}
