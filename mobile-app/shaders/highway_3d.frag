#version 460 core

#include <flutter/runtime_effect.glsl>

// ChuniMate 16-Track 3D Perspective Highway & FX Shader
// Strictly aligned to specs/highway_3d_sync.md Section 3.5 (8 x vec4 = 32 floats)
uniform vec4 u_viewport;     // [0..3]  originX, originY, width, height
uniform vec4 u_camParams;    // [4..7]  H_cam (1.40), D_cam (1.60), sinTheta, cosTheta
uniform vec4 u_projParams;   // [8..11] f_x (1.798120), f_y (2.414214), z_far (12.0), z_cover
uniform vec4 u_timeScroll;   // [12..15] renderMode (0=highway, 2=fx), timeSec, beatPhase, measureScrollZ
uniform vec4 u_inputState;   // [16..19] laneMaskLo (0..255), laneMaskHi (0..255), airMask6 (0..63), airMotionPulse (-1..1)
uniform vec4 u_styleParams;  // [20..23] glowIntensity, coverAlpha, measureIntervalZ, gaugeFever
uniform vec4 u_hitBurst01;   // [24..27] (lane0, kindAge0, lane1, kindAge1)
uniform vec4 u_hitBurst23;   // [28..31] (lane2, kindAge2, lane3, kindAge3)

out vec4 fragColor;

float lanePressed(float laneIdx) {
  float isHi = step(8.0, laneIdx);
  float mask = mix(u_inputState.x, u_inputState.y, isHi);
  float bitIdx = laneIdx - isHi * 8.0;
  float shifted = floor(mask * exp2(-bitIdx) + 0.0001);
  return shifted - 2.0 * floor(shifted * 0.5);
}

vec3 judgeColorForKind(float kindIdx) {
  if (kindIdx < 0.5) {
    return vec3(1.0, 0.89, 0.45); // JUSTICE CRITICAL gold
  } else if (kindIdx < 1.5) {
    return vec3(1.0, 0.57, 0.08); // JUSTICE amber
  } else if (kindIdx < 2.5) {
    return vec3(0.25, 0.77, 1.0); // ATTACK cyan
  }
  return vec3(0.62, 0.62, 0.66);  // MISS grey
}

vec3 evalHitBurst(vec2 uv, float laneCenter, float kindAge, float judgeV) {
  if (laneCenter < 0.0) return vec3(0.0);
  float kindIdx = floor(kindAge);
  float age = clamp(fract(kindAge), 0.0, 0.999);
  if (age <= 0.0001 || age >= 0.99) return vec3(0.0);

  // Project laneCenter at judge line Z=0 to normalized u
  float worldX = (laneCenter - 8.0) / 8.0;
  float zcJudge = u_camParams.x * u_camParams.z + u_camParams.y * u_camParams.w;
  float hitU = 0.5 + 0.5 * u_projParams.x * worldX / max(zcJudge, 0.01);

  vec2 d = (uv - vec2(hitU, judgeV)) * vec2(1.0, 0.56);
  float dist = length(d);
  float targetR = 0.015 + age * 0.11;
  float ring = exp(-abs(dist - targetR) * 58.0) * (1.0 - age);
  float core = exp(-dist * 28.0) * (1.0 - age) * (1.0 - age);

  // 4-point starburst flare for JUSTICE CRITICAL
  float star = 0.0;
  if (kindIdx < 0.5) {
    float crossX = exp(-abs(d.y) * 90.0) * exp(-abs(d.x) * 14.0);
    float crossY = exp(-abs(d.x) * 90.0) * exp(-abs(d.y) * 14.0);
    star = (crossX + crossY) * (1.0 - age) * 0.85;
  }

  vec3 col = judgeColorForKind(kindIdx);
  return col * (ring * 1.15 + core * 0.85 + star) * u_styleParams.x;
}

