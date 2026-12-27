; sawitland config. Copy to ~/.config/sawitland/config.jl; saving applies it.
; Every setting and binding is here, at its default.
;
; JL in short: (= name value) assigns, t is true, nil is false, (is a b) compares.
; A color is 0xRRGGBBAA.

; Start from nothing: what is bound below is all there is, number keys included.
(unbind-all)

;; Programs
(= terminal "alacritty")
(= editor   "emacs")
(= launcher "wmenu-run")

;; Autostart. exec-once runs once; exec runs again on every reload.
; (exec-once "waybar")
; (exec-once "swaybg -i ~/wall.png")
; (exec "notify-send sawitland 'config loaded'")

;; Look
(set 'border-width     2)
(set 'gap              6)
(set 'root-color       0x1c1c21ff)
(set 'border-normal    0x45454cff)
(set 'border-focused   0x5c8cccff)
(set 'border-urgent    0xcc4c4cff)
(set 'fullscreen-color 0x000000ff)
(set 'locked-color     0x1a1a1aff)
(set 'cursor-size      24)

;; Behaviour
(set 'mod           "super")   ; "alt" "super" "ctrl" "shift"
(set 'master-factor 0.55)    ; 0.1 to 0.9
(set 'master-count  1)
(set 'snap          32)      ; how close a dragged window sticks to an edge
(set 'sloppy-focus  t)       ; focus follows the pointer
(set 'allow-tearing t)       ; only for a fullscreen window that asks

;; Keyboard. "" takes XKB_DEFAULT_LAYOUT and friends from the environment.
(set 'xkb-rules    "")
(set 'xkb-model    "")
(set 'xkb-layout   "")       ; "us,de"
(set 'xkb-variant  "")
(set 'xkb-options  "")       ; "ctrl:nocaps"
(set 'repeat-rate  35)       ; per second
(set 'repeat-delay 250)      ; milliseconds

;; Touchpad and mouse
(set 'tap-to-click         t)
(set 'tap-and-drag         t)
(set 'drag-lock            nil)
(set 'tap-button-map       "lrm")           ; fingers 1 2 3: "lrm" "lmr"
(set 'natural-scroll       t)
(set 'disable-while-typing t)
(set 'left-handed          nil)
(set 'middle-emulation     nil)             ; left and right together
(set 'scroll-method        "2fg")           ; "none" "2fg" "edge" "button"
(set 'click-method         "button-areas")  ; "none" "button-areas" "clickfinger"
(set 'send-events          "enabled")       ; "enabled" "disabled" "disabled-on-external-mouse"
(set 'accel-profile        "adaptive")      ; "adaptive" "flat"
(set 'accel-speed          0)               ; -1 to 1

;; Programs and session
(bind "Mod+Return"         'spawn terminal)
(bind "Mod+p"              'spawn launcher)
(bind "Mod+e"              'spawn editor)
(bind "Mod+Shift+q"        'quit)
(bind "Ctrl+Alt+BackSpace" 'quit)

;; Windows
(bind "Mod+j"            'focus-next 1)
(bind "Mod+k"            'focus-next -1)
(bind "Mod+Shift+j"      'move-in-stack 1)
(bind "Mod+Shift+k"      'move-in-stack -1)
(bind "Mod+Shift+Return" 'zoom)
(bind "Mod+Shift+c"      'close)
(bind "Mod+Shift+space"  'toggle-floating)
(bind "Mod+Shift+f"      'toggle-fullscreen)

;; Layout
(bind "Mod+h"     'mfact -0.05)
(bind "Mod+l"     'mfact 0.05)
(bind "Mod+i"     'nmaster 1)
(bind "Mod+d"     'nmaster -1)
(bind "Mod+t"     'layout "tile")
(bind "Mod+m"     'layout "monocle")
(bind "Mod+f"     'layout "floating")
(bind "Mod+space" 'layout)              ; the previous one

;; Monitors: "left" "right" "up" "down"
(bind "Mod+comma"        'focus-output "left")
(bind "Mod+period"       'focus-output "right")
(bind "Mod+Shift+comma"  'move-to-output "left")
(bind "Mod+Shift+period" 'move-to-output "right")

;; Tags
(bind "Mod+Tab"     'view)              ; the previous ones
(bind "Mod+0"       'view "all")
(bind "Mod+Shift+0" 'tag "all")

(= n 1)
(while (<= n 9)
  (bind (concat "Mod+" n)            'view n)
  (bind (concat "Mod+Shift+" n)      'tag n)
  (bind (concat "Mod+Ctrl+" n)       'toggle-view n)
  (bind (concat "Mod+Ctrl+Shift+" n) 'toggle-tag n)
  (= n (+ n 1)))

;; Mouse: "Left" "Right" "Middle" "Side" "Extra"
(mouse "Mod+Left"   'move)
(mouse "Mod+Middle" 'toggle-floating)
(mouse "Mod+Right"  'resize)

;; Media keys, any xkb key name works
; (bind "XF86AudioRaiseVolume"  'spawn "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%+")
; (bind "XF86AudioLowerVolume"  'spawn "wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-")
; (bind "XF86AudioMute"         'spawn "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle")
; (bind "XF86MonBrightnessUp"   'spawn "brightnessctl set 5%+")
; (bind "XF86MonBrightnessDown" 'spawn "brightnessctl set 5%-")

;; Scroll wheel: "Up" "Down" "Left" "Right". A touchpad swipe runs it many times.
; (scroll "Mod+Up"   'focus-next -1)
; (scroll "Mod+Down" 'focus-next 1)

;; Touchscreen: the monitor it is on. "" trusts what the device says.
(set 'touch-output "")
;; Drawing tablet: the monitor it draws on. "" spans all of them.
(set 'tablet-output "")

;; Touchpad gestures: fingers, then "left" "right" "up" "down", or "in" "out" to pinch.
;; A finger count bound here is kept by sawitland; the others go to applications.
(gesture "3+Down" 'quit)

; (gesture "3+Left"  'view-step 1)
; (gesture "3+Right" 'view-step -1)
; (gesture "3+Up"    'toggle-fullscreen)
; (gesture "4+In"    'close)

;; Window rules. app-id and title match substrings; every matching rule applies.
;; Keys: 'app-id 'title 'tag 'floating 'output (0 is the first monitor)
(rule 'app-id "Gimp" 'floating t)
; (rule 'app-id "firefox" 'tag 9)
; (rule 'title "Picture-in-Picture" 'floating t)

;; Monitors. The first whose name matches wins; without 'name it matches all.
;; Keys: 'name 'scale 'x 'y 'transform (0 90 180 270) 'flipped 'mfact 'nmaster 'layout 'mirror
;; A mirror shows the output named by 'mirror, scaled to fit, and has no windows of its own.
;; Without 'x and 'y it is placed automatically.
;;   'mode "2560x1440@144"   one the monitor offers; add 'custom-mode t to force another
;;   'modeline "148.50 1920 2008 2052 2200 1080 1084 1089 1125 +hsync +vsync"
;;   'subpixel "rgb"         "unknown" "none" "rgb" "bgr" "vrgb" "vbgr"
;;   'scale-filter "smart"   "linear" (default) "nearest" "smart": nearest at whole scales
;;   'adaptive-sync t        VRR / FreeSync
;;   'hdr t                  needs WLR_RENDERER=vulkan and an HDR monitor
;;   'icc "~/display.icc"    needs WLR_RENDERER=vulkan
; (monitor 'name "eDP-1" 'scale 1.5 'x 0 'y 0)
; (monitor 'name "HDMI-A-1" 'mirror "eDP-1")
; (monitor 'name "DP-1" 'transform 90 'x 1920 'y 0 'layout "monocle" 'mfact 0.5 'nmaster 1)

;; Split it up if you like, paths are relative to this file.
; (require "keys.jl")
