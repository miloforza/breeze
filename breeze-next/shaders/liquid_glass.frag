// Breeze liquid glass: a clear pane whose curved rim bends what is behind it.
// Runs as a backdrop filter (Impeller only); see lib/ui/theme/liquid_glass.dart.
#version 460 core
#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec2 uSize;     // set by the engine: size of the backdrop
uniform vec4 uRect;     // glass bounds in physical pixels: left, top, width, height
uniform float uRadius;
uniform float uEdge;    // width of the curved rim
uniform float uBend;    // how far the rim displaces the backdrop
uniform float uBlur;    // radius of the soft blur
uniform float uChroma;  // colour separation at the rim, 0 for none
uniform float uZoom;    // magnification inside the glass
uniform float uRim;     // strength of the light on the rim
uniform float uAdapt;   // 1 tames backdrops too bright (or dark) for the icons
uniform vec4 uTint;     // colour and amount mixed over the backdrop
uniform sampler2D uTexture;

out vec4 fragColor;

vec3 backdrop(vec2 at) {
  // Flutter 3.50 already turns the backdrop upright on OpenGL ES; flipping it
  // here, as older documentation says, shows the top of the screen instead.
  return texture(uTexture, clamp(at / uSize, vec2(0.001), vec2(0.999))).rgb;
}

vec3 softBackdrop(vec2 at) {
  if (uBlur < 0.3) return backdrop(at);
  vec3 sum = backdrop(at);
  float total = 1.0;
  for (int i = 1; i <= 16; i++) {
    float f = float(i);
    float r = sqrt(f / 16.0);
    float a = f * 2.39996;
    float w = 1.0 - 0.6 * r;
    sum += backdrop(at + vec2(cos(a), sin(a)) * r * uBlur) * w;
    total += w;
  }
  return sum / total;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 halfSize = uRect.zw * 0.5;
  vec2 centre = uRect.xy + halfSize;
  vec2 p = frag - centre;
  vec2 q = abs(p) - halfSize + uRadius;
  float inside = uRadius - length(max(q, 0.0)) - min(max(q.x, q.y), 0.0);

  // The engine runs this for the whole window and cuts the glass out after.
  if (inside < -2.0) {
    fragColor = vec4(0.0);
    return;
  }

  vec2 normal = (q.x > 0.0 && q.y > 0.0)
      ? normalize(q)
      : (q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0));
  normal *= vec2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);

  // The slope of a round rim: flat in the middle, steep at the very edge.
  float t = clamp(1.0 - inside / max(uEdge, 0.001), 0.0, 1.0);
  float slope = 1.0 - sqrt(max(0.0, 1.0 - t * t));
  vec2 shift = normal * uBend * slope;
  // The lens sits on labels; bending less up and down keeps their reflection
  // to a thin glint.
  if (uAdapt < 0.5) shift.y *= 0.4;
  vec2 src = centre + p / uZoom;

  vec3 colour;
  if (uChroma > 0.0 && t > 0.0) {
    colour = vec3(
        softBackdrop(src - shift * (1.0 + uChroma)).r,
        softBackdrop(src - shift).g,
        softBackdrop(src - shift * (1.0 - uChroma)).b);
  } else {
    colour = softBackdrop(src - shift);
  }

  float grey = dot(colour, vec3(0.2126, 0.7152, 0.0722));
  colour = clamp(mix(vec3(grey), colour, 1.18), 0.0, 1.0);
  colour = mix(colour, uTint.rgb, uTint.a);
  // Icons are light on dark glass and dark on light glass; pull the backdrop
  // away from them only where it comes too close.
  float lum = dot(colour, vec3(0.2126, 0.7152, 0.0722));
  if (uTint.r < 0.7) {
    colour *= 1.0 - uAdapt * 0.42 * smoothstep(0.34, 0.95, lum);
  } else {
    colour += uAdapt * 0.42 * (1.0 - lum) * smoothstep(0.66, 0.05, lum);
  }

  // Light catches the upper left and lower right of the rim.
  float line = smoothstep(2.6, 0.4, inside);
  float facing = 0.35 + 0.65 * abs(dot(normal, normalize(vec2(-0.5, -0.85))));
  colour += uRim * (line * facing + 0.12 * t * t);

  fragColor = vec4(clamp(colour, 0.0, 1.0), 1.0);
}
