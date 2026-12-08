(function (root, factory) {
  if (typeof module === 'object' && module.exports) module.exports = factory();
  else root.MaruneCharacters = factory();
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  // Four result mascots sharing one grammar: 200x200 box, pastel disc, round body, 4px ink outline,
  // dot eyes with a highlight, blush cheeks, one prop each. They are separate from the canonical Iru.
  const INK = '#1b1d44';
  const S = `stroke="${INK}" stroke-width="4" stroke-linejoin="round" stroke-linecap="round"`;
  const blush = (x, y) => `<ellipse cx="${x}" cy="${y}" rx="8" ry="5" fill="#ff8fa3" opacity=".55"/>`;
  const dot = (x, y, r = 5.5) => `<circle cx="${x}" cy="${y}" r="${r}" fill="${INK}"/><circle cx="${x + 1.8}" cy="${y - 2}" r="1.8" fill="#fff"/>`;
  const arc = (x, y) => `<path d="M${x - 6} ${y + 2} Q${x} ${y - 6} ${x + 6} ${y + 2}" fill="none" ${S}/>`;
  const smile = (x, y) => `<path d="M${x - 7} ${y} Q${x} ${y + 8} ${x + 7} ${y}" fill="none" ${S}/>`;
  const shadow = '<ellipse cx="100" cy="178" rx="54" ry="8" fill="#1b1d44" opacity=".16"/>';
  const disc = (fill) => `<circle cx="100" cy="100" r="94" fill="${fill}"/>`;

  const ART = {
    planner() {
      return disc('#ffe6bd') + shadow +
        `<ellipse cx="82" cy="170" rx="15" ry="8" fill="#ffd08a" ${S}/><ellipse cx="124" cy="170" rx="15" ry="8" fill="#ffd08a" ${S}/>` +
        `<circle cx="58" cy="66" r="15" fill="#ffd08a" ${S}/><circle cx="58" cy="66" r="6.5" fill="#ffadad"/>` +
        `<circle cx="142" cy="66" r="15" fill="#ffd08a" ${S}/><circle cx="142" cy="66" r="6.5" fill="#ffadad"/>` +
        `<ellipse cx="100" cy="112" rx="62" ry="58" fill="#ffd08a" ${S}/>` +
        `<ellipse cx="100" cy="136" rx="34" ry="28" fill="#fff4de"/>` +
        `<path d="M70 52 L92 40" stroke="#ff9d3d" stroke-width="7" stroke-linecap="round"/><path d="M70 52 L66 55" stroke="${INK}" stroke-width="7" stroke-linecap="round"/>` +
        dot(78, 98) + dot(122, 98) + blush(66, 112) + blush(134, 112) +
        `<ellipse cx="100" cy="108" rx="4.5" ry="3.5" fill="${INK}"/>` + smile(100, 114) +
        `<rect x="112" y="116" width="50" height="58" rx="7" fill="#fff" ${S}/><rect x="126" y="110" width="22" height="11" rx="4" fill="#ff9d3d" ${S}/>` +
        `<path d="M122 134 l5 5 l9 -9" fill="none" stroke="#3aa57d" stroke-width="3.5" stroke-linecap="round" stroke-linejoin="round"/><path d="M142 134 h12" stroke="${INK}" stroke-width="3" stroke-linecap="round"/>` +
        `<path d="M122 150 l5 5 l9 -9" fill="none" stroke="#3aa57d" stroke-width="3.5" stroke-linecap="round" stroke-linejoin="round"/><path d="M142 150 h12" stroke="${INK}" stroke-width="3" stroke-linecap="round"/>` +
        `<path d="M122 166 h12" stroke="#b9b6d6" stroke-width="3" stroke-linecap="round"/><path d="M142 166 h12" stroke="#b9b6d6" stroke-width="3" stroke-linecap="round"/>` +
        `<ellipse cx="112" cy="148" rx="9" ry="7.5" fill="#ffd08a" ${S}/>`;
    },
    'mental-architect'() {
      return disc('#e5dcff') + shadow +
        `<ellipse cx="84" cy="172" rx="14" ry="7" fill="#ffb347" ${S}/><ellipse cx="118" cy="172" rx="14" ry="7" fill="#ffb347" ${S}/>` +
        `<path d="M60 84 L58 54 L84 70 Z" fill="#b79dff" ${S}/><path d="M140 84 L142 54 L116 70 Z" fill="#b79dff" ${S}/>` +
        `<ellipse cx="100" cy="116" rx="58" ry="58" fill="#b79dff" ${S}/>` +
        `<ellipse cx="100" cy="142" rx="32" ry="28" fill="#efe9ff"/>` +
        `<path d="M86 134 q4 5 8 0 M106 134 q4 5 8 0 M96 148 q4 5 8 0" fill="none" stroke="#b79dff" stroke-width="3" stroke-linecap="round"/>` +
        `<ellipse cx="46" cy="124" rx="12" ry="26" fill="#9b7df0" ${S} transform="rotate(8 46 124)"/><ellipse cx="154" cy="124" rx="12" ry="26" fill="#9b7df0" ${S} transform="rotate(-8 154 124)"/>` +
        `<circle cx="78" cy="98" r="18" fill="#fff" ${S}/><circle cx="122" cy="98" r="18" fill="#fff" ${S}/>` +
        dot(82, 95, 8) + dot(126, 95, 8) + blush(60, 116) + blush(140, 116) +
        `<path d="M94 110 L106 110 L100 120 Z" fill="#ffb347" ${S}/>` +
        `<circle cx="142" cy="46" r="14" fill="#fff" ${S}/><circle cx="158" cy="38" r="16" fill="#fff" ${S}/><circle cx="176" cy="48" r="12" fill="#fff" ${S}/><circle cx="160" cy="54" r="14" fill="#fff"/>` +
        `<rect x="146" y="36" width="9" height="9" rx="2" fill="#ffb347"/><rect x="158" y="36" width="9" height="9" rx="2" fill="#b79dff"/><rect x="146" y="47" width="9" height="9" rx="2" fill="#b79dff"/><rect x="158" y="47" width="9" height="9" rx="2" fill="#ffb347"/>` +
        `<circle cx="132" cy="68" r="4.5" fill="#fff" ${S}/><circle cx="124" cy="80" r="3" fill="#fff" ${S}/>`;
    },
    'situational-strategist'() {
      return disc('#ffdcc2') + shadow +
        `<path d="M146 150 Q196 150 184 104 Q178 130 150 128 Z" fill="#ff9d3d" ${S}/><path d="M184 104 Q190 120 184 128 Q172 126 172 120 Z" fill="#fff4de"/>` +
        `<ellipse cx="82" cy="170" rx="14" ry="8" fill="#ff9d3d" ${S}/><ellipse cx="122" cy="170" rx="14" ry="8" fill="#ff9d3d" ${S}/>` +
        `<path d="M54 82 L58 36 L92 64 Z" fill="#ff9d3d" ${S}/><path d="M146 82 L142 36 L108 64 Z" fill="#ff9d3d" ${S}/>` +
        `<path d="M62 70 L63 52 L77 64 Z" fill="#ffadad"/><path d="M138 70 L137 52 L123 64 Z" fill="#ffadad"/>` +
        `<ellipse cx="100" cy="116" rx="60" ry="56" fill="#ff9d3d" ${S}/>` +
        `<path d="M40 118 Q70 108 100 134 Q130 108 160 118 Q150 160 100 166 Q50 160 40 118 Z" fill="#fff4de"/>` +
        `<ellipse cx="100" cy="122" rx="5" ry="4" fill="${INK}"/><path d="M100 126 v4 M100 130 q-8 8 -14 2 M100 130 q8 6 16 -2" fill="none" ${S} stroke-width="3"/>` +
        dot(76, 100) + `<path d="M116 102 Q124 94 132 102" fill="none" ${S}/>` + blush(62, 116) + blush(138, 116) +
        `<ellipse cx="156" cy="132" rx="9" ry="14" fill="#ff9d3d" ${S} transform="rotate(-24 156 132)"/>` +
        `<rect x="22" y="146" width="56" height="28" rx="14" fill="#3aa57d" ${S}/><circle cx="62" cy="160" r="10" fill="#fff" ${S}/>` +
        `<text x="34" y="165" font-family="Helvetica, Arial, sans-serif" font-size="12" font-weight="700" fill="#fff">ON</text>`;
    },
    'improv-explorer'() {
      return disc('#cdeee8') + shadow +
        `<circle cx="64" cy="70" r="12" fill="#8fd3c4" ${S}/><circle cx="136" cy="70" r="12" fill="#8fd3c4" ${S}/>` +
        `<ellipse cx="100" cy="108" rx="62" ry="54" fill="#8fd3c4" ${S}/>` +
        `<ellipse cx="100" cy="122" rx="30" ry="22" fill="#f4fbf8"/>` +
        arc(78, 98) + arc(122, 98) + blush(64, 114) + blush(136, 114) +
        `<ellipse cx="100" cy="112" rx="6" ry="4.5" fill="${INK}"/><path d="M92 124 Q100 138 108 124 Z" fill="#ff8fa3" ${S} stroke-width="3"/>` +
        `<path d="M70 118 l-14 -3 M70 124 l-14 3 M130 118 l14 -3 M130 124 l14 3" fill="none" stroke="${INK}" stroke-width="2.5" stroke-linecap="round"/>` +
        `<path d="M12 150 Q32 130 52 150 T92 150 T132 150 T172 150 T196 150 V196 H12 Z" fill="#5fb1e8" ${S}/>` +
        `<path d="M30 168 Q42 160 54 168 M110 172 Q122 164 134 172" fill="none" stroke="#fff" stroke-width="3" stroke-linecap="round" opacity=".7"/>` +
        `<path d="M140 76 L184 54 L164 98 L156 84 Z" fill="#fff" ${S}/><path d="M156 84 L184 54" fill="none" stroke="#b9b6d6" stroke-width="3"/>` +
        `<ellipse cx="136" cy="96" rx="10" ry="8" fill="#8fd3c4" ${S}/>` +
        `<path d="M22 70 q8 -10 16 0 M168 28 l0 10 M163 33 l10 0" fill="none" stroke="#ffb347" stroke-width="3.5" stroke-linecap="round"/>`;
    },
  };

  const ALT = {
    planner: '체크리스트 메모를 든 햄스터 캐릭터',
    'mental-architect': '머리 위에 생각 구름이 떠 있는 부엉이 캐릭터',
    'situational-strategist': '스위치 ON 표시 옆에서 한쪽 눈을 찡긋하는 여우 캐릭터',
    'improv-explorer': '파도 위에서 종이비행기를 든 수달 캐릭터',
  };

  const inner = (slug) => (ART[slug] ? ART[slug]() : '');
  function svg(slug, opts) {
    if (!ART[slug]) return '';
    const label = opts && opts.decorative ? 'aria-hidden="true"' : `role="img" aria-label="${ALT[slug]}"`;
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 200" ${label} focusable="false">${inner(slug)}</svg>`;
  }

  return { svg, inner, ALT, SLUGS: Object.keys(ART) };
});
