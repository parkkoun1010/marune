# 테스트

이 문서는 iOS 앱의 테스트 대상, 실행 명령, 마지막으로 기록된 결과를 정리합니다. 웹 서비스와 웹 앱의 테스트는 [README](../README.md#웹-실행)를 보세요.

## 테스트 대상

| 대상 | 종류 | 규모 |
| --- | --- | --- |
| `MaruneTests` | 단위 테스트(Swift Testing) | 파일 227개, `@Test` 2,576개 |
| `MaruneUITests` | UI 테스트(XCTest) | 파일 38개, 클래스 37개, 테스트 함수 271개 |
| `MaruneValidationTests` | `MaruneTests`와 같은 소스를 검증용 앱에서 실행 | `MaruneTests`와 같음 |
| `MaruneValidationUITests` | 검증용 앱의 UI 테스트 | 파일 2개 |

규모는 `ios/`의 소스에서 센 값입니다. 다시 세려면 저장소 루트에서 다음을 실행합니다.

```sh
grep -rhoE '^\s*@Test\b' ios/MaruneTests | wc -l
grep -rhoE 'func test[A-Za-z0-9_]+\(' ios/MaruneUITests | wc -l
```

## 재계획 기능의 테스트

단위 테스트:

- `UsualWeekEngineOracleTests`는 엔진이 계산 실험 모형의 출력을 한 줄씩 그대로 만드는지 봅니다.
- `UsualWeekFlowTests`는 찍기, 밀어내기, 적용, 되돌리기, 지난 마감, 꼭 쉬는 시간 안내를 저장소와 함께 봅니다.
- `UsualWeekSlotStoreTests`는 보통 주 칸을 저장소에 쓰는 과정을 봅니다.
- `UsualWeekSlotGuardTests`는 보통 주 칸이 보호 일정으로 읽히지 않는지 봅니다.
- `UsualWeekDemoSeedTests`는 시연 데이터를 봅니다.

UI 테스트:

- `UsualWeekEditorUITests`는 보통 주 편집기를 봅니다.
- `WeekBalanceUITests`는 이번 주 맞추기 시트를 봅니다.
- `DirectAddV1UITests`는 + 일정을 포함한 직접 추가 흐름을 봅니다.
- `UsualWeekDemoJourneyUITests`는 시연 경로 전체를 봅니다. 보통 주 확인, 새 일정, 비율 변화, 제안, 적용, 되돌리기를 차례로 누릅니다.

## 실행 명령

명령은 `ios/`에서 실행합니다. 시뮬레이터 이름은 설치된 기기에 맞게 바꿉니다.

단위 테스트 전체를 실행합니다.

```sh
xcodebuild test -project Marune.xcodeproj -scheme Marune \
	-destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
	-only-testing:MaruneTests
```

재계획 엔진과 흐름만 실행합니다.

```sh
xcodebuild test -project Marune.xcodeproj -scheme Marune \
	-destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
	-only-testing:MaruneTests/UsualWeekEngineOracleTests \
	-only-testing:MaruneTests/UsualWeekFlowTests
```

재계획 UI 테스트 세 클래스를 실행합니다.

```sh
xcodebuild test -project Marune.xcodeproj -scheme Marune \
	-destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
	-only-testing:MaruneUITests/UsualWeekEditorUITests \
	-only-testing:MaruneUITests/WeekBalanceUITests \
	-only-testing:MaruneUITests/DirectAddV1UITests
```

시연 경로 테스트는 앱을 지운 시뮬레이터에서 실행합니다. 시연 데이터는 빈 저장소에만 들어가기 때문입니다. 일요일에는 그 주에 남은 하루가 없어서 이 테스트를 건너뜁니다.

```sh
xcrun simctl boot 'iPhone 17 Pro'
xcrun simctl uninstall booted com.parkgeon.Marune
xcodebuild test -project Marune.xcodeproj -scheme Marune \
	-destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
	-only-testing:MaruneUITests/UsualWeekDemoJourneyUITests
```

`-only-testing` 없이 `xcodebuild test`를 실행하면 단위 테스트와 UI 테스트 271개를 모두 실행합니다. UI 테스트 전체는 오래 걸립니다.

## 마지막으로 기록된 결과

아래 결과는 2026-12-05(토) 저녁 개발 기록에서 옮겼습니다. 시뮬레이터는 iPhone 17 Pro, iOS 26.5이고, Xcode는 27.2입니다.

| 실행 | 결과 |
| --- | --- |
| 단위 테스트 전체 | `Test run with 2576 tests in 258 suites passed after 112.458 seconds.` |
| UI 테스트 세 클래스 | `DirectAddV1UITests` 16개, `UsualWeekEditorUITests` 2개, `WeekBalanceUITests` 2개, 합계 `Executed 20 tests, with 0 failures` |
| 시연 경로 UI 테스트 | `Executed 1 test, with 0 failures`, 640초 |
| 앱 빌드 | `Marune`, `MaruneValidation` 모두 `BUILD SUCCEEDED` |

같은 날 23시 43분에 이 저장소의 `ios/` 사본을 `generic/platform=iOS Simulator`로 빌드했고, `BUILD SUCCEEDED`가 나왔습니다. 그 빌드에서는 테스트를 실행하지 않았습니다.

UI 테스트 271개 전체는 이번 기록에서 실행하지 않았습니다.

<!-- TODO(제출 전): 최종 코드에서 단위 테스트와 시연 경로 테스트를 다시 실행하고 위 표의 숫자와 날짜를 바꾸기 -->
