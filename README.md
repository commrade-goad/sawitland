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

`~/.config/sawitland/config.jlisp` (or `$XDG_CONFIG_HOME/sawitland/config.jlisp`, or `-c file`) is JL, a
small lisp. Start from `config.jlisp`. Saving it, or a file it `require`s, applies it;
with a mistake in it the old settings stay and the error is logged.

- `(input "touchpad" :natural-scroll t ...)`: the target is a type, `""` for all, or one device.
- `(set :name value)`: the settings are the fields of `Config` in `src/config.jai`, with `-`
  for `_` (`xkb_layout` is `xkb-layout`). Colors are `0xRRGGBBAA`.
- `(bind "Mod+x" :action arg)`, `(mouse "Mod+Left" :move)`, `(scroll "Mod+Up" ...)`,
  `(unbind "Mod+x")`, `(unbind-all)`, and `(bind-locked ...)` for spawns and `dpms` that work on the lock screen
- `(rule :app-id "x" :title "y" :tag 2 :floating t :output 1)`, applies to new windows
- `(rule :app-id "chromium" :border-width 0)` gives matching windows their own border width,
  dialogs included. Of several matching rules the last wins
- `(rule :app-id "mpv" :inhibit-idle "visible")` keeps the idle timer from running: `"open"` while
  the window exists, `"visible"` while it is on screen, `"focus"` while focused, `"fullscreen"`
  while fullscreen and on screen. Of several matching rules the last wins, and `"none"` turns it
  off again. Inhibitors that applications ask for themselves still work
- `(monitor ...)` also takes `:mode "1920x1080@60"`, `:custom-mode t`, `:modeline "..."`,
  `:subpixel "rgb"` and `:scale-filter "nearest"`
- `(monitor :name "DP-1" :scale 2 :transform 90 :flipped t :x 0 :y 0 :mfact 0.5 :nmaster 1 :layout "tile")`
- `(require "other.jlisp")`, relative to the file it is in
- `(exec "cmd")` runs a shell command at startup and on every reload, `(exec-once "cmd")`
  only the first time sawitland sees that command. Both run after the whole file has loaded, so a
  file with a mistake runs nothing. What they start is not killed when sawitland quits.

Actions: spawn quit close focus-next move-in-stack zoom mfact nmaster layout
toggle-floating toggle-fullscreen toggle-sticky toggle-shortcuts-inhibit view view-step view-occupied tag toggle-view toggle-tag focus-output
move-to-output, dpms, and for the mouse move resize.

`(dpms "off")`, `"on"` or `"toggle"` powers all monitors, `(dpms "off" "HDMI-A-1")` one of them.
Windows stay where they are. Input does not wake a monitor, so give it a key or let an idle
daemon do it:

    (bind "Mod+Shift+o" :dpms "toggle")

    swayidle -w timeout 300 "mandor-jaluk '(dpms \"off\")'" resume "mandor-jaluk '(dpms \"on\")'"

A monitor also takes `:adaptive-sync t`, `:icc "~/display.icc"` and `:hdr t` (color profiles and
HDR need `WLR_RENDERER=vulkan`).

## IPC

sawitland listens on `$SAWITLAND_SOCKET` and runs the JL it is sent. `build/mandor-jaluk` sends it and
prints the value of the last expression:

    mandor-jaluk '(view 3)'
    mandor-jaluk "(set :gap 0) (get :gap)"
    mandor-jaluk < script.jl

It exits 1 if the code failed, and 2 if there was no sawitland to send it to. Any other client
works too: send the code, close the writing side, and read the reply.

- Actions take what `bind` does: `(spawn "foot")`, `(tag 2)`, `(layout "monocle")`, ... They are
  refused while the session is locked, except `dpms`.
- `(set :name value)` changes a setting and `(get :name)` reads it, see below.
- `bind`, `bind-locked`, `unbind`, `unbind-all`, `mouse`, `scroll`, `gesture`, `rule`, `monitor` and
  `input` change what is running as they would in `config.jlisp`. A `rule` affects windows opened
  after it. `monitor` needs a `:name` and keeps what it does not mention; `:mirror ""` stops
  mirroring.
