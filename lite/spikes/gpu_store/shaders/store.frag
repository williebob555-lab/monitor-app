// All lengths in metres (see store.vert).
// The store's look per pixel, as the CPU renderer does it: a flat ambient
// level, lamp light (Lambert, spot cones, distance falloff) in bands over
// it, dithered with a 4x4 pattern locked to the surface in cells of a
// power of two millimetres (one to two art pixels), so it never shimmers.
uniform FragInfo {
  vec4 eye;       // xyz eye, w = focal length in art pixels
  vec4 settings;  // x ambient, y steps, z light count, w max multiplier
  vec4 room;      // x, y the room's floor in metres (the overhead map)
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
in vec2 v_st;
in vec2 v_scale;
in vec4 v_rect;
in float v_shine;
in float v_mode;

uniform sampler2D atlas_tex;
uniform sampler2D height_tex;

// The atlas is always 2048 x 2048 (gpu_export_test.dart). A constant, not
// a uniform: the GLES backend dropped a struct member after the light
// arrays, which sent every lookup to the atlas's first texel.
const vec2 kAtlas = vec2(2048.0, 2048.0);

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

// One level of an image in the atlas, nearest texel. Level k sits right of
// level k - 1, at half its size (see gpu_export_test.dart).
vec4 level(vec2 f, float k) {
  // Straight-line arithmetic, no loop: GLSL ES 1.0 only allows loops of
  // a fixed form, and the emulator's GLES got this one wrong (every
  // lookup landed on the atlas's first texel).
  vec2 s0 = v_rect.zw;
  vec2 s1 = max(vec2(1.0), floor(s0 / 2.0));
  vec2 s2 = max(vec2(1.0), floor(s1 / 2.0));
  vec2 s3 = max(vec2(1.0), floor(s2 / 2.0));
  float x = v_rect.x + (k > 0.5 ? s0.x : 0.0) + (k > 1.5 ? s1.x : 0.0) + (k > 2.5 ? s2.x : 0.0);
  vec2 size = k > 2.5 ? s3 : (k > 1.5 ? s2 : (k > 0.5 ? s1 : s0));
  vec2 texel = min(floor(f * size), size - 1.0);
  return texture(atlas_tex, (vec2(x, v_rect.y) + texel + 0.5) / kAtlas);
}

// How the face is painted: its artwork or finish from the atlas, the
// coarser level the farther away (blended between two, so nothing crawls
// or pops), or wood grain; the vertex colour shows where the art is clear.
vec3 paint(float foot_mm) {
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
  float texel_mm = v_scale.x / v_rect.z;
  float lod = clamp(log2(max(foot_mm / texel_mm, 1.0)), 0.0, 3.0);
  float k = floor(lod);
  vec4 a = level(f, k);
  vec4 b = level(f, min(k + 1.0, 3.0));
  vec4 t = mix(a, b, lod - k);
  return mix(base, t.rgb, t.a);
}

// Under something: an upward face with a surface above it (a shelf, the
// case's top, a desk) gets less light, in two hard steps by how close the
// cover is, as the CPU store's occlusion bands. Only upward faces: walls
// and fronts would pick up the shadow of whatever hangs in front of them.
float cover(vec3 n) {
  if (n.z < 0.5) return 1.0;
  vec2 uv = vec2(v_world.x / frag_info.room.x, 1.0 - v_world.y / frag_info.room.y);
  if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) return 1.0;
  vec4 p = texture(height_tex, uv);
  if (p.b > 0.5) return 1.0; // nothing above (cleared to blue)
  float top = (floor(p.r * 255.0 + 0.5) * 256.0 + floor(p.g * 255.0 + 0.5)) / 65535.0 * 4.0;
  float gap = top - v_world.z;
  if (gap < 0.03) return 1.0;
  return gap < 0.6 ? 0.62 : (gap < 1.5 ? 0.78 : 0.9);
}

