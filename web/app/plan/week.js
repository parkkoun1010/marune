// The Plan tab, as iOS u1's MarunePlanView: Plan, this week's 맞추기 card (with a 보통 주), 시간 잡기's Iru line, 겹치는
// 계획 (without one), 시간 잡기's card, then 계획 세우기 (weekly.js). The week is stamped from the 보통 주 on its own
// (app/weeks.js).

import { mondayOf, nowIn } from '../../core/time.js';
import { now } from '../clock.js';
import { store } from '../store.js';
import { h } from '../ui.js';
import { weekReport } from './plan.js';
import { renderBalanceCard } from './replan.js';
import { requestCards } from './request.js';
import { adjustmentCard, renderPlanning } from './weekly.js';

export function renderPlan({ root }) {
  const data = store.data;
  const today = now();
  const week = mondayOf(today);
  const doc = store.find('weeks', week);
  root.append(h('h1', { class: 'display-title plan-title' }, 'Plan'));

  const minute = nowIn(week, today);
  const report = doc?.usual.slots.length ? weekReport(data, doc, minute) : null;
  if (report) root.append(renderBalanceCard(data, week, report));
  // iOS's rootCards: 시간 잡기's Iru line, the card of plans that overlap (the week's card stands for it), then 시간
  // 잡기's card.
  const cards = requestCards();
  const iru = cards.filter((card) => card.dataset.requestCard === 'iru');
  root.append(...iru);
  const adjust = report ? null : adjustmentCard();
  if (adjust) root.append(adjust);
  root.append(...cards.filter((card) => !iru.includes(card)));
  renderPlanning(root);
}
