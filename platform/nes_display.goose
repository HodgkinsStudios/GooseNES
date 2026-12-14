// Nearest-neighbor NES framebuffer presentation on SDL_GPU (via Goose gfx).
// The general UI renderer uses a LINEAR sampler, which made scaled NES
// pixels bleed into each other. This GPU path draws only the game image;
// the original Goose UI draws normally on top of it.
import gfx;
namespace nes_display;

struct Renderer {
    pipeline: gfx::Pipeline,
    sampler: gfx::Sampler,
}

struct Quad {
    rect: float4,
    canvas: float4,
}

fn create() -> Renderer {
    let vert = embed_shader("vert", """
        layout(set = 1, binding = 0) uniform Position {
            vec4 rect;
            vec4 canvas;
        };
        layout(location = 0) out vec2 v_uv;
        void main() {
            int i = gl_VertexIndex;
            vec2 uv;
            if (i == 0 || i == 3) uv = vec2(0.0, 0.0);
            else if (i == 1) uv = vec2(1.0, 0.0);
            else if (i == 2 || i == 4) uv = vec2(1.0, 1.0);
            else uv = vec2(0.0, 1.0);
            v_uv = uv;
            vec2 pos = rect.xy + rect.zw * uv;
            gl_Position = vec4((pos.x / canvas.x) * 2.0 - 1.0,
                               1.0 - (pos.y / canvas.y) * 2.0, 0.0, 1.0);
        }
        """);
    let frag = embed_shader("frag", """
        layout(set = 2, binding = 0) uniform sampler2D frame;
        layout(location = 0) in vec2 v_uv;
        layout(location = 0) out vec4 out_color;
        void main() { out_color = texture(frame, v_uv); }
        """);
    Renderer { pipeline: gfx::pipeline(vert, frag),
               sampler: gfx::sampler(gfx::NEAREST, gfx::CLAMP) }
}
fn destroy(r: Renderer) {
    if r.pipeline.id != 0 { gfx::release(r.pipeline); }
    if r.sampler.id != 0 { gfx::release(r.sampler); }
}

fn draw(r: Renderer, texture: gfx::Texture, rect: float4, canvas: float4) {
    if r.pipeline.id == 0 || r.sampler.id == 0 || texture.id == 0 { return; }
    var pass = gfx::PassDesc { clear_color: false, clear_depth: false };
    pass.color[0] = gfx::screen();
    if gfx::begin_pass(pass) {
        gfx::bind(r.pipeline);
        gfx::uniforms(gfx::VERTEX, 0, Quad { rect: rect, canvas: canvas });
        gfx::bind_texture(gfx::FRAGMENT, 0, texture, r.sampler);
        gfx::draw(6);
        gfx::end_pass();
    }
}
