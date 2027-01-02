// Coalesces compositor state changes once per event loop turn, syncs the foreign
// taskbar protocol, and notifies IPC subscribers only for categories that changed.

print_status :: () {
    if !server.status_idle {
        server.status_idle = wl_event_loop_add_idle(server.event_loop, on_status_idle, null);
    }
}

status_finish :: () {
    if server.status_idle  wl_event_source_remove(server.status_idle);
    server.status_idle = null;
}

#scope_file

State_Hashes :: struct {
    tags:   u64;
    focus:  u64;
    layout: u64;
}

last_hashes: State_Hashes;

on_status_idle :: (_: *void) #c_call {
    push_context callback_context {
        server.status_idle = null;
        taskbar_sync();
        workspace_sync();

        now := compute_state_hashes();
        events: Ipc_Event;
        if now.tags   != last_hashes.tags    events |= .TAGS;
        if now.focus  != last_hashes.focus   events |= .FOCUS;
        if now.layout != last_hashes.layout  events |= .LAYOUT;
        last_hashes = now;

        if events  ipc_notify(events);
    }
}

compute_state_hashes :: () -> State_Hashes {
    FNV_OFFSET :: 0xcbf29ce484222325;
    tags_h:   u64 = FNV_OFFSET;
    focus_h:  u64 = FNV_OFFSET;
    layout_h: u64 = FNV_OFFSET;

    for output: server.outputs {
        if output.mirror.source  continue;
        hash_u64(*tags_h, cast(u64) output);
        hash_bool(*tags_h, output == server.selected_output);
        hash_u64(*tags_h, output.tags);

        hash_u64(*layout_h, cast(u64) output);
        hash_u64(*layout_h, cast(u64) cast(int) output.layout);
        hash_u64(*layout_h, cast(u64) output.nmaster);
        mfact := output.mfact;
        mfact_bits: u32;
        memcpy(*mfact_bits, *mfact, size_of(u32));
        hash_u64(*layout_h, mfact_bits);
    }

    for config.tag_names {
        hash_u64(*tags_h, cast(u64) it.tag);
        for byte: cast([] u8) it.output  hash_byte(*tags_h, byte);
        hash_byte(*tags_h, 0);
        for byte: cast([] u8) it.name    hash_byte(*tags_h, byte);
    }

    for view: server.views {
        hash_u64(*tags_h, cast(u64) view.output);
        hash_u64(*tags_h, view.tags);
        hash_bool(*tags_h, view.urgent);
        hash_bool(*tags_h, view.sticky);
    }

    top := focused_view();
    hash_u64(*focus_h, cast(u64) top);
    if top {
        hash_cstr(*focus_h, view_title(top));
        hash_cstr(*focus_h, view_app_id(top));
        hash_bool(*focus_h, top.fullscreen);
        hash_bool(*focus_h, top.floating);
    }

    return .{tags = tags_h, focus = focus_h, layout = layout_h};
}

hash_byte :: (h: *u64, b: u8) {
    h.* ^= b;
    h.* *= 0x100000001b3;
}

hash_bool :: (h: *u64, v: bool) {
    hash_byte(h, ifx v then cast(u8) 1 else cast(u8) 0);
}

hash_u64 :: (h: *u64, v: u64) {
    x := v;
    for 0..7 {
        hash_byte(h, cast(u8) (x & 0xff));
        x >>= 8;
    }
}

hash_cstr :: (h: *u64, s: *u8) {
    if !s { hash_byte(h, 0xff); return; }
    p := s;
    while p.* {
        hash_byte(h, p.*);
        p += 1;
    }
    hash_byte(h, 0);
}
