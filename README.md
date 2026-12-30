![sawitland](logo.png)

# sawitland

A tiling Wayland compositor written in Jai using wlroots, configured in JL (a small Lisp) with live IPC via `mandor-jaluk`.

## Contents

- [Build & Install](#build--install)
- [Configuration](#configuration)
- [IPC & Queries](#ipc--queries)
- [Settings Reference](#settings-reference)
  - [`:wm`](#wm)
  - [`:output`](#output)
  - [`:input`](#input)
  - [`:window`](#window)
- [FAQ](#faq)
- [Acknowledgements](#acknowledgements)

## Build & Install

### Dependencies

- **Core:** `wlroots 0.20` (or use `vendor`), `wayland`, `wayland-protocols`, `libxkbcommon`, `pixman`, `pkg-config`, and `libclang` (for bindings generation)
- **Vendor builds (`vendor`):** `git`, `meson`, `ninja`, and wlroots' own build dependencies
- **Xwayland:** a wlroots build with `WLR_HAS_XWAYLAND 1` in `wlr/config.h` (for `vendor`: `xwayland`, `xcb`, `xcb-composite`, `xcb-ewmh`, `xcb-icccm`, `xcb-render`, `xcb-res`, and `xcb-xfixes` dev packages)

### Commands

```sh
jaic first.jai              # build against the system wlroots-0.20
jaic first.jai - release    # optimized build
jaic first.jai - bindings   # regenerate wlroots bindings
jaic first.jai - vendor     # clone and build wlroots into third_party/ first
jaic first.jai - install    # install into ~/.local (or add prefix=DIR)
./build/sawitland -s foot
# for all the refs please look at the header of the first.jai file
```

### Installing

`install` places `sawitland` and `mandor-jaluk` into `DIR/bin`.

* With a `vendor` wlroots build (pass `vendor` to the same command, or build it first), its libraries are installed to `DIR/lib/sawitland`. `sawitland` resolves them relative to itself, so neither `ldconfig` nor `LD_LIBRARY_PATH` is needed. Pass `vendor` again on each rebuild.
* For a root-owned prefix, stage first and copy:

```sh
jaic first.jai - install prefix=build/stage
sudo cp -R --remove-destination build/stage/. /usr/local/

```

## Configuration

Config lives at `~/.config/sawitland/config.jlisp` (or `$XDG_CONFIG_HOME/sawitland/config.jlisp`, or `-c file`) and is written in JL. Start from the repo's `config.jlisp`.

Saving the config file—or any file it `require`s—reloads it live. If there is an error, the previous settings remain active and the error is logged.

### Core Forms

* `(set KIND selector :key value ...)` — update settings (see [Settings Reference](#settings-reference))
* `(get KIND selector :key)` — read settings
* `(bind "Mod+x" :action arg)` — keyboard bindings
* `(bind-locked ...)` — bindings that work on the lock screen (spawns and `dpms`)
* `(mouse "Mod+Left" :move)` / `(scroll "Mod+Up" ...)` — pointer bindings
* `(unbind "Mod+x")` / `(unbind-all)` — remove bindings
* `(require "other.jlisp")` — load another file relative to the current one
* `(exec "cmd")` — run a shell command at startup and on every reload
* `(exec-once "cmd")` — run a shell command only the first time sawitland sees it

Both `exec` and `exec-once` run only after the entire file loads cleanly. Spawned processes are not killed when sawitland exits.

### Actions

| Category | Actions |
| --- | --- |
| Session | `spawn`, `quit`, `dpms` |
| Window | `close`, `focus-next`, `move-in-stack`, `zoom`, `toggle-floating`, `toggle-fullscreen`, `toggle-sticky`, `toggle-shortcuts-inhibit` |
| Layout | `master-factor`, `master-count`, `layout` |
| Tags | `view`, `view-step`, `view-occupied`, `tag`, `toggle-view`, `toggle-tag` |
| Outputs | `focus-output`, `move-to-output` |
| Mouse | `move`, `resize` |

### DPMS

`(dpms "off")`, `"on"`, or `"toggle"` powers all monitors; pass an output name such as `(dpms "off" "HDMI-A-1")` to target one. Windows remain where they are. Input does not wake a powered-off monitor, so bind a key or wire up an idle daemon:

```lisp
(bind "Mod+Shift+o" :dpms "toggle")

```

```sh
xidle -w \
  timeout 300 "mandor-jaluk '(dpms \"off\")'" \
  resume "mandor-jaluk '(dpms \"on\")'"

```

## IPC & Queries

`sawitland` listens on `$SAWITLAND_SOCKET` and evaluates incoming JL. `mandor-jaluk` sends code and prints the result of the last expression:

```sh
mandor-jaluk '(view 3)'
mandor-jaluk '(set :wm :gap 0) (get :wm :gap)'
mandor-jaluk < script.jlisp

```

Exit codes: `1` on evaluation error, `2` if no running `sawitland` was found. Any other client can talk to the socket directly: write the code, half-close the write side, and read the reply.

* Actions work as in `bind`: `(spawn "foot")`, `(tag 2)`, `(layout "monocle")`, etc. (Refused while locked, except `dpms`.)
* `set`, `get`, `bind`, `bind-locked`, `unbind`, `unbind-all`, `mouse`, `scroll`, and `gesture` all work live until the next reload (saving a file or `(reload)`).
* A single interpreter serves all clients, so definitions persist until `sawitland` exits. Runaway requests, strings over 1 MB, or total string memory over 16 MB fail.

### Query Forms

Queries return `(key value ...)` or a list of them. `(field list :key)` extracts a field; `nil` means off or absent.

| Query | Returns |
| --- | --- |
| `(session)` | lock state, displays, socket, focus, cursor, keyboard layouts |
| `(outputs)` | identity, geometry, modes, scale, color, mirroring, tags, layout |
| `(tags)` | per monitor and tag: id, output, active, focused, occupied, urgent, windows |
| `(views)` | identity, X11/xdg, process, tags, state, geometry |
| `(focused)` | the currently focused view (same shape as `(views)`) |
| `(layers)` | bars, wallpapers, launchers |
| `(inputs)` | keyboards, pointers, touchscreens, and tablets with their settings |
| `(binds)` `(mouse-binds)` `(scroll-binds)` `(gestures)` | active bindings |
| `(rules)` | only what was explicitly set, shaped like the `set` calls |

`(outputs)`, `(views)`, and `(tags)` accept filters. A string matches a monitor name, `"focused"` targets the focused monitor, and `""` targets all monitors:

```sh
mandor-jaluk '(tags "eDP-1")'
mandor-jaluk '(tags "focused" :active :occupied)'   # tags that are either
mandor-jaluk '(tags :merged :occupied)'             # one entry per tag across monitors
mandor-jaluk '(views "focused" 3)'                  # windows with tag 3 on focused monitor
mandor-jaluk '(views :visible)'

```

Use `-j` (`--json`) for JSON output and `--subscribe` to stream updates only when values change (ideal for bars):

```sh
mandor-jaluk -j --subscribe tags '(tags :merged :active :occupied)'

```

Built-in scripting helpers: `map`, `filter`, `find`, `each`, `count`, `has`, `join`, `reverse`, and `field`.

```sh
mandor-jaluk '(map (views) (fn (v) (field v :title)))'

```

The complete set of query keys is defined in `src/ipc_query.jai`.

## Settings Reference

```lisp
(set KIND [selector] :key value ...)
(get KIND [selector] [:key])

```

| Kind | Selector | Scope |
| --- | --- | --- |
| `:wm` | none | look and behaviour |
| `:output` | `:name` | monitors |
| `:input` | `:type` or `:name` | keyboards, pointers, touchscreens, tablets |
| `:window` | `:app-id`, `:title` | windows, from when they open |

Omitting a selector applies to all items of that kind. Selector rules merge key-by-key, and narrower selectors win: all → `:type` → `:name`. Invalid keys or values error without changing state. Booleans take `t` or `nil`; for `:output`, `:input`, and `:window`, setting other keys to `nil` removes that selector's override.

`get` returns the effective value (defaults included). `:window` has no defaults, so unset keys return `nil` (as do `:position` and `:mode` when left to the monitor).

```sh
mandor-jaluk '(get :wm :gap)'                                  # 6
mandor-jaluk '(set :wm :gap (+ (get :wm :gap) 2))'
mandor-jaluk '(set :wm :sloppy-focus (not (get :wm :sloppy-focus)))'
mandor-jaluk '(set :output :name "eDP-1" :scale 1.5)'
mandor-jaluk '(get :output :name "eDP-1" :scale)'              # 1.5
mandor-jaluk '(set :input :type "touchpad" :accel-speed 0.3)'
mandor-jaluk '(get :input :type "touchpad")'
mandor-jaluk '(rules)'

```

### `:wm`

Colors are `0xRRGGBBAA`; `set` also accepts `"RRGGBB"` and `"#RRGGBBAA"`.

| Key | Takes | Default | Notes |
| --- | --- | --- | --- |
| `mod` | `"alt"` `"super"` `"ctrl"` `"shift"` | `"alt"` | what `Mod` means in bindings |
| `border-width` | 0 to 100 | `2` |  |
| `gap` | 0 to 500 | `6` |  |
| `snap` | 0 to 500 | `32` | drag snap distance to edges |
| `sloppy-focus` | `t` `nil` | `t` | focus follows pointer |
| `focus-on-activation` | `t` `nil` | `nil` | focus windows requesting attention |
| `allow-tearing` | `t` `nil` | `t` | for fullscreen windows that request it |
| `tag-count` | 1 to 31 | `9` | tags cycled by `view-step` |
| `master-factor` | 0.1 to 0.9 | `0.55` |  |
| `master-count` | 0 to 100 | `1` |  |
| `root-color` | color | `0x1c1c21ff` | background behind everything |
| `border-normal` | color | `0x45454cff` |  |
| `border-focused` | color | `0x5c8cccff` |  |
| `border-urgent` | color | `0xcc4c4cff` |  |
| `fullscreen-color` | color | `0x000000ff` | behind fullscreen windows |
| `locked-color` | color | `0x1a1a1aff` | under the lock screen |
| `cursor-size` | 8 to 256 | `24` |  |
| `cursor-theme` | string | `""` | `""` uses `XCURSOR_THEME` |
| `number-keys` | read-only | `t` | built-in tag keys; `(unbind-all)` disables |

### `:output`

`:name` is the full output name, e.g. `eDP-1`.

| Key | Takes | Default | Notes |
| --- | --- | --- | --- |
| `enabled` | `t` `nil` | `t` |  |
| `scale` | 0.25 to 8 | `1` |  |
| `position` | `[x y]` | automatic |  |
| `transform` | 0 90 180 270 | `0` |  |
| `flipped` | `t` `nil` | `nil` |  |
| `mode` | `"1920x1080@60"` | preferred |  |
| `custom-mode` | `t` `nil` | `nil` | force a `mode` not advertised |
| `modeline` | string | none | overrides `mode` |
| `adaptive-sync` | `t` `nil` | `nil` | VRR / FreeSync |
| `hdr` | `t` `nil` | `nil` | requires `WLR_RENDERER=vulkan` |
| `icc` | file path | none | requires `WLR_RENDERER=vulkan` |
| `subpixel` | `"unknown"` `"none"` `"rgb"` `"bgr"` `"vrgb"` `"vbgr"` | `"unknown"` |  |
| `scale-filter` | `"linear"` `"nearest"` `"smart"` | `"linear"` |  |
| `mirror` | output name, `""` for none | none |  |
| `layout` | `"tile"` `"monocle"` `"floating"` | `"tile"` |  |
| `master-factor` `master-count` | as in `:wm` | `:wm` value |  |

### `:input`

`:type` is `"keyboard"`, `"touchpad"`, `"mouse"`, `"tablet"`, or `"touch"`. `:name` matches a device's `name` or `identifier` from `(inputs)`.

**Keyboards** (`""` inherits `XKB_DEFAULT_LAYOUT` and friends from the environment):

| Key | Takes | Default |
| --- | --- | --- |
| `xkb-rules` `xkb-model` `xkb-layout` `xkb-variant` `xkb-options` | string | `""` |
| `repeat-rate` | 0 to 1000 per second | `35` |
| `repeat-delay` | 1 to 10000 ms | `250` |

**Touchpads & Mice:**

| Key | Takes | Default |
| --- | --- | --- |
| `tap-to-click` `tap-and-drag` | `t` `nil` | `t` |
| `drag-lock` | `t` `nil` | `nil` |
| `tap-button-map` | `"lrm"` `"lmr"` | `"lrm"` |
| `natural-scroll` | `t` `nil` | touchpad `t`, else `nil` |
| `disable-while-typing` | `t` `nil` | `t` |
| `left-handed` `middle-emulation` | `t` `nil` | `nil` |
| `scroll-method` | `"none"` `"2fg"` `"edge"` `"button"` | `"2fg"` |
| `click-method` | `"default"` `"none"` `"button-areas"` `"clickfinger"` | `"default"` |
| `send-events` | `"enabled"` `"disabled"` `"disabled-on-external-mouse"` | `"enabled"` |
| `accel-profile` | `"adaptive"` `"flat"` | `"adaptive"` |
| `accel-speed` | -1 to 1 | `0` |
| `scroll-factor` | 0.1 to 10 | `1` |

**Mapping (pointers, touchscreens, tablets):**

| Key | Takes | Default |
| --- | --- | --- |
| `map-to-output` | output name | device default, else all outputs |
| `map-to-region` | `[x y width height]` in layout, over output | none |
| `calibration-matrix` | `[a b c d e f]` (libinput matrix) | device default |
| `map-from-region` | tablets: `[x1 y1 x2 y2]` (0..1 or ending in `:mm`) | full area |
| `tool-mode` | tablets: `"absolute"` `"relative"` | `"absolute"` |

### `:window`

`:app-id` and `:title` match substrings. All matching rules apply: selector-less rules first, then in the order they were first set.

| Key | Takes | Notes |
| --- | --- | --- |
| `floating` `sticky` | `t` `nil` |  |
| `tag` | 1 to 31, or `[2 3]` |  |
| `output` | output name |  |
| `border-width` | 0 to 100 | dialogs included |
| `inhibit-idle` | `"none"` `"open"` `"visible"` `"focus"` `"fullscreen"` | app inhibitors still work |

`inhibit-idle` suppresses the idle timer while the window exists (`"open"`), is on screen (`"visible"`), is focused (`"focus"`), or is fullscreen and on screen (`"fullscreen"`).

## FAQ

* **Blur / rounded corners / animations?** Ya ndak tahu, kok tanya saya. But fr no.... its too complicated.

## Acknowledgements

Thanks to [dwl](https://codeberg.org/dwl/dwl) and [sway](https://github.com/swaywm/sway) for the reference implementations.
