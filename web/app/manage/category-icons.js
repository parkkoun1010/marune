/* Matches the choices and groups in iOS LifeAreaIconCatalog.swift. */
export const categoryIconGroups = [
  ['공부·일', [
    ['book.closed.fill', '책'],
    ['graduationcap.fill', '학사모'],
    ['pencil', '연필'],
    ['doc.text.fill', '문서'],
    ['briefcase.fill', '서류 가방'],
    ['laptopcomputer', '노트북'],
    ['lightbulb.fill', '전구'],
    ['target', '과녁'],
  ]],
  ['몸·건강', [
    ['figure.run', '달리기'],
    ['dumbbell.fill', '덤벨'],
    ['heart.fill', '하트'],
    ['bed.double.fill', '침대'],
    ['fork.knife', '식사'],
    ['cross.case.fill', '구급상자'],
    ['leaf.fill', '나뭇잎'],
    ['drop.fill', '물방울'],
  ]],
  ['음악·창작', [
    ['music.note', '음표'],
    ['guitars.fill', '기타'],
    ['pianokeys', '피아노'],
    ['mic.fill', '마이크'],
    ['headphones', '헤드폰'],
    ['paintpalette.fill', '팔레트'],
    ['camera.fill', '카메라'],
    ['film.fill', '영화'],
  ]],
  ['생활·관계', [
    ['house.fill', '집'],
    ['person.2.fill', '사람들'],
    ['cart.fill', '장바구니'],
    ['banknote.fill', '돈'],
    ['gift.fill', '선물'],
    ['pawprint.fill', '동물 발자국'],
    ['phone.fill', '전화'],
    ['bubble.left.and.bubble.right.fill', '말풍선'],
  ]],
  ['이동·여가', [
    ['car.fill', '자동차'],
    ['tram.fill', '전철'],
    ['airplane', '비행기'],
    ['gamecontroller.fill', '게임 컨트롤러'],
    ['sportscourt.fill', '경기장'],
    ['cup.and.saucer.fill', '찻잔'],
    ['beach.umbrella.fill', '파라솔'],
    ['sparkles', '반짝임'],
  ]],
  ['기타', [
    ['star.fill', '별'],
    ['flag.fill', '깃발'],
    ['calendar', '달력'],
    ['clock.fill', '시계'],
    ['globe.asia.australia.fill', '지구본'],
    ['tag.fill', '태그'],
    ['folder.fill', '폴더'],
    ['square.grid.2x2.fill', '격자'],
  ]],
];
const iconNames = categoryIconGroups.flatMap(([, choices]) => choices.map(([key]) => key));
const base = (name) => (name.endsWith('.fill') ? name.slice(0, -'.fill'.length) : name);

/**
 * The catalog icon a stored name draws as, or null for a name outside the catalog. An outline icon and its .fill form
 * are one icon, as iOS's LifeAreaIconCatalog.icon(for:) reads them: `paintpalette` is the catalog's `paintpalette.fill`.
 */
export function catalogIcon(name) {
  if (!name) return null;
  return iconNames.find((key) => base(key) === base(name)) ?? null;
}

export function categoryGlyph(icon, size = 20) {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('width', size);
  svg.setAttribute('height', size);
  svg.setAttribute('aria-hidden', 'true');
  svg.setAttribute('fill', 'none');
  svg.setAttribute('stroke', 'currentColor');
  svg.setAttribute('stroke-width', '2');
  svg.setAttribute('stroke-linecap', 'round');
  svg.setAttribute('stroke-linejoin', 'round');
  const use = document.createElementNS(ns, 'use');
  const file = new URL('./category-icons.svg', import.meta.url);
  file.hash = catalogIcon(icon) ?? 'circle';
  use.setAttribute('href', file.href);
  svg.append(use);
  return svg;
}
