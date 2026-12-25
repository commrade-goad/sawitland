// The context every C callback runs in. Set it once before the event loop starts.
callback_context: #Context;

Listener :: struct {
    base:  wl_listener;  // Must stay first: the trampoline casts back from it.
    owner: *void;
}

listen :: (listener: *Listener, signal: *wl_signal, owner: *$T, $handler: (owner: *T, data: *void)) {
    trampoline :: (raw: *wl_listener, data: *void) #c_call {
        push_context callback_context {
            self := cast(*Listener) raw;
            handler(cast(*T) self.owner, data);
        }
    }

    listener.owner       = owner;
    listener.base.notify = trampoline;

    // wl_signal_add is static inline in C, so it has no symbol to bind.
    wl_list_insert(signal.listener_list.prev, *listener.base.link);
}

unlisten :: (listeners: .. *Listener) {
    for listeners {
        if !it.base.link.next  continue;
        wl_list_remove(*it.base.link);
        it.base.link = .{};
    }
}
