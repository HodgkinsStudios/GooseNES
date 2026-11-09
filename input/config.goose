import std;
import os;
import gfx;
import platform.native;
namespace input;

// NES buttons in canonical controller serial order.
let BUTTON_NAMES = ["A", "B", "Select", "Start", "Up", "Down", "Left", "Right"];
let DEFAULT_KEYS = ["X", "Z", "Right Shift", "Return", "Up", "Down", "Left", "Right"];
// SDL3 gamepad enum: SOUTH=0, EAST=1, BACK=4, START=6, DPAD_UP=11 ...
let DEFAULT_PAD_BUTTONS: i32[8] = [0, 1, 4, 6, 11, 12, 13, 14];

struct Binding {
    scan: i32 = 0,
    pad_button: i32 = -1,
}
struct Config { binds: Binding[8] = [Binding {}; 8] }

fn defaults(config: Config&) {
    for i in 8 {
        config.binds[i].scan = gfx::scancode(DEFAULT_KEYS[i]) as i32;
        config.binds[i].pad_button = DEFAULT_PAD_BUTTONS[i];
    }
}

// Persistent data is intentionally stored in ~/.local/share, not beside ROMs.
fn config_dir() -> u8[>..] {
    var home: u8[>..] = [];
    if env("HOME", home) && home.len > 0 {
        return str(home, "/.local/share/HodgkinsStudios/GooseNES");
    }
    return str("./.local/share/HodgkinsStudios/GooseNES");
}
fn config_path() -> u8[>..] { str(config_dir(), "/input.cfg") }
fn ensure_dir() -> bool {
    var home: u8[>..] = [];
    if env("HOME", home) && home.len > 0 {
        return make_dir(str(home, "/.local")) &&
            make_dir(str(home, "/.local/share")) &&
            make_dir(str(home, "/.local/share/HodgkinsStudios")) &&
            make_dir(str(home, "/.local/share/HodgkinsStudios/GooseNES"));
    }
    return make_dir("./.local") && make_dir("./.local/share") &&
        make_dir("./.local/share/HodgkinsStudios") &&
        make_dir("./.local/share/HodgkinsStudios/GooseNES");
}
fn save(config: Config) -> bool {
    if !ensure_dir() { return false; }
    var data: u8[>..] = [];
    data.append("# GooseNES input bindings v1\n");
    for i in 8 {
        format(data, config.binds[i].scan, " ", config.binds[i].pad_button, "\n");
    }
    return write_file_atomic(config_path(), data);
}
fn load(config: Config&) -> bool {
    defaults(config);
    var raw: u8[>..] = [];
    if !read_file(config_path(), raw) { return false; }
    let lines = split(raw, '\n');
    if (lines.len != 9 && lines.len != 10) ||
       lines[0] != "# GooseNES input bindings v1" { return false; }
    if lines.len == 10 && lines[9] != "" { return false; }
    var next = Config {};
    defaults(next);
    for i in 8 {
        let fields = split(trim(lines[i + 1]), ' ');
        if fields.len != 2 { return false; }
        let key, k_ok = parse_int(fields[0]);
        let pad_id, p_ok = parse_int(fields[1]);
        if !k_ok || !p_ok || key < 0 || key > 512 || pad_id < -1 || pad_id > 26 {
            return false;
        }
        next.binds[i].scan = key as i32;
        next.binds[i].pad_button = pad_id as i32;
    }
    config = next;
    return true;
}
fn pad_label(button: i32) -> u8[>..] {
    if button < 0 { return str("Unassigned"); }
    let names = ["South (A/Cross)", "East (B/Circle)", "West (X/Square)",
                 "North (Y/Triangle)", "Back", "Guide", "Start", "L Stick",
                 "R Stick", "L Shoulder", "R Shoulder", "D-pad Up", "D-pad Down",
                 "D-pad Left", "D-pad Right"];
    if button < names.len { return str(names[button]); }
    return str("Button ", button);
}
fn keyboard_pressed(config: Config, index: i64) -> bool {
    let s = config.binds[index].scan;
    if s == 0 { return false; }
    let name = gfx::key_name(s);
    return name.len > 0 && gfx::key_down(name);
}
fn poll_controller(config: Config, use_pad: bool) -> u8 {
    var bits: u8 = 0;
    for i in 8 {
        var held = false;
        if use_pad {
            let b = config.binds[i].pad_button;
            if b >= 0 { held = native::goosenes_gamepad_button(b) != 0; }
            // Left stick is treated as a D-pad with a safe fixed dead zone.
            if i == 4 && native::goosenes_gamepad_axis(1) < -16000 { held = true; }
            if i == 5 && native::goosenes_gamepad_axis(1) > 16000 { held = true; }
            if i == 6 && native::goosenes_gamepad_axis(0) < -16000 { held = true; }
            if i == 7 && native::goosenes_gamepad_axis(0) > 16000 { held = true; }
        } else { held = keyboard_pressed(config, i); }
        if held { bits |= 1 << (i as u8); }
    }
    return bits;
}
