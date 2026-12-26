// Where the camera has to stand to show something.
import { eyeLookingAt } from '../engine/src/scene3d/camera3d.ts';
import type { Scene3DCameraState, Scene3DCore } from '../engine/src/scene3d/scene3dEngine.ts';
import type { CaveSphere } from './cave.ts';
import { drawnGround } from './ground.ts';

const PITCH = -40;
/** A cave of two rooms is still shown with some of its hillside. */
const LEAST_RADIUS_M = 60;
/** Between the camera and the ground below it. */
const CLEARANCE_M = 40;

/** Looks at `target` from `distanceM`, or from further off where that would be inside the hillside. */
export function lookingAt(
  engine: Scene3DCore, target: { longitude: number; latitude: number; height: number },
  distanceM: number, heading: number, pitch = PITCH,
): Scene3DCameraState {
  const at = { lon: target.longitude, lat: target.latitude, height: target.height };
  for (let distance = distanceM, tries = 0; ; distance *= 1.3, tries++) {
    const eye = eyeLookingAt(at, heading, pitch, distance);
    if (tries === 16 || eye.height > drawnGround(engine, eye.lon, eye.lat) + CLEARANCE_M) {
      return { longitude: eye.lon, latitude: eye.lat, height: eye.height, heading, pitch, roll: 0 };
    }
  }
}

/** The whole cave in the narrower side of the screen, with some room around it. */
export function wholeCave(
  engine: Scene3DCore, { centre, radiusM }: CaveSphere, screen: { width: number; height: number }, heading: number,
): Scene3DCameraState {
  const wide = Math.tan((engine.getFieldOfView() * Math.PI) / 360);
  const narrow = Math.atan((wide * Math.min(screen.width, screen.height)) / Math.max(screen.width, screen.height, 1));
  const distance = (Math.max(radiusM, LEAST_RADIUS_M) * 1.2) / Math.sin(narrow || 0.3);
  return lookingAt(engine, centre, distance, heading);
}

/** The view turned until north is up, the middle of the screen kept. */
export function northUp(engine: Scene3DCore): Scene3DCameraState {
  const camera = engine.getCamera();
  const target = engine.getCameraTarget();
  if (!target) return { ...camera, heading: 0, roll: 0 };
  const north = (camera.latitude - target.latitude) * 111_320;
  const east = (camera.longitude - target.longitude) * 111_320 * Math.cos((target.latitude * Math.PI) / 180);
  const distance = Math.hypot(north, east, camera.height - target.height);
  return lookingAt(engine, target, distance, 0, camera.pitch);
}
