// The fallback look when this GPU fails the full store shader: each face
// its artwork, finish or wood grain from the atlas (nearest texel, finest
// level), lit from above. No lamps, bands, glints or shade under shelves,
// but never flat colours where the room has textures.
in vec3 v_world;
in vec3 v_normal;
in vec3 v_color;
in float v_owner;
in float v_depth;
in vec2 v_st;
in vec2 v_scale;
in vec4 v_rect;
in float v_shine;
in float v_mode;

uniform sampler2D atlas_tex;

// The atlas is always 2048 x 2048 (store.frag).
const vec2 kAtlas = vec2(2048.0, 2048.0);

out vec4 frag_color;

vec3 paint() {
  vec3 base = v_color;
  if (v_mode > 2.5) {
    float lane = floor((v_st.x + sin(v_st.y / 24.0) * 1.6) / 3.0);
    float tone = mod(lane * 19.0 + floor(v_st.y / 31.0) * 7.0, 13.0);
    float n = tone < 3.0 ? -13.0 : (tone > 10.0 ? 10.0 : 0.0);
    return clamp(base + n / 255.0, 0.0, 1.0);
  }
  if (v_mode < 0.5) return base;
  vec2 f = v_st / v_scale;
  f = v_mode > 1.5 ? fract(f) : clamp(f, 0.0, 0.9999);
  vec2 size = v_rect.zw;
  vec2 texel = min(floor(f * size), size - 1.0);
  vec4 t = texture(atlas_tex, (v_rect.xy + texel + 0.5) / kAtlas);
  return mix(base, t.rgb, t.a);
}

// One exit (GLSL ES 1.0 on some phones mis-ran early returns).
void main() {
  vec3 c = v_color;
  if (dot(v_normal, v_normal) >= 0.01) {
    float up = 0.78 + 0.22 * max(normalize(v_normal).z, 0.0);
    c = paint() * up;
  }
  frag_color = vec4(c, 1.0);
}
