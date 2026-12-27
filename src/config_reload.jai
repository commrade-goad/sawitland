// Loads config.jlisp at startup and again whenever it, or a file it requires, changes.
// A file with a mistake in it is reported and the running settings are kept.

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

reload :: () {
    watch_clear(*watch);
    loaded := default_config();
    ok, error := config_load(config_path, *loaded, *watch);
    if !ok {
        destroy_config(*loaded);
        log_error("Config not reloaded. %", error);
        return;
    }

    old := config;
    config = loaded;
    apply_config(*old);
    destroy_config(*old);
    log("Reloaded %.", config_path);
    ipc_notify(.RELOAD);
    run_execs();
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
    focused := focused_view();
    for server.views  set_border_color(it, it == focused);

    keyboard_changed := old.xkb_rules != config.xkb_rules || old.xkb_model != config.xkb_model ||
                        old.xkb_layout != config.xkb_layout || old.xkb_variant != config.xkb_variant ||
                        old.xkb_options != config.xkb_options ||
                        old.repeat_rate != config.repeat_rate || old.repeat_delay != config.repeat_delay;
    reconfigure_input(keyboard_changed);
    for input_devices {
        if it.device.type == .TOUCH   map_touch_device(it.device);
        if it.device.type == .TABLET  map_tablet_device(it.device);
    }
    if old.cursor_size != config.cursor_size || old.cursor_theme != config.cursor_theme  load_cursor_theme();

    // Only what changed in the file, so that adjustments made while running survive.
    for output: server.outputs {
        _, was := monitor_rule(old, output.wlr);
        _, now := monitor_rule(*config, output.wlr);

        if was.mfact   != now.mfact    output.mfact   = now.mfact;
        if was.nmaster != now.nmaster  output.nmaster = now.nmaster;
        if was.layout  != now.layout   output.layout  = now.layout;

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
                        was.custom_mode != now.custom_mode || memcmp(*was.modeline, *now.modeline, size_of(Modeline)) != 0;
        if (was.scale != now.scale || was.transform != now.transform || was.subpixel != now.subpixel || mode_changed) &&
           output.wlr.enabled {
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
            wlr_output_commit_state(output.wlr, *state);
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
