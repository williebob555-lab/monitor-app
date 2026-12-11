// The overhead map: the height of the highest surface over each spot of
// the floor (16 bits over 0 to 4 m in r, g), for the shade under shelves,
// cases and anything else with something above it. The ceiling's own
// fittings (truss, lamps, joists, above 2.6 m) cast none: they are lights
// and lattice, and would darken the whole floor.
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
  float z = v_world.z;
  // Glass lets light through; the room's shell (owner 0) is the floor.
  if (z > 2.6 || v_mode > 3.5 || v_owner < 0.5) {
    discard;
  }
  float h = clamp(z / 4.0, 0.0, 1.0) * 65535.0;
  float hi = floor(h / 256.0);
  float lo = floor(h - hi * 256.0);
  frag_color = vec4(hi / 255.0, lo / 255.0, 0.0, 1.0);
}
