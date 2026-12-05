// Which object each pixel belongs to and how far away it is, packed in
// RGBA8 for the outline pass: owner in r,g (16 bits), distance in b,a
// (16 bits over 0 to 32 m). Plain arithmetic, no bit operators (GLSL ES 1).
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

out vec4 frag_color;

void main() {
  float id = floor(v_owner + 0.5);
  float hi = floor(id / 256.0);
  float lo = id - hi * 256.0;
  float d = clamp(v_depth / 32.0, 0.0, 1.0) * 65535.0;
  float dh = floor(d / 256.0);
  float dl = floor(d - dh * 256.0);
  frag_color = vec4(hi / 255.0, lo / 255.0, dh / 255.0, dl / 255.0);
}
