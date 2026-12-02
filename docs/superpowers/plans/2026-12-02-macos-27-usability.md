# macOS 27 사용성 개선 (0.3.0) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 실패 격리, 늦게 켠 앱 자동 접기, 27용 체크 목록 편집, 이유 표시를 하나의 동기화 경로로 구현하고 0.3.0으로 배포한다.

**Architecture:** 세션에 관리 집합 변경(`manage`)을 추가하고, 순수 함수 `NativeVisibilityPolicy.plan`이 선택과 관리 집합의 차이를 계산한다. `NativeMenuBarController.reconcile`이 그 계획을 적용하며 5초 점검·체크 변경·시작 접기가 모두 이를 호출한다.

**Tech Stack:** Swift(언어 모드 5), AppKit, SwiftUI, Accessibility. 새 의존성 없음.

**Spec:** `docs/superpowers/specs/2026-12-02-macos-27-usability-design.md`

## Global Constraints

- macOS 26 경로 로직 불변. 26 전용 파일(이전 계획의 동결 목록)과 `AppDelegate`의 26 분기는 바꾸지 않는다. 공유 코드 변경은 `usesNativeVisibility`로 27에만 적용한다.
- 저장 키·경로 불변: `folderIDs.v2`, `layout.v2.completed`, `menuBarSettingsFileBookmark.v1`, 저널 경로.
- 테스트는 기존 방식(`precondition` + PASS 줄, `bash scripts/test.sh`). 그룹 수 19 유지(새 검사는 기존 그룹 안에).
- 실기 단계는 사용자에게 알린다. 테스트 도구로 터미널 앱(Orca)에서 bare 실행 파일 아이콘을 띄우지 않는다(설정 행 오염).
- UI 문구는 한국어, 기존 어투.

## Review Focus

1. 체크를 빠르게 여러 번 바꾼다 → 작업 중 변경은 끝난 뒤 반영되고 저널과 설정이 어긋나지 않는다.
2. 선택한 앱이 하나도 실행 중이 아닐 때 시작 → 나중에 켜지면 접힌다.
3. macOS가 숨김을 적용하지 않는 앱(Orca 사례) → 그 앱만 빠지고 5초마다 재시도하지 않는다.
4. 접힌 상태에서 모든 체크 해제 → 모두 표시되고 저널이 지워진다.
5. 메뉴 열기 실패 → 나머지는 접힌 채 유지된다.

---

### Task 1: 세션 `manage`

**Files:** Modify `Sources/FoldMenu/MenuBarVisibilitySession.swift`; Test `Tests/FoldMenuTests/MenuBarVisibilityTests.swift`.

**Produces:** `@discardableResult func manage(_ bundles: Set<String>) throws -> Set<String>`.

- [ ] 실패하는 검사: (a) 저널 없이 `manage(["ok","off"])` → `["ok"]`, 저널 키 `["ok"]`; (b) `manage(["ok","b"])`로 추가 → b 숨김, 저널에 b, 쓰기 직전 저널에 b가 있음(드라이버 write에서 확인); (c) `manage(["b"])`로 ok 제거 → ok 켜짐, 저널 키 `["b"]`; (d) `manage([])` → 모두 원래 값, 저널 삭제; (e) 사용자가 끈 스위치는 추가되지 않고 제거 시에도 켜지지 않음; (f) 다른 소유자의 저널이면 `activeSession`.
- [ ] 실패 확인 → 구현(설계의 ①②③ 순서, 제거는 0.2.1 복구 규칙 재사용) → 통과 → 커밋.

### Task 2: 계획 함수와 확인 완화

**Files:** Modify `Sources/FoldMenu/NativeVisibilityPolicy.swift`; Test `Tests/FoldMenuTests/NativeVisibilityPolicyTests.swift`.

**Produces:**
- `struct AppSample { let bundle: String; let pid: Int32; let extrasCount: Int?; let hasSingleHost: Bool }` (보이는 앱만)
- `struct Plan { var add: Set<String>; var remove: Set<String>; var skipped: [String: String] }`
- `static func plan(selected: Set<String>, managed: Set<String>, visible: [AppSample], blocked: [String: Int32]) -> Plan`
- `static let multipleItemsReason`, `switchUnavailableReason`, `notAppliedReason` (설계 문구)
- `hidden()`: 선택하지 않은 앱 슬롯 수 "기준 이상"

