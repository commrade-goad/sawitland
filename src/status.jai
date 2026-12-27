// The same lines dwl prints, so bars written for it work (dwlb, Waybar's dwl/tags).
// The startup command reads them on stdin. Without one they go to stdout.

// Cheap to call often: it prints once per event loop turn, and only if something changed.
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

last_status: string;

on_status_idle :: (_: *void) #c_call {
    push_context callback_context {
        server.status_idle = null;
        ipc_notify(.STATUS);
        taskbar_sync();
        write_status();
    }
}

write_status :: () {
    builder: String_Builder;
    builder.allocator = temp;

    for output: server.outputs {
        if output.mirror.source  continue;
        name := to_string(output.wlr.name);

        occupied, urgent: u32;
        top: *View;
        tiled: int;
        for server.views {
            if it.output != output  continue;
            if view_visible(it, output) && !it.floating && !it.fullscreen  tiled += 1;
            occupied |= it.tags;
            if it.urgent  urgent |= it.tags;
        }
        for server.focus_stack  if view_visible(it, output) { top = it; break; }

        if top {
            print_to_builder(*builder, "% title %\n",  name, to_string(view_title(top)));
            print_to_builder(*builder, "% appid %\n",  name, to_string(view_app_id(top)));
            print_to_builder(*builder, "% fullscreen %\n", name, cast(int) top.fullscreen);
            print_to_builder(*builder, "% floating %\n",   name, cast(int) top.floating);
        } else {
            print_to_builder(*builder, "% title \n% appid \n% fullscreen \n% floating \n", name, name, name, name);
        }

        symbol: string;
        if output.layout == {
            case .TILE;     symbol = "[]=";
            case .MONOCLE;  symbol = ifx tiled then tprint("[%]", tiled) else "[M]";
            case .FLOATING; symbol = "><>";
        }

        selected_tags: u32;
        if top  selected_tags = top.tags;
        print_to_builder(*builder, "% selmon %\n", name, cast(int) (output == server.selected_output));
        print_to_builder(*builder, "% tags % % % %\n", name, occupied, output.tags, selected_tags, urgent);
        print_to_builder(*builder, "% layout %\n", name, symbol);
    }

    status := builder_to_string(*builder,, temp);
    if status == last_status  return;
    free(last_status);
    last_status = copy_string(status);

    // stdout does not block: a bar that stops reading loses updates instead of freezing us.
    Posix.write(1, status.data, xx status.count);
}
