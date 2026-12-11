// All lengths in metres (see store.vert).
// The look per pixel: a warm key light against a cool sky fill and a warm
// floor bounce, lamp light (Lambert, spot cones, distance falloff) in hard
// bands over it, and a glint and edge-on sheen that depend on where you
// stand, so colours come from the light and shift as you move. No dither,
// no noise, no change to the paint.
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
  // tint, 11% in a reflection band about every 1.2 m along the pane, 4%
  // elsewhere; premultiplied.
  if (v_mode > 3.5) {
    float band = mod((v_st.x + v_st.y * 0.6) / 150.0, 8.0);
    float a = band < 0.9 ? 0.11 : 0.04;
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
  // Light that makes colours pop without touching the paint: a warm key
  // (the sun through the room's window, or the store's main lights) from
  // high at the entrance against a cool, violet-blue fill from the sky
  // above and a warm bounce off the floor below. A face turned to the key
  // goes warm and bright, the face turned away drops into a cool shadow of
  // the same paint, so the three sides of a box are three different
  // colours, the way a pixel artist's ramp runs from blue-violet shadows
  // up to yellow light. Lamps add warm pools over that, in hard bands.
  // A room keeps its daylight (ambient over 0.5): a strong key. A closed
  // store is lit by its lamps: a weaker key, the lamps do the work.
  float day = frag_info.settings.x > 0.5 ? 1.0 : 0.0;
  vec3 key_dir = normalize(vec3(0.38, 0.76, 1.0));
  vec3 key_tint = vec3(1.0, 0.86, 0.64);
  float key_power = mix(0.50, 1.0, day);
  vec3 sky = vec3(0.60, 0.68, 1.0);
  vec3 bounce = vec3(0.92, 0.72, 0.58);
  vec3 fill_tint = mix(bounce, sky, clamp(n.z * 0.5 + 0.5, 0.0, 1.0));
  float fill_level = mix(0.40, 0.50, day);
  float key = max(dot(n, key_dir), 0.0);
  float amb = fill_level * under;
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
  light += key_tint * key * key_power * under;
  // The key's own glint, on everything that has any gloss (painted wood,
  // lacquer, metal, glass): a broad soft patch on paint, a tight one on
  // metal. The eye moves, so it slides across a face as you walk or turn
  // the room, and a face never sits at one flat colour.
  if (v_shine > 0.5 && key > 0.0) {
    float nh = max(dot(n, normalize(key_dir + eye)), 0.0);
    float tight = v_shine > 20.0 ? v_shine * 2.0 : 6.0;
    float gain = v_shine > 20.0 ? 1.4 : 0.55;
    spec += pow(nh, tight) * key_power * gain * under * key_tint;
  }
  vec3 mult = amb * fill_tint;
  float lum = (light.r + light.g + light.b) / 3.0;
  if (lum > 0.0) {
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
    // keeps its hue instead of turning white.
    float peak = max(albedo.r, max(albedo.g, albedo.b));
    float most = max(light.r, max(light.g, light.b));
    if (peak > 0.0 && most > 0.0) q = min(q, max(0.0, (0.97 / peak - amb) / most));
    mult = amb * fill_tint + light * q;
  }
  vec3 c = clamp(albedo * mult, 0.0, 1.0);
  float sl = (spec.r + spec.g + spec.b) / 3.0;
  if (sl > 0.10) {
    // Two hard steps toward the light's colour, no dither: a crisp patch
    // on paint, a bright spot on metal and glass.
    float f = (sl > 0.4 ? 0.62 : 0.30) * (v_shine < 20.0 ? 0.5 : 1.0);
    c = mix(c, min(vec3(1.0), c + spec / sl * 0.6), f);
  }
  // Sheen: a face seen edge-on mirrors the bright room a little (Fresnel),
  // so a cabinet's side or the floor ahead lightens toward the sky's blue
  // as you walk past and turns back to its paint as you face it. One hard
  // step, glossier surfaces more.
  float edge_on = 1.0 - max(dot(n, eye), 0.0);
  if (edge_on > 0.70) {
    float s = v_shine > 40.0 ? 0.24 : (v_shine > 20.0 ? 0.16 : (v_shine > 0.5 ? 0.10 : 0.05));
    c = mix(c, vec3(0.80, 0.88, 1.0) * (0.55 + 0.45 * under), s);
  }
  return vec4(c, 1.0);
}

void main() {
  frag_color = shade();
}
