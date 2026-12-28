// A Unix socket that runs JL in the compositor. A client sends its code, closes its
// side for writing, and reads back what was printed and the value of the last expression.
//
//     echo '(view 3)' | nc -U -N $SAWITLAND_SOCKET

IPC_MAX_REQUEST :: 64 * 1024;
IPC_MAX_CLIENTS :: 16;
IPC_MAX_STEPS   :: 200_000;  // Runs on the compositor's thread, so a loop must end soon.
IPC_MAX_REPLY   :: 1 << 20;

Ipc_Event :: enum_flags u32 {
    TAGS;    // Output selection, output tags, view tags/count/urgency/sticky.
    FOCUS;   // Focused view, title, app-id, fullscreen, floating.
    LAYOUT;  // Output layout, mfact, nmaster.
    RELOAD;  // Config reloaded.
}

STATUS_EVENTS :: Ipc_Event.TAGS | .FOCUS | .LAYOUT;
ALL_EVENTS    :: STATUS_EVENTS | .RELOAD;

ipc_init :: (display_name: string) {
    runtime := environment("XDG_RUNTIME_DIR");
    path := tprint("%/sawitland-%.sock", runtime, display_name);

    address: Sockaddr_Un;
    address.family = AF_UNIX;
    if !runtime || path.count >= address.path.count {
        log_error("IPC is off: no usable XDG_RUNTIME_DIR.");
        return;
    }
    memcpy(address.path.data, path.data, path.count);
    c_path := temp_c_string(path);

    listen_fd = socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
    if listen_fd < 0 {
        log_error("IPC is off: no socket.");
        return;
    }
    unlink(c_path);  // Left by one that crashed; the display name is ours now.
    mask := umask(0x3f);  // 0o077: ours alone from the moment it exists.
    bound := socket_bind(listen_fd, *address, size_of(Sockaddr_Un)) == 0;
    umask(mask);
    if !bound || socket_listen(listen_fd, 8) != 0 {
        log_error("IPC is off: could not listen on %.", path);
        Posix.close(listen_fd);
        listen_fd = -1;
        return;
    }

    socket_path = copy_string(path);
    Posix.setenv("SAWITLAND_SOCKET", c_path, 1);
    listen_source = wl_event_loop_add_fd(server.event_loop, listen_fd, EVENT_READABLE, on_connect, null);
    interpreter_init();
}

ipc_finish :: () {
    if listen_fd < 0  return;
    while clients.count  close_client(clients[0]);
    while subscribers.count  close_subscriber(subscribers[0]);
    array_reset(*subscribers);
    wl_event_source_remove(listen_source);
    Posix.close(listen_fd);
    listen_fd = -1;
    unlink(temp_c_string(socket_path));
    free(socket_path);
    jl_deinit(*interpreter);
}

ipc_notify :: (events: Ipc_Event) {
    if listen_fd < 0 || !subscribers.count  return;
    if events & .TAGS    broadcast(.TAGS,   "tags\n");
    if events & .FOCUS   broadcast(.FOCUS,  "focus\n");
    if events & .LAYOUT  broadcast(.LAYOUT, "layout\n");
    if events & .RELOAD  broadcast(.RELOAD, "reload\n");
}

#scope_file

Client :: struct {
    fd:     s32;
    source: *wl_event_source;
    request: [..] u8;
    reply:   string;
    sent:    int;
}

listen_fd: s32 = -1;
listen_source: *wl_event_source;
socket_path: string;
clients: [..] *Client;
subscribers: [..] *Subscriber;


// One for all clients, so what one defines the next can use.
interpreter: Jl;
printed: String_Builder;

load_prelude :: () -> string {
    text, ok := read_entire_file(tprint("%/stdlib.jlisp", #filepath));
    assert(ok && text.count > 0, "failed to read stdlib.jlisp");
    return text;
}
PRELUDE :: #run load_prelude();

interpreter_init :: () {
    jl := *interpreter;
    jl.max_steps = IPC_MAX_STEPS;
    jl.max_string  = CONFIG_MAX_STRING;
    jl.max_strings = CONFIG_MAX_STRINGS;
    jl.output = (text: string) {
        if builder_string_length(*printed) <= IPC_MAX_REPLY  append(*printed, text);
    };
    jl_init(jl);

    jl_define(jl, "version", native_version); // define the current sawitland version

    for ACTIONS {
        if it.for_mouse  continue;
        // An idle timer has to reach the monitors behind the lock screen too.
        native := ifx it.action == dpms then native_locked_action else native_action;
        jl_define(jl, it.name, native, jl_symbol(jl, it.name));
    }
    config_define_running(jl);
    jl_define(jl, "set",     native_set_running);
    jl_define(jl, "reload",  native_reload);
    query_define(jl);
    jl_run(jl, PRELUDE);
    if jl.failed  log_error("IPC prelude failed: %", jl.error);
}

on_connect :: (fd: s32, mask: u32, data: *void) -> s32 #c_call {
    push_context callback_context {
        client_fd := accept4(listen_fd, null, null, SOCK_NONBLOCK | SOCK_CLOEXEC);
        if client_fd < 0  return 0;
        // The oldest goes, so clients that never finish cannot fill every place.
        if clients.count >= IPC_MAX_CLIENTS  close_client(clients[0]);

        client := New(Client);
        client.fd     = client_fd;
        client.source = wl_event_loop_add_fd(server.event_loop, client_fd, EVENT_READABLE, on_client, client);
        array_add(*clients, client);
    }
    return 0;
}

on_client :: (fd: s32, mask: u32, data: *void) -> s32 #c_call {
    push_context callback_context {
        client := cast(*Client) data;
        if client.reply  send_reply(client);
        else             read_request(client);
        reset_temporary_storage();
    }
    return 0;
}

