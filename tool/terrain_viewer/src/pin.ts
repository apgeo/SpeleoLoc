// The mark on an entrance: a picture, since that is all the engine asks for.
type Kind = 'main' | 'own' | 'other';

const LOOKS: Record<Kind, { radius: number; fill: string; line: number }> = {
  main: { radius: 12, fill: '#e8b13a', line: 4 },
  own: { radius: 9, fill: '#f4f4f4', line: 4 },
  other: { radius: 6, fill: '#6fc3e8', line: 3 },
};

const pins = new Map<Kind, string>();

export function pin(kind: Kind): string {
  let url = pins.get(kind);
  if (!url) {
    const { radius, fill, line } = LOOKS[kind], side = 2 * radius + 6;
    const canvas = document.createElement('canvas');
    canvas.width = canvas.height = side;
    const c = canvas.getContext('2d')!;
    c.arc(side / 2, side / 2, radius, 0, 2 * Math.PI);
    c.fillStyle = fill;
    c.fill();
    c.lineWidth = line;
    c.strokeStyle = '#1c1c1c';
    c.stroke();
    url = canvas.toDataURL();
    pins.set(kind, url);
  }
  return url;
}
