# Marune 웹

공개 사이트의 랜딩, 재계획 데모, 퍼널 계측, iOS 베타 체험 신청, 이전 설문, 실험용 Apps Script 백엔드가 이 폴더에 있어요. 빌드 단계와 외부 의존성은 없어요(HTML, CSS, ES 모듈). 웹 앱은 `app/`과 `core/`에 따로 있어요.

## 실행과 테스트

```
cd web
python3 -m http.server 8000      # http://localhost:8000/
node --test                       # Node 18 이상
```

`node --test`는 엔진 동등성, 데모 계산, 퍼널과 개인정보, 백엔드(가짜 Apps Script 서비스)를 확인해요. 실제 시트나 네트워크에는 아무것도 쓰지 않아요.

`http://localhost:8000/app/`에서 로그인하면 바로 Today가 열리고, 첫 사용 안내가 관리 메뉴에서 평소 시간표, 보호 일정, 카테고리, 프로젝트, 루틴을 차례로 짚어요. 웹 백업 파일은 관리 › 백업에서 불러와요. Plan에서 일·주·월·년 달력을 보고, **+ → 일정 → 기존 항목**으로 할 일이나 루틴에 시간을 잡아요. 보통 주와 재계획 시연은 [저장소 README](../README.md#시연-시나리오)를 참고하세요.

## 설정 (`config.js`, 한 줄씩)

| 이름 | 뜻 |
|---|---|
| `ENDPOINT` | 실험 백엔드 웹 앱 주소. 비어 있으면 페이지는 어디로도 보내지 않아요. |
| `TESTFLIGHT_URL` | 넣으면 베타 영역이 이메일 신청 대신 TestFlight 링크를 보여요. 이 경우 사전 등록한 Z(이메일 신청)를 더 셀 수 없으니 실험이 끝난 뒤에 바꾸세요. |
| `PRODUCTION_HOSTS` | 운영 주소. 다른 주소에서 생긴 기록은 `is_test`가 돼요. |

## 퍼널과 개인정보 (`js/records.js`, `js/funnel.js`, `js/transport.js`)

- 관측 단위는 브라우저예요. 첫 방문 때 localStorage에 무작위 `browser_id`를, 탭마다 sessionStorage에 `session_id`를 만들어요.
- 페이지가 보내는 사건: `visit`, `demo_start`(빠른 선택 이름), `proposal_view`(제안 수), `demo_complete`(제안 수), `feedback_submit`(선택지). 웹 앱은 `track(name)`으로 `app_open`, `app_week_saved`, `app_event_added`, `app_replan_applied`, `app_record_saved`, `app_backup_exported`를 보내요.
- 모든 사건에 `src`(`?src=` 또는 `?utm_source=`), `is_internal`(`?team=1`로 한 번이라도 연 브라우저), `is_test`(운영 주소 밖), `webdriver`(`navigator.webdriver`), `device`(mobile 또는 desktop)가 붙어요. IP, 전체 브라우저 정보, 이메일, 자유 의견은 사건에 넣지 않아요.
- `demo_complete`는 계산된 제안마다 버튼 하나로만 생겨요. 바꿀 것이 있으면 '이대로 바꾸기', 없으면 '그대로 두기'예요.
- `beta_apply`는 페이지가 보내지 않아요. 백엔드가 신청을 비공개 시트에 저장할 때 공개 시트에 함께 적어요. 공개 시트의 `browser_id`는 해시예요(`backend/beta/README.md`).
- 전송은 이전 설문과 같은 방식이에요. `no-cors` POST를 보내고, 신청과 의견은 서버 영수증으로만 성공을 확인해요. 영수증은 쿠키를 싣지 않는 GET으로 읽어요. 예전 JSONP는 Google 계정이 여러 개 로그인된 브라우저에서 오류 페이지를 받아, 저장된 신청도 실패로 보였어요.

## 데모 (`demo/`, `js/main.js`, `js/week-view.js`)

- `demo/preset.js`: 랜딩 데모에 쓰는 학부생의 보통 주와 이번 주 마감, 빠른 선택 일정 세 개예요. 모든 시각은 15분 단위예요.
- `demo/week.js`: 앱의 `readUsualWeek`처럼 보통 주를 이번 주 계획으로 찍고, 새 일정이 덮는 계획을 빼고, 엔진에 줄 블록을 앱과 같은 순서로 만들어요.
- `demo/report.js`: 앱의 '이번 주 맞추기'(`UsualWeekBalanceReport`) 문구와 계산(막대, 빠진 계획, 마감 행, 제안, 못 채운 것)을 옮겼어요.
- 결과는 모두 방문자가 넣은 일정으로 엔진이 계산해요. 미리 써 둔 결과는 없어요.

## 엔진 (`engine/`)

`engine/usual-week-engine.js`는 앱의 `UsualWeekEngine.swift`를 한 줄씩 옮긴 거예요(Swift는 승인된 Python 모형 U0 `final.py`를 옮긴 것). 순서, 동점 처리, 부동소수 계산까지 같게 맞췄어요.

- 같은 결과의 증거: `tests/engine-equivalence.test.mjs`가 무작위 주 500개와 데모 주 48개를, 두 앱 플래그를 끈 상태로 Python 모형의 결과와, 켠 상태(`deadlinesFromNow`, `coverOnce`)로 Swift 엔진의 결과와 비교해요. 제안 하나하나를 모든 필드까지, 단계별 보고와 마지막 주(블록 id 포함)는 해시로 비교해요.
- 다시 만들기(macOS, python3, swiftc 필요): `U0_DIR=<final.py가 있는 폴더> engine/tools/regen-expected.sh`. U0의 원래 장면과 주는 쓰지 않고, `tools/generate-scenarios.mjs`가 만든 주만 써요.
- `engine/apple-pow-flips.js`: Python과 Swift가 부르는 Apple libm `pow(x, 2)`는 비율의 약 0.1%에서 `x * x`와 마지막 비트가 달라요. 거의 같은 두 제안 사이의 선택이 이 비트에 달려 있어서, 15분 단위 비율 중 다른 값 1,425개를 표로 두고 같은 값을 내요(`tools/apple-pow-flips.c`가 만들고 검사해요). 표 없이 돌리면 무작위 주 1,000개 중 12~13개에서 결과가 달라요.

## 앱 화면 (`js/screens.js`)

화면 목록과 이미지 파일 이름은 이 파일 한 곳에만 있어요. 다섯 화면 모두 공개용으로 이름을 바꾼 iOS 시연 데이터에서 찍은 캡처(`assets/app/`)예요. `src`가 없는 항목은 자리 표시로 그려요.

## 이전 설문 (`survey/`)

운영 중인 2분 시간관리 유형 테스트를 옮겼어요(같은 엔드포인트, 같은 기록). 바꾼 것은 둘이에요. 링크 공개 시트에 이메일을 쓰던 예전 관심 등록 양식을 숨기고(입력 안내 문구도 지웠어요) 새 iOS 베타 체험 신청으로 이어 줘요. 응답 영수증은 위와 같이 쿠키 없는 GET으로 읽어요. 예전 공유 링크(`/?type=…`)는 `survey/`로 넘겨요.

## 그 밖

- 글꼴: 제목은 MaruBuri 일부(`assets/fonts/`, SIL OFL 1.1, `subset-maruburi.py`로 다시 만들어요), 본문은 기기 글꼴이에요.
- `_review/`는 검토용 화면 캡처예요. 공개 사이트(`tools/build-site.sh`)와 GitHub 저장소에는 넣지 않아요.
