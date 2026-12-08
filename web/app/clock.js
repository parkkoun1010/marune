// The time the app runs at: the device clock, or `?now=2026-12-07T07:00` in the address to run as if it were then
// (for testing; the clock moves on from there).

const override = new URLSearchParams(location.search).get('now');
const offset = override && /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(override) ? new Date(override) - Date.now() : 0;

export const now = () => new Date(Date.now() + offset);
