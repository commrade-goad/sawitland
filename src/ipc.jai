// A Unix socket that runs JL in the compositor. A client sends its code, closes its
// side for writing, and reads back what was printed and the value of the last expression.
//
//     echo '(view 3)' | nc -U -N $SAWITLAND_SOCKET

IPC_MAX_REQUEST :: 64 * 1024;
IPC_MAX_CLIENTS :: 32;
IPC_MAX_STEPS   :: 64_000_000;  // Runs on the IPC VM thread, so long loops never stall frames.
HOST_MAX_STEPS  :: 200_000;     // Runs on the compositor thread for single native calls.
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
    if !interpreter_init() {
        wl_event_source_remove(listen_source);
        Posix.close(listen_fd);
        listen_fd = -1;
        unlink(temp_c_string(socket_path));
        free(socket_path);
        socket_path = "";
    }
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
    socket_path = "";
    interpreter_finish();
}

ipc_notify :: (events: Ipc_Event) {
    if listen_fd < 0 || !subscribers.count  return;
    if events & .TAGS    broadcast(.TAGS,   "tags\n");
    if events & .FOCUS   broadcast(.FOCUS,  "focus\n");
    if events & .LAYOUT  broadcast(.LAYOUT, "layout\n");
    if events & .RELOAD  broadcast(.RELOAD, "reload\n");
}

ipc_forward :: (jl: *Jl, name: string, args: *Jl_Object) -> *Jl_Object {
    return vm_forward(jl, args, jl_symbol(jl, name));
}

ipc_shutting_down :: () -> bool {
    Ipc_Thread.lock(*queue_mutex);
    defer Ipc_Thread.unlock(*queue_mutex);
    return shutting_down;
}

#scope_file

Client :: struct {
    id:      u64;
    fd:      s32;
    source:  *wl_event_source;
    request: [..] u8;
    reply:   string;
    sent:    int;
    waiting: bool;
}

listen_fd: s32 = -1;
listen_source: *wl_event_source;
socket_path: string;
clients: [..] *Client;
subscribers: [..] *Subscriber;


Ipc_Thread :: #import "Thread";

HOST_CONFIG_FORMS :: string.[
    "bind", "bind-locked", "unbind", "unbind-all",
    "mouse", "scroll", "gesture", "set", "reload",
];

HOST_QUERY_FORMS :: string.[
    "get", "session", "outputs", "tags", "views", "focused",
    "layers", "inputs", "binds", "mouse-binds", "scroll-binds",
    "gestures", "rules",
];

Client_Job :: struct {
    client_id: u64;
    source:    string;
}

Client_Reply :: struct {
    client_id: u64;
    reply:     string;
}

Host_Call :: struct {
    name:   string;
    args:   [..] u8;
    result: [..] u8;
    ok:     bool;
    error:  string;
    done:   Ipc_Thread.Semaphore;
}

Wire_Tag :: enum u8 { NIL; FALSE; EMPTY; NUMBER; STRING; SYMBOL; PAIR; }
WIRE_MAX_DEPTH :: 512;
WIRE_MAX_NODES :: 200_000_000;
WIRE_MAX_BYTES :: 4 << 20;

ipc_allocator:    Allocator;
next_client_id:   u64 = 1;

// `host_jl` runs only on the compositor thread; `vm_jl` and `printed` run only on `vm_thread` after start.
host_jl:          Jl;
vm_jl:            Jl;
printed:          String_Builder;

host_wake_fd:     s32 = -1;
host_wake_source: *wl_event_source;

vm_thread:        Ipc_Thread.Thread;
vm_started:       bool;
queue_mutex:      Ipc_Thread.Mutex;
vm_wake_sem:      Ipc_Thread.Semaphore;
shutting_down:    bool;

request_queue:    [..] Client_Job;
reply_queue:      [..] Client_Reply;
host_call_queue:  [..] *Host_Call;

