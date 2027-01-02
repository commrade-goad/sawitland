VERSION :: "0.0.17";

main :: () {
    startup_command, config_file: string;
    log_file := true;
    args := get_command_line_arguments();
    for 1..args.count-1 {
        if args[it] == "-s" && it+1 < args.count  startup_command = args[it+1];
        if args[it] == "-c" && it+1 < args.count  config_file = args[it+1];
        if args[it] == "-no-log"                  log_file = false;
    }

    if log_file  log_to_file();  // Before wlroots looks at whether stderr is a terminal.
    wlr_log_init(.INFO, null);
    callback_context = context;
    config_init(config_file);

    if !server_init() {
        log_error("Failed to set up the compositor.");
        exit(1);
    }
    server_run(startup_command);
    server_finish();
}

#import "Basic";
#import "Math";
#import "String";
Posix :: #import "POSIX";
#import "Wlroots";
#import "Tiling";
#import "JL";
#import "File";
#import "File_Utilities";

#load "log_file.jai";
#load "config.jai";
#load "config_lisp.jai";
#load "config_watch.jai";
#load "config_reload.jai";
#load "server.jai";
#load "output.jai";
#load "mirror.jai";
#load "modes.jai";
#load "filter.jai";
#load "picture.jai";
#load "gestures.jai";
#load "touch.jai";
#load "tablet.jai";
#load "color.jai";
#load "taskbar.jai";
#load "workspace.jai";
#load "view.jai";
#load "client.jai";
#load "xwayland.jai";
#load "layer_shell.jai";
#load "popup.jai";
#load "focus.jai";
#load "transaction.jai";
#load "animation.jai";
#load "keyboard.jai";
#load "input.jai";
#load "ime.jai";
#load "lock.jai";
#load "idle.jai";
#load "output_management.jai";
#load "protocols.jai";
#load "pointer.jai";
#load "actions.jai";
#load "spawn.jai";
#load "status.jai";
#load "ipc.jai";
#load "ipc_query.jai";
#load "define.jai";
#if COMPUTER_USE  #load "computer_use.jai";
