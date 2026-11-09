// GooseNES: mapper 0 CPU, dot-scheduled PPU sprite pipeline, APU foundation, native Goose UI.
// The application, UI state, memory and ROM header parsing are all Goose.
// platform/native.c is the thin SDL3 native-dialog, gamepad and audio-device bridge.
import std;
import os;
import gfx;
import ui;
import core.cartridge;
import core.machine;
import core.execute;
import core.timing;
import core.audio;
import input.config;
import platform.native;

fn main() {
    guard gfx::open("GooseNES", 960, 640, gfx::WINDOW_RESIZABLE) else {
        write_stderr(str("GooseNES: SDL3 graphics unavailable: ", gfx::error(), "\n"));
        return;
    }
    defer gfx::close();
    // Optional SDL3 window icon from the same goose mascot used in README.
    native::goosenes_set_window_icon();
    let video_texture = gfx::texture2d(256, 240);
    defer gfx::release(video_texture);
    var context = ui::create(18.0);
    guard context.id != 0 else {
        write_stderr(str("GooseNES: UI unavailable: ", ui::error(), "\n"));
        return;
    }
    defer ui::destroy(context);

    // The APU mixer is in Goose. SDL3 only receives its PCM samples.
    let audio_available = native::goosenes_audio_open() != 0;
    defer native::goosenes_audio_close();
    var sound = audio::Sampler {};
    var system = machine::State {};
    var rom: u8[>..] = [];
    var bindings = input::Config {};
    if !input::load(bindings) { input::defaults(bindings); }
    var draft = bindings;
    var input_open = false;
    var previously_paused = false;
    var selected = 0;
    var capturing = 0;       // 0: no capture, 1: keyboard, 2: gamepad
    var last_pad_mask: u32 = 0;
    var status: u8[>..] = [];
    var status_open = false;
    var quit = false;
    var frames: i64 = -1;
    var rom_arg: u8[>..] = [];
    var capture_arg: u8[>..] = [];
    let argv = args();
    var mmc3_revision_a = false;
    for i in argv.len {
        if i + 1 < argv.len {
            if argv[i] == "--mmc3-revision" && argv[i+1] == "a" { mmc3_revision_a = true; }
            if argv[i] == "--frames" {
                let parsed, ok = parse_int(argv[i+1]);
                if ok { frames = parsed; }
            } else if argv[i] == "--rom" { rom_arg.append(argv[i+1]); }
            else if argv[i] == "--screenshot" { capture_arg.append(argv[i+1]); }
        }
    }
    // Optional CLI ROM path makes the exact same loader testable without
    // automating a desktop file picker. Normal users can use File > Load.
    if rom_arg.len > 0 {
        var loaded: u8[>..] = [];
        if read_file(rom_arg, loaded) {
            let meta, valid = cartridge::inspect(loaded);
            if valid && machine::load_image(system, meta, loaded) {
                execute::reset(system);
                audio::reset(sound); native::goosenes_audio_clear();
                if meta.mapper == 4 && mmc3_revision_a { system.mapper_state.revision_a = true; }
                rom.append(loaded);
                gfx::set_title(str("GooseNES - ", rom_arg));
            } else { write_stderr("GooseNES: unsupported ROM (mapper 0 or MMC3 mapper 4)\n"); }
        } else { write_stderr("GooseNES: could not read --rom path\n"); }
    }
    var drawn: i64 = 0;
    var pad_connected = false;
    var screenshot_saved = false;

    while gfx::frame() {
        native::goosenes_gamepad_poll();
        let new_pad_connected = native::goosenes_gamepad_connected() != 0;
        if new_pad_connected != pad_connected {
            pad_connected = new_pad_connected;
            last_pad_mask = 0;
        }
        // Never mix keyboard and gamepad: an attached controller has priority.
        if system.loaded && !system.paused && !input_open {
            system.controller1 = input::poll_controller(bindings, pad_connected);
        } else { system.controller1 = 0; }

        let events = gfx::events();
        if input_open && capturing == 1 {
            for ev in events {
                if ev.kind == gfx::EVENT_KEY && ev.down && !ev.repeat && ev.scancode > 0 {
                    if ev.scancode == gfx::scancode("Escape") {
                        capturing = 0;
                    } else {
                        // Uniqueness: one keyboard key is never mapped to two buttons.
                        for j in 8 {
                            if j != selected && draft.binds[j].scan == ev.scancode {
                                draft.binds[j].scan = 0;
                            }
                        }
                        draft.binds[selected].scan = ev.scancode;
                        capturing = 0;
                    }
                    break;
                }
            }
        }
        var pad_mask: u32 = 0;
        if pad_connected {
            for b in 15 {
                if native::goosenes_gamepad_button(b as i32) != 0 {
                    pad_mask |= 1 << (b as u32);
                }
            }
        }
        if input_open && capturing == 2 && pad_connected {
            let pressed = pad_mask & ~last_pad_mask;
            if pressed != 0 {
                for b in 15 {
                    if (pressed & (1 << (b as u32))) != 0 {
                        for j in 8 {
                            if j != selected && draft.binds[j].pad_button == b {
                                draft.binds[j].pad_button = -1;
                            }
                        }
                        draft.binds[selected].pad_button = b as i32;
                        capturing = 0;
                        break;
                    }
                }
            }
        }
        last_pad_mask = pad_mask;

        // Dialog callback is dispatched as SDL3 pumps events in gfx::frame().
        let dialog_state = native::goosenes_dialog_status();
        if dialog_state == 2 {
            var path: u8[>..] = [];
            path.resize(4096, 0);
            let n = native::goosenes_dialog_take(path);
            path.resize(n);
            if n > 0 {
                var loaded: u8[>..] = [];
                if read_file(path, loaded) {
                    let meta, valid = cartridge::inspect(loaded);
                    if valid {
                        if machine::load_image(system, meta, loaded) {
                            rom.resize(0);
                            rom.append(loaded);
                            execute::reset(system);
                            audio::reset(sound); native::goosenes_audio_clear();
                            if meta.mapper == 4 && mmc3_revision_a { system.mapper_state.revision_a = true; }
                            gfx::set_title(str("GooseNES - ", path));
                        } else {
                            status.resize(0);
                            status.append("This cartridge mapper/size is not supported yet (NROM mapper 0 or MMC3 mapper 4).");
                            status_open = true;
                        }
                    } else {
                        status.resize(0);
                        status.append("Unsupported or invalid iNES/NES 2.0 ROM header/length.\n");
                        status.append("The ROM was not loaded.");
                        status_open = true;
                    }
                } else {
                    status.resize(0);
                    status.append("Could not read the selected ROM file.");
                    status_open = true;
                }
            }
        } else if dialog_state == 3 {
            native::goosenes_dialog_dismiss();
        }

        // Run approximately one NTSC CPU-frame's instruction cycles per GUI frame.
        // Rendering and APU state advance per CPU cycle, but CPU instructions
        // still perform memory accesses in batches (not cycle-exact).
        if system.loaded && !system.paused && !input_open && !system.cpu_state.halted {
            var executed: i32 = 0;
            while executed < 29781 && !system.cpu_state.halted {
                let first_audio_cycle = system.apu_state.frame_counter;
                let cycles = execute::step(system);
                if cycles == 0 { break; }
                timing::advance(system, cycles);
                if audio_available {
                    audio::advance(sound, system.apu_state,
                                   system.apu_state.frame_counter-first_audio_cycle);
                }
                executed += cycles;
            }
        }

        // Feed the host audio stream once per video frame. Never perform
        // emulation inside an SDL callback or touch its audio thread.
        if audio_available {
            if system.loaded && !system.paused && !input_open && !system.cpu_state.halted {
                if sound.count > 0 {
                    if native::goosenes_audio_push(sound.samples[..sound.count]) == 0 {
                        write_stderr("GooseNES: SDL audio submission failed\n");
                    }
                    audio::flush(sound);
                }
            } else {
                audio::reset(sound);
                native::goosenes_audio_clear();
            }
        }

        if system.loaded && system.ppu_state.frame_ready {
            if !gfx::update_texture(video_texture, system.framebuffer) {
                write_stderr(str("GooseNES: video texture upload failed: ", gfx::error(), "\n"));
            }
            system.ppu_state.frame_ready = false;
        }
        ui::input_from_gfx(context);
        let size = gfx::screen_size();
        if system.loaded && video_texture.id != 0 {
            // Integer-friendly letterboxing; preserve 256x240 (8:7 pixel)
            // geometry rather than stretching to fill the window.
            let available_h = max(1.0, (size.y as f32) - 40.0);
            let scale = min((size.x as f32)/256.0, available_h/240.0);
            let screen_w = 256.0*scale;
            let screen_h = 240.0*scale;
            let display_x = ((size.x as f32) - screen_w)/2.0;
            let display_y = 40.0 + (available_h - screen_h)/2.0;
            if ui::begin(context, "Video", ui::rect(display_x, display_y, screen_w, screen_h),
                         ui::WINDOW_NO_INPUT | ui::WINDOW_NO_SCROLLBAR | ui::WINDOW_BACKGROUND) {
                ui::draw_image(context, ui::rect(display_x, display_y, screen_w, screen_h),
                               ui::texture_image(video_texture), ui::rgba(255,255,255,255));
            }
            ui::end(context);
        }
        // A borderless toolbar strip at the top; the rest of the screen is black.
        if ui::begin(context, "MainMenu", ui::rect(0, 0, size.x, 40.0),
                     ui::WINDOW_NO_SCROLLBAR) {
            ui::menubar_begin(context);
            ui::layout_row_static(context, 27.0, 90, 2);
            if ui::menu_begin_label(context, "File", ui::TEXT_LEFT,
                                    float2 { 205.0, 120.0 }) {
                ui::layout_row_dynamic(context, 26.0, 1);
                if ui::menu_item_label(context, "Load NES Rom", ui::TEXT_LEFT) {
                    if !input_open { native::goosenes_dialog_open(); }
                }
                if ui::menu_item_label(context, "Reset", ui::TEXT_LEFT) {
                    if system.loaded && !input_open { machine::soft_reset(system); execute::reset(system); audio::reset(sound); native::goosenes_audio_clear(); }
                }
                if ui::menu_item_label(context, "Quit", ui::TEXT_LEFT) { quit = true; }
                ui::menu_end(context);
            }
            if ui::menu_begin_label(context, "Config", ui::TEXT_LEFT,
                                    float2 { 170.0, 54.0 }) {
                ui::layout_row_dynamic(context, 26.0, 1);
                if ui::menu_item_label(context, "Input", ui::TEXT_LEFT) {
                    if !input_open {
                        previously_paused = system.paused;
                        system.paused = true;
                        draft = bindings;
                        selected = 0;
                        capturing = 0;
                        input_open = true;
                    }
                }
                ui::menu_end(context);
            }
            ui::menubar_end(context);
        }
        ui::end(context);

        if input_open {
            let w: f32 = min(size.x as f32 - 24.0, 660.0);
            let h: f32 = min(size.y as f32 - 54.0, 480.0);
            if ui::begin(context, "Input Configuration",
                         ui::rect(max(12.0, (size.x - w) / 2.0),
                                  max(45.0, (size.y - h) / 2.0), w, h),
                         ui::WINDOW_BORDER | ui::WINDOW_TITLE | ui::WINDOW_NO_SCROLLBAR) {
                ui::layout_row_dynamic(context, 24.0, 1);
                ui::label(context, "Player 1 - select a button to remap", ui::TEXT_LEFT);
                ui::layout_row_dynamic(context, 24.0, 1);
                let source = if pad_connected { "Active device: Gamepad" } else {
                    "Active device: Keyboard"
                };
                ui::label(context, source, ui::TEXT_LEFT);
                for i in 8 {
                    ui::layout_row_dynamic(context, 29.0, 1);
                    let code = draft.binds[i].scan;
                    let key = if code == 0 { str("Unassigned") } else { gfx::key_name(code) };
                    let pad_text = input::pad_label(draft.binds[i].pad_button);
                    let mark = if i == selected { "> " } else { "  " };
                    if ui::button_label(context,
                        str(mark, input::BUTTON_NAMES[i], "  |  Key: ", key,
                            "  |  Pad: ", pad_text)) {
                        selected = i;
                        capturing = 0;
                    }
                }
                ui::layout_row_dynamic(context, 32.0, 3);
                if ui::button_label(context, "Bind Key") { capturing = 1; }
                if ui::button_label(context, "Bind Gamepad") { capturing = 2; }
                if ui::button_label(context, "Unassign") {
                    // Explicitly unassign both input sources for selected NES button.
                    draft.binds[selected].scan = 0;
                    draft.binds[selected].pad_button = -1;
                    capturing = 0;
                }
                ui::layout_row_dynamic(context, 24.0, 1);
                let prompt = if capturing == 1 { "Press a keyboard key (Esc cancels)..." }
                             else if capturing == 2 { "Press a gamepad button..." }
                             else { "Select a button above, then Bind Key / Bind Gamepad." };
                ui::label(context, prompt, ui::TEXT_LEFT);
                ui::layout_row_dynamic(context, 34.0, 3);
                if ui::button_label(context, "Save") {
                    if input::save(draft) {
                        bindings = draft;
                        capturing = 0;
                    } else {
                        status.resize(0);
                        status.append("Unable to save input bindings to the configuration folder.");
                        status_open = true;
                    }
                }
                if ui::button_label(context, "Reset to Default") {
                    input::defaults(draft);
                    capturing = 0;
                }
                if ui::button_label(context, "Return") {
                    input_open = false;
                    system.paused = previously_paused;
                    capturing = 0;
                }
            }
            ui::end(context);
        }
        if status_open {
            if ui::begin(context, "GooseNES Message", ui::rect(190, 90, 550, 154),
                         ui::WINDOW_BORDER | ui::WINDOW_TITLE) {
                ui::layout_row_dynamic(context, 50.0, 1);
                ui::label_wrap(context, status);
                ui::layout_row_dynamic(context, 32.0, 1);
                if ui::button_label(context, "OK") { status_open = false; }
            }
            ui::end(context);
        }
        gfx::begin_screen(float4 { 0.0, 0.0, 0.0, 1.0 });
        gfx::end_pass();
        ui::render(context);
        if capture_arg.len != 0 && !screenshot_saved &&
           ((frames > 0 && drawn+1 >= frames) || (frames < 0 && drawn >= 3)) {
            if gfx::screenshot(capture_arg) { screenshot_saved = true; }
        }
        drawn++;
        if quit || drawn == frames { break; }
    }
    native::goosenes_gamepad_close();
}
