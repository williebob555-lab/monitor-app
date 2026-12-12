// The last resort, as the first spike drew it: each face its colour,
// lit from above. Used only if this GPU fails even the textured plain one.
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
  float up = dot(v_normal, v_normal) < 0.01 ? 1.0 : 0.7 + 0.3 * max(normalize(v_normal).z, 0.0);
  frag_color = vec4(v_color * up, 1.0);
}
