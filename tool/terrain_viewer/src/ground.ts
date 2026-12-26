import type { Scene3DCore } from '../engine/src/scene3d/scene3dEngine.ts';

/** Degrees, about a metre. */
const ASIDE = 1e-5;

/**
 * The height of the drawn ground, 0 while nothing is drawn there.
 *
 * The engine answers 0 also on the very line between two tiles, where it
 * finds neither. A metre further on it does not.
 */
export function drawnGround(engine: Scene3DCore, longitude: number, latitude: number): number {
  for (const [east, north] of [[0, 0], [ASIDE, ASIDE], [-ASIDE, -ASIDE]] as const) {
    const height = engine.groundHeight(longitude + east, latitude + north);
    if (height !== 0) return height;
  }
  return 0;
}
