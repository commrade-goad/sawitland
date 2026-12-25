// The `-s` command, which is killed when we quit. -1 once it is gone.
startup_pid: s32 = -1;

// Forks twice so the command is reparented to init and never becomes a zombie here.
spawn :: (command: string) {
    c_command := to_c_string(command,, temp);

    child := Posix.fork();
    if child == 0 {
        if Posix.fork() == 0 {
            Posix.setsid();
            Posix.dup2(2, 1);  // Our stdout may be the status pipe.
            exec_shell(c_command);
        }
        Posix._exit(0);
    }
    if child > 0  Posix.waitpid(child, null, 0);
}

// Runs the `-s` command with the status lines on its stdin, as dwl does.
spawn_startup :: (command: string) {
    fds: [2] s32;
    if Posix.pipe(*fds) < 0 {
        log_error("Could not create the status pipe.");
        return;
    }
    // The command must not hold the write end, or it never sees us exit.
    Posix.fcntl(fds[1], Posix.F_SETFD, Posix.FD_CLOEXEC);

    c_command := to_c_string(command,, temp);
    startup_pid = Posix.fork();
    if startup_pid == 0 {
        Posix.setsid();  // Its own process group, so all of it can be killed.
        Posix.dup2(fds[0], 0);
        Posix.close(fds[0]);
        exec_shell(c_command);
    }

    Posix.dup2(fds[1], 1);
    Posix.close(fds[0]);
    Posix.close(fds[1]);
    Posix.fcntl(1, Posix.F_SETFL, Posix.fcntl(1, Posix.F_GETFL) | Posix.O_NONBLOCK);
}

spawn_finish :: () {
    pid := startup_pid;
    if pid <= 0  return;
    Posix.kill(-pid, Posix.SIGTERM);
    Posix.waitpid(pid, null, 0);
    startup_pid = -1;
}

#scope_file

exec_shell :: (command: *u8) {
    argv := (*u8).["/bin/sh".data, "-c".data, command, null];
    Posix.execv("/bin/sh", argv.data);
    Posix._exit(127);
}
