# sawitland settings

The agreed shape:

    (set KIND [selector] :key value ...)
    (get KIND [selector] [:key])

- Verb first, old names are removed, `output` replaces `monitor`, globals go under `:wm`.
- Selectors are keywords too. Leaving the selector out means all of them.
- Every key `set` accepts, `get` returns under the same name.
- Rules merge key by key: all, then `:type`, then `:name`. Within one level the later one wins.

```lisp
(set :wm :gap 6 :sloppy-focus t)
(set :output :name "eDP-1" :scale 1.5 :position [0 0])
(set :input :type "touchpad" :natural-scroll t)
(set :input :name "ThinkPad TrackPoint" :accel-speed 0.3)
(set :window :app-id "mpv" :floating t)
(get :output :name "eDP-1" :scale)
```

## `:wm` (no selector)

| key | value | default | today |
|---|---|---|---|
| `mod` | `"alt"` `"super"` `"ctrl"` `"shift"` | `"alt"` | `set :mod` |
| `border-width` | 0 to 100 | 2 | `set` |
| `gap` | 0 to 500 | 6 | `set` |
| `snap` | 0 to 500 | 32 | `set` |
| `sloppy-focus` | `t` `nil` | `t` | `set` |
| `focus-on-activation` | `t` `nil` | `nil` | `set` |
| `allow-tearing` | `t` `nil` | `t` | `set` |
| `tag-count` | 1 to 31 | 9 | `set` |
| `master-factor` | 0.1 to 0.9 | 0.55 | `set` |
| `master-count` | 0 to 100 | 1 | `set` |
| `root-color` | color | `0x1c1c21ff` | `set` |
| `border-normal` | color | `0x45454cff` | `set` |
| `border-focused` | color | `0x5c8cccff` | `set` |
| `border-urgent` | color | `0xcc4c4cff` | `set` |
| `fullscreen-color` | color | `0x000000ff` | `set` |
| `locked-color` | color | `0x1a1a1aff` | `set` |
| `cursor-size` | 8 to 256 | 24 | `set` |
| `cursor-theme` | string | `""` | `set` |
| `number-keys` | read only | `t` | `get`, `unbind-all` |

## `:output`

Selector: `:name "eDP-1"`.

| key | value | default | today |
|---|---|---|---|
| `scale` | 0.25 to 8 | 1 | `monitor :scale` |
| `position` | `[x y]` | automatic | `monitor :x :y` |
| `enabled` | `t` `nil` | `t` | new |
| `transform` | 0 90 180 270 | 0 | `monitor` |
| `flipped` | `t` `nil` | `nil` | `monitor` |
| `mode` | `"1920x1080@60"` | preferred | `monitor` |
| `custom-mode` | `t` `nil` | `nil` | `monitor` |
| `modeline` | string | none | `monitor` |
| `adaptive-sync` | `t` `nil` | `nil` | `monitor` |
| `hdr` | `t` `nil` | `nil` | `monitor` |
| `icc` | file path | none | `monitor` |
| `subpixel` | `"unknown"` `"none"` `"rgb"` `"bgr"` `"vrgb"` `"vbgr"` | `"unknown"` | `monitor` |
| `scale-filter` | `"linear"` `"nearest"` `"smart"` | `"linear"` | `monitor` |
| `mirror` | monitor name, `""` to stop | none | `monitor` |
| `layout` | `"tile"` `"monocle"` `"floating"` | `"tile"` | `monitor` |
| `master-factor` | 0.1 to 0.9 | from `:wm` | `monitor :mfact` |
| `master-count` | 0 to 100 | from `:wm` | `monitor :nmaster` |

## `:input`

Selector: `:type` (`"keyboard"` `"touchpad"` `"mouse"` `"tablet"` `"touch"`), or `:name` with a device
name or identifier.

### Keyboards

| key | value | default | today |
|---|---|---|---|
| `xkb-rules` `xkb-model` `xkb-layout` `xkb-variant` `xkb-options` | string | `""` | `set`, `input` |
| `repeat-rate` | 0 to 1000 per second | 35 | `set`, `input` |
| `repeat-delay` | 1 to 10000 ms | 250 | `set`, `input` |

### Touchpads and mice

| key | value | default | today |
|---|---|---|---|
| `tap-to-click` `tap-and-drag` | `t` `nil` | `t` | `set`, `input` |
| `drag-lock` | `t` `nil` | `nil` | `set`, `input` |
| `tap-button-map` | `"lrm"` `"lmr"` | `"lrm"` | `set`, `input` |
| `natural-scroll` | `t` `nil` | touchpad `t`, mouse `nil` | `set`, `input` |
| `disable-while-typing` | `t` `nil` | `t` | `set`, `input` |
| `left-handed` `middle-emulation` | `t` `nil` | `nil` | `set`, `input` |
| `scroll-method` | `"none"` `"2fg"` `"edge"` `"button"` | `"2fg"` | `set`, `input` |
| `click-method` | `"default"` `"none"` `"button-areas"` `"clickfinger"` | `"default"` | `set`, `input` |
| `send-events` | `"enabled"` `"disabled"` `"disabled-on-external-mouse"` | `"enabled"` | `set`, `input` |
| `accel-profile` | `"adaptive"` `"flat"` | `"adaptive"` | `set`, `input` |
| `accel-speed` | -1 to 1 | 0 | `set`, `input` |
| `scroll-factor` | 0.1 to 10 | 1 | `set`, `input` |

### Pointers, touchscreens and tablets

| key | value | default | today |
|---|---|---|---|
| `map-to-output` | monitor name | none | `input`, `set :tablet-output`, `set :touch-output` |
| `map-to-region` | `[x y width height]` | none | `input` |
| `calibration-matrix` | `[a b c d e f]` | device's own | `input` |

### Tablets only

| key | value | default | today |
|---|---|---|---|
| `map-from-region` | `[x1 y1 x2 y2]`, optionally `:mm` | all of it | `input` |
| `tool-mode` | `"absolute"` `"relative"` | `"absolute"` | `input` |

## `:window`

Selector: `:app-id` and/or `:title`. Both match substrings.

| key | value | default | today |
|---|---|---|---|
| `floating` | `t` `nil` | `nil` | `rule` |
| `sticky` | `t` `nil` | `nil` | `rule` |
| `tag` | 1 to 31, or a list `[2 3]` | the current tags | `rule` |
| `output` | monitor name | the focused one | `rule` (was a number) |
| `border-width` | 0 to 100 | from `:wm` | `rule` |
| `inhibit-idle` | `"none"` `"open"` `"visible"` `"focus"` `"fullscreen"` | `"none"` | `rule` |

## Not settings

These are lists or commands, so they keep their own forms:

- Bindings: `bind`, `bind-locked`, `unbind`, `unbind-all`, `mouse`, `scroll`, `gesture`
- Startup and files: `exec`, `exec-once`, `require`
- Actions: `spawn` `quit` `close` `focus-next` `move-in-stack` `zoom` `master-factor` (was `mfact`) `master-count` (was `nmaster`) `layout`
  `toggle-floating` `toggle-fullscreen` `toggle-sticky` `toggle-shortcuts-inhibit` `view`
  `view-step` `view-occupied` `tag` `toggle-view` `toggle-tag` `focus-output` `move-to-output`
  `dpms` `move` `resize`
