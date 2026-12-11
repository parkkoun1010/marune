# Marune web app: contract for screens

The web app at `web/app/` is one page with three tabs (Today, Plan, Reflect), 관리, and a `+` button. Google sign-in is required before opening the timetable. Calendar changes are saved in IndexedDB first, then sent to Firestore immediately. The same local transaction records pending work for retry after a failed connection or reload. 관리 → 계정 shows save status and can restore a Firestore snapshot. The public example timetable is available without sign-in. Legacy guest calendars have a separate IndexedDB database and can be imported on first run.

Owners. The Plan agent owns the shared files: `core/`, `app/store.js`, `app/shell.js`, `app/ui.js`, `app/app.css` (shared rules), `app/clock.js`, `app/weeks.js`, `app/track.js`, `app/sw.js`, and `app/plan/`. The manage agent owns `app/manage/`. The reflect agent owns `app/reflect/`. Ask the coordinator for a change to a shared file. Do not edit `web/engine/`, `web/demo/`, `web/js/`, or `web/index.html`.

## Rules

- No build step, no dependencies, plain ES modules. Import with relative paths.
- Keep scheduling local. `app/account.js` handles Firebase sign-in and opt-in cloud snapshots. `app/track.js` sends usage events (see Usage events).
- Never change an object you read from `store.data`. Make a new object and write it with `store.write`.
- Validate where data enters: a form or a backup file. Inside the app, trust the stored shapes below.
- Keep UI copy short in Korean. Use labels and action phrases. Call the user's usual week 보통 주.
- 박건 dislikes AI-looking UI: middle-dot description lines ("30분 · 고정 · 월수금"), bordered chips everywhere, uniformly small text, copy that narrates motion, and small eyebrow labels over sections. Use the shared primitives; they avoid these.

## Stored model

The schema lives in `core/model.js` (its header comment is the source of truth). Times are local wall-clock time:

- A slot or block keeps `start` and `end` in minutes from its day's 00:00, on the 15-minute grid. `days` are 0..6 with Monday as 0.
- An absolute time is a stamp, `'YYYY-MM-DDTHH:MM'`. A date is `'YYYY-MM-DD'`.
- A week runs Monday 00:00 to the next Monday 00:00 and is keyed by its Monday.

`core/time.js` converts between these. Useful helpers: `mondayOf`, `addDays`, `dayKey`, `stamp`, `parseStamp`, `weekMinute`, `clock`, `duration`, `monthDay`, and `DAY_NAMES`.

