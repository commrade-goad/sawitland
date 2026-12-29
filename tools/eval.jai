// mandor-jaluk: sends JL to a running sawitland and prints the reply, as swaymsg does for sway.
// Exits 1 if the code failed, 2 if it could not be sent.

#import "Basic";
#import "String";

USAGE :: #string END
usage: mandor-jaluk [-s socket] [-j] [code...]
       mandor-jaluk [-s socket] [-j] --subscribe events [code... | -]

  mandor-jaluk '(outputs)'
  mandor-jaluk -j '(tags)'        -j, --json: the value of the code as JSON
  mandor-jaluk "(set :wm :gap 0)"
  mandor-jaluk --subscribe status,reload              stream event names
  mandor-jaluk --subscribe status,reload '(tags)'     run now and on each event
  mandor-jaluk --subscribe all - < script.jl          same, reading code from stdin
  mandor-jaluk < script.jl        no code, or -, reads it from stdin

The socket is $SAWITLAND_SOCKET, or else the one for $WAYLAND_DISPLAY.
END

main :: () {
    args := get_command_line_arguments();
    path: string;
    events: string;
    words: [..] string;
    from_stdin := false;
    subscribe  := false;
    json       := false;

    index := 1;
    while index < args.count {
        arg := args[index];
        if arg == "-h" || arg == "--help" {
            write_string(USAGE);
            return;
        } else if arg == "-s" {
            index += 1;
            if index == args.count  fail("-s needs a socket");
            path = args[index];
        } else if arg == "--subscribe" {
            index += 1;
            if index == args.count  fail("--subscribe needs event names (e.g. status,reload or all)");
            subscribe = true;
            events = args[index];
        } else if arg == "-j" || arg == "--json" {
            json = true;
        } else if arg == "-" {
            from_stdin = true;
        } else {
            array_add(*words, arg);
        }
        index += 1;
    }

    code: string;
    if subscribe {
        if from_stdin        code = read_all(0);
        else if words.count  code = join(..words, separator = " ");
    } else {
        code = join(..words, separator = " ");
        if from_stdin || !words.count {
            if !from_stdin && isatty(0) {
                write_string(USAGE, to_standard_error = true);
                exit(2);
            }
            code = read_all(0);
        }
    }

    // The newline ends a comment the code may finish with.
    if json && code  code = tprint("(print-json (do %\n))", code);

    if !path  path = environment("SAWITLAND_SOCKET");
    if !path {
        runtime := environment("XDG_RUNTIME_DIR");
        display := environment("WAYLAND_DISPLAY");
        if runtime && display  path = tprint("%/sawitland-%.sock", runtime, display);
    }
    if !path  fail("no socket: is sawitland running? Set SAWITLAND_SOCKET or pass -s.");

    if subscribe {
        clean_events := copy_string(events,, temp);
        for 0..clean_events.count - 1  if clean_events[it] == #char ","  clean_events[it] = #char " ";
        subscribe_stream(path, tprint("subscribe %", clean_events), code);
        return;
    }

    reply := exchange(path, code);
    if !reply  fail("sawitland closed the connection without a reply (is the code over 64 KB?)");

    // What was printed comes first, so the error need not be on the first line.
    failed := begins_with(reply, "error: ") || contains(reply, "\nerror: ");
    write_string(reply, to_standard_error = failed);
    if failed  exit(1);
}

connect_and_send :: (path: string, code: string) -> s32 {
    address: Sockaddr_Un;
    address.family = AF_UNIX;
    if path.count >= address.path.count  fail("the socket path is too long");
    memcpy(address.path.data, path.data, path.count);

    fd := socket(AF_UNIX, SOCK_STREAM, 0);
    if fd < 0 || connect(fd, *address, size_of(Sockaddr_Un)) != 0  fail(tprint("cannot connect to %", path));

    sent := 0;
    while sent < code.count {
        length := send(fd, code.data + sent, cast(u64) (code.count - sent), MSG_NOSIGNAL);
        if length <= 0  break;  // sawitland hangs up on a request that is too long.
        sent += length;
    }
    shutdown(fd, SHUT_WR);  // Tells sawitland that this is all of it.
    return fd;
}

