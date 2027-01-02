// ext-workspace-v1: the tags of each output, for bars (Waybar's ext/workspaces and the like).
//
// Each output is a workspace group and each tag a workspace in it. Several can be active,
// as with toggle-view. Activating one views that tag; deactivating takes it out of view.

Output_Workspaces :: struct {
    group:   *wlr_ext_workspace_group_handle_v1;
    handles: [MAX_TAGS] *wlr_ext_workspace_handle_v1;  // Indexed by tag, null if not shown.
}

workspace_init :: () {
    manager = wlr_ext_workspace_manager_v1_create(server.display, 1);
    listen(*commit, *manager.events.commit, *server, on_commit);
}

workspace_finish :: () {
    unlisten(*commit);
}

// Brings the workspaces up to date. wlroots sends only what differs.
workspace_sync :: () {
    for output: server.outputs {
        if output.mirror.source || !output.area.width {
            workspace_output_destroy(output);
            continue;
        }

        state := *output.workspaces;
        if !state.group {
            state.group = wlr_ext_workspace_group_handle_v1_create(manager, 0);
            wlr_ext_workspace_group_handle_v1_output_enter(state.group, output.wlr);
        }

        occupied, urgent: u32;
        for server.views {
            if it.output != output  continue;
            occupied |= it.tags;
            if it.urgent  urgent |= it.tags;
        }

        // The first `tag-count` always, and any higher one while it is in use.
        for tag: 0..MAX_TAGS - 1 {
            bit    := cast(u32) 1 << cast(u32) tag;
            wanted := tag < config.tag_count || ((occupied | output.tags) & bit);
            handle := state.handles[tag];
            if !wanted {
                if handle  wlr_ext_workspace_handle_v1_destroy(handle);
                state.handles[tag] = null;
                continue;
            }
            if !handle  handle = create_handle(output, state, tag);
            state.handles[tag] = handle;
            name := tag_name(*config, to_string(output.wlr.name), tag + 1);
            if !name  name = tprint("%", tag + 1);
            wlr_ext_workspace_handle_v1_set_name(handle, temp_c_string(name));
            wlr_ext_workspace_handle_v1_set_active(handle, (output.tags & bit) != 0);
            wlr_ext_workspace_handle_v1_set_urgent(handle, (urgent & bit) != 0);
        }
    }
}

workspace_output_destroy :: (output: *Output) {
    state := *output.workspaces;
    for state.handles {
        if it  wlr_ext_workspace_handle_v1_destroy(it);
    }
    if state.group  wlr_ext_workspace_group_handle_v1_destroy(state.group);
    state.* = .{};
}

#scope_file

// ext_workspace_handle_v1's workspace_capabilities, which the bindings do not include.
CAN_ACTIVATE   :: cast(u32) 1;
CAN_DEACTIVATE :: cast(u32) 2;

manager: *wlr_ext_workspace_manager_v1;
commit:  Listener;

create_handle :: (output: *Output, state: *Output_Workspaces, tag: int) -> *wlr_ext_workspace_handle_v1 {
    // The id lets a bar recognise the workspace again after a restart.
    id := temp_c_string(tprint("%:%", to_string(output.wlr.name), tag + 1));
    handle := wlr_ext_workspace_handle_v1_create(manager, id, CAN_ACTIVATE | CAN_DEACTIVATE);
    wlr_ext_workspace_handle_v1_set_group(handle, state.group);
    coordinate := cast(u32) tag;
    wlr_ext_workspace_handle_v1_set_coordinates(handle, *coordinate, 1);
    return handle;
}

// A bar sends its requests together and then commits them.
on_commit :: (_: *Server, data: *void) {
    event := cast(*wlr_ext_workspace_v1_commit_event) data;
    if server.locked  return;

    probe: wlr_ext_workspace_v1_request = ---;
    link_offset := cast(*u8) *probe.link - cast(*u8) *probe;

    for output: server.outputs {
        activated, deactivated: u32;
        link := event.requests.next;
        while link != event.requests {
            request := cast(*wlr_ext_workspace_v1_request) (cast(*u8) link - link_offset);
            link = link.next;
            if request.type == {
                case .ACTIVATE;    activated   |= tag_bit(output, request.activate.workspace);
                case .DEACTIVATE;  deactivated |= tag_bit(output, request.deactivate.workspace);
            }
        }
        if !activated && !deactivated  continue;

        // Activating replaces what was in view, like pressing the tag's key.
        tags := ifx activated then activated else output.tags;
        tags &= ~deactivated;
        if !tags || tags == output.tags  continue;

        server.selected_output = output;
        argument: Argument;
        argument.i = xx tags;
        view_tags(argument);
        focus_top();
    }
}

tag_bit :: (output: *Output, workspace: *wlr_ext_workspace_handle_v1) -> u32 {
    if !workspace  return 0;
    for output.workspaces.handles {
        if it == workspace  return cast(u32) 1 << cast(u32) it_index;
    }
    return 0;
}
