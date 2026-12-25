// Tells when any of a set of files changes, with inotify. It watches directories, not
// the files: editors often save by renaming a new file over the old one.

Config_Watch :: struct {
    fd: s32 = -1;
    entries: [..] Watch_Entry;
}

Watch_Entry :: struct {
    wd:   s32;
    name: string;  // The entry in that directory which matters.
}

watch_init :: (watch: *Config_Watch) {
    watch.fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
}

watch_close :: (watch: *Config_Watch) {
    watch_clear(watch);
    array_reset(*watch.entries);
    if watch.fd >= 0  Posix.close(watch.fd);
    watch.fd = -1;
}

watch_clear :: (watch: *Config_Watch) {
    for watch.entries {
        inotify_rm_watch(watch.fd, it.wd);  // Fails harmlessly for a directory listed twice.
        free(it.name);
    }
    watch.entries.count = 0;
}

watch_file :: (watch: *Config_Watch, path: string) {
    watch_path(watch, path);
    // A symlinked config (dotfiles) is edited where it points.
    resolved := realpath(temp_c_string(path), null);
    if resolved {
        target := to_string(resolved);
        if target != path  watch_path(watch, target);
        libc_free(resolved);
    }
}

// Reads what has happened. True if a watched file was written, replaced, made or removed.
watch_changed :: (watch: *Config_Watch) -> bool {
    changed := false;
    buffer: [4096] u8 #align 8;
    while true {
        length := Posix.read(watch.fd, buffer.data, buffer.count);
        if length <= 0  break;

        at := 0;
        while at < length {
            event := cast(*Inotify_Event) (buffer.data + at);
            at += size_of(Inotify_Event) + event.len;

            if event.mask & IN_Q_OVERFLOW  changed = true;
            if !event.len  continue;
            name := to_string(cast(*u8) event + size_of(Inotify_Event));
            for watch.entries  if it.wd == event.wd && it.name == name  changed = true;
        }
    }
    return changed;
}

directory_of :: (path: string) -> string {
    found, left := split_from_right(path, #char "/");
    if !found  return ".";
    return ifx left then left else "/";
}

environment :: (name: string) -> string {
    value := getenv(temp_c_string(name));
    return ifx value then to_string(value) else "";
}

#scope_file

// Where the file's directory does not exist yet, waits for the next part of the path to appear.
watch_path :: (watch: *Config_Watch, path: string) {
    if watch.fd < 0  return;
    current := path;
    while true {
        directory := directory_of(current);
        found, _, name := split_from_right(current, #char "/");
        if !found  name = current;

        wd := inotify_add_watch(watch.fd, temp_c_string(directory),
                                IN_CLOSE_WRITE | IN_MOVED_FROM | IN_MOVED_TO | IN_CREATE | IN_DELETE);
        if wd >= 0 {
            array_add(*watch.entries, .{wd, copy_string(name)});
            return;
        }
        if directory == "/" || directory == "."  return;
        current = directory;
    }
}

IN_CLOSE_WRITE :: cast(u32) 0x0000_0008;
IN_MOVED_FROM  :: cast(u32) 0x0000_0040;
IN_MOVED_TO    :: cast(u32) 0x0000_0080;
IN_CREATE      :: cast(u32) 0x0000_0100;
IN_DELETE      :: cast(u32) 0x0000_0200;
IN_Q_OVERFLOW  :: cast(u32) 0x0000_4000;
IN_NONBLOCK    :: cast(s32) 0x800;
IN_CLOEXEC     :: cast(s32) 0x80000;

Inotify_Event :: struct {
    wd:     s32;
    mask:   u32;
    cookie: u32;
    len:    u32;  // Of the name that follows.
}

watch_libc :: #system_library "libc";
inotify_init1     :: (flags: s32) -> s32 #foreign watch_libc;
inotify_add_watch :: (fd: s32, path: *u8, mask: u32) -> s32 #foreign watch_libc;
inotify_rm_watch  :: (fd: s32, wd: s32) -> s32 #foreign watch_libc;
realpath          :: (path: *u8, resolved: *u8) -> *u8 #foreign watch_libc;
getenv            :: (name: *u8) -> *u8 #foreign watch_libc;
libc_free         :: (memory: *void) -> void #foreign watch_libc "free";