close_client :: (client: *Client) {
    wl_event_source_remove(client.source);
    Posix.close(client.fd);
    array_ordered_remove_by_value(*clients, client);
    array_reset(*client.request);
    free(client.reply);
    free(client);
}

read_request :: (client: *Client) {
    buffer: [4096] u8 = ---;
    while true {
        length := Posix.read(client.fd, buffer.data, buffer.count);
        if length == 0  break;  // It has sent everything.
        if length < 0 {
            error := Posix.errno();
            if error == Posix.EAGAIN || error == Posix.EINTR  return;  // More to come.
            close_client(client);
            return;
        }
        if client.request.count + length > IPC_MAX_REQUEST {
            close_client(client);
            return;
        }
        for 0..length - 1  array_add(*client.request, buffer[it]);
    }

    SUB_TEXT :: "subscribe";
    text := trim(string.{client.request.count, client.request.data});
    if equal(text, SUB_TEXT) || begins_with(text, #run tprint("% ", SUB_TEXT)) {
        mask, err := parse_subscribe_mask(text);
        if err.count > 0 {
            client.reply = copy_string(err);
        } else if subscribers.count >= IPC_MAX_SUBSCRIBERS {
            client.reply = copy_string("error: too many subs\n");
        } else {
            promote_to_subscriber(client, mask);
            return;
        }
        wl_event_source_fd_update(client.source, EVENT_WRITABLE);
        send_reply(client);
        return;
    }

    client.reply = run(.{client.request.count, client.request.data});
    if !client.reply {
        close_client(client);
        return;
    }
    wl_event_source_fd_update(client.source, EVENT_WRITABLE);
    send_reply(client);
}

send_reply :: (client: *Client) {
    while client.sent < client.reply.count {
        // Not write: a client that has gone must not raise SIGPIPE.
        length := send(client.fd, client.reply.data + client.sent, cast(u64) (client.reply.count - client.sent), MSG_NOSIGNAL);
        if length < 0 {
            error := Posix.errno();
            if error == Posix.EAGAIN || error == Posix.EINTR  return;  // Called again when there is room.
            break;
        }
        client.sent += length;
    }
    close_client(client);
}

run :: (source: string) -> string {
    jl := *interpreter;

    save := jl_save(jl);
    result, ok := jl_run_keep(jl, source);
    defer jl_restore(jl, save);

    if ok {
        if !(builder_string_length(*printed) > 0 && jl_is_nil(result)) {
            jl_write(*printed, result, true, limit = IPC_MAX_REPLY);
        }
    } else {
        append(*printed, "error: ");
        jl_write_error(*printed, jl);
    }
    reply := builder_to_string(*printed);
    defer free(reply);
    if reply.count <= IPC_MAX_REPLY {
        if reply.count && reply[reply.count - 1] == #char "\n"  return copy_string(reply);
        return sprint("%\n", reply);
    }
    return sprint("%\n(reply cut)\n", slice(reply, 0, IPC_MAX_REPLY));
}

native_action :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    if server.locked  jl_fail(jl, "the session is locked");
    else              config_run_action(jl, cast(*Jl_Object) data, args);
    return jl_nil(jl);
}

native_version :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    return jl_string(jl, VERSION);
}

native_locked_action :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    config_run_action(jl, cast(*Jl_Object) data, args);
    return jl_nil(jl);
}

// (set 'gap 0): as in config.jlisp, until that is next loaded.
native_set_running :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    old := config;  // Shares its lists, which `set` does not touch.
    config_set_running(jl, args);
    if !jl.failed  apply_config(*old);
    return jl_nil(jl);
}

native_reload :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    reload();
    return jl_nil(jl);
}

