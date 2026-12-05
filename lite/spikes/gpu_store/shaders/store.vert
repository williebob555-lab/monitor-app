// The store's triangles, in room millimetres, through the camera.
uniform FrameInfo {
  mat4 mvp;
}
frame_info;

in vec3 position;
in vec3 normal;
in vec3 color;
in float owner;

out vec3 v_world;
out vec3 v_normal;
out vec3 v_color;
out float v_owner;
out float v_depth;

void main() {
  // Metres from here on: millimetre distances squared overflow the 16-bit
  // floats many phone GPUs use in fragment shaders (max 65504), which
  // broke the light falloff and scattered the dither.
  v_world = position * 0.001;
  v_normal = normal;
  v_color = color;
  v_owner = owner;
  gl_Position = frame_info.mvp * vec4(position, 1.0);
  // Distance ahead of the eye, metres (the projection's w is in mm).
  v_depth = gl_Position.w * 0.001;
}
