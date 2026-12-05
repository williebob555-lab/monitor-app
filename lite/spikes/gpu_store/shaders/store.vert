// The store's triangles, in room millimetres, through the camera.
uniform FrameInfo {
  mat4 mvp;
}
frame_info;

in vec3 position;
in vec3 normal;
in vec3 color;
in float owner;
in vec2 st;
in vec2 scale;
// The atlas rect as two vec2 inputs: the GLES backend delivered a vec4
// input as zeros (every lookup hit the atlas's first texel).
in vec2 rect_at;
in vec2 rect_size;
in float shine;
in float mode;

out vec3 v_world;
out vec3 v_normal;
out vec3 v_color;
out float v_owner;
out vec2 v_st;
out vec2 v_scale;
out vec4 v_rect;
out float v_shine;
out float v_mode;
out float v_depth;

void main() {
  // Metres from here on: millimetre distances squared overflow the 16-bit
  // floats many phone GPUs use in fragment shaders (max 65504), which
  // broke the light falloff and scattered the dither.
  v_world = position * 0.001;
  v_normal = normal;
  v_color = color;
  v_owner = owner;
  v_st = st;
  v_scale = scale;
  v_rect = vec4(rect_at, rect_size);
  v_shine = shine;
  v_mode = mode;
  gl_Position = frame_info.mvp * vec4(position, 1.0);
  // Distance ahead of the eye, metres (the projection's w is in mm).
  v_depth = gl_Position.w * 0.001;
}
