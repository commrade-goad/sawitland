// Real keyboards and pointers, so a reload can set them up again.
Input_Device :: struct {
    device:   *wlr_input_device;
    settings: Input_Settings;  // Strings in here belong to the config.
    rejoin:   bool;            // A keyboard taken out to be set up again.
    destroy:  Listener;
    switch_toggle: Listener;  // Switches only.
}

input_devices: [..] *Input_Device;

input_for :: (device: *wlr_input_device) -> *Input_Device {
    for input_devices  if it.device == device  return it;
    return null;
}

// Only touchpads can tap, which is how they are told from mice.
input_type :: (device: *wlr_input_device) -> string {
    if device.type == {
        case .KEYBOARD;    return "keyboard";
        case .TOUCH;       return "touch";
        case .TABLET;      return "tablet";
        case .TABLET_PAD;  return "tablet-pad";
        case .SWITCH;      return "switch";
        case .POINTER;
            if wlr_input_device_is_libinput(device) &&
               libinput_device_config_tap_get_finger_count(wlr_libinput_get_device_handle(device)) > 0  return "touchpad";
            return "mouse";
    }
    return "other";
}

// As sway writes it: vendor:product:name, without spaces.
input_identifier :: (device: *wlr_input_device) -> string {
    vendor, product: u32;
    if wlr_input_device_is_libinput(device) {
        handle := wlr_libinput_get_device_handle(device);
        vendor  = libinput_device_get_id_vendor(handle);
        product = libinput_device_get_id_product(handle);
    }
    name := copy_string(to_string(device.name),, temp);
    for 0..name.count - 1  if name[it] == #char " "  name[it] = #char "_";
    return tprint("%:%:%", vendor, product, name);
}

// The defaults, then what was set for every input, then for its type, then for itself.
// Leave `name` and `identifier` empty to ask about a type.
input_settings :: (type: string, name := "", identifier := "") -> Input_Settings {
    s: Input_Settings;
    s.natural_scroll = type == "touchpad";
    apply_input_rules(*s, "", "");
    if type        apply_input_rules(*s, type, "");
    if name        apply_input_rules(*s, "", name);
    if identifier  apply_input_rules(*s, "", identifier);
    return s;
}

device_settings :: (device: *wlr_input_device) -> Input_Settings {
    return input_settings(input_type(device), to_string(device.name), input_identifier(device));
}

// Monitors come and go after the devices do (at startup too), so map again each time.
map_input_to_outputs :: () {
    if !server.cursor  return;  // Shutting down.
    for input_devices  map_input_device(it);
}

map_input_device :: (input: *Input_Device) {
    device := input.device;
    if device.type != .POINTER && device.type != .TOUCH && device.type != .TABLET  return;

    name := input.settings.map_to_output;
    if !name && device.type == .TOUCH {
        touch := wlr_touch_from_input_device(device);
        if touch.output_name  name = to_string(touch.output_name);
    }
    box := input.settings.map_to_region;
    found: *wlr_output;
    if !box.width && name  for server.outputs  if to_string(it.wlr.name) == name  found = it.wlr;
    wlr_cursor_map_input_to_output(server.cursor, device, found);
    wlr_cursor_map_input_to_region(server.cursor, device, ifx box.width then *box else null);
    calibrate(device, input.settings.calibration_matrix);
}

// Copies the member called `name`, if there is one.
copy_field :: (to: *$T, from: *T, name: string) -> bool {
    info := type_info(T);
    for info.members {
        if it.name != name  continue;
        memcpy(cast(*u8) to + it.offset_in_bytes, cast(*u8) from + it.offset_in_bytes, it.type.runtime_size);
        return true;
    }
    return false;
}

#scope_file

apply_input_rules :: (s: *Input_Settings, type: string, name: string) {
    for config.inputs {
        if it.type != type || it.name != name  continue;
        field := replace(it.key, "-", "_",, temp);
        if copy_field(*s.pointer, *it.value.pointer, field)  continue;
        if copy_field(*s.keyboard, *it.value.keyboard, field)  continue;
        copy_field(*s.surface, *it.value.surface, field);
    }
}

// Unset goes back to the device's own, which udev rules may have given.
calibrate :: (device: *wlr_input_device, wanted: Calibration) {
    if !wlr_input_device_is_libinput(device)  return;
    handle := wlr_libinput_get_device_handle(device);
    if !libinput_device_config_calibration_has_matrix(handle)  return;
    matrix := wanted.values;
    if !wanted.set  libinput_device_config_calibration_get_default_matrix(handle, *matrix);
    libinput_device_config_calibration_set_matrix(handle, *matrix);
}
