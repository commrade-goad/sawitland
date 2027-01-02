log_to_file :: () {
    base := environment("XDG_DATA_HOME");
    if !base  base = tprint("%/.local/share", environment("HOME"));
    directory := tprint("%/sawitland", base);
    if !make_directory_if_it_does_not_exist(directory, recursive = true) {
        log_error("Could not create %, not logging to a file.", directory);
        return;
    }

    date := to_calendar(current_time_consensus(), .LOCAL);
    path := tprint("%/sawitland-%-%-%-%.log", directory, Posix.getpid(), date.year,
                   formatInt(date.month_starting_at_0 + 1, minimum_digits = 2),
                   formatInt(date.day_of_month_starting_at_0 + 1, minimum_digits = 2));
    // Appended to, as several processes write here at once. Private, since it has window titles.
    file := Posix.open(to_c_string(path,, temp), Posix.O_WRONLY | Posix.O_CREAT | Posix.O_APPEND, 0x180);
    if file < 0 {
        log_error("Could not open %, not logging to a file.", path);
        return;
    }

    log("Logging to %", path);
    Posix.dup2(file, 1);
    Posix.dup2(file, 2);
    if file > 2  Posix.close(file);
}
