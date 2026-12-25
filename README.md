# sawitland

A small tiling Wayland compositor in Jai on wlroots 0.20.

    jacket jaic first.jai              # build against the system wlroots-0.20
    jacket jaic first.jai - release    # optimized
    jacket jaic first.jai - bindings   # regenerate the wlroots bindings
    jacket jaic first.jai - vendor     # clone and build wlroots into third_party/ first
    jacket jaic first.jai - install    # into ~/.local, or add prefix=DIR
    ./build/sawitland -s foot

`install` puts `sawitland` and `mandor-jaluk` in `DIR/bin`. With a wlroots from `vendor` (add `vendor`
to the same command, or build it first) its libraries go to `DIR/lib/sawitland`, and `sawitland` finds
them relative to itself, so no `ldconfig` or `LD_LIBRARY_PATH`. For a prefix only root can
write, stage it first: `... - install prefix=build/stage`, then
`sudo cp -R --remove-destination build/stage/. /usr/local/`.

Needs: wlroots 0.20 (or `vendor`), wayland, wayland-protocols, libxkbcommon, pixman,
pkg-config and libclang (for the bindings). `vendor` also needs git, meson, ninja and
wlroots' own build dependencies. Pass `vendor` again on each rebuild.

Xwayland needs a wlroots built with it (`WLR_HAS_XWAYLAND 1` in `wlr/config.h`). For `vendor` that
takes xwayland and the xcb, xcb-composite, xcb-ewmh, xcb-icccm, xcb-render, xcb-res and
xcb-xfixes development packages.

## Config

`~/.config/sawitland/config.jl` (or `$XDG_CONFIG_HOME/sawitland/config.jl`, or `-c file`) is JL, a
small lisp. Start from `config.example.jl`. Saving it, or a file it `require`s, applies it;
with a mistake in it the old settings stay and the error is logged.

- `(set 'name value)`: the settings are the fields of `Config` in `src/config.jai`, with `-`
  for `_` (`xkb_layout` is `xkb-layout`). Colors are `0xRRGGBBAA`.
- `(bind "Mod+x" 'action arg)`, `(mouse "Mod+Left" 'move)`, `(scroll "Mod+Up" ...)`,
  `(unbind "Mod+x")`, `(unbind-all)`
- `(rule 'app-id "x" 'title "y" 'tag 2 'floating t 'output 1)`, applies to new windows
- `(monitor ...)` also takes `'mode "1920x1080@60"`, `'custom-mode t`, `'modeline "..."`,
  `'subpixel "rgb"` and `'scale-filter "nearest"`
- `(monitor 'name "DP-1" 'scale 2 'transform 90 'flipped t 'x 0 'y 0 'mfact 0.5 'nmaster 1 'layout 'tile)`
- `(require "other.jl")`, relative to the file it is in
- `(exec "cmd")` runs a shell command at startup and on every reload, `(exec-once "cmd")`
  only the first time sawitland sees that command. Both run after the whole file has loaded, so a
  file with a mistake runs nothing. What they start is not killed when sawitland quits.

Actions: spawn quit close focus-next move-in-stack zoom mfact nmaster layout
toggle-floating toggle-fullscreen view tag toggle-view toggle-tag focus-output
move-to-output, and for the mouse move resize.

## IPC

sawitland listens on `$SAWITLAND_SOCKET` and runs the JL it is sent. `build/mandor-jaluk` sends it and
prints the value of the last expression:

    mandor-jaluk '(view 3)'
    mandor-jaluk "(set 'gap 0) (get 'gap)"
    mandor-jaluk < script.jl

It exits 1 if the code failed, and 2 if there was no sawitland to send it to. Any other client
works too: send the code, close the writing side, and read the reply.

- Actions take what `bind` does: `(spawn "foot")`, `(tag 2)`, `(layout "monocle")`, ...
- `(set 'name value)` changes a setting; `(get 'name)` reads it, `(get)` reads them all.
- `bind`, `unbind`, `unbind-all`, `mouse`, `scroll`, `gesture`, `rule` and `monitor` change the
  running lists as they would in `config.jl`. A `rule` affects windows opened after it.
  `monitor` needs a `'name` and keeps what it does not mention; `'mirror ""` stops mirroring.
- `(reload)` reloads `config.jl`, which drops everything changed over the socket.

Queries answer with `(key value ...)`, or a list of those; `(field list 'key)` picks one
value, and `nil` means off or not there:

    (session)        lock, displays, socket, focus, cursor, keyboard layouts
    (outputs)        identity, geometry, modes, scale, color, mirroring, tags, layout
    (views)          identity, X11 or xdg, process, tags, state, geometry
    (focused)        the focused view, as in (views)
    (layers)         bars, wallpapers, launchers
    (inputs)         real keyboards, pointers, touchscreens and tablets, with libinput settings
    (binds) (mouse-binds) (scroll-binds) (gestures)
    (rules) (monitor-rules)

The full set of keys is in `src/ipc_query.jai`.

One interpreter serves every client, so definitions stay until sawitland exits. A request that runs too long
fails, as does a string over 1 MB or more than 16 MB of them.

Also: `(gesture "3+Left" 'view-step 1)`, `(set 'touch-output "eDP-1")`, and on a monitor
`'adaptive-sync t`, `'icc "~/display.icc"` and `'hdr t` (color profiles and HDR need
`WLR_RENDERER=vulkan`). `(set 'tablet-output "DP-1")` maps a drawing tablet.

## Layout

    first.jai             metaprogram: protocol headers, bindings, build
    modules/Wlroots/      header list, generated bindings, wl_listener helper
    modules/Tiling/       layout math, no Wayland in it
    src/config.jai        settings and their defaults
    src/config_lisp.jai   config.jl to settings
    src/config_watch.jai  inotify
    src/config_reload.jai applies a changed config
    src/ipc.jai           the socket
    src/ipc_query.jai     what can be asked over it
    tools/eval.jai        mandor-jaluk, the client
    src/server.jai        startup, globals, shutdown
    src/output.jai        monitors and frames
    src/view.jai          windows and decorations
    src/client.jai        where Wayland and X11 windows differ
    src/xwayland.jai      X11 windows
    src/popup.jai         xdg popups
    src/layer_shell.jai   bars, wallpaper, launchers
    src/focus.jai         keyboard focus
    src/arrange.jai       which view goes where
    src/transaction.jai   apply a relayout once clients have redrawn
    src/keyboard.jai      keyboard input and binding dispatch
    src/ime.jai           input method relay (fcitx5, ibus)
    src/lock.jai          session lock
    src/idle.jai          idle notify and inhibit
    src/output_management.jai  wlr-randr and kanshi
    src/protocols.jai     urgency, cursor shape, virtual pointer, toplevel list
    src/pointer.jai       cursor, hit testing, move and resize
    src/actions.jai       what the key bindings do
    src/status.jai        status lines for bars

## FAQ

- **Blur / rounded corners / animations?** Ya ndak tahu, kok tanya saya.

## Statement

Thanks for dwl and sway for the reference implementation.
