// Whether this phone's graphics can cut the ground away. The engine only asks
// whether there is WebGL 2. Where the driver then misreads the outline of the
// opening, no ground is removed and no error is raised, and because that mode
// lets the ground hide what is behind it, the whole cave is gone.
//
// Known to do so: the Android emulators, whose driver answers 0 to
// textureSize() for a sampler that was handed to a function.
// @ts-expect-error The library exports its shaders but leaves them out of its type declarations.
import { _shadersVectorCommon } from 'cesium';

/** The library's own code, so that whatever goes wrong there goes wrong here too. */
const FRAGMENT = `#version 300 es
precision highp float;
precision highp int;
${_shadersVectorCommon as string}
in vec2 uv;
out vec4 colour;
void main() { colour = vectorClip(uv) ? vec4(1.0) : vec4(0.0, 0.0, 0.0, 1.0); }`;

const VERTEX = `#version 300 es
out vec2 uv;
void main() {
  uv = vec2(gl_VertexID == 1 ? 2.0 : 0.0, gl_VertexID == 2 ? 2.0 : 0.0);
  gl_Position = vec4(uv * 2.0 - 1.0, 0.0, 1.0);
}`;

const SIDE = 4;

let answer: boolean | undefined;

/** Tried once a page, on a canvas of its own that is let go of at once. */
export function canCutGround(): boolean {
  return (answer ??= cutsASquare());
}

function cutsASquare(): boolean {
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = SIDE;
  const gl = canvas.getContext('webgl2');
  if (!gl) return false;
  try {
    const program = gl.createProgram()!;
    for (const [type, source] of [[gl.VERTEX_SHADER, VERTEX], [gl.FRAGMENT_SHADER, FRAGMENT]] as const) {
      const shader = gl.createShader(type)!;
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
    }
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return false;
    gl.useProgram(program);

    const texture = (unit: number, name: string, width: number, texels: number[], ofFour = false) => {
      gl.activeTexture(gl.TEXTURE0 + unit);
      gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
      gl.texImage2D(gl.TEXTURE_2D, 0, ofFour ? gl.RGBA32F : gl.R32F, width, texels.length / width / (ofFour ? 4 : 1), 0,
        ofFour ? gl.RGBA : gl.RED, gl.FLOAT, new Float32Array(texels));
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
      gl.uniform1i(gl.getUniformLocation(program, name), unit);
    };
    // The middle quarter of the tile, packed as the library packs an outline:
    // a grid of one cell that ends at edge 2, and the edges that are not level.
    texture(0, 'u_clippingGridCellIndicesTexture', 2, [1, 1, 2, 0]);
    texture(1, 'u_clippingEdgeTexture', 2, [0.75, 0.25, 0.75, 0.75, 0.25, 0.75, 0.25, 0.25], true);
    texture(2, 'u_clippingEdgePrimitiveIndicesTexture', 2, [0, 0]);
    gl.viewport(0, 0, SIDE, SIDE);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
    const pixels = new Uint8Array(SIDE * SIDE * 4);
    gl.readPixels(0, 0, SIDE, SIDE, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
    const inside = (i: number) => i === 1 || i === 2;
    for (let y = 0; y < SIDE; y++) {
      for (let x = 0; x < SIDE; x++) {
        if (pixels[(y * SIDE + x) * 4] !== (inside(x) && inside(y) ? 255 : 0)) return false;
      }
    }
    return true;
  } finally {
    // A browser keeps only a few of these alive, and ends the oldest first.
    gl.getExtension('WEBGL_lose_context')?.loseContext();
  }
}