load_prelude :: () -> string {
    text, ok := read_entire_file(tprint("%/stdlib.jlisp", #filepath));
    assert(ok && text.count > 0, "failed to read stdlib.jlisp");
    return text;
}
PRELUDE :: #run load_prelude();

interpreter_init :: () -> bool {
    ipc_allocator = context.allocator;
    shutting_down = false;
    vm_started    = false;

    host_wake_fd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
    if host_wake_fd < 0 {
        log_error("IPC is off: could not create eventfd.");
        return false;
    }

    request_queue.allocator   = ipc_allocator;
    reply_queue.allocator     = ipc_allocator;
    host_call_queue.allocator = ipc_allocator;
    printed.allocator         = ipc_allocator;

    Ipc_Thread.init(*queue_mutex);
    Ipc_Thread.init(*vm_wake_sem);

    // Main-thread interpreter for compositor state access.
    host := *host_jl;
    host.allocator   = ipc_allocator;
    host.max_steps   = HOST_MAX_STEPS;
    host.max_string  = CONFIG_MAX_STRING;
    host.max_strings = CONFIG_MAX_STRINGS;
    jl_init(host);
    for ACTIONS {
        if it.for_mouse  continue;
        // An idle timer has to reach the monitors behind the lock screen too.
        native := ifx it.action == dpms then native_locked_action else native_action;
        jl_define(host, it.name, native, jl_symbol(host, tprint(":%", it.name)));
    }
    config_define_running(host);
    jl_define(host, "reload", native_reload);
    query_define(host);
    #if COMPUTER_USE  computer_use_define_host(host);

    // Worker-thread interpreter for user scripts, REPL, and loops.
    vm := *vm_jl;
    vm.allocator   = ipc_allocator;
    vm.max_steps   = IPC_MAX_STEPS;
    vm.max_string  = CONFIG_MAX_STRING;
    vm.max_strings = CONFIG_MAX_STRINGS;
    vm.output = (text: string) {
        if builder_string_length(*printed) <= IPC_MAX_REPLY  append(*printed, text);
    };
    jl_init(vm);
    jl_define(vm, "version", native_version);
    query_define(vm);  // Keeps pure `print-json` and `list-of` on the VM thread.
    for ACTIONS {
        if it.for_mouse  continue;
        jl_define(vm, it.name, vm_forward, jl_symbol(vm, it.name));
    }
    for HOST_CONFIG_FORMS  jl_define(vm, it, vm_forward, jl_symbol(vm, it));
    for HOST_QUERY_FORMS   jl_define(vm, it, vm_forward, jl_symbol(vm, it));
    #if COMPUTER_USE {
        for COMPUTER_USE_FORMS  jl_define(vm, it, vm_forward, jl_symbol(vm, it));
        computer_use_define_vm(vm);
    }
    jl_run(vm, PRELUDE);
    if vm.failed  log_error("IPC prelude failed: %", vm.error);

    host_wake_source = wl_event_loop_add_fd(server.event_loop, host_wake_fd, EVENT_READABLE, on_host_wake, null);
    if !Ipc_Thread.thread_init(*vm_thread, vm_thread_proc) {
        log_error("IPC is off: could not start VM thread.");
        wl_event_source_remove(host_wake_source);
        host_wake_source = null;
        Posix.close(host_wake_fd);
        host_wake_fd = -1;
        Ipc_Thread.destroy(*vm_wake_sem);
        Ipc_Thread.destroy(*queue_mutex);
        free_buffers(*printed);
        jl_deinit(vm);
        jl_deinit(host);
        return false;
    }
    Ipc_Thread.thread_start(*vm_thread);
    vm_started = true;
    return true;
}

interpreter_finish :: () {
    if vm_started {
        Ipc_Thread.lock(*queue_mutex);
        shutting_down = true;
        Ipc_Thread.unlock(*queue_mutex);

        drain_host_calls("IPC is shutting down");
        Ipc_Thread.signal(*vm_wake_sem);
        while !Ipc_Thread.thread_is_done(*vm_thread, 10)  drain_host_calls("IPC is shutting down");
        Ipc_Thread.thread_deinit(*vm_thread);
        vm_started = false;
    }
    if host_wake_source {
        wl_event_source_remove(host_wake_source);
        host_wake_source = null;
    }
    if host_wake_fd >= 0 {
        Posix.close(host_wake_fd);
        host_wake_fd = -1;
    }
    for request_queue  free(it.source,, ipc_allocator);
    for reply_queue    free(it.reply,, ipc_allocator);
    array_reset(*request_queue);
    array_reset(*reply_queue);
    array_reset(*host_call_queue);
    Ipc_Thread.destroy(*vm_wake_sem);
    Ipc_Thread.destroy(*queue_mutex);
    free_buffers(*printed);
    jl_deinit(*vm_jl);
    jl_deinit(*host_jl);
    #if COMPUTER_USE  computer_use_finish();
}

wake_host :: () {
    one: u64 = 1;
    libc_write(host_wake_fd, *one, size_of(u64));
}

drain_eventfd :: () {
    value: u64 = ---;
    while libc_read(host_wake_fd, *value, size_of(u64)) > 0 {}
}

find_client :: (id: u64) -> *Client {
    for clients  if it.id == id  return it;
    return null;
}

on_host_wake :: (fd: s32, mask: u32, data: *void) -> s32 #c_call {
    push_context callback_context {
        drain_eventfd();
        drain_host_calls();
        while true {
            Ipc_Thread.lock(*queue_mutex);
            if !reply_queue.count {
                Ipc_Thread.unlock(*queue_mutex);
                break;
            }
            item := reply_queue[0];
            array_ordered_remove_by_index(*reply_queue, 0);
            Ipc_Thread.unlock(*queue_mutex);

            client := find_client(item.client_id);
            if !client || client.reply {
                free(item.reply,, ipc_allocator);
            } else {
                client.reply   = item.reply;
                client.waiting = false;
                wl_event_source_fd_update(client.source, EVENT_WRITABLE);
                send_reply(client);
            }
        }
        reset_temporary_storage();
    }
    return 0;
}