- Changes made over the socket last until the config is reloaded, by saving a file or `(reload)`.

### Reading and changing settings

    mandor-jaluk "(get :gap)"                                  # 6
    mandor-jaluk "(set :gap 12)"                               # applied at once
    mandor-jaluk "(set :gap (+ (get :gap) 2))"                 # relative change
    mandor-jaluk "(set :sloppy-focus (not (get :sloppy-focus)))"   # toggle
    mandor-jaluk "(get)"                                       # every setting
    mandor-jaluk "(field (get :touchpad) :natural-scroll)"     # one input value
    mandor-jaluk "(input \"touchpad\" :accel-speed 0.3)"

`set` takes one name and one value. A wrong name or value is an error and changes nothing. Yes/no
settings take `t` or `nil`. Colors are `0xRRGGBBAA` numbers, and `get` gives them back the same way.

Look and layout:

| name | takes | default | |
|---|---|---|---|
| `border-width` | 0 to 100 | 2 | |
| `gap` | 0 to 500 | 6 | |
| `root-color` | color | `0x1c1c21ff` | behind everything |
| `border-normal` | color | `0x45454cff` | |
| `border-focused` | color | `0x5c8cccff` | |
| `border-urgent` | color | `0xcc4c4cff` | |
| `fullscreen-color` | color | `0x000000ff` | around a fullscreen window |
| `locked-color` | color | `0x1a1a1aff` | under the lock screen |
| `master-factor` | 0.1 to 0.9 | 0.55 | monitors with their own `:mfact` keep it |
| `master-count` | 0 to 100 | 1 | monitors with their own `:nmaster` keep it |
| `cursor-size` | 8 to 256 | 24 | |
| `cursor-theme` | string | `""` | `""` takes `XCURSOR_THEME` |

Behaviour:

| name | takes | default | |
|---|---|---|---|
| `mod` | `"alt"` `"super"` `"ctrl"` `"shift"` | `"alt"` | what `Mod` means in bindings |
| `snap` | 0 to 500 | 32 | how close a dragged window sticks to an edge |
| `sloppy-focus` | `t` `nil` | `t` | focus follows the pointer |
| `allow-tearing` | `t` `nil` | `t` | for a fullscreen window that asks |
| `focus-on-activation` | `t` `nil` | `nil` | go to a window that asks for attention |
| `tag-count` | 1 to 31 | 9 | how many tags `view-step` goes through |
| `number-keys` | read only | `t` | built in tag keys; `(unbind-all)` turns them off |

Keyboard. `""` takes `XKB_DEFAULT_LAYOUT` and friends from the environment:

| name | takes | default |
|---|---|---|
| `xkb-rules` `xkb-model` `xkb-layout` `xkb-variant` `xkb-options` | string | `""` |
| `repeat-rate` | 0 to 1000 per second | 35 |
| `repeat-delay` | 1 to 10000 ms | 250 |

Devices are changed with `(input target :name value ...)`. The target is `"keyboard"`,
`"touchpad"`, `"mouse"`, `"tablet"`, `"touch"`, `""` for all of them, or one device by its
`name` or `identifier` from `(inputs)`. What one device is told wins over its type, which
wins over `""`. `(input "keyboard" ...)` takes the keyboard names above, and a keyboard with
settings of its own gets its own layout.

    (input "tablet" :map-from-region [0 0 160 90 :mm] :map-to-output "DP-1")
    (input "1386:890:Wacom_One_by_Wacom_S_Pen" :tool-mode "relative")
    (input "AT Translated Set 2 keyboard" :xkb-layout "de")

Where a pointer, touchscreen or tablet lands:

| name | takes | default |
|---|---|---|
| `map-to-output` | monitor name | nil, what the device says, else all monitors |
| `map-to-region` | `[x y width height]` in the layout, over the output | nil |
| `calibration-matrix` | `[a b c d e f]`, libinput's matrix | nil, the device's own |
| `map-from-region` | tablets: `[x1 y1 x2 y2]` from 0 to 1, or ending in `:mm` | nil, all of it |
| `tool-mode` | tablets: `"absolute"` `"relative"` (a mouse or lens tool is always relative) | `"absolute"` |

