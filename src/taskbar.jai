// wlr-foreign-toplevel-management: docks and taskbars can list windows and focus, close
// or fullscreen them. There is no minimize in sawitland, so those requests do nothing.

Taskbar_Handle :: struct {
    wlr:    *wlr_foreign_toplevel_handle_v1;
    output: *wlr_output;  // The one it was last told the window is on.
    activate, fullscreen, close: Listener;
}

taskbar_init :: () {
    manager = wlr_foreign_toplevel_manager_v1_create(server.display);
}

taskbar_add :: (view: *View) {
    handle := New(Taskbar_Handle);
    handle.wlr  = wlr_foreign_toplevel_handle_v1_create(manager);
    view.taskbar = handle;
    listen(*handle.activate,   *handle.wlr.events.request_activate,   view, on_activate);
    listen(*handle.fullscreen, *handle.wlr.events.request_fullscreen, view, on_fullscreen);
    listen(*handle.close,      *handle.wlr.events.request_close,      view, on_close);
    taskbar_rename(view);
}

taskbar_rename :: (view: *View) {
    handle := view.taskbar;
    if !handle  return;
    title, app_id := view_title(view), view_app_id(view);
    wlr_foreign_toplevel_handle_v1_set_title(handle.wlr, ifx title then title else temp_c_string(""));
    wlr_foreign_toplevel_handle_v1_set_app_id(handle.wlr, ifx app_id then app_id else temp_c_string(""));
}

taskbar_remove :: (view: *View) {
    handle := view.taskbar;
    if !handle  return;
    unlisten(*handle.activate, *handle.fullscreen, *handle.close);
    wlr_foreign_toplevel_handle_v1_destroy(handle.wlr);
    free(handle);
    view.taskbar = null;
}

// Brings every handle up to date. wlroots sends only what differs.
taskbar_sync :: () {
    focused := focused_view();
    for server.views {
        handle := it.taskbar;
        if !handle  continue;
        output: *wlr_output;
        if it.output  output = it.output.wlr;
        if output != handle.output {
            if handle.output  wlr_foreign_toplevel_handle_v1_output_leave(handle.wlr, handle.output);
            if output         wlr_foreign_toplevel_handle_v1_output_enter(handle.wlr, output);
            handle.output = output;
        }
        wlr_foreign_toplevel_handle_v1_set_activated(handle.wlr, it == focused);
        wlr_foreign_toplevel_handle_v1_set_fullscreen(handle.wlr, it.fullscreen);
    }
}

#scope_file

manager: *wlr_foreign_toplevel_manager_v1;

on_activate :: (view: *View, _: *void) {
    if !view.output || server.locked  return;
    server.selected_output = view.output;
    if !view_visible(view, view.output) {
        argument: Argument;
        argument.i = xx view.tags;
        view_tags(argument);
    }
    focus_view(view);
}

on_fullscreen :: (view: *View, data: *void) {
    event := cast(*wlr_foreign_toplevel_handle_v1_fullscreen_event) data;
    view_set_fullscreen(view, event.fullscreen);
}

on_close :: (view: *View, _: *void) {
    view_close(view);
}