void main() {
  vec2 fragPx = FlutterFragCoord().xy;
  vec2 vpSize = max(u_viewport.zw, vec2(1.0));
  vec2 uv = (fragPx - u_viewport.xy) / vpSize;

  float mode = u_timeScroll.x;
  float timeSec = u_timeScroll.y;
  float beatPhase = u_timeScroll.z;
  float measureScrollZ = u_timeScroll.w;

  float H_cam = u_camParams.x;
  float D_cam = u_camParams.y;
  float sinTheta = u_camParams.z;
  float cosTheta = u_camParams.w;

  float fx = u_projParams.x;
  float fy = u_projParams.y;
  float zFar = u_projParams.z;
  float zCover = u_projParams.w;

  // Judge line screen v (Y = 0, Z = 0)
  float ycJudge = -H_cam * cosTheta + D_cam * sinTheta;
  float zcJudge = H_cam * sinTheta + D_cam * cosTheta;
  float judgeV = 0.5 - 0.5 * fy * ycJudge / max(zcJudge, 0.001);

  // Mode 2.0: Additive Hit Shockwave Rings & Air Motion Laser Sweep (BlendMode.plus)
  if (mode >= 1.5) {
    vec3 fxCol = vec3(0.0);
    fxCol += evalHitBurst(uv, u_hitBurst01.x, u_hitBurst01.y, judgeV);
    fxCol += evalHitBurst(uv, u_hitBurst01.z, u_hitBurst01.w, judgeV);
    fxCol += evalHitBurst(uv, u_hitBurst23.x, u_hitBurst23.y, judgeV);
    fxCol += evalHitBurst(uv, u_hitBurst23.z, u_hitBurst23.w, judgeV);

    // Air motion volumetric sweep laser (up = neon lime, down = neon pink)
    float airPulse = u_inputState.w;
    if (abs(airPulse) > 0.02) {
      float strength = abs(airPulse);
      float sweepY = airPulse > 0.0
          ? mix(judgeV, 0.15, 1.0 - strength)
          : mix(0.15, judgeV, 1.0 - strength);
      float band = exp(-abs(uv.y - sweepY) * 26.0) * strength;
      vec3 airCol = airPulse > 0.0
          ? vec3(0.22, 1.0, 0.12)
          : vec3(1.0, 0.16, 0.52);
      fxCol += airCol * band * 0.55 * u_styleParams.x;
    }

    float a = clamp(max(fxCol.r, max(fxCol.g, fxCol.b)), 0.0, 1.0);
    fragColor = vec4(clamp(fxCol, 0.0, 1.0), a);
    return;
  }

  // Mode 0.0: 3D Perspective 16-Track Highway, Analytical AA Grid, Beams & Track Cover
  vec2 skyDelta = uv - vec2(0.5, 0.14);
  float skyGlow = exp(-dot(skyDelta * vec2(1.35, 2.4), skyDelta * vec2(1.35, 2.4)) * 2.8);
  vec3 col = mix(vec3(0.024, 0.036, 0.076), vec3(0.065, 0.125, 0.255), skyGlow);

  // Horizon cyber nebula glow
  float horizonBand = exp(-abs(uv.y - 0.116) * 16.0);
  col += vec3(0.04, 0.24, 0.40) * horizonBand * (0.70 + 0.30 * sin(timeSec * 2.0 + beatPhase * 6.283));

  // Analytical camera inverse projection onto ground plane Y = 0
  float eta = (1.0 - 2.0 * uv.y) / max(fy, 0.001);
  float denom = sinTheta - eta * cosTheta;

  if (denom > 0.0005) {
    float zc = H_cam / denom;
    float worldZ = H_cam * (cosTheta + eta * sinTheta) / denom - D_cam;
    float worldX = (2.0 * uv.x - 1.0) * zc / max(fx, 0.001);
    float pxWorldDx = (2.0 * zc) / (max(fx, 0.001) * vpSize.x);
    float zBot = -0.255;

    if (worldZ >= zBot && worldZ <= zFar) {
      float zNorm = clamp(worldZ / max(zFar, 0.001), 0.0, 1.0);
      float depthFade = smoothstep(1.02, 0.06, zNorm);

      // Outer side rail glow & Air sensor side aura
      float edgeDist = abs(abs(worldX) - 1.0);
      float railGlow = exp(-edgeDist / max(pxWorldDx * 7.0, 0.008)) * depthFade;
      vec3 railCol = mix(vec3(0.0, 0.88, 1.0), vec3(1.0, 0.84, 0.32), u_styleParams.w * 0.45);
      col += railCol * railGlow * 0.72 * u_styleParams.x;

      if (u_inputState.z > 0.5) {
        float airAura = exp(-edgeDist / max(pxWorldDx * 22.0, 0.03)) * depthFade;
        col += vec3(0.22, 1.0, 0.35) * airAura * (0.35 + 0.20 * sin(timeSec * 12.0));
      }

      if (abs(worldX) <= 1.0) {
        float laneCoord = (worldX + 1.0) * 8.0; // 0.0 .. 16.0
        float laneIdx = clamp(floor(laneCoord), 0.0, 15.0);
        float laneFrac = fract(laneCoord);

        // Alternating 16-lane translucent dark navy deck
        float alt = mod(laneIdx, 2.0);
        vec3 deck = mix(vec3(0.032, 0.052, 0.112), vec3(0.048, 0.076, 0.148), alt);
        col = mix(col, deck, 0.90);
        col += vec3(0.014, 0.052, 0.105) * (1.0 - abs(worldX)) * depthFade;

        // Scrolling measure & beat grid lines (only ahead of Z=0 and below Track Cover)
        if (worldZ >= 0.0 && worldZ <= zCover) {
          float measInt = max(u_styleParams.z, 0.25);
          float beatInt = measInt * 0.25;

          float measPhase = fract((worldZ + measureScrollZ) / measInt);
          float beatPhaseGrid = fract((worldZ + measureScrollZ) / beatInt);

          float dMeas = min(measPhase, 1.0 - measPhase) * measInt;
          float dBeat = min(beatPhaseGrid, 1.0 - beatPhaseGrid) * beatInt;

          float pxZ = max(pxWorldDx * 2.2, 0.018);
          float measLine = smoothstep(pxZ * 2.0, 0.0, dMeas);
          float beatLine = smoothstep(pxZ * 1.1, 0.0, dBeat);

          col += vec3(0.14, 0.36, 0.66) * beatLine * 0.32 * depthFade;
          col += vec3(0.32, 0.85, 1.0) * measLine * 0.65 * depthFade;
        }

        // Analytical anti-aliased 16-lane dividers (major every 4 lanes)
        float lanePxW = pxWorldDx * 8.0;
        float distMinor = min(laneFrac, 1.0 - laneFrac);
        float minorDiv = smoothstep(max(lanePxW * 1.35, 0.015), 0.0, distMinor);

        float mod4 = mod(laneCoord + 0.0005, 4.0);
        float distMajor = min(mod4, 4.0 - mod4);
        float majorDiv = smoothstep(max(lanePxW * 2.1, 0.025), 0.0, distMajor);

        col += vec3(0.16, 0.44, 0.80) * minorDiv * 0.40 * depthFade;
        col += vec3(0.30, 0.90, 1.0) * majorDiv * 0.64 * depthFade;

        // 16-lane touch press feedback light beams (bitmask driven, 0 vertex cost)
        float pressed = lanePressed(laneIdx);
        if (pressed > 0.5 && worldZ <= zCover) {
          float beamFade = smoothstep(min(zCover, zFar * 0.82), 0.0, max(worldZ, 0.0));
          float core = 1.0 - smoothstep(0.0, 0.48, abs(laneFrac - 0.5));
          vec3 beamCol = mix(vec3(0.0, 0.88, 1.0), vec3(1.0, 0.86, 0.35), 0.25 * u_styleParams.w);
          col += beamCol * beamFade * (0.30 + 0.52 * core) * u_styleParams.x;
        }

        // Track Cover cyber armor shutter (ground plane Z > z_cover)
        if (zCover < zFar - 0.005) {
          if (worldZ > zCover) {
            float stripe = 0.5 + 0.5 * sin((fragPx.x + fragPx.y) * 0.36);
            vec3 armor = mix(vec3(0.028, 0.040, 0.082), vec3(0.058, 0.082, 0.145), stripe * 0.35);
            col = mix(col, armor, clamp(u_styleParams.y, 0.0, 1.0));
          }
          // Glowing laser bottom lip at worldZ == zCover
          float rimDist = abs(worldZ - zCover);
          float rimGlow = exp(-rimDist / max(pxWorldDx * 4.0, 0.025));
          col += vec3(0.0, 0.92, 1.0) * rimGlow * 0.95 * u_styleParams.x;
        }
      }

      // Judgment line laser scanning band at worldZ == 0
      if (abs(worldX) <= 1.04) {
        float dJudgeZ = abs(worldZ);
        float coreLaser = exp(-dJudgeZ / max(pxWorldDx * 2.2, 0.012));
        float auraLaser = exp(-dJudgeZ / max(pxWorldDx * 10.5, 0.055));
        float shimmer = 0.86 + 0.14 * sin(worldX * 22.0 - timeSec * 8.0);
        vec3 jCol = mix(vec3(0.0, 0.92, 1.0), vec3(1.0, 0.88, 0.42), beatPhase * 0.35 + u_styleParams.w * 0.35);
        col += jCol * auraLaser * 0.62 * shimmer * u_styleParams.x;
        col += vec3(0.95, 0.99, 1.0) * coreLaser * 1.05;
      }
    }
  }

  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