- [ ] 실패하는 검사: 추가/제거 계산; 여러 항목(`extrasCount 2` 또는 `hasSingleHost false`) → skipped 이유; 같은 PID로 막힌 앱 제외, PID 바뀌면 다시 add; 이미 관리 중인 앱은 add에 없음; `hidden()`이 다른 앱 추가 슬롯은 허용하고 사라짐은 거부. `Candidate`/`foldable` 검사는 삭제.
- [ ] 실패 확인 → 구현(`Candidate`/`foldable` 제거) → 통과 → 커밋.

### Task 3: 동기화 실행과 실패 격리

**Files:** Modify `Sources/FoldMenu/NativeMenuBarController.swift`, `Sources/FoldMenu/MenuStore.swift`, `Sources/FoldMenu/AppDelegate.swift`.

**Consumes:** Task 1 `manage`, Task 2 `plan`.
**Produces:** `NativeMenuBarController.reconcile()`, `func selectionChanged(unblocking: Set<String>)`; `MenuStore.skippedReasons: [String: String]`(`skippedIDs` 대체).

- [ ] `reconcile()`: MenuBarAgent 표본으로 `AppSample`을 만들고(선택 번들 중 실행 중이며 슬롯이 있는 앱) 계획을 적용한다. 추가 앱의 패널 항목이 없으면 호스트로 만든다. `manage` → 숨김 확인 → 실패 시 아직 보이는 관리 앱을 빼고 `blocked`에 기록 후 재확인 → 그래도 실패하면 전체 펼침. 관리 집합이 비면 `collapsed = false`.
- [ ] `collapse()`는 `reconcile()`을 호출한다. `validate()`: 계획이 비어 있지 않으면 `reconcile()`, 아니면 기존 유지 점검. 5초 타이머는 27에서 펼침 상태에도 `validate()`를 부른다(편집·작업·선택 없음·layout 미완료 제외).
- [ ] `activate` 실패: 관리 집합 다시 숨김 + 확인, 성공 시 접힘 유지와 앱 이름이 든 메시지, 실패 시 전체 펼침.
- [ ] `MenuStore`: 27에서 검색 결과에 없는 선택 항목을 이전 목록에서 유지.
- [ ] 메시지: 건너뛴 앱 이름과 이유, 사라진 행 안내에 앱 이름.
- [ ] 빌드·전체 검사 → 실기(접기, 메뉴 3개, 앱 종료 후 재실행 시 자동 접기, 아무 선택 앱도 안 켜진 채 시작 후 켜기, 메뉴 실패 격리) → 커밋.

### Task 4: 27 체크 목록 설정

**Files:** Modify `Sources/FoldMenu/FolderViews.swift`, `Sources/FoldMenu/AppDelegate.swift`, `Sources/FoldMenu/MenuStore.swift`.

- [ ] `SettingsView`(27): 앱 목록 행(아이콘·이름·체크·보조 문구), 체크 → `MenuStore.setSelected(_:_:)`(저장 포함) → `selectionChanged`. 26 화면은 그대로.
- [ ] 설정 열 때 27에서 `store.refresh()`. 우클릭 "폴더 항목 편집"은 27에서 설정 열기. 빈 폴더 문구 변경.
- [ ] 실기: 체크 추가·해제 시 해당 앱만 숨김/표시, 모두 해제 시 저널 삭제, 실행 중 아닌 앱 표시. 사용자 직접 확인 1회 → 커밋.

### Task 5: 문서·버전·리뷰·릴리스

- [ ] `CHANGELOG`(0.3.0), `README`(27 편집 방법), `docs/releases/v0.3.0.md`, 증거 문서, `Info.plist` 0.3.0 빌드 4.
- [ ] 최종 회귀(테스트·빌드·실기), 새 리뷰어 전체 검토, 지적 반영.
- [ ] `main` 병합, push, CI 확인, 태그 `v0.3.0`, GitHub 프리릴리스(링크는 태그 기준 절대 주소).
