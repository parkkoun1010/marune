# 데이터 저장

이 문서는 iOS 앱이 무엇을 어디에 저장하는지 설명합니다. 웹 데모와 백엔드의 데이터는 `web/`의 문서를 보세요. <!-- TODO(web): web/ 문서 경로를 적기 -->

## 요약

- 앱의 데이터는 기기 안에만 저장됩니다. 계정, 서버, 기기 간 동기화가 없습니다.
- 저장소는 SwiftData입니다. CloudKit은 끕니다(`cloudKitDatabase: .none`).
- 앱 코드에는 네트워크 요청이 없습니다. `URLSession`을 쓰지 않습니다.
- 외부 라이브러리가 없습니다. Apple 프레임워크만 씁니다.
- 기기 위치, 연락처, 기기 식별자는 읽지 않습니다.

## 저장 위치

저장소는 앱 컨테이너의 `Library/Application Support/Marune/Persistence/` 아래에 있습니다.

- `generations/`에는 저장소 세대가 있습니다. 세대마다 SwiftData 파일과 봉인 파일(`generation-seal-v1.json`)이 있습니다.
- `active-store-v1.json`은 지금 쓰는 세대를 가리킵니다. `active-store-v1.previous.json`은 직전 세대를 가리킵니다.
- `checkpoints/`와 `imports/`에는 복원과 이전에 쓰는 사본이 있습니다. `pending-restore-v1.json`은 진행 중인 복원을 기록합니다.

이전 스키마(V6부터 V10까지)의 저장소는 제자리에서 바꾸지 않습니다. 앱이 검사를 거친 새 V11 세대를 만든 뒤 포인터를 옮깁니다. 이전 세대는 그대로 남습니다.

코드: `ios/Marune/AppCore/Persistence/PersistenceController.swift`, `ios/Marune/AppCore/Recovery/Services/StoreGenerationBootstrap.swift`

## 스키마 V11

`MaruneSchemaV11`(`ios/Marune/AppCore/Models/V11/`)은 모델 16개를 저장합니다.

| 모델 | 저장하는 것 |
| --- | --- |
| `LifeArea` | 카테고리: 이름, 순서, 아이콘, 색 |
| `ActivityCategory` | 카테고리 아래 하위 분류: 이름, 순서 |
| `Project` | 프로젝트: 제목, 메모, 목표, 완료 기준, 마감, 상태, 진행 속도, 할 수 있는 시간 |
| `WorkItem` | 할 일: 제목, 메모, 상태, 예상 시간, 마감, 완료 시각, 소속 프로젝트나 카테고리 |
| `Routine` | 루틴: 제목, 메모, 한 회 길이, 주간 목표 횟수, 할 수 있는 시간 |
| `ScheduledBlock` | 달력의 블록(일정, 계획, 메모): 제목, 장소, 시작과 끝, 종일 여부, 고정 여부, 승인 출처, 취소 시각과 이유, 밀어낸 블록 |
| `RoutineOccurrence` | 루틴 한 회: 계획 길이, 찍기 키 |
| `ProjectWorkBlock` | 프로젝트나 할 일의 작업 블록: 제목과 예상 시간의 사본, 찍기 키 |
| `ExecutionRecord` | 실행 기록: 완료, 일부, 못 함, 실제 시작과 끝, 계획 당시의 사본 |
| `ExecutionSession` | 한 기록 안의 실행 구간: 시작과 끝, 길이 |
| `RecurringTimePattern` | 보통 주의 칸과 보호 일정: 요일, 시작, 길이, 처리, 적용 기간, 이동 시간, 가리키는 루틴이나 프로젝트나 할 일 |
| `WeekTarget` | 이번 주에만 바꾼 항목의 분: 주, 항목, 분. 이 빌드에는 표만 있고 값을 쓰는 화면은 없습니다. |
| `ExternalEventLink` | Apple 캘린더에서 복사한 블록의 원본 식별자, 내용 지문, 캘린더 이름 사본 |
| `ImportOrigin` | 복사한 블록이 어느 원본에서 왔는지 |
| `ConfirmedPlanningIntent` | 사용자가 확인한 계획 의도 |
| `PlanningTrustEvent` | 변경 로그: 계획과 일정에 생긴 변경 |

보통 주는 새 표를 만들지 않고 `RecurringTimePattern`에 처리 값 네 개(`usualFixed`, `usualShortenable`, `usualFree`, `usualBuffer`)와 가리키는 대상(`routineID`, `projectID`, `workItemID`)을 더해 저장합니다. 밀려난 계획은 `ScheduledBlock`의 `cancellationReasonRaw`와 `pushedOutByBlockID`로 표시합니다.

## Apple 캘린더

- 사용자가 허락하면 EventKit 전체 접근으로 캘린더 일정을 한 번 읽습니다.
- 읽은 일정은 Marune의 일정으로 복사합니다. 종일 일정은 메모로 복사합니다.
- Apple 캘린더의 원본 일정은 바꾸지 않습니다. 앱 코드에는 EventKit 저장이나 삭제 호출이 없습니다.
- 복사한 뒤 원본에서 바뀐 내용은 읽지 않습니다.

## 알림

사용자가 알림을 켜면 앱이 일정 시작 알림을 로컬 알림(`UserNotifications`)으로 예약합니다. 알림 설정은 `UserDefaults`에 저장하며 백업에 넣지 않습니다.

## 백업과 복원

- 사용자는 백업 화면에서 백업 파일(`.marunebackup` 패키지)을 만듭니다. 이 파일은 공유 시트나 파일 앱으로 내보냅니다.
- 복원은 사용자가 고른 백업 파일로만 합니다. 앱은 복원 전 데이터를 따로 보관합니다.
- 자동 업로드나 외부 전송은 없습니다.

## UserDefaults

`UserDefaults`에는 첫 실행 진행 상태, 알림 설정, 달력 확대 정도, 오늘 화면의 보기 방식을 저장합니다. 일정이나 계획은 저장하지 않습니다.

## 테스트와 시연용 저장소

- UI 테스트 일부는 `-uiTestingInMemoryStore` 인자로 메모리 저장소를 씁니다. 나머지는 시뮬레이터에 설치된 앱의 저장소를 씁니다.
- 시연 데이터 인자 `-usualWeekDemoSeed`는 DEBUG 빌드에서만 동작합니다. 빈 저장소에만 보통 주 예시를 씁니다.