drain_host_calls :: (fail_reason := "") {
    while true {
        Ipc_Thread.lock(*queue_mutex);
        if !host_call_queue.count {
            Ipc_Thread.unlock(*queue_mutex);
            break;
        }
        call := host_call_queue[0];
        array_ordered_remove_by_index(*host_call_queue, 0);
        Ipc_Thread.unlock(*queue_mutex);

        if fail_reason {
            call.ok = false;
            call.error = copy_string(fail_reason,, ipc_allocator);
        } else {
            run_host_call(call);
        }
        Ipc_Thread.signal(*call.done);
    }
}

run_host_call :: (call: *Host_Call) {
    jl := *host_jl;
    save := jl_save(jl);
    defer jl_restore(jl, save);

    reader := Wire_Reader.{data = .{call.args.count, call.args.data}};
    args := wire_decode(jl, *reader);
    if reader.failed || reader.at != reader.data.count {
        call.ok = false;
        call.error = copy_string("malformed IPC arguments",, ipc_allocator);
        return;
    }

    fn := jl_symbol(jl, call.name).symbol.value;
    result, ok := jl_apply_keep(jl, fn, args);
    if !ok {
        call.ok = false;
        call.error = copy_string(jl.error,, ipc_allocator);
        return;
    }

    nodes := 0;
    if !wire_encode(jl, result, *call.result, 0, *nodes) {
        call.ok = false;
        call.error = copy_string("IPC reply too big or deeply nested",, ipc_allocator);
        return;
    }
    call.ok = true;
}

vm_forward :: (jl: *Jl, args: *Jl_Object, data: *void) -> *Jl_Object {
    sym := cast(*Jl_Object) data;

    call: Host_Call;
    call.name             = sym.symbol.name;
    call.args.allocator   = ipc_allocator;
    call.result.allocator = ipc_allocator;
    defer array_reset(*call.args);
    defer array_reset(*call.result);
    defer free(call.error,, ipc_allocator);

    nodes := 0;
    if !wire_encode(jl, args, *call.args, 0, *nodes) {
        jl_fail(jl, "IPC arguments too big or deeply nested");
        return jl_nil(jl);
    }

    Ipc_Thread.init(*call.done);
    defer Ipc_Thread.destroy(*call.done);

    Ipc_Thread.lock(*queue_mutex);
    if shutting_down {
        Ipc_Thread.unlock(*queue_mutex);
        jl_fail(jl, "IPC is shutting down");
        return jl_nil(jl);
    }
    array_add(*host_call_queue, *call);
    Ipc_Thread.unlock(*queue_mutex);

    wake_host();
    Ipc_Thread.wait_for(*call.done);

    if !call.ok {
        jl_fail(jl, "%", call.error);
        return jl_nil(jl);
    }

    reader := Wire_Reader.{data = .{call.result.count, call.result.data}};
    decoded := wire_decode(jl, *reader);
    if reader.failed || reader.at != reader.data.count {
        jl_fail(jl, "malformed IPC reply");
        return jl_nil(jl);
    }
    return decoded;
}

