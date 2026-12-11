// The room's triangles, in room millimetres, through the camera.
uniform FrameInfo {
  mat4 mvp;
  // The view's depth axis: depth (mm) = dot(position, xyz) + w. The same
  // for the first-person and the room's overhead (orthographic) camera.
  vec4 depth_plane;
  // Where the eye is, mm (for the overhead camera, far back along the view).
  vec4 eye;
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
  // The room's shell faces in: seen from behind (the near walls, from the
  // room's overhead view) it is not there. A wall is flat, so all its
  // corners agree; the triangle is sent off screen.
  if (owner < 0.5 && dot(normal, frame_info.eye.xyz - position) < 0.0) {
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
  }
  // Distance ahead of the eye, metres.
  v_depth = (dot(position, frame_info.depth_plane.xyz) + frame_info.depth_plane.w) * 0.001;
}