| Collection | Id field | Shape |
| --- | --- | --- |
| `categories` | `key` | `{ key, name, color '#RRGGBB'\|null, icon?, parent key\|null, sub? true, archived, order, createdAt }`. A row with `parent` is a 세부 카테고리, one level deep; `sub: true` with `parent: null` is a 세부 카테고리 with no 카테고리, as iOS allows. Older backups may omit `icon` and `sub`. |
| `routines` | `key` | `{ key, title, notes, category, project\|null, level 'focus'\|'maintain'\|'rest', strength? 'required'\|'optional'\|null, minutes\|null, weeklyTarget 0..7, minimumCount\|null, availability, archived, order, createdAt }`. `level` is the group in 관리 › 루틴; `level: 'rest'` is 쉼. `strength` makes 집중 반드시 and 유지 여유 (iOS's five levels); a routine without it reads as its `level`. `minutes` is the 한 회 시간 that new slots start from. |
| `projects` | `key` | `{ key, title, notes, category, status 'focus'\|'maintain'\|'hold'\|'done', due 'YYYY-MM-DD'\|null, availability, archived, order, createdAt }` |
| `tasks` | `id` | `{ id, title, notes, project\|null, category\|null, status 'todo'\|'doing'\|'hold'\|'done', critical, estimate\|null, due date\|stamp\|null, doneAt ISO\|null, order, createdAt }`. `category` is used only without a project. A bare-date `due` means the end of that day. |
| `life` (보호 일정) | `id` | `{ id, title, days, start, end, need\|null, from\|null, to\|null, travelBefore, travelAfter, category\|null, project\|null }`. `end` may pass 1440, as for 23:00 to 07:30 sleep. `need` preserves older 유동 records and is null for new entries. `from` and `to` are the dates it is in force. |
| `slots` (보통 주) | `id` | `{ id, item, days, start, end, shortenable, travelBefore?, travelAfter? }`, or `{ id, free: true, days, start, end, rest }`, or `{ id, buffer: true, days, start, end }`, each with `from?` and `to?`, the dates it is in force (absent is no bound; `core/usual.js`). `item` is a routine's or project's key, or a task's id. `rest` is the 꼭 쉬는 시간 at the end of a 자유 slot. |
| `events` (일정) | `id` | `{ id, title, start stamp, end stamp, category\|null, project\|null, location, notes }`. Two 일정 may overlap: a drag on Today's calendar lets one be put over another, as iOS's does (T48). All-day things are 메모. |
| `memos` (메모) | `id` | `{ id, title, start date, end date, category\|null }` |
| `records` (실행 기록) | `id` | `{ id 'rec:<kind>:<ref id>', ref { kind 'block'\|'event', id }, date, status 'done'\|'partial'\|'missed', minutes\|null, task\|null, title, category\|null, item\|null, start, end, at }`. There is one record per block or 일정, so replacing a record overwrites it. `minutes` holds 일부's minutes, or the actual minutes entered for 완료 (null when not entered); 못 함 has none. A record keeps what its block or 일정 was, so it outlives a deleted item. |
| `weeks` | `week` | `{ week, usual { slots }, plans, stampedAt, values? }`. `usual.slots` is the 보통 주 in force that week, days cut and without dates, and it is the week's baseline. `values` holds this week's Plan list choices (`{ routines { key: { level?, count?, minimum? } }, projects { key: { level? } }, tasks { id: { level?, remaining?, setAt? } } }`), written by 계획 세우기 (`app/plan/weekly.js`); a document without it reads as `{}`. |
| `changelog` (변경 기록) | `id` | `{ id, seq, at, kind, summary }` |

Each plan in `weeks[].plans` is `{ id, item, day, start, end, source 'usual'|'deadline'|'balance'|'user', slot|null, task|null, state 'planned'|'pushed'|'removed'|'cancelled', by|null, pinned }`.

- `id` starts with its week's key, so `findPlan(data, id)` finds it.
- `state: 'pushed'` with `by: '<일정 id>'` means that 일정 pushed the plan out.
- `'removed'` means a proposal took the plan back. `'cancelled'` means the user cancelled it.

Labels for the enums are exported from `core/model.js`: `ROUTINE_LEVELS`, `PROJECT_STATUSES`, `TASK_STATUSES`, `RECORD_STATUSES`. Category colors are in `PALETTE`, the eight preset colors in order. New ids come from `newId(prefix)`, and a record's id from `recordId(ref)`.

`settings` is one object outside the collections, and it is not part of a backup: `{ onboarded, firstRun, alerts { event, plan, memo }, todayStyle, homeHintDismissed, calendarZoom }`. `firstRun` was the checkpoint of the Iru conversation the first run no longer has (S3–S22, removed 2026-12-11): settings that carry it keep it, and nothing reads it. The alert values are lead minutes or null. `calendarZoom` is how far two fingers stretched the hours of Today's 일 and 주, 0.55–1.8, as iOS keeps it on the device. For a 메모, the alert value is `'sameDay9'`, `'dayBefore9'`, or null.

Change log kinds: `baseline` (계획 기준 변경), `target` (목표 변경), `schedule` (일정 직접 변경), `record` (실행 결과 기록), `estimate` (예상 시간 조정), `apply` (계획 적용), `restore` (백업 복원), and `undo` (되돌리기). The store writes `restore` and `undo` itself. A summary is one short Korean sentence.

## Store API (`app/store.js`)

```js
import { store } from '../store.js';

store.data                 // { categories: [...], routines: [...], ..., weeks: [...], changelog: [...] }; read-only
store.settings             // read-only
store.find('tasks', id)    // one doc by id (key for categories, routines, projects; week for weeks)

await store.write(patch, { undo: '할 일 삭제', log: { kind: 'baseline', summary: '할 일을 지웠어요' } })
// patch = { put: { tasks: [doc, ...] }, remove: { tasks: [id, ...] } }, written in one transaction.
// undo: a label to make the change undoable. log: one 변경 기록 entry, written in the same transaction.
// settings: a settings patch, written in the same transaction.
// Writes, undo, restore, reset, and setSettings run one at a time in call order, each on the data the last one left.

store.lastUndo()           // { label, at, problem } or null. problem: null, 'changed' (changed since), or 'recorded'.
await store.undo()         // { ok: true, label } or { ok: false, reason }
await store.setSettings({ todayStyle: 'list' })
const off = store.subscribe(({ collections }) => { ... })   // runs after every write, here or in another tab
store.backup()             // { text, filename }: everything but the settings, as JSON
await store.restore(text)  // { ok: true } or { ok: false, error }. The file is checked whole first; nothing changes on error.
await store.reset()        // clears the local calendar and saves a recovery copy in the same transaction
store.hasResetBackup       // true if this browser has a recovery copy for the current account
await store.readResetBackup() // backup text, or null
```

After a reset, 관리 → 백업 can open the recovery copy for review and restore. Automatic account restore skips a calendar with a local recovery copy so the user can choose what to restore.

As iOS, no data changes while a restore waits for the next open (`store.restorePending`) or after 관리 → 백업's diagnosis found data that needs recovery (`store.safeMode`, for that session): `write`, `completeSetup` and `reset` reject, `undo` and `restore` resolve `{ ok: false, … }`, and the window gets a `marune-blocked` event, which the app shows as 지금은 데이터를 바꿀 수 없어요. `setSettings` still works.

Pure helpers that return patches or values live in `core/`. A screen should call one of these, not write the same logic again:

- `core/week.js`
  - `saveEvent(data, event, nowStamp, { keep })` returns `{ patch, pushed, restored }`, or `{ error: 'overlap', with }` when another 일정 is in the way. Plans in `keep` stay planned beside it, as + 일정's 그대로 두기 leaves them.
  - `deleteEvent(data, id, nowStamp)` returns `{ patch, restored }`.
  - `lifeUnder(data, event)` lists the 보호 일정 under an 일정 as iOS lines them, such as `'수업 09:00–12:00'`, `'수업 이동 08:30–09:00'` and `'수면 23:00–07:00'`, by time and once each, so the screen can ask once (RP-03). It leaves out a 유동 one.
  - `dayItems(data, date)` lists the plans and 일정 of a day by time, for Today.
  - `makeRecord(data, ref, status, minutes)` builds a record with its snapshot.
  - `findPlan(data, id)` finds a plan and its week.
  - `readWeek(data, doc, nowMinute)` reads a week the way the engine does.
  - `recordedMinutes(record)` counts a record: 완료 counts its entered minutes or else the plan's length, 일부 its minutes, and 못 함 nothing.
- `core/replan.js`: `makeReport(read)` words the 이번 주 맞추기 proposal, and `applyReport(data, doc, read, report)` applies it.
- `core/patch.js`: `applyPatch(data, patch)` returns the data a patch would produce, so a screen can check before it writes.
- `app/weeks.js`: `ensureWeek(week)` stamps this week only, at start and on each return to the app, adding what the 보통 주 gives that the week lacks (iOS's stampUsualWeek). `core/manual-plan.js` handles direct placement, conflict checks, and moves between calendar weeks.
- `app/clock.js`: `now()` returns the time the app runs at. Always use it, never `new Date()` for "now". `?now=2026-12-07T07:00` in the address runs the app as if it were then.

## Joining the shell (`app/shell.js`)

Each folder's `index.js` is loaded once at start. `app/plan/index.js`, `app/manage/index.js`, and `app/reflect/index.js` register their parts there. A folder that does not exist yet is skipped.

```js
import { registerTab, registerManage, registerAdd, go } from '../shell.js';

registerTab('today', { render({ header, root }) { ... } })   // 'today' | 'plan' | 'reflect'
registerManage({ id: 'routines', title: '루틴', order: 50, open() { openSheet({ title: '루틴', full: true, render }) } })
registerAdd({ id: 'task', title: '할 일', detail: '한 번 하면 끝나는 일', icon: 'task', order: 30, open(onBack) { ... } })
registerOpen('task', (id) => { ... })                         // how to open one kind of thing, from anywhere
openItem('usualWeek')                                         // opens it; false when no opener is registered
openItem('event', null, { date: '2026-12-09', start: 1080 })  // a new 일정 at that time; options go to the opener
refresh()                                                     // draws the current tab again, keeping the scroll
go('plan')                                                    // switch tabs
openAdd()                                                     // the + menu, as + 일정's 하나 더 추가 opens it
```

Openers, by kind and owner:

| Kind | Opens | Owner |
| --- | --- | --- |
| `usualWeek` | 평소 시간표 (iOS's 보통 주), the recurring timetable editor | Plan |
| `event` | an 일정 by id, or a new one with no id | Plan |
| `memo` | a 메모 by id, or a new one with no id | Plan |
| `plan` | a plan block by id | Plan |
| `balance` | 이번 주 맞추기 over Plan, for this week only | Plan |
| `calendarDate` | open the selected date in Today's day view | Plan |
| `task`, `project`, `routine`, `category` | that item's detail by id, or a new one with no id | manage |
| `lastWeek` | last week's 돌아보기 | reflect |

The address may carry `?tab=today|plan|reflect` to open on a tab. Today is the default and the destination after first run. The Iru icon can resume from the last skipped step or restart the guide. The pause is saved per account in the browser. `?guide=setup` starts from the beginning. `?guide=reset` also re-enables the one-time Iru hint.

- `render({ header, root })` draws one tab. `header` is the title side of the top bar: put a `h('h1', { class: 'title' }, '…')` there and any small controls. `root` is the page. The shell clears both before each call and calls `render` again after every store change, keeping the scroll position. Keep `render` fast and free of side effects; write only in event handlers.
- Today owns the day, week, month, and year views, date navigation and search. Plan owns the current-week summary and review.
- The top bar has 관리, Iru, and 의견 남기기 on the left and `+` on the right. Feedback uses the existing site endpoint with the `general` choice. `app/manage/menu.js` opens a management screen with a leading back button, trailing `+`, and the tab bar. A group with no header comes first, with 평소 시간표 third after 카테고리 and 보호 일정 as on iOS, followed by 캘린더, 백업과 기록, and 웹 설정. Each menu button is an icon and a name, as on iOS. The six `+` choices follow iOS, with 보호 일정 below a divider. `이전` in the editor returns to the same menu choice.
- Plan opens 이번 주 맞추기 from its summary card. All suggestions start selected. The bars and applicable deadline statuses reflect the selection, which keeps dependent changes together. Applying closes the review and gives Plan a card that can undo the associated write. Canceling makes no calendar change.
- The first app visit in a browser opens the optional iOS launch-signup dialog. It shares the landing form's consent and submission logic. The close icon and Escape leave the app available. The coach starts after the dialog closes.
- First run: a calendar that is not set up and that the account did not fill is set up at once and opens on Today, which highlights the real management controls. There is no first screen. The separate `클릭!` bubble points to the next control. Each step limits interaction to its target, relevant actions in the current screen, and guide actions. In 보호 일정, `카테고리로` appears after the first successful save, and `나중에 추가` is available before saving. The first dismissal points out the Iru replay control. `초기 설정 한 번에 입력` saves its setup patch and the completion flag in one transaction. The sample path opens the landing demo and keeps the example week separate from the app database.
- New 보호 일정 starts with every day selected. The editor also offers weekdays, weekends and individual days. Open an existing entry to edit it from 관리 or Today's timeline or list.
- 평소 시간표 holds slots only; 보호 일정 are made in 관리 › 보호 일정. A change of a slot asks 이번 주부터 or 다음 주부터, and 이번 주부터 fills the rest of this week again in the same write. Free and buffer blocks are optional. A 자유 slot keeps all of its time or none, and an older one that keeps only its last minutes keeps them until 꼭 쉬는 시간 is set again.

## Shared UI (`app/ui.js`, `app/app.css`)

Build every screen from these so the app reads as one:

- `h(tag, props, ...children)` makes an element. Props are `class`, `text`, `style`, `data`, and `on<event>`; anything else is set as an attribute.
- `button(label, onClick, { kind, wide, small })` makes a button. `kind` is one of:
  - `'primary'`: amber, the screen's main action.
  - `'decide'`: lavender, applying a proposal.
  - `'quiet'`
  - `'danger'`
  - `'plain'`: a text button.
- `iconButton(icon, label, onClick)` makes a round icon button. The icons are `plus`, `gear`, `undo`, `close`, `back`, `next`, `today`, `plan`, `reflect`, and `check`.
- `row({ title, detail, trailing, color, onClick, muted })` makes one list row. `color` draws a thin category bar. Put the second fact in `detail` as its own line; do not join facts with middle dots.
- `section(title, ...rows)` makes a titled group. The title is a real heading (19px), not a small gray label.
- `emptyState(text, action)` is what an empty list shows.
- Forms:
  - `field(label, control, { hint })` wraps any control with a label. A text box, select, or text area sits in a `<label>`. A group of buttons, such as `segmented`, `daysPicker`, or a stepper, becomes `role="group"` named by the label, so its buttons keep their own names.
  - `textInput({ value, placeholder, max, onInput })` is a text box.
  - `timeSelect({ value, from, to, step, onChange })` has separate scroll and keyboard controls for hours and minutes. It emits minutes from midnight, preserves existing off-grid values and honors ranges such as an allowed 24:00 end.
  - `durationSelect({ value, min, max, step, none, onChange })` picks a length.
  - `dateInput({ value, min, onChange })` picks a date.
  - `daysPicker({ value, onChange })` picks days, Monday first.
  - `segmented({ options, value, onChange })` picks one of a few options.
  - `errorLine()` shows an error with `.show(text)`.
  - Wrap a form in `h('div', { class: 'form' }, ...)`. Use `h('div', { class: 'pair' }, a, b)` for two controls side by side.
- `openSheet({ title, render(body, close, api), full, onClose, onBack })` opens a bottom sheet. `full: true` makes it cover the screen, for editors and lists. It returns `{ close, refresh, setTitle, setBack }`, and sheets stack. With `onBack`, the bar's button reads 이전, and it closes the sheet and runs `onBack`. `setBack(run)` makes that button read 이전 and run `run` in place of closing, as + 일정's question goes back to its form. `setBack(null)` restores it. Esc and the backdrop still close the sheet, and so does a finger's swipe down once its body is at the top, as an iOS sheet; a sheet pushed into a tab does not swipe. Give anything in a sheet that drags up or down by itself `touch-action: none`, or the swipe moves the sheet.
- `ask({ title, text, confirm, cancel, danger })` asks one yes-or-no question and resolves to true or false. Use it before a delete. `cancel: null` leaves only `confirm`, as an alert. The text keeps its line breaks.
- `toast(text, { label, run })` shows a message for 2.5 seconds at the top, with an optional action.
- `notice(text, undo)` is Today's calendar notice, as iOS's: 6 seconds at the bottom, with 되돌리기 when `undo` is given. `endNotice()` takes it away.
- Helpers:
  - `josa(word, '을/를')` picks the particle, for example `${title}${josa(title, '을/를')}`.
  - `download(text, filename)` saves a file.
  - `over(color, strength)` returns a category color over midnight: 0.80 for project blocks and 0.52 for routine blocks.
  - `durationText(minutes)`
- CSS classes for text: `.title` is a serif tab title. `.subtitle`, `.note`, and `.warn` are 15px. `.error` is for errors. Body text is 17px. Use 15px and 17px; keep text smaller than 15px out of everything but dense calendar grids.

Put a screen's own styles in its folder, as `app/<folder>/<name>.css`, and load it with a `<link>` the module adds once. A rule other screens need goes to the coordinator for `app.css`.

## Usage events

`import { track } from '../track.js'` and call `track('app_record_saved')` and so on. The allowed names are `app_open`, `app_week_saved`, `app_event_added`, `app_replan_applied`, `app_record_saved`, and `app_backup_exported`. Each event carries only its name and the visit's ids. Never pass titles, times, or categories.

| Event | Sent by |
| --- | --- |
| `app_open` | the shell |
| `app_week_saved` | the Plan agent (보통 주 editor) |
| `app_event_added` | the Plan agent |
| `app_replan_applied` | the Plan agent |
| `app_record_saved` | the reflect agent |
| `app_backup_exported` | the manage agent |

## Tests

Node tests for `core/` live in `web/tests/core-*.test.mjs`. Run them from `web/` with `node --test`. A screen's logic that can be pure belongs in `core/` with a test. Ask the coordinator first, since `core/` is shared.
