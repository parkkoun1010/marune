# 베타 실험 백엔드 설정

`Code.gs`는 새 Apps Script 프로젝트 하나에 넣는 파일 전체예요. 기존 설문 스크립트와는 따로 만들어요. 사이트가 보내는 익명 이벤트는 공개 통합문서에 적고, 베타 신청 이메일과 의견은 비공개 통합문서에 적어요.

운영 중인 수집기는 2026-12-06에 아래 순서대로 만들어 배포했어요. 새로 만들 때도 같은 순서를 따라요.

## 1. 빈 통합문서 두 개 만들기

Google 스프레드시트에서 빈 통합문서를 두 개 만들어요. 탭과 머리글은 3단계의 `setupWorkbooks`가 만들어요.

- 공개 통합문서는 링크가 있는 모든 사용자가 볼 수 있게 공유해요. 이메일과 의견 글은 여기에 오지 않아요.
- 비공개 통합문서는 공유하지 마세요. 베타 신청 이메일과 의견 글이 여기에 쌓여요.

## 2. Apps Script 프로젝트를 만들고 두 속성 넣기

1. script.google.com에서 **새 프로젝트**를 만들어요.
2. 편집기에 있는 `Code.gs` 내용을 모두 지우고, 이 폴더의 `Code.gs` 전체를 붙여 넣은 뒤 저장해요.
3. **프로젝트 설정**의 **스크립트 속성**에 아래 두 속성을 추가해요.

| 속성 | 값 |
| --- | --- |
| `EVENTS_SHEET_ID` | 공개 통합문서 ID |
| `PRIVATE_SHEET_ID` | 비공개 통합문서 ID |

통합문서 ID는 주소에서 `/d/`와 `/edit` 사이에 있는 부분이에요. 두 값은 서로 달라야 해요. ID는 코드나 이 저장소에 적지 않아요.

## 3. `setupWorkbooks` 한 번 실행하기

1. 편집기 위쪽 함수 목록에서 `setupWorkbooks`를 고르고 **실행**을 눌러요.
2. 처음 실행하면 권한을 묻는 화면이 떠요. Google 스프레드시트 권한만 있는지 확인하고 허용해요. 메일이나 Drive 권한이 보이면 멈추고 붙여 넣은 코드를 다시 확인해요.
3. "확인되지 않은 앱" 경고가 나오면 **고급**을 눌러 프로젝트로 이동해요. 내가 만든 스크립트라서 나오는 경고예요.

실행 로그에 탭마다 결과가 나와요. `created`는 탭을 만들고 머리글을 적었다는 뜻이고, `header written`은 비어 있던 탭에 머리글만 적었다는 뜻이에요. `already fine`은 이미 맞아서 그대로 뒀다는 뜻이에요. 다시 실행해도 바뀌는 것은 없어요.

`setupWorkbooks`는 내용이 있는 탭을 고치거나 지우지 않아요. 내용이 있는 탭의 머리글이 다르거나 탭이 다른 통합문서에 있으면, 탭 이름을 담은 오류를 내고 아무것도 쓰지 않아요. 그 탭을 비우거나 옮긴 뒤 다시 실행해요. 새 통합문서에 처음부터 있던 빈 탭(`시트1`)은 그대로 둬도 되고 지워도 돼요.

## 4. 웹 앱으로 배포하기

1. **배포** 메뉴에서 **새 배포**를 누르고 유형을 **웹 앱**으로 골라요.
2. **다음 사용자 인증 정보로 실행**(Execute as)은 **나**(Me)로 골라요.
3. **액세스 권한이 있는 사용자**(Who has access)는 **모든 사용자**(Anyone)로 골라요.
4. 배포가 끝나면 `/exec`로 끝나는 웹 앱 URL을 `web/config.js`의 `ENDPOINT`에 넣어요.

코드를 고친 뒤에는 **배포 관리**에서 기존 배포를 편집하고 버전을 **새 버전**으로 바꿔요. 새 배포를 만들면 URL이 바뀌어요.

## 5. 동작 확인하기

브라우저에서 아래 주소를 열어요. `<URL>` 자리에는 웹 앱 URL을 넣어요.

- `<URL>?route=health&callback=cb`를 열면 `cb({"configured":true})`가 나와야 해요. `false`가 나오면 두 ID를 확인하고 `setupWorkbooks`를 다시 실행해요.
- `<URL>?route=receipt&kind=application&id=00000000-0000-4000-8000-000000000000&callback=cb`를 열면 없는 ID라서 `cb({"ack":false})`가 나와요.
- 사이트에서 신청을 한 번 보낸 뒤, `beta_applications` 탭에 생긴 `application_id`를 `id` 자리에 넣어 열면 `cb({"ack":true})`가 나와요. 신청은 공개 `events` 탭에 같은 ID의 `beta_apply` 행도 있어야 `true`예요. 의견은 `kind=feedback`과 `feedback_id`로 확인해요.

## 6. 한도와 규칙

