// How a 카테고리 color is drawn on the dark canvas, as iOS's MaruneCategoryColorRules.swift: a fill is the color at a
// strength over the opaque base (midnight, composited in gamma-encoded sRGB as iOS does), and text on it stays light
// unless that reads under 4.5:1 and the dark ink reads better (WCAG 2 contrast). Pure.

const BASE = [0.02, 0.03, 0.10];
const LIGHT = [0.95, 0.94, 0.99];

const rgb = (hex) => [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255);
const drawn = (hex, alpha) => rgb(hex).map((v, i) => alpha * v + (1 - alpha) * BASE[i]);
const linear = (v) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
const luminance = ([r, g, b]) => 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b);
const contrast = (a, b) => {
  const [x, y] = [luminance(a), luminance(b)].sort((p, q) => q - p);
  return (x + 0.05) / (y + 0.05);
};

/** `hex` ('#RRGGBB') filled at `alpha` over the opaque base, as a CSS color. */
export function fillOf(hex, alpha) {
  return `rgb(${drawn(hex, alpha).map((v) => Math.round(v * 255)).join(', ')})`;
}

/** Whether text on `hex` filled at `alpha` takes the dark ink (midnight) instead of the light text. */
export function darkInk(hex, alpha) {
  const fill = drawn(hex, alpha);
  const light = contrast(LIGHT, fill);
  return light < 4.5 && contrast(BASE, fill) > light;
}
