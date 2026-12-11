// A full-screen triangle pair; uv has its origin at the top left, like
// the textures it samples.
in vec2 position;
out vec2 v_uv;

void main() {
  v_uv = vec2(position.x * 0.5 + 0.5, 0.5 - position.y * 0.5);
  gl_Position = vec4(position, 0.0, 1.0);
}