parse_subscribe_mask :: (text: string) -> Ipc_Event, string {
    parts := split(text, " ",, temp);
    if parts.count == 1  return ALL_EVENTS, "";

    mask: Ipc_Event;
    for 1..parts.count - 1 {
        name := parts[it];
        if !name  continue;
        if name == {
            case "tags";    mask |= .TAGS;
            case "focus";   mask |= .FOCUS;
            case "layout";  mask |= .LAYOUT;
            case "status";  mask |= STATUS_EVENTS;
            case "reload";  mask |= .RELOAD;
            case "all";     mask |= ALL_EVENTS;
            case;           return 0, tprint("error: unknown event '%'\n", name);
        }
    }
    if !mask  return ALL_EVENTS, "";
    return mask, "";
}

promote_to_subscriber :: (client: *Client, mask: Ipc_Event) {
    fd := client.fd;
    wl_event_source_remove(client.source);
    array_ordered_remove_by_value(*clients, client);
    array_reset(*client.request);
    free(client.reply);
    free(client);

    sub := New(Subscriber);
    sub.fd     = fd;
    sub.mask   = mask;
    sub.source = wl_event_loop_add_fd(server.event_loop, fd, 0, on_subscriber, sub);
    array_add(*subscribers, sub);

    ack :: "ok\n";
    for 0..ack.count - 1  array_add(*sub.pending, ack[it]);
    flush_subscriber(sub);
}

close_subscriber :: (sub: *Subscriber) {
    wl_event_source_remove(sub.source);
    Posix.close(sub.fd);
    array_ordered_remove_by_value(*subscribers, sub);
    array_reset(*sub.pending);
    free(sub);
}

on_subscriber :: (fd: s32, mask: u32, data: *void) -> s32 #c_call {
    push_context callback_context {
        sub := cast(*Subscriber) data;
        if mask & (EVENT_HANGUP | EVENT_ERROR)  close_subscriber(sub);
        else if mask & EVENT_WRITABLE           flush_subscriber(sub);
        reset_temporary_storage();
    }
    return 0;
}

flush_subscriber :: (sub: *Subscriber) {
    sent := 0;
    while sent < sub.pending.count {
        length := send(sub.fd, sub.pending.data + sent, cast(u64) (sub.pending.count - sent), MSG_NOSIGNAL);
        if length < 0 {
            error := Posix.errno();
            if error == Posix.EAGAIN || error == Posix.EINTR  break;
            close_subscriber(sub);
            return;
        }
        sent += length;
    }
    if sent > 0 {
        remaining := sub.pending.count - sent;
        for 0..remaining - 1  sub.pending[it] = sub.pending[sent + it];
        sub.pending.count = remaining;
    }
    wl_event_source_fd_update(sub.source, ifx sub.pending.count > 0 then EVENT_WRITABLE else cast(u32) 0);
}

broadcast :: (event: Ipc_Event, line: string) {
    for < sub: subscribers {
        if !(sub.mask & event)  continue;
        had_pending := sub.pending.count > 0;
        if sub.pending.count + line.count > IPC_MAX_SUB_PENDING {
            close_subscriber(sub);
            continue;
        }
        for 0..line.count - 1  array_add(*sub.pending, line[it]);
        if !had_pending  flush_subscriber(sub);
    }
}

AF_UNIX       :: cast(u16) 1;
SOCK_STREAM   :: cast(s32) 1;
SOCK_NONBLOCK :: cast(s32) 0x800;
SOCK_CLOEXEC  :: cast(s32) 0x80000;
MSG_NOSIGNAL  :: cast(s32) 0x4000;
EVENT_READABLE :: cast(u32) 1;
EVENT_WRITABLE :: cast(u32) 2;
EVENT_HANGUP :: cast(u32) 4;
EVENT_ERROR  :: cast(u32) 8;

IPC_MAX_SUBSCRIBERS :: 16;
IPC_MAX_SUB_PENDING :: 4096;

Subscriber :: struct {
    fd:      s32;
    source:  *wl_event_source;
    mask:    Ipc_Event;
    pending: [..] u8;
}

Sockaddr_Un :: struct {
    family: u16;
    path:   [108] u8;
}

ipc_libc :: #system_library "libc";
socket        :: (domain: s32, type: s32, protocol: s32) -> s32 #foreign ipc_libc;
socket_bind   :: (fd: s32, address: *Sockaddr_Un, length: u32) -> s32 #foreign ipc_libc "bind";
socket_listen :: (fd: s32, backlog: s32) -> s32 #foreign ipc_libc "listen";
accept4       :: (fd: s32, address: *void, length: *u32, flags: s32) -> s32 #foreign ipc_libc;
send          :: (fd: s32, data: *void, length: u64, flags: s32) -> s64 #foreign ipc_libc;
unlink        :: (path: *u8) -> s32 #foreign ipc_libc;
umask         :: (mask: u32) -> u32 #foreign ipc_libc;
