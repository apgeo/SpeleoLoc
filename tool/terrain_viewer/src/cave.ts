// A cave as it was loaded, and where the app's correction and the drawn
// ground put it.
import type { Scene3DModelAnchor, Scene3DPolyline, Scene3DPosition } from '../engine/src/scene3d/scene3dEngine.ts';
import type { Cave, CaveLines, Correction } from './protocol.ts';

export const NO_CORRECTION: Correction = { turnDegrees: 0, east: 0, north: 0, up: 0 };

export interface PlacedLegs {
  legs: Scene3DPolyline[];
  surfaceLegs: Scene3DPolyline[];
}

/** Around everything drawn of a cave. */
export interface CaveSphere {
  centre: Scene3DPosition;
  radiusM: number;
}

export class LoadedCave {
  private readonly lowest: number;
  private readonly highest: number;

  constructor(readonly cave: Cave, private readonly lines: CaveLines) {
    let low = Infinity, high = -Infinity;
    const drawn = lines.legs.length > 0 ? lines.legs : lines.surfaceLegs;
    for (let i = 2; i < drawn.length; i += 3) {
      low = Math.min(low, drawn[i]!);
      high = Math.max(high, drawn[i]!);
    }
    this.lowest = low;
    this.highest = high;
  }

  /** The place that is set on the ground and turned about, moved by the correction. */
  pivot(by: Correction): { longitude: number; latitude: number } {
    const [east, north] = this.lines.degreesPerMetre;
    return { longitude: this.lines.pivot[0] + by.east * east, latitude: this.lines.pivot[1] + by.north * north };
  }

  /** `groundM` is what the altitudes count from: 0, or the height of the drawn ground. */
  legs(by: Correction, groundM: number): PlacedLegs {
    const move = this.mover(by, groundM);
    const legs = (list: number[], colour: (altitude: number) => string): Scene3DPolyline[] => {
      const result: Scene3DPolyline[] = [];
      for (let i = 0; i + 5 < list.length; i += 6) {
        result.push({
          positions: [move(list, i), move(list, i + 3)], widthPixels: 2,
          color: colour((list[i + 2]! + list[i + 5]!) / 2), id: undefined,
        });
      }
      return result;
    };
    return {
      legs: legs(this.lines.legs, (altitude) => this.colourAt(altitude)),
      surfaceLegs: legs(this.lines.surfaceLegs, () => '#b8b8b8'),
    };
  }

  wallsAnchor(by: Correction, groundM: number): Scene3DModelAnchor {
    const { longitude, latitude, height } = this.mover(by, groundM)(this.lines.wallsAnchor, 0);
    return { longitude, latitude, altitudeM: height, surveyTopAltitudeM: this.lines.topAltitude + groundM + by.up };
  }

  /** Where the point that starts at `i` in `list` comes to stand. */
  private mover(by: Correction, groundM: number): (list: number[], i: number) => Scene3DPosition {
    const [pivotLongitude, pivotLatitude] = this.lines.pivot;
    const [perEast, perNorth] = this.lines.degreesPerMetre;
    const turn = (by.turnDegrees * Math.PI) / 180;
    const cos = Math.cos(turn), sin = Math.sin(turn);
    return (list, i) => {
      const height = list[i + 2]! + groundM + by.up;
      const longitude = list[i]!, latitude = list[i + 1]!;
      // Untouched, a point stays exactly where the app put it.
      if (turn === 0) {
        return { longitude: longitude + by.east * perEast, latitude: latitude + by.north * perNorth, height };
      }
      const east = (longitude - pivotLongitude) / perEast, north = (latitude - pivotLatitude) / perNorth;
      return {
        longitude: pivotLongitude + (east * cos + north * sin + by.east) * perEast,
        latitude: pivotLatitude + (north * cos - east * sin + by.north) * perNorth,
        height,
      };
    };
  }

  /** From yellow at the top to violet at the bottom: over the ground nothing else tells depth. */
  private colourAt(altitude: number): string {
    const depth = this.highest > this.lowest ? (this.highest - altitude) / (this.highest - this.lowest) : 0;
    return `hsl(${Math.round(50 + depth * 220)}, 90%, 62%)`;
  }

  sphere(by: Correction, groundM: number): CaveSphere {
    const { legs, surfaceLegs } = this.legs(by, groundM);
    const low = { longitude: Infinity, latitude: Infinity, height: Infinity };
    const high = { longitude: -Infinity, latitude: -Infinity, height: -Infinity };
    for (const { positions } of legs.length > 0 ? legs : surfaceLegs) {
      for (const point of positions) {
        for (const key of ['longitude', 'latitude', 'height'] as const) {
          low[key] = Math.min(low[key], point[key]);
          high[key] = Math.max(high[key], point[key]);
        }
      }
    }
    // A file of nothing but wall shots draws no line.
    if (low.height > high.height) {
      const { longitude, latitude, altitudeM } = this.wallsAnchor(by, groundM);
      return { centre: { longitude, latitude, height: altitudeM }, radiusM: 0 };
    }
    const [perEast, perNorth] = this.lines.degreesPerMetre;
    return {
      centre: {
        longitude: (low.longitude + high.longitude) / 2, latitude: (low.latitude + high.latitude) / 2,
        height: (low.height + high.height) / 2,
      },
      radiusM: Math.hypot(
        (high.longitude - low.longitude) / perEast, (high.latitude - low.latitude) / perNorth, high.height - low.height,
      ) / 2,
    };
  }
}