- 하루 한도는 한국 시간 자정에 다시 열려요. 사이트가 보낸 이벤트 20000행, 신청 300건, 의견 500건까지 받아요. 서버가 쓰는 `beta_apply` 행은 이벤트 하루 한도에 들어가지 않아요.
- 탭 전체 한도는 `events` 300000행, `beta_applications` 5000행, `feedback` 5000행이에요. `events` 탭이 가득 차면 공개 기록과 비공개 기록이 어긋나지 않도록 신청도 받지 않아요.
- 같은 ID로 다시 보낸 기록은 새 행 없이 받았다고 답해요. 한도가 찼어도 마찬가지예요. 다시 보낸 신청의 공개 `beta_apply` 행이 빠져 있으면 그 행만 채워요.
- 같은 브라우저가 같은 동의 버전으로 다시 신청하면 기존 신청을 유지합니다. 출시 알림 신청(`launch-consent-1`)은 기존 베타 신청(`beta-consent-1`)과 별도로 기록합니다. 이메일 중복은 분석 단계에서 처리합니다.
- 시험용 도메인의 이메일은 거부하지 않고 저장한 뒤 `test_email`을 `true`로 적어요. `example.com`, `example.org`, `example.net`과 그 하위 도메인, `.test`, `.invalid`, `.localhost`로 끝나는 도메인이 여기에 들어가요. 시험할 때는 이런 주소를 쓰세요.
- `is_internal`, `is_test`, `webdriver`는 분석에서 뺄 기록을 가리는 표시예요.
- 한 번에 이벤트 50개, 요청 본문 24000자, 의견 글 500자까지 받아요.
- 모든 칸을 텍스트로 적어요. `=`, `+`, `-`, `@`로 시작하는 값 앞에는 `'`를 붙여 수식이 되지 않게 해요.
- `beta_applications`의 `received_at`은 서버가 신청을 받은 시각(UTC, ISO 형식)이에요. `feedback`의 `created_date`에는 한국 날짜만 적어요. 의견 글을 공개 이벤트 시각과 이을 수 없게 하려는 거예요.
- 스크립트 속성에 생기는 `cap_`으로 시작하는 항목은 하루 한도 카운터예요. 지난 날짜 항목은 다음 기록 때 지워져요.
- 이 스크립트는 메일을 보내지 않아요.

## 참고: 통합문서 머리글

`setupWorkbooks`가 아래 머리글을 적어요. 탭 이름과 1행 머리글은 글자 하나까지 같아야 하고, 머리글 오른쪽에 열을 더 두면 안 돼요. 하나라도 다르면 서버가 그 탭에 쓰지 않고 `health`가 `false`를 돌려줘요. 신청은 두 통합문서에 함께 쓰기 때문에 둘 중 하나라도 맞지 않으면 받지 않아요. 머리글 줄은 칸 사이가 탭 문자라서, 손으로 만들 때는 줄을 복사해 A1 칸에 붙여 넣으면 돼요.

공개 통합문서의 탭 `events`:

```text
received_at	event_id	schema_version	name	at	browser_id	session_id	src	is_internal	is_test	webdriver	device	preset	changes	choice	test_email
```

1. `received_at`
2. `event_id`
3. `schema_version`
4. `name`
5. `at`
6. `browser_id`
7. `session_id`
8. `src`
9. `is_internal`
10. `is_test`
11. `webdriver`
12. `device`
13. `preset`
14. `changes`
15. `choice`
16. `test_email`

`events` 탭의 `beta_apply` 행은 서버만 써요. 서버는 신청을 저장할 때 같은 잠금 안에서 이 행을 함께 적고, `event_id`에는 그 신청의 `application_id`를 넣어요. 사이트가 `beta_apply`를 보내면 거부해요.

공개 `events` 탭의 `browser_id`는 원래 ID를 UTF-8로 SHA-256 한 값의 앞 32자(소문자 16진수)예요. 분석할 때는 비공개 `beta_applications` 행의 `browser_id`를 같은 방식으로 해시해 공개 기록과 맞추고 이메일로 합쳐요.

측정 기간이 끝나면 이 폴더의 `Merge.gs`를 같은 Apps Script 프로젝트에 두 번째 스크립트 파일로 추가하고, 편집기에서 `writeMergeGroups`를 한 번 실행해요. 같은 이메일로 신청한 브라우저들의 해시한 `browser_id`를 공개 통합문서의 `merges` 탭(`group_id`, `browser_id`)에 적고, 이메일은 적지 않아요. 다시 실행하면 `merges` 탭의 행만 새로 쓰고, 웹 앱은 다시 배포하지 않아도 돼요. 분석 명령은 `docs/xyz-preregistration.md`의 '기록'에 있어요.

비공개 통합문서의 탭 `beta_applications`:

```text
application_id	received_at	schema_version	email	browser_id	consent_version	is_test	test_email
```

1. `application_id`
2. `received_at`
3. `schema_version`
4. `email`
5. `browser_id`
6. `consent_version`
7. `is_test`
8. `test_email`

비공개 통합문서의 탭 `feedback`:

```text
feedback_id	created_date	schema_version	choice	text	is_test
```

1. `feedback_id`
2. `created_date`
3. `schema_version`
4. `choice` — `general`은 랜딩에서 글만 남긴 의견입니다. 체험 응답 이벤트에는 집계하지 않습니다.
5. `text`
6. `is_test`
