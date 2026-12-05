// All lengths in metres (see store.vert).
// The store's look per pixel, as the CPU renderer does it: a flat ambient
// level, lamp light (Lambert, spot cones, distance falloff) in bands over
// it, dithered with a 4x4 pattern locked to the surface in cells of a
// power of two millimetres (one to two art pixels), so it never shimmers.
uniform FragInfo {
  vec4 eye;       // xyz eye, w = focal length in art pixels
  vec4 settings;  // x ambient, y steps, z light count, w max multiplier
  vec4 light_pos[48];   // xyz position, w power
  vec4 light_dir[48];   // xyz direction (0 = omni), w cos(cone half angle)
  vec4 light_tint[48];  // rgb tint, w range
}
frag_info;

in vec3 v_world;
in vec3 v_normal;
in vec3 v_color;
in float v_owner;
in float v_depth;

out vec4 frag_color;

// GLSL ES 1.0 (older GPUs, the emulator) has no bitwise operators, so
// the cell position wraps with mod().
float bayer(vec2 cell) {
  vec2 m = mod(cell, 4.0);
  int i = int(m.y) * 4 + int(m.x);
  // 0 8 2 10 / 12 4 14 6 / 3 11 1 9 / 15 7 13 5
  float v = 0.0;
  if (i == 0) v = 0.0; else if (i == 1) v = 8.0; else if (i == 2) v = 2.0; else if (i == 3) v = 10.0;
  else if (i == 4) v = 12.0; else if (i == 5) v = 4.0; else if (i == 6) v = 14.0; else if (i == 7) v = 6.0;
  else if (i == 8) v = 3.0; else if (i == 9) v = 11.0; else if (i == 10) v = 1.0; else if (i == 11) v = 9.0;
  else if (i == 12) v = 15.0; else if (i == 13) v = 7.0; else if (i == 14) v = 13.0; else v = 5.0;
  return (v + 0.5) / 16.0;
}

void main() {
  // Lamp faces (no normal) glow at their own colour.
  if (dot(v_normal, v_normal) < 0.01) {
    frag_color = vec4(v_color, 1.0);
    return;
  }
  vec3 n = normalize(v_normal);
  float amb = frag_info.settings.x;
  vec3 light = vec3(0.0);
  int count = int(frag_info.settings.z);
  for (int i = 0; i < 48; i++) {
    if (i >= count) break;
    vec3 to = frag_info.light_pos[i].xyz - v_world;
    float d2 = dot(to, to);
    float range = frag_info.light_tint[i].w;
    if (d2 > range * range) continue;
    float d = sqrt(d2) + 1e-6;
    vec3 l = to / d;
    float lam = dot(n, l);
    if (lam <= 0.0) continue;
    vec3 dir = frag_info.light_dir[i].xyz;
    if (dot(dir, dir) > 0.0) {
      float c = -dot(l, dir);
      float cone = frag_info.light_dir[i].w;
      if (c < cone) continue;
      lam *= clamp((c - cone) / 0.08, 0.0, 1.0);
    }
    float e = frag_info.light_pos[i].w * lam / (1.0 + d2);
    light += e * frag_info.light_tint[i].rgb;
  }
  vec3 mult = vec3(amb);
  float lum = (light.r + light.g + light.b) / 3.0;
  if (lum > 0.0) {
    // Dither cell: a power of two in mm, one to two art pixels here.
    float foot = distance(frag_info.eye.xyz, v_world) / frag_info.eye.w * 1000.0;
    float cell = exp2(ceil(log2(max(foot, 1.0)))) * 0.001;
    vec3 a = abs(n);
    vec2 uv = a.z > max(a.x, a.y) ? v_world.xy : (a.x > a.y ? v_world.yz : v_world.xz);
    float th = bayer(floor(uv / cell));
    float steps = frag_info.settings.y;
    float f = lum * steps;
    float lo = floor(f);
    float t = clamp((f - lo - 0.3) / 0.4, 0.0, 1.0);
    float banded = (t > th ? lo + 1.0 : lo) / steps;
    float q = min(banded, frag_info.settings.w - amb) / lum;
    mult = amb + light * q;
  }
  frag_color = vec4(clamp(v_color * mult, 0.0, 1.0), 1.0);
}
