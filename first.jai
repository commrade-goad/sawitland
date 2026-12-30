// Build script the available flag are [ release, bindings, vendor, install, noctl, computer_use, prefix=DIR ]
// release      -> build using .OPTIMIZED or -O2
// bindings     -> rebuilt the bindings
// vendor       -> fetch the wlroots deps and built them if not yet
// install      -> install to prefix= default: $HOME/.local (will drop sawitland, mandor-jaluk, and libs its needed)
// noctl        -> only build the compositor (mandor-jaluk will not be rebuilt or built at all)
// computer_use -> will include the computer_use config and command (so you can controll the compositor mouse,
//                 keyboard, etc from the IPC channel (not safe do it with your own risk))
// prefix=DIR   -> dont need explanation does it???

WLROOTS_GIT :: "https://gitlab.freedesktop.org/wlroots/wlroots.git";
WLROOTS_TAG :: "0.20.3";
WLROOTS_PKG :: "wlroots-0.20";

#run build();

build :: () {
    set_build_options_dc(.{do_output=false});
    set_working_directory(#filepath);

    release, regenerate, vendor, install, build_ctl, computer_use: bool;
    build_ctl = true;
    install_to: string;
    PREFIX_PREFIX :: "prefix=";
    for get_build_options().compile_time_command_line {
        if it == {
            case "release"      ;  release     = true;
            case "bindings"     ; regenerate   = true;
            case "vendor"       ;   vendor     = true;
            case "install"      ;  install     = true;
            case "noctl"        ; build_ctl    = false;
            case "computer_use" ; computer_use = true;
            case;
            if begins_with(it, PREFIX_PREFIX) {
                install_to = slice(it, PREFIX_PREFIX.count, it.count - PREFIX_PREFIX.count);
            } else { compiler_report(tprint("Unknown argument '%'.", it)); }
        }
    }
    if install_to && !install  compiler_report(tprint("% only goes with install.", PREFIX_PREFIX));
    if vendor  build_vendored_wlroots();

    prefix := tprint("%third_party/prefix", #filepath);
    old := get_env("PKG_CONFIG_PATH");
    set_env("PKG_CONFIG_PATH", tprint("%/lib/pkgconfig:%", prefix, old));
    old = get_env("LD_LIBRARY_PATH");
    set_env("LD_LIBRARY_PATH", tprint("%/lib:%", prefix, old));

    version := pkg_config("--modversion", WLROOTS_PKG);
    stamp   := read_entire_file("modules/Wlroots/bindings.stamp", log_errors=false);
    if regenerate || stamp != version || !file_exists("modules/Wlroots/bindings.jai") {
        generate_protocol_headers();
        if !generate_wlroots_bindings()  compiler_report("Bindings generation failed.");
        write_entire_file("modules/Wlroots/bindings.stamp", version);
    }

    if !install {
        compile_compositor(release, tprint("%build/", #filepath), computer_use = computer_use);
        if build_ctl {
            compile_eval(release, tprint("%build/", #filepath));
        }
        return;
    }

    destination := install_prefix(install_to);
    bin         := tprint("%/bin/", destination);
    make_directory(bin);

    // Only our own wlroots has to travel along; the system's is found where it is.
    library_dir := pkg_config("--variable=libdir", WLROOTS_PKG);
    private := "";
    if library_dir == tprint("%third_party/prefix/lib", #filepath) {
        private = tprint("%/lib/sawitland", destination);
        make_directory(private);
        // Replaced rather than overwritten, as a running sawitland has them mapped.
        run("/bin/sh", "-c", "cp -a --remove-destination \"$1\"/*.so* \"$2\"", "sh", library_dir, private);
    }

    compile_compositor(
        release, bin,
        installing = true,
        private_libraries = private.count > 0,
        computer_use = computer_use
    );
    if build_ctl {
        compile_eval(release, bin, installing = true);
    }
    print("INSTALLING into %\n", destination);
}

install_prefix :: (prefix: string) -> string {
    result := prefix;
    if !result                        result = tprint("%/.local", get_env("HOME"));
    else if begins_with(result, "~/") result = tprint("%/%", get_env("HOME"), slice(result, 2, result.count - 2));
    else if result[0] != #char "/"    result = tprint("%%", #filepath, result);
    while result.count > 1 && result[result.count - 1] == #char "/"  result.count -= 1;
    return result;
}

make_directory :: (path: string) {
    if !make_directory_if_it_does_not_exist(path, recursive=true) {
        compiler_report(tprint("Cannot create %.", path));
    }
}

build_vendored_wlroots :: () {
    prefix := tprint("%third_party/prefix", #filepath);
    if !file_exists("third_party/wlroots/meson.build") {
        run("git", "clone", "--depth=1", "--branch", WLROOTS_TAG, WLROOTS_GIT, "third_party/wlroots");
    }
    // $ORIGIN lets the libraries find each other after `install` has copied them.
    link_args := tprint("-Dc_link_args=-Wl,-rpath,$ORIGIN:%/lib", prefix);
    if !file_exists("third_party/wlroots/build/build.ninja") {
        run("meson", "setup", "third_party/wlroots/build", "third_party/wlroots",
            tprint("--prefix=%", prefix), "--libdir=lib", "--buildtype=release",
            "--wrap-mode=default", link_args, "-Dexamples=false", "-Dwerror=false", "-Drenderers=gles2,vulkan");
    } else {
        run("meson", "configure", "third_party/wlroots/build", link_args);
    }
    run("ninja", "-C", "third_party/wlroots/build", "install");

    old := get_env("PKG_CONFIG_PATH");
    set_env("PKG_CONFIG_PATH", tprint("%/lib/pkgconfig:%", prefix, old));
    old = get_env("LD_LIBRARY_PATH");
    set_env("LD_LIBRARY_PATH", tprint("%/lib:%", prefix, old));
}

generate_protocol_headers :: () {
    make_directory_if_it_does_not_exist("generated", recursive=true);
    scanner   := pkg_config("--variable=wayland_scanner", "wayland-scanner");
    protocols := pkg_config("--variable=pkgdatadir", "wayland-protocols");

    run(scanner, "server-header", tprint("%/stable/xdg-shell/xdg-shell.xml", protocols),
        "generated/xdg-shell-protocol.h");
    run(scanner, "server-header", tprint("%/unstable/pointer-constraints/pointer-constraints-unstable-v1.xml", protocols),
        "generated/pointer-constraints-unstable-v1-protocol.h");
    run(scanner, "server-header", "protocols/wlr-layer-shell-unstable-v1.xml",
        "generated/wlr-layer-shell-unstable-v1-protocol.h");
    run(scanner, "server-header", "protocols/wlr-output-power-management-unstable-v1.xml",
        "generated/wlr-output-power-management-unstable-v1-protocol.h");
}

compile_compositor :: (
    release: bool, output_path: string,
    installing := false, private_libraries := false,
    computer_use := false
) {
    w := compiler_create_workspace("sawitland");

    options                       := get_build_options(w);
    options.output_type            = .EXECUTABLE;
    options.output_executable_name = "sawitland";
    options.output_path            = output_path;

    if installing  options.intermediate_path = tprint("%build/.install/sawitland/", #filepath);
    if release  set_optimization(*options, .OPTIMIZED);
    make_directory(options.output_path);

    import_path: [..] string;
    array_add(*import_path, tprint("%modules", #filepath));
    array_add(*import_path, ..options.import_path);
    options.import_path = import_path;

    // Lets a vendored or non-standard wlroots be found at run time.
    linker: [..] string;
    if private_libraries  array_add(*linker, "-Wl,-rpath,$ORIGIN/../lib/sawitland");
    for library_dirs() {
        array_add(*linker, tprint("-L%", it));
        // An installed sawitland must not fall back on the source tree.
        if installing && begins_with(it, #filepath)  continue;
        array_add(*linker, tprint("-Wl,-rpath,%", it));
    }
    options.additional_linker_arguments = linker;

    set_build_options(options, w);
    add_build_string(tprint("COMPUTER_USE :: %;\n", ifx computer_use then "true" else "false"), w);
    add_build_file(tprint("%src/main.jai", #filepath), w);
}

// mandor-jaluk is the controller or the head (its just the ctl, or msg part of the wm).
compile_eval :: (release: bool, output_path: string, installing := false) {
    w := compiler_create_workspace("mandor-jaluk");

    options                       := get_build_options(w);
    options.output_type            = .EXECUTABLE;
    options.output_executable_name = "mandor-jaluk";
    options.output_path            = output_path;

    if installing  options.intermediate_path = tprint("%build/.install/eval/", #filepath);
    if release     set_optimization(*options, .OPTIMIZED);

    set_build_options(options, w);
    add_build_file(tprint("%tools/eval.jai", #filepath), w);
}

library_dirs :: () -> [] string {
    dirs: [..] string;
    for split(pkg_config("--libs-only-L", WLROOTS_PKG, "wayland-server", "xkbcommon"), " ") {
        if begins_with(it, "-L")  array_add(*dirs, slice(it, 2, it.count-2));
    }
    return dirs;
}

pkg_config :: (args: .. string) -> string {
    command: [..] string;
    array_add(*command, "pkg-config");
    array_add(*command, ..args);
    print("RUNNING: %\n", command);
    result, output, errors := run_command(..command, capture_and_return_output=true);
    if result.exit_code  compiler_report(tprint("pkg-config failed: %", errors));
    return trim(output);
}

run :: (command: .. string) {
    result := run_command(..command);
    if result.type != .EXITED || result.exit_code {
        compiler_report(tprint("Command failed: %", join(..command, " ")));
    }
}

get_env :: (name: string) -> string {
    value := getenv(temp_c_string(name));
    return ifx value then to_string(value) else "";
}

set_env :: (name: string, value: string) {
    setenv(temp_c_string(name), temp_c_string(value), 1);
}

#import "Basic";
#import "Compiler";
#import "File";
#import "File_Utilities";
#import "Process";
#import "String";
#import "POSIX";
#import "Bindings_Generator";
#load "modules/Wlroots/generate.jai";
