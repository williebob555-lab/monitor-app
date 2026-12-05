// The store's triangles, in room millimetres, through the camera.
uniform FrameInfo {
  mat4 mvp;
}
frame_info;

in vec3 position;
in vec3 normal;
in vec3 color;

out vec3 v_world;
out vec3 v_normal;
out vec3 v_color;

void main() {
  // Metres from here on: millimetre distances squared overflow the 16-bit
  // floats many phone GPUs use in fragment shaders (max 65504), which
  // broke the light falloff and scattered the dither.
  v_world = position * 0.001;
  v_normal = normal;
  v_color = color;
  gl_Position = frame_info.mvp * vec4(position, 1.0);
}
