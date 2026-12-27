// The messages between the app and this page. The app's side of it is in
// lib/services/terrain_scene/, and a test there reads the two lists of names.
// Every message is JSON with `v` and `type`; addresses are relative to the page.

export const PROTOCOL = 1;

export const COMMANDS = [
  'open', 'setCave', 'setEntrances', 'setPictureLayer', 'setMap', 'setSurface', 'setCaveParts',
  'setCorrection', 'flyTo', 'setQuality', 'suspend', 'resume',
] as const;

export const EVENTS = [
  'ready', 'groundDrawn', 'caveDrawn', 'caveWaits', 'entranceTapped', 'surfaceState',
  'graphicsLost', 'graphicsRecovered', 'failed',
] as const;

export const FAILURES = [
  'page', 'tooOld', 'graphicsUnsupported', 'graphicsLost', 'drawing', 'ground', 'cave',
] as const;

/** West, south, east, north, in degrees. */
export type Bounds = [number, number, number, number];

export interface PictureLayer {
  url: string;
  maximumLevel: number;
  bounds: Bounds;
}

/** A map over the pictures, which show wherever it has none. */
export interface MapLayer extends PictureLayer {
  credit: string;
}

export type Quality = 'standard' | 'reduced';

export interface Open {
  terrain: { url: string; credits: string[] };
  layer: PictureLayer | null;
  /** What the camera shows when the view opens. */
  area: Bounds;
  quality: Quality;
}

export interface Cave {
  id: string;
  lines: string;
  walls: string | null;
  /** Its altitudes count from the drawn ground at the pivot, not from the sea. */
  standsOnGround: boolean;
}

/** What a cave's `lines` address answers. Positions are longitude, latitude, altitude. */
export interface CaveLines {
  /** Six numbers a leg. */
  legs: number[];
  surfaceLegs: number[];
  pivot: [number, number];
  /** East and north. */
  degreesPerMetre: [number, number];
  wallsAnchor: [number, number, number];
  topAltitude: number;
}

export interface Entrance {
  id: string;
  longitude: number;
  latitude: number;
  isMain: boolean;
  /** Of another cave than the one drawn. */
  isOther: boolean;
}

/** Metres, and degrees clockwise seen from above. */
export interface Correction {
  turnDegrees: number;
  east: number;
  north: number;
  up: number;
}

export type Flight =
  | { to: 'cave' }
  | { to: 'north' }
  | { to: 'place'; longitude: number; latitude: number; distanceM: number };

export type Command =
  | ({ type: 'open' } & Open)
  | { type: 'setCave'; cave: Cave | null }
  | { type: 'setEntrances'; entrances: Entrance[] }
  | { type: 'setPictureLayer'; layer: PictureLayer | null }
  | { type: 'setMap'; map: MapLayer | null }
  | { type: 'setSurface'; mode: 'overlay' | 'cutaway' }
  | { type: 'setCaveParts'; walls: boolean; line: boolean }
  | ({ type: 'setCorrection' } & Correction)
  | ({ type: 'flyTo' } & Flight)
  | { type: 'setQuality'; quality: Quality }
  | { type: 'suspend' }
  | { type: 'resume' };

export type EventName = (typeof EVENTS)[number];
export type Failure = (typeof FAILURES)[number];

declare global {
  interface Window {
    /** The app's channel; missing in a plain browser. */
    SpeleoLocTerrain?: { postMessage(text: string): void };
  }
}

export function tell(type: EventName, data: object = {}): void {
  window.SpeleoLocTerrain?.postMessage(JSON.stringify({ v: PROTOCOL, type, ...data }));
}

/** `about` says what else the app must know: which cave could not be drawn. */
export function fail(code: Failure, error: unknown, about: { cave?: string } = {}): void {
  tell('failed', { code, message: error instanceof Error ? error.message : String(error), ...about });
}

// A command the type lists and COMMANDS does not, or the other way round, does not compile.
type Same<A, B> = [A] extends [B] ? ([B] extends [A] ? true : false) : false;
export const COMMANDS_ARE_COMPLETE: Same<Command['type'], (typeof COMMANDS)[number]> = true;