vm_thread_proc :: (thread: *Ipc_Thread.Thread) -> s64 {
    while true {
        Ipc_Thread.wait_for(*vm_wake_sem);
        while true {
            Ipc_Thread.lock(*queue_mutex);
            if shutting_down {
                Ipc_Thread.unlock(*queue_mutex);
                return 0;
            }
            if !request_queue.count {
                Ipc_Thread.unlock(*queue_mutex);
                break;
            }
            job := request_queue[0];
            array_ordered_remove_by_index(*request_queue, 0);
            Ipc_Thread.unlock(*queue_mutex);

            reply := run(job.source);
            free(job.source,, ipc_allocator);

            Ipc_Thread.lock(*queue_mutex);
            if shutting_down {
                Ipc_Thread.unlock(*queue_mutex);
                free(reply,, ipc_allocator);
                return 0;
            }
            array_add(*reply_queue, .{client_id = job.client_id, reply = reply});
            Ipc_Thread.unlock(*queue_mutex);
            wake_host();
            reset_temporary_storage();
        }
    }
    return 0;
}

Wire_Reader :: struct {
    data:   [] u8;
    at:     int;
    failed: bool;
}

wire_put_bytes :: (out: *[..] u8, data: *void, count: int) {
    if count <= 0  return;
    old := out.count;
    array_resize(out, old + count);
    memcpy(out.data + old, data, count);
}

wire_put_u8 :: (out: *[..] u8, value: u8) {
    array_add(out, value);
}

wire_put_u32 :: (out: *[..] u8, value: u32) {
    v := value;
    wire_put_bytes(out, *v, size_of(u32));
}

wire_encode :: (jl: *Jl, obj: *Jl_Object, out: *[..] u8, depth: int, nodes: *int) -> bool {
    if depth > WIRE_MAX_DEPTH || nodes.* > WIRE_MAX_NODES || out.count > WIRE_MAX_BYTES  return false;
    nodes.* += 1;

    if obj.type == {
        case .NIL;
            if jl_is_false(jl, obj)            wire_put_u8(out, xx Wire_Tag.FALSE);
            else if jl_is_empty_list(jl, obj)  wire_put_u8(out, xx Wire_Tag.EMPTY);
            else                               wire_put_u8(out, xx Wire_Tag.NIL);
            return true;
        case .NUMBER;
            v := obj.number;
            wire_put_u8(out, xx Wire_Tag.NUMBER);
            wire_put_bytes(out, *v, size_of(float64));
            return out.count <= WIRE_MAX_BYTES;
        case .STRING;
            if obj.text.count > 0xffff_ffff  return false;
            wire_put_u8(out, xx Wire_Tag.STRING);
            wire_put_u32(out, cast(u32) obj.text.count);
            wire_put_bytes(out, obj.text.data, obj.text.count);
            return out.count <= WIRE_MAX_BYTES;
        case .SYMBOL;
            if obj.symbol.name.count > 0xffff_ffff  return false;
            wire_put_u8(out, xx Wire_Tag.SYMBOL);
            wire_put_u32(out, cast(u32) obj.symbol.name.count);
            wire_put_bytes(out, obj.symbol.name.data, obj.symbol.name.count);
            return out.count <= WIRE_MAX_BYTES;
        case .PAIR;
            wire_put_u8(out, xx Wire_Tag.PAIR);
            if !wire_encode(jl, obj.pair.car, out, depth + 1, nodes)  return false;
            return wire_encode(jl, obj.pair.cdr, out, depth + 1, nodes);
        case;
            return false;
    }
}

