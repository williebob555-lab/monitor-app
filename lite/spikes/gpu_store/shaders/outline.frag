// The ink outline, as the CPU renderer draws it: a pixel of an object
// turns ink where a neighbour (left, right, up, down) belongs to something
// else that is farther away, or to nothing. One art pixel wide, so it
// sits on the grid and never shimmers.
uniform OutlineInfo {
  vec4 texel; // xy = 1 / size, z = flip v (1 or 0), w = 1 shows owners
  vec4 ink;
}
outline_info;

uniform sampler2D colour_tex;
uniform sampler2D id_tex;

in vec2 v_uv;
out vec4 frag_color;

// Some backends store render targets upside down: z = 1 flips v.
vec2 at(vec2 uv) {
  return vec2(uv.x, mix(uv.y, 1.0 - uv.y, outline_info.texel.z));
}

// Owner (0 to 65535, 65535 = nothing) and distance in metres.
vec2 probe(vec2 uv) {
  vec4 p = texture(id_tex, at(uv));
  float id = floor(p.r * 255.0 + 0.5) * 256.0 + floor(p.g * 255.0 + 0.5);
  float d = (floor(p.b * 255.0 + 0.5) * 256.0 + floor(p.a * 255.0 + 0.5)) / 65535.0 * 32.0;
  return vec2(id, d);
}

void main() {
  vec4 c = texture(colour_tex, at(v_uv));
  vec2 me = probe(v_uv);
  vec2 t = outline_info.texel.xy;
  float edge = 0.0;
  vec2 n;
  n = probe(v_uv + vec2(t.x, 0.0));
  if (abs(n.x - me.x) > 0.5 && n.y > me.y + 0.002) edge = 1.0;
  n = probe(v_uv - vec2(t.x, 0.0));
  if (abs(n.x - me.x) > 0.5 && n.y > me.y + 0.002) edge = 1.0;
  n = probe(v_uv + vec2(0.0, t.y));
  if (abs(n.x - me.x) > 0.5 && n.y > me.y + 0.002) edge = 1.0;
  n = probe(v_uv - vec2(0.0, t.y));
  if (abs(n.x - me.x) > 0.5 && n.y > me.y + 0.002) edge = 1.0;
  // The room's shell (owner 0) and empty space get no outline.
  if (me.x < 0.5 || me.x > 65534.5) edge = 0.0;
  frag_color = edge > 0.5 ? outline_info.ink : c;
  // Review aid (AUTO builds): each owner its own colour, darker farther.
  if (outline_info.texel.w > 0.5) {
    vec3 h = fract(vec3(me.x) * vec3(0.137, 0.379, 0.713) + 0.2);
    frag_color = vec4(me.x < 0.5 ? vec3(0.5) : h * clamp(1.4 - me.y / 8.0, 0.2, 1.0), 1.0);
  }
}