vec4 shade() {
  // Glass (drawn last, blended, no depth written): the CPU renderer's
  // tint, 17% in a reflection band about every 1.2 m along the pane, 7%
  // elsewhere; premultiplied.
  if (v_mode > 3.5) {
    float band = mod((v_st.x + v_st.y * 0.6) / 150.0, 8.0);
    float a = band < 0.9 ? 0.17 : 0.07;
    return vec4(v_color * a, a);
  }
  // Lamp faces (no normal) glow at their own colour.
  if (dot(v_normal, v_normal) < 0.01) {
    return vec4(v_color, 1.0);
  }
  vec3 n = normalize(v_normal);
  float foot_mm = distance(frag_info.eye.xyz, v_world) / frag_info.eye.w * 1000.0;
  vec3 albedo = paint(foot_mm);
  float under = cover(n);
  // Review aids (AUTO builds), by settings.y: -1 the painted colour
  // unlit; -2 the paint mode (red), atlas rect x (green, /1024) and width
  // (blue, /128); -3 the atlas itself across the screen (its top-left 512
  // x 1024); -4 the cover term (red), the overhead map's height here
  // (green, over 2.6 m) and nothing-above (blue).
  float dbg = frag_info.settings.y;
  if (dbg < -3.5) {
    vec4 p = texture(height_tex, vec2(v_world.x / frag_info.room.x, 1.0 - v_world.y / frag_info.room.y));
    float top = (floor(p.r * 255.0 + 0.5) * 256.0 + floor(p.g * 255.0 + 0.5)) / 65535.0 * 4.0;
    return vec4(under, top / 2.6, p.b, 1.0);
  }
  if (dbg < -2.5) {
    return vec4(texture(atlas_tex, gl_FragCoord.xy / 1280.0).rgb, 1.0);
  }
  if (dbg < -1.5) {
    return vec4(v_mode / 3.0, v_rect.x / 1024.0, v_rect.z / 128.0, 1.0);
  }
  if (dbg < -0.5) {
    return vec4(albedo, 1.0);
  }
  // Sky and bounce: faces looking up get a cool cast, faces looking down
  // a warm one from the floor, side faces in between. Plus a fixed key
  // light from high at the entrance, so each side of a box has its own
  // shade.
  // The fill is cool skylight and the lamps are warm, so a lit face and
  // its shaded side differ in hue as well as brightness, the way a pixel
  // artist's ramp runs from blue-violet shadows up to yellow light.
  vec3 sky = mix(vec3(0.98, 0.88, 0.86), vec3(0.80, 0.90, 1.16), n.z * 0.35 + 0.65);
  float key = max(dot(n, normalize(vec3(0.45, 0.89, 1.1))), 0.0);
  float amb = frag_info.settings.x * under;
  vec3 light = vec3(0.0);
  // The glint: a lamp's mirror image on metal or glass, where the half-way
  // vector between the light and the eye meets the normal.
  vec3 spec = vec3(0.0);
  vec3 eye = normalize(frag_info.eye.xyz - v_world);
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
    float e = frag_info.light_pos[i].w * lam / (1.0 + d2) * under;
    light += e * frag_info.light_tint[i].rgb;
    if (v_shine > 0.5) {
      float nh = dot(n, normalize(l + eye));
      if (nh > 0.0) spec += pow(nh, v_shine) * e / max(lam, 0.05) * frag_info.light_tint[i].rgb;
    }
  }
  light += vec3(1.0, 0.93, 0.80) * key * 0.30 * under;
  vec3 mult = amb * sky;
  float lum = (light.r + light.g + light.b) / 3.0;
  if (lum > 0.0) {
    // Dither cell: a power of two in mm, one to two art pixels here.
    float foot = distance(frag_info.eye.xyz, v_world) / frag_info.eye.w * 1000.0;
    float cell = exp2(ceil(log2(max(foot, 1.0)))) * 0.001;
    vec3 a = abs(n);
    vec2 uv = a.z > max(a.x, a.y) ? v_world.xy : (a.x > a.y ? v_world.yz : v_world.xz);
    // Hard bands, no dither: a speckled transition reads as noise on
    // dark paint (Wilson 2026-12-06).
    float th = 0.5;
    float steps = frag_info.settings.y;
    float f = lum * steps;
    float lo = floor(f);
    float t = clamp((f - lo - 0.3) / 0.4, 0.0, 1.0);
    float banded = (t > th ? lo + 1.0 : lo) / steps;
    float q = min(banded, frag_info.settings.w - amb) / lum;
    // A pale paint has little headroom: stop just short of white so it
    // keeps its hue instead of spraying white specks.
    float peak = max(albedo.r, max(albedo.g, albedo.b));
    float most = max(light.r, max(light.g, light.b));
    if (peak > 0.0 && most > 0.0) q = min(q, max(0.0, (0.96 / peak - amb) / most));
    mult = amb * sky + light * q;
  }
  vec3 c = clamp(albedo * mult, 0.0, 1.0);
  float sl = (spec.r + spec.g + spec.b) / 3.0;
  if (sl > 0.12) {
    // Two hard steps toward the light's colour, no dither: a crisp spot.
    float f = (sl > 0.4 ? 0.7 : 0.38) * (v_shine < 20.0 ? 0.45 : 1.0);
    c = mix(c, min(vec3(1.0), spec / sl), f);
  }
  // Sheen: a face seen edge-on mirrors the bright room a little (Fresnel),
  // so a cabinet's side or the floor ahead lightens as you walk past and
  // turns back to its paint as you face it. One hard step, glossier
  // surfaces more.
  float edge_on = 1.0 - max(dot(n, eye), 0.0);
  if (edge_on > 0.72 && v_shine > 0.5) {
    float s = v_shine > 40.0 ? 0.22 : (v_shine > 20.0 ? 0.14 : 0.08);
    c = mix(c, vec3(0.86, 0.93, 1.0) * (0.55 + 0.45 * under), s);
  }
  return vec4(c, 1.0);
}

void main() {
  frag_color = shade();
}
