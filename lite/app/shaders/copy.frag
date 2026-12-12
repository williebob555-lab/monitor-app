// Copies a texture texel for texel (one pixel per texel, so its finest
// level): the atlas arrives as an image with a mip chain, and the store
// shader picks its own levels from the atlas's side-by-side copies, so it
// must be sampled from a texture with only the one level.
uniform sampler2D src_tex;

in vec2 v_uv;
out vec4 frag_color;

void main() {
  frag_color = texture(src_tex, v_uv);
}
