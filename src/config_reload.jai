RELOAD_DELAY_MS :: cast(s32) 100;  // Lets an editor finish saving.

// Runs before server_init, which reads the settings.
config_init :: (override: string) {
    if override {
        config_path = copy_string(override);
        if config_path[0] != #char "/"  config_path = sprint("%/%", get_working_directory(), override);
    } else {
        base := environment("XDG_CONFIG_HOME");
        if !base  base = tprint("%/.config", environment("HOME"));
        config_path = sprint("%/sawitland/config.jlisp", base);
    }

    watch_init(*watch);
    if watch.fd < 0  log_error("No inotify, config.jlisp will not be reloaded.");

    config = default_config();
    loaded := default_config();
    ok, error := config_load(config_path, *loaded, *watch);
    if ok {
        destroy_config(*config);
        config = loaded;
    } else {
        destroy_config(*loaded);
        log_error("%", error);
    }
}

config_watch_start :: () {
    if watch.fd < 0  return;
    reload_timer = wl_event_loop_add_timer(server.event_loop, on_reload_timer, null);
    watch_source = wl_event_loop_add_fd(server.event_loop, watch.fd, 1, on_watch_readable, null);  // 1: readable.
}

config_watch_finish :: () {
    if watch_source  wl_event_source_remove(watch_source);
    if reload_timer  wl_event_source_remove(reload_timer);
    watch_source = null;
    reload_timer = null;
    watch_close(*watch);
}

reload :: () -> bool, string {
    watch_clear(*watch);
    loaded := default_config();
    ok, error := config_load(config_path, *loaded, *watch);
    if !ok {
        destroy_config(*loaded);
        log_error("Config not reloaded. %", error);
        ipc_notify(
            .RELOAD_FAILED,
            tprint("reload_failed: %\n", replace(error, "\n", "|> "))
        );
        return false, error;
    }

    old := config;
    config = loaded;
    apply_config(*old);
    destroy_config(*old);
    log("Reloaded %.", config_path);
    ipc_notify(.RELOAD);
    run_execs();
    return true, "";
}

// Runs what config.jlisp asked for with (exec ...) and (exec-once ...).
run_execs :: () {
    for config.execs {
        if it.once {
            if array_find(executed, it.command)  continue;
            array_add(*executed, copy_string(it.command));
        }
        spawn(it.command);
    }
}

// Bindings and most flags are read when used. This is for what was copied somewhere.
apply_config :: (old: *Config) {
    for server.outputs {
        wlr_scene_rect_set_color(it.background, *config.root_color);
        wlr_scene_rect_set_color(it.fullscreen_background, *config.fullscreen_color);
    }
    lock_set_color();
    if config.tag_count < old.tag_count {
        mask := (cast(u32) 1 << cast(u32) config.tag_count) - 1;
        last := cast(u32) 1 << cast(u32) (config.tag_count - 1);
        for server.views {
            kept := it.tags & mask;
            it.tags = ifx kept then kept else last;
        }
        for server.outputs {
            kept := it.tags & mask;
            it.tags = ifx kept then kept else last;
            it.previous_tags &= mask;
        }
        focus_top();
    }
    focused := focused_view();
    for server.views  set_border_color(it, it == focused);

    print_status();  // `tag-count` may have changed what bars should show.
    reconfigure_input();
    map_input_to_outputs();
    if old.cursor_size != config.cursor_size || old.cursor_theme != config.cursor_theme  load_cursor_theme();

    // Only what changed in the file, so that adjustments made while running survive.
    for output: server.outputs {
        _, was := output_settings(old, to_string(output.wlr.name));
        _, now := output_settings(*config, to_string(output.wlr.name));

        if was.master_factor != now.master_factor  output.mfact   = now.master_factor;
        if was.master_count  != now.master_count   output.nmaster = now.master_count;
        if was.layout        != now.layout         output.layout  = now.layout;

        if was.enabled != now.enabled  set_output_enabled(output, now.enabled);

        if was.adaptive_sync != now.adaptive_sync && output.wlr.enabled {
            state: wlr_output_state;
            wlr_output_state_init(*state);
            set_adaptive_sync(*state, output.wlr, now.adaptive_sync);
            wlr_output_commit_state(output.wlr, *state);
            wlr_output_state_finish(*state);
        }
        // Loaded again on every reload, in case the file itself was replaced.
        if was.icc || now.icc {
            set_color_profile(output, now.icc);
            wlr_output_schedule_frame(output.wlr);
        }

        if was.scale_filter != now.scale_filter {
            output.scale_filter = now.scale_filter;
            wlr_output_schedule_frame(output.wlr);
        }

        mode_changed := was.width != now.width || was.height != now.height || was.refresh != now.refresh ||
                        was.custom_mode != now.custom_mode || memcmp(*was.modeline, *now.modeline, size_of(drmModeModeInfo)) != 0;
        changed := was.scale != now.scale || was.transform != now.transform || was.subpixel != now.subpixel || mode_changed;
        if !output.wlr.enabled {
            // enable_output does it then.
            output.rule_stale ||= changed || was.adaptive_sync != now.adaptive_sync;
        } else if changed {
            state: wlr_output_state;
            wlr_output_state_init(*state);
            wlr_output_state_set_scale(*state, now.scale);
            wlr_output_state_set_transform(*state, now.transform);
            if was.subpixel != now.subpixel  wlr_output_state_set_subpixel(*state, now.subpixel);
            preferred := wlr_output_preferred_mode(output.wlr);
            if mode_changed && !(set_rule_mode(*state, output.wlr, now) && wlr_output_test_state(output.wlr, *state)) {
                // The setting was removed, or does not work: back to the monitor's own.
                if preferred  wlr_output_state_set_mode(*state, preferred);
            }
            if !wlr_output_commit_state(output.wlr, *state) {
                log_error("Could not apply settings to output %.", to_string(output.wlr.name));
            }
            wlr_output_state_finish(*state);
        }
        if (was.x != now.x || was.y != now.y) && wlr_output_layout_get(server.output_layout, output.wlr) {
            if now.x == -1 && now.y == -1  wlr_output_layout_add_auto(server.output_layout, output.wlr);
            else                           wlr_output_layout_add(server.output_layout, output.wlr, now.x, now.y);
        }
    }

    // Rearranges every output, for gaps and border widths.
    on_layout_change(*server, null);
    update_mirrors();
}

#scope_file

config_path:  string;
executed:     [..] string;  // The exec-once commands that have run.
watch:        Config_Watch;
watch_source: *wl_event_source;
reload_timer: *wl_event_source;

on_watch_readable :: (fd: s32, mask: u32, data: *void) -> s32 #c_call {
    push_context callback_context {
        if watch_changed(*watch)  wl_event_source_timer_update(reload_timer, RELOAD_DELAY_MS);
    }
    return 0;
}

on_reload_timer :: (data: *void) -> s32 #c_call {
    push_context callback_context {
        reload();
    }
    return 0;
}