exchange :: (path: string, code: string) -> string {
    fd := connect_and_send(path, code);
    defer close(fd);
    return read_all(fd);
}

run_query :: (path: string, code: string, last: *string, has_last: *bool) {
    reply := exchange(path, code);
    if !reply  fail("sawitland closed the connection without a reply (is the code over 64 KB?)");

    failed := begins_with(reply, "error: ") || contains(reply, "\nerror: ");
    if failed {
        write_string(reply, to_standard_error = true);
        free(reply);
        exit(1);
    }

    if !has_last.* || reply != last.* {
        write_string(reply);
        free(last.*);
        last.* = reply;
        has_last.* = true;
    } else {
        free(reply);
    }
}

subscribe_stream :: (path: string, request: string, code: string) {
    fd := connect_and_send(path, request);
    defer close(fd);

    buffer: [4096] u8 = ---;
    first_line: [..] u8;
    defer array_reset(*first_line);
    checked := false;
    last: string;
    has_last := false;
    defer free(last);

    while true {
        length := read(fd, buffer.data, buffer.count);
        if length <= 0  break;

        if !checked {
            for 0..length - 1  array_add(*first_line, buffer[it]);
            nl := -1;
            for 0..first_line.count - 1 {
                if first_line[it] == #char "\n" { nl = it; break; }
            }
            if nl < 0  continue;

            checked = true;
            first := string.{nl + 1, first_line.data};
            rest  := string.{first_line.count - nl - 1, first_line.data + nl + 1};
            if begins_with(first, "error: ") {
                write_string(first, to_standard_error = true);
                if rest.count  write_string(rest, to_standard_error = true);
                tail := read_all(fd);
                if tail  write_string(tail, to_standard_error = true);
                exit(1);
            }

            if code {
                // Runs right after the compositor's ack, so no early event is missed.
                run_query(path, code, *last, *has_last);
            } else {
                if first != "ok\n"  write_string(first);
                if rest.count       write_string(rest);
            }
            continue;
        }

        if code {
            // Multiple queued events in one read coalesce into one query.
            if contains(.{length, buffer.data}, "\n")  run_query(path, code, *last, *has_last);
        } else {
            write_string(.{length, buffer.data});
        }
    }

    if !checked {
        if !first_line.count  fail("sawitland closed the connection without a reply");
        text := string.{first_line.count, first_line.data};
        failed := begins_with(text, "error: ");
        write_string(text, to_standard_error = failed);
        if failed  exit(1);
    }
}

read_all :: (fd: s32) -> string {
    builder: String_Builder;
    buffer: [4096] u8 = ---;
    while true {
        length := read(fd, buffer.data, buffer.count);
        if length <= 0  break;
        append(*builder, buffer.data, length);
    }
    return builder_to_string(*builder);
}

environment :: (name: string) -> string {
    value := getenv(temp_c_string(name));
    return ifx value then to_string(value) else "";
}

fail :: (message: string) {
    log_error("mandor-jaluk: %", message);
    exit(2);
}

AF_UNIX      :: cast(u16) 1;
SOCK_STREAM  :: cast(s32) 1;
SHUT_WR      :: cast(s32) 1;
MSG_NOSIGNAL :: cast(s32) 0x4000;

Sockaddr_Un :: struct {
    family: u16;
    path:   [108] u8;
}

libc     :: #system_library "libc";
socket   :: (domain: s32, type: s32, protocol: s32) -> s32 #foreign libc;
connect  :: (fd: s32, address: *Sockaddr_Un, length: u32) -> s32 #foreign libc;
send     :: (fd: s32, data: *void, length: u64, flags: s32) -> s64 #foreign libc;
shutdown :: (fd: s32, how: s32) -> s32 #foreign libc;
read     :: (fd: s32, data: *void, length: u64) -> s64 #foreign libc;
close    :: (fd: s32) -> s32 #foreign libc;
isatty   :: (fd: s32) -> s32 #foreign libc;
getenv   :: (name: *u8) -> *u8 #foreign libc;