wire_decode :: (jl: *Jl, r: *Wire_Reader, depth := 0) -> *Jl_Object {
    if r.failed || depth > WIRE_MAX_DEPTH || r.at >= r.data.count {
        r.failed = true;
        return jl_nil(jl);
    }
    tag := cast(Wire_Tag) r.data[r.at];
    r.at += 1;
    if tag == {
        case .NIL;    return jl_nil(jl);
        case .FALSE;  return jl_bool(jl, false);
        case .EMPTY;  return jl_empty_list(jl);
        case .NUMBER;
            if size_of(float64) > r.data.count - r.at {
                r.failed = true;
                return jl_nil(jl);
            }
            v: float64 = ---;
            memcpy(*v, r.data.data + r.at, size_of(float64));
            r.at += size_of(float64);
            return jl_number(jl, v);
        case .STRING;
            if size_of(u32) > r.data.count - r.at {
                r.failed = true;
                return jl_nil(jl);
            }
            n: u32 = ---;
            memcpy(*n, r.data.data + r.at, size_of(u32));
            r.at += size_of(u32);
            count := cast(int) n;
            if count > r.data.count - r.at {
                r.failed = true;
                return jl_nil(jl);
            }
            s := string.{count, r.data.data + r.at};
            r.at += count;
            return jl_string(jl, s);
        case .SYMBOL;
            if size_of(u32) > r.data.count - r.at {
                r.failed = true;
                return jl_nil(jl);
            }
            n: u32 = ---;
            memcpy(*n, r.data.data + r.at, size_of(u32));
            r.at += size_of(u32);
            count := cast(int) n;
            if count > r.data.count - r.at {
                r.failed = true;
                return jl_nil(jl);
            }
            s := string.{count, r.data.data + r.at};
            r.at += count;
            return jl_symbol(jl, s);
        case .PAIR;
            car := wire_decode(jl, r, depth + 1);
            if r.failed  return jl_nil(jl);
            cdr := wire_decode(jl, r, depth + 1);
            if r.failed  return jl_nil(jl);
            return jl_cons(jl, car, cdr);
        case;
            r.failed = true;
            return jl_nil(jl);
    }
}

on_connect :: (fd: s32, mask: u32, data: *void) -> s32 #c_call {
    push_context callback_context {
        client_fd := accept4(listen_fd, null, null, SOCK_NONBLOCK | SOCK_CLOEXEC);
        if client_fd < 0  return 0;
        // The oldest goes, so clients that never finish cannot fill every place.
        if clients.count >= IPC_MAX_CLIENTS  close_client(clients[0]);

        client := New(Client);
        client.id     = next_client_id;
        next_client_id += 1;
        client.fd     = client_fd;
        client.source = wl_event_loop_add_fd(server.event_loop, client_fd, EVENT_READABLE, on_client, client);
        array_add(*clients, client);
    }
    return 0;
}

on_client :: (fd: s32, mask: u32, data: *void) -> s32 #c_call {
    push_context callback_context {
        client := cast(*Client) data;
        if client.reply         send_reply(client);
        else if client.waiting  close_client(client);
        else                    read_request(client);
        reset_temporary_storage();
    }
    return 0;
}

close_client :: (client: *Client) {
    wl_event_source_remove(client.source);
    Posix.close(client.fd);
    array_ordered_remove_by_value(*clients, client);
    array_reset(*client.request);
    free(client.reply,, ipc_allocator);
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

    source := copy_string(.{client.request.count, client.request.data},, ipc_allocator);
    client.waiting = true;
    wl_event_source_fd_update(client.source, 0);
    Ipc_Thread.lock(*queue_mutex);
    if shutting_down {
        Ipc_Thread.unlock(*queue_mutex);
        free(source,, ipc_allocator);
        close_client(client);
        return;
    }
    array_add(*request_queue, .{client_id = client.id, source = source});
    Ipc_Thread.unlock(*queue_mutex);
    Ipc_Thread.signal(*vm_wake_sem);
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
    jl := *vm_jl;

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
    reply := builder_to_string(*printed, allocator = ipc_allocator);
    defer free(reply,, ipc_allocator);
    if reply.count <= IPC_MAX_REPLY {
        if reply.count && reply[reply.count - 1] == #char "\n"  return copy_string(reply,, ipc_allocator);
        return sprint("%\n", reply,, ipc_allocator);
    }
    return sprint("%\n(reply cut)\n", slice(reply, 0, IPC_MAX_REPLY),, ipc_allocator);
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
EFD_NONBLOCK :: cast(s32) 0x800;
EFD_CLOEXEC  :: cast(s32) 0x80000;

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
eventfd       :: (initval: u32, flags: s32) -> s32 #foreign ipc_libc;
libc_read     :: (fd: s32, buf: *void, count: u64) -> s64 #foreign ipc_libc "read";
libc_write    :: (fd: s32, buf: *void, count: u64) -> s64 #foreign ipc_libc "write";
