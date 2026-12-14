namespace native;

// SDL3 native file dialog and gamepad access, in platform/native.c.
// These are a small C bridge, not an alternate emulator implementation.
extern fn goosenes_set_window_icon();
extern fn goosenes_set_fullscreen(enable: i32) -> i32;
extern fn goosenes_fullscreen_state() -> i32;
extern fn goosenes_fullscreen_transitioning() -> i32;
extern fn goosenes_dialog_open();
extern fn goosenes_dialog_open_bios();
extern fn goosenes_dialog_kind() -> i32;
extern fn goosenes_dialog_status() -> i32;
extern fn goosenes_dialog_take(out: u8[:]) -> i64;
extern fn goosenes_dialog_dismiss();
extern fn goosenes_gamepad_poll();
extern fn goosenes_gamepad_connected() -> i32;
extern fn goosenes_gamepad_button(button: i32) -> i32;
extern fn goosenes_gamepad_axis(axis: i32) -> i32;
extern fn goosenes_gamepad_close();

// SDL3 audio output. APU sound generation, sample-rate conversion and
// DC filtering remain in Goose; this native adapter only queues PCM.
extern fn goosenes_audio_open() -> i32;
extern fn goosenes_audio_push(samples: const f32[:]) -> i32;
extern fn goosenes_audio_clear();
extern fn goosenes_audio_close();
extern fn goosenes_audio_queued() -> i32;
