// The small lens that glides over a row of labels. It bends a picture of the
// labels alone, so unlike liquid_glass.frag nothing has to copy the window.
#version 460 core
#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec2 uSize;     // size of the picture, in the units it is drawn in
uniform vec4 uLens;     // left, top, width, height
uniform float uRadius;
uniform float uEdge;    // width of the curved rim
uniform float uBend;    // how far the rim displaces the labels
uniform float uChroma;  // colour separation at the rim
uniform float uZoom;
uniform float uRim;     // strength of the light on the rim
uniform vec2 uAcross;   // how much of the bend goes sideways and up or down
uniform sampler2D uTexture;

out vec4 fragColor;

vec4 label(vec2 at) {
  vec2 uv = at / uSize;
  if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) return vec4(0.0);
  return texture(uTexture, uv);
}

void main() {
  vec2 halfSize = uLens.zw * 0.5;
  vec2 centre = uLens.xy + halfSize;
  vec2 p = FlutterFragCoord().xy - centre;
  vec2 q = abs(p) - halfSize + uRadius;
  float inside = uRadius - length(max(q, 0.0)) - min(max(q.x, q.y), 0.0);
  vec2 normal = (q.x > 0.0 && q.y > 0.0)
      ? normalize(q)
      : (q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
  normal *= vec2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);

  float t = clamp(1.0 - inside / max(uEdge, 0.001), 0.0, 1.0);
  float slope = 1.0 - sqrt(max(0.0, 1.0 - t * t));
  vec2 shift = normal * uBend * slope;
  shift *= uAcross;
  vec2 src = centre + p / uZoom;

  vec4 green = label(src - shift);
  vec4 colour = green;
  if (uChroma > 0.0 && t > 0.0) {
    vec4 red = label(src - shift * (1.0 + uChroma));
    vec4 blue = label(src - shift * (1.0 - uChroma));
    colour = vec4(red.r, green.g, blue.b, max(red.a, max(green.a, blue.a)));
  }

  // Light catches the upper left and lower right of the rim, and a little of
  // it fills the glass.
  float line = smoothstep(2.6, 0.4, inside);
  float facing = 0.35 + 0.65 * abs(dot(normal, normalize(vec2(-0.5, -0.85))));
  float light = uRim * (0.35 + line * facing * 1.6 + 0.5 * t * t);
  colour = min(colour + vec4(light) * (1.0 - colour.a), 1.0);
  fragColor = colour;
}
