// The app screens the page shows, in order. This is the only place that names image files: put a capture in
// assets/app/ and set its `src` (and `width`/`height`) to show it; with no `src` the page draws a placeholder.
// Captures must come from the demo seed relabeled for publication, never from a real person's week.
// Wanted: iPhone portrait, dark mode, about 1206 x 2622, the status bar's clock at a plain time.

export const SCREENS = [
  {
    id: 'usual-week',
    caption: '매주 반복하는 평소 시간표',
    wanted: '관리 › 보통 주 편집 화면. 월~일 일곱 칸에 루틴·프로젝트 칸, 자유(꼭 쉬는 시간 표시 포함), 완충이 보이게.',
    src: 'assets/app/usual-week.webp', width: 603, height: 1311,
  },
  {
    id: 'pushed-out',
    caption: '새 일정과 겹친 계획',
    wanted: '+ 일정 저장 직후 "일정을 추가했어요 / 계획 N개가 빠졌어요" 화면, 되돌리기 버튼이 보이게.',
    src: 'assets/app/pushed-out.webp', width: 603, height: 1311,
  },
  {
    id: 'balance-bars',
    caption: '평소 시간표와 이번 주 비교',
    wanted: '이번 주 맞추기 시트 위쪽: 카테고리 막대(흰 줄이 보통 주)와 빠진 계획 목록.',
    src: 'assets/app/balance-bars.webp', width: 603, height: 1311,
  },
  {
    id: 'proposal',
    caption: '마감과 시간 조정안',
    wanted: '이번 주 맞추기 시트 아래쪽: 마감 행, 제안 행(체크), 이번 주에는 못 채워요, 이대로 바꾸기 버튼.',
    src: 'assets/app/proposal.webp', width: 603, height: 1311,
  },
  {
    id: 'applied',
    caption: '조정안을 적용한 이번 주',
    wanted: '이대로 바꾸기 뒤 Plan 카드("…을 넣었어요", 되돌리기)나 바뀐 주간 캘린더.',
    src: 'assets/app/applied.webp', width: 603, height: 1311,
  },
];