`(set :tablet-output name)` and `(set :touch-output name)` are short for `map-to-output` on
that type.

Read them back with `(get :keyboard)`, `(get :touchpad)`, `(get :mouse)`, `(get :tablet)` or
`(get :touch)` for a type, `(get :input)` or `(get :input "name")` for what was said per
target, and `(inputs)` or `(inputs "tablet")` for what each device has now.

Touchpads and mice also take:

| name | takes | default |
|---|---|---|
| `tap-to-click` `tap-and-drag` | `t` `nil` | `t` |
| `drag-lock` | `t` `nil` | `nil` |
| `tap-button-map` | `"lrm"` `"lmr"` | `"lrm"` |
| `natural-scroll` | `t` `nil` | touchpad `t`, mouse `nil` |
| `disable-while-typing` | `t` `nil` | `t` |
| `left-handed` `middle-emulation` | `t` `nil` | `nil` |
| `scroll-method` | `"none"` `"2fg"` `"edge"` `"button"` | `"2fg"` |
| `click-method` | `"default"` `"none"` `"button-areas"` `"clickfinger"` | `"default"`, the touchpad's own |
| `send-events` | `"enabled"` `"disabled"` `"disabled-on-external-mouse"` | `"enabled"` |
| `accel-profile` | `"adaptive"` `"flat"` | `"adaptive"` |
| `accel-speed` | -1 to 1 | 0 |
| `scroll-factor` | 0.1 to 10, scroll speed | 1 |

A device ignores what it cannot do; `(inputs)` shows what each one actually uses. `(set :name value)`
also accepts these names and applies them to touchpads and mice alike, and `(get :name)` gives both:
`(:touchpad t :mouse nil)`.


There is no `get` for single monitor settings: `(outputs)` shows what the monitors are doing and
`(monitor-rules)` what was asked for.

### Queries

Queries answer with `(key value ...)`, or a list of those; `(field list :key)` picks one
value, and `nil` means off or not there:

    (session)        lock, displays, socket, focus, cursor, keyboard layouts
    (outputs)        identity, geometry, modes, scale, color, mirroring, tags, layout
    (tags)           per monitor and tag: id, output, active, focused, occupied, urgent, windows
    (views)          identity, X11 or xdg, process, tags, state, geometry
    (focused)        the focused view, as in (views)
    (layers)         bars, wallpapers, launchers
    (inputs)         real keyboards, pointers, touchscreens and tablets, with their settings
    (binds) (mouse-binds) (scroll-binds) (gestures)
    (rules) (monitor-rules)

`(outputs)`, `(views)` and `(tags)` can be narrowed. A string names a monitor, `"focused"` the
focused one and `""` all of them:

    mandor-jaluk "(tags \"eDP-1\")"
    mandor-jaluk "(tags \"focused\" :active :occupied)"   # tags that are either
    mandor-jaluk "(tags :merged :occupied)"                # one entry per tag over all monitors
    mandor-jaluk "(views \"focused\" 3)"                   # windows with tag 3 there
    mandor-jaluk "(views :visible)"

`-j` (`--json`) gives the value as JSON, and with `--subscribe` it is printed again only when
it changes. That is all a bar needs:

    mandor-jaluk -j --subscribe tags "(tags :merged :active :occupied)"

For scripts there are `map`, `filter`, `find`, `each`, `count`, `has`, `join`, `reverse` and
`field`:

    mandor-jaluk "(map (views) (fn (v) (field v :title)))"

The full set of keys is in `src/ipc_query.jai`.

One interpreter serves every client, so definitions stay until sawitland exits. A request that runs too long
fails, as does a string over 1 MB or more than 16 MB of them.

## Layout

    first.jai             metaprogram: protocol headers, bindings, build
    modules/Wlroots/      header list, generated bindings, wl_listener helper
    modules/Tiling/       layout math, no Wayland in it
    src/config.jai        settings and their defaults
    src/config_lisp.jai   config.jlisp to settings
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
