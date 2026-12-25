// mandor-jaluk: sends JL to a running sawitland and prints the reply, as swaymsg does for sway.
// Exits 1 if the code failed, 2 if it could not be sent.

#import "Basic";
#import "String";

USAGE :: #string END
usage: mandor-jaluk [-s socket] [code...]

  mandor-jaluk '(outputs)'
  mandor-jaluk "(set 'gap 0)"
  mandor-jaluk < script.jl        no code, or -, reads it from stdin

The socket is $SAWITLAND_SOCKET, or else the one for $WAYLAND_DISPLAY.
END

main :: () {
    args := get_command_line_arguments();
    path: string;
    words: [..] string;
    from_stdin := false;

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
        } else if arg == "-" {
            from_stdin = true;
        } else {
            array_add(*words, arg);
        }
        index += 1;
    }

    code := join(..words, separator = " ");
    if from_stdin || !words.count {
        if !from_stdin && isatty(0) {
            write_string(USAGE, to_standard_error = true);
            exit(2);
        }
        code = read_all(0);
    }

    if !path  path = environment("SAWITLAND_SOCKET");
    if !path {
        runtime := environment("XDG_RUNTIME_DIR");
        display := environment("WAYLAND_DISPLAY");
        if runtime && display  path = tprint("%/sawitland-%.sock", runtime, display);
    }
    if !path  fail("no socket: is sawitland running? Set SAWITLAND_SOCKET or pass -s.");

    reply := exchange(path, code);
    if !reply  fail("sawitland closed the connection without a reply (is the code over 64 KB?)");

    // What was printed comes first, so the error need not be on the first line.
    failed := begins_with(reply, "error: ") || contains(reply, "\nerror: ");
    write_string(reply, to_standard_error = failed);
    if failed  exit(1);
}

exchange :: (path: string, code: string) -> string {
    address: Sockaddr_Un;
    address.family = AF_UNIX;
    if path.count >= address.path.count  fail("the socket path is too long");
    memcpy(address.path.data, path.data, path.count);

    fd := socket(AF_UNIX, SOCK_STREAM, 0);
    if fd < 0 || connect(fd, *address, size_of(Sockaddr_Un)) != 0  fail(tprint("cannot connect to %", path));
    defer close(fd);

    sent := 0;
    while sent < code.count {
        length := send(fd, code.data + sent, cast(u64) (code.count - sent), MSG_NOSIGNAL);
        if length <= 0  break;  // sawitland hangs up on a request that is too long.
        sent += length;
    }
    shutdown(fd, SHUT_WR);  // Tells sawitland that this is all of it.
    return read_all(fd);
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
