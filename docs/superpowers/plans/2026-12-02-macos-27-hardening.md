# macOS 27 중심 개선 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** macOS 27 경로의 알려진 결함 세 가지를 고치고, 성능을 측정으로 판단하며, `main.swift` 분리와 CI로 이후 작업의 기반을 만든다.

**Architecture:** macOS 26 경로는 동결한다(파일 이동과 OS 분기 상수 치환만 허용). 결함 수정은 `MenuBarVisibilitySession`(저널·설정 쓰기), `NativeVisibilityPolicy`(순수 판정), `NativeMenuBarController`(27 경로 조정)에 한정한다. 판정 로직은 순수 함수로 두고 기존 두 테스트 실행 파일에서 검사한다.

**Tech Stack:** Swift(언어 모드 5), AppKit, SwiftUI, Accessibility, CoreGraphics. 새 의존성 없음.

**Spec:** `docs/superpowers/specs/2026-12-02-macos-27-hardening-design.md`

## Global Constraints

- **macOS 26 경로 로직 변경 금지.** 다음 파일은 내용을 바꾸지 않는다: `MenuTransport.swift`, `MenuEventDelivery.swift`, `CursorTransaction.swift`, `CursorMotion.swift`, `FolderAnchorTracking.swift`, `MenuBarMirrorPlacement.swift`, `FoldRecoveryPolicy.swift`, `ReturnPlacement.swift`, `MenuPlacementSettling.swift`, `StatusWindowFingerprint.swift`, `DiscoveryScanPolicy.swift`, `MenuWindowSnapshot.swift`. `AppDelegate` 안의 26 전용 메서드는 Task 2의 이동 외에는 손대지 않는다.
- 새 의존성 없음. `Package.swift`의 `swiftLanguageModes: [.v5]`와 `platforms: [.macOS(.v14)]` 유지.
- 저장 키·경로 불변: `folderIDs.v2`, `layout.v2.completed`, `temporaryPlacements.v1`, `menuBarSettingsFileBookmark.v1`, `~/Library/Application Support/dev.leneu.foldmenu/visibility-session.json`.
- 명령의 `$SCRATCH`는 세션 스크래치 디렉터리, `$LOG`는 `$SCRATCH/foldmenu-trace.log`다. 저장소 안에 임시 파일을 만들지 않는다.
- 실기 단계(🖥 표시)는 사용자의 실제 메뉴바를 조작한다. **시작 전에 사용자에게 알린다.** 전후로 `defaults read dev.leneu.foldmenu folderIDs.v2`와 저널 파일 유무를 확인한다. 다른 앱의 메뉴 명령은 실행하지 않는다(검증 도구는 Escape로 닫는다).
- 관찰하지 않은 동작은 성공으로 적지 않는다. 성능은 측정한 수치만 적고 개선률·배터리 효과를 주장하지 않는다.
- 작업 브랜치는 `improve/macos27-hardening`. push, PR, 태그, 버전 올림은 사용자가 요청할 때만 한다.
- UI 문구는 한국어, 기존 어투(`~했습니다`, `~해 주세요`)를 따른다.
- 테스트는 기존 방식(`precondition` + `print("PASS: …")`, `bash scripts/test.sh`)을 따른다. 새 테스트 프레임워크를 넣지 않는다.

## Review Focus

스펙이 암시하지만 놓치기 쉬운 경우. 각 항목의 검사는 괄호 안 Task에 넣었다.

1. 접힌 상태에서 "메뉴바 설정 파일 허용"을 다시 누른다 → 숨김이 풀리거나 "다른 Fold Menu가 사용 중" 오류가 나면 안 된다. (Task 3, 자기 세션 검사)
2. 0.2.0이 남긴 저널(`rowOwners` 없음)이 있는 채로 새 빌드를 실행한다 → 그대로 복구되어야 한다. (Task 4, 구형 저널 검사)
3. 사용자가 시스템 설정에서 직접 꺼 둔 앱이 선택에 섞여 있다 → 접기는 나머지로 진행하고, 복구 때 그 스위치를 켜지 않는다. (Task 5, `off` 검사)
4. 접을 수 있는 항목이 하나도 없다 → 설정을 쓰지 않고 저널도 만들지 않는다. (Task 5, 빈 결과 검사)
5. 건너뛴 항목을 폴더 패널에서 누른다 → 전체가 펼쳐지면 안 된다. (Task 5, `reveal` 무쓰기 검사와 🖥 확인)

---

## File Structure

| 파일 | 변경 | 책임 |
| --- | --- | --- |
| `Sources/FoldMenu/MenuBarEnvironment.swift` | 생성 | OS 분기 상수, `trace`, `attribute`, 화면 영역 헬퍼, 진단 전역 객체, 실패 파일 경로 |
| `Sources/FoldMenu/MenuStore.swift` | 생성 | `MenuItem`, `MenuStore`, `capturedStatusIcon` |
| `Sources/FoldMenu/FolderViews.swift` | 생성 | `FolderView`, `SettingsView` |
| `Sources/FoldMenu/AppDelegate.swift` | 생성 | `StatusOverlayButton`, `FolderOverlay`, `AppDelegate` |
| `Sources/FoldMenu/main.swift` | 축소 | 명령줄 분기와 앱 실행 |
| `Sources/FoldMenu/MenuBarVisibilityPreferences.swift` | 수정 | `rowOwners` 추가 |
| `Sources/FoldMenu/MenuBarVisibilitySession.swift` | 수정 | 부분 숨김·부분 복구·자기 세션 판별 |
| `Sources/FoldMenu/NativeVisibilityPolicy.swift` | 수정 | `Candidate`, `foldable` 추가 |
| `Sources/FoldMenu/NativeMenuBarController.swift` | 수정 | 건너뛰기, 복구 안내, 단계 기록 |
| `Sources/FoldMenu/MenuOperationDiagnostics.swift` | 수정 | `onRecord` 훅 |
| `Tests/FoldMenuTests/MenuBarVisibilityTests.swift` | 수정 | 세션·설정 검사 |
| `Tests/FoldMenuTests/NativeVisibilityPolicyTests.swift` | 수정 | `foldable` 검사 |
| `Tests/FoldMenuTests/MenuOperationDiagnosticsTests.swift` | 수정 | 훅 검사 |
| `.github/workflows/ci.yml` | 생성 | 테스트·빌드 자동 실행 |
| `docs/evidence/native-hardening-2026-12-02.md` | 생성 | 이 작업의 실기·측정 기록 |

---

### Task 1: macOS 27.2.1 기준선 확인 🖥

코드를 바꾸기 전에 현재 빌드가 이 OS에서 동작하는지 확인한다. 여기서 실패가 나오면 그것이 최우선이다.

**Files:**
- Create: `docs/evidence/native-hardening-2026-12-02.md`

**Interfaces:**
- Produces: 이후 Task가 쓰는 실기 절차(아래 "실기 회귀 절차"). 변수 `LOG`는 스크래치 디렉터리의 trace 파일 경로다.

- [ ] **Step 1: 브랜치 생성과 자동 검사**

```sh
git switch -c improve/macos27-hardening
bash scripts/test.sh    # PASS 19줄
bash scripts/build.sh   # 마지막 줄 "Built: …/dist/Fold Menu.app"
```

- [ ] **Step 2: 사전 상태 기록**

```sh
sw_vers
defaults read dev.leneu.foldmenu folderIDs.v2
ls "$HOME/Library/Application Support/dev.leneu.foldmenu/visibility-session.json"   # 없어야 한다
```

선택 ID 목록과 개수를 증거 문서에 적는다. 저널이 이미 있으면 멈추고 사용자에게 알린다.

- [ ] **Step 3: 실기 회귀 절차 실행** (사용자에게 먼저 알린다)

```sh
open --stderr "$LOG" "dist/Fold Menu.app" --args --trace
sleep 10
swift scripts/inspect-hosted-menu.swift
```

기대: 선택한 번들이 `owner=` 줄에 없고, `owner=dev.leneu.foldmenu`가 화면 수만큼 있다. 저널 파일이 생겼다.

이어서 선택 항목 중 2개에 대해:

```sh
swift scripts/verify-native-visibility.swift "<패널에 보이는 항목 이름>" <bundle-id>
```

기대: 항목마다 `PASS: … real menu …`와 `PASS: … menu dismissed and item hidden again`.

```sh
python3 scripts/verify-native-lifecycle.py    # PASS 7줄
osascript -e 'tell application id "dev.leneu.foldmenu" to quit'
sleep 3
swift scripts/inspect-hosted-menu.swift       # 선택한 번들이 다시 owner= 로 보인다
ls "$HOME/Library/Application Support/dev.leneu.foldmenu/visibility-session.json"   # 없어야 한다
```

- [ ] **Step 4: 결과 기록과 커밋**

증거 문서에 OS 빌드, 선택 개수, 각 명령의 실제 출력 요약을 적는다. 실패한 단계가 있으면 **여기서 멈추고** superpowers:systematic-debugging으로 원인을 먼저 찾는다.

```sh
git add docs/evidence/native-hardening-2026-12-02.md
git commit -m "Record macOS 27.2.1 baseline verification"
```

---

### Task 2: `main.swift`를 책임별 파일로 분리

줄 단위 이동이다. 동작을 바꾸지 않는다.

**Files:**
- Create: `Sources/FoldMenu/MenuBarEnvironment.swift`, `Sources/FoldMenu/MenuStore.swift`, `Sources/FoldMenu/FolderViews.swift`, `Sources/FoldMenu/AppDelegate.swift`
- Modify: `Sources/FoldMenu/main.swift`, `Sources/FoldMenu/MenuSession.swift`

**Interfaces:**
- Produces: `let usesNativeVisibility: Bool` (전역, `MenuBarEnvironment.swift`). 이후 Task는 OS 분기에 이것만 쓴다.

- [ ] **Step 1: 선언을 옮긴다** (기준 커밋 `b8c5487`의 `main.swift` 줄 번호)

| 원래 위치 | 옮길 곳 |
| --- | --- |
| 7 `menuOperationDiagnostics`, 9–34 `trace`·`attribute`·`isInMenuBarStrip`·`activeDisplayBounds` | `MenuBarEnvironment.swift` |
| 36–53 `capturedStatusIcon`·`MenuItem`, 72–240 `MenuStore` | `MenuStore.swift` |
| 242–356 `FolderView`·`SettingsView` | `FolderViews.swift` |
| 55–70 `StatusOverlayButton`·`FolderOverlay`, 358–1550 `AppDelegate` | `AppDelegate.swift` |
| 1552–1582 명령줄 분기 | `main.swift`에 남긴다 |

각 파일에는 실제로 쓰는 `import`만 둔다.

- [ ] **Step 2: OS 분기를 상수 하나로 모은다**

`MenuBarEnvironment.swift`에 추가:

```swift
let usesNativeVisibility = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
```

`ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27` 여섯 곳을 `usesNativeVisibility`로 바꾼다: `MenuStore.captureFolderItems`, `MenuStore.scanNextApplication`, `FolderView`의 `.disabled`, `SettingsView`의 버튼 조건, `MenuSession.pressAndWait`의 `hosted`, 그리고 `AppDelegate`의 `private var usesNativeVisibility` 계산 속성(이 속성은 삭제한다).

`isInMenuBarStrip`의 본문은 `MenuBarGeometry.contains(frame, displays: activeDisplayBounds())` 한 줄로 바꾼다(중복된 화면 목록 조회 제거).

- [ ] **Step 3: 이동이 순수한지 확인**

```sh
swift build -c release 2>&1 | grep -E "error|warning"     # 기존 경고만: CGWindowListCreateImage 1건, ld search path 2건
grep -c "majorVersion >= 27" Sources/FoldMenu/*.swift | grep -v ":0"   # MenuBarEnvironment.swift:1 만
wc -l Sources/FoldMenu/main.swift                          # 40줄 이하
diff <(git show HEAD:Sources/FoldMenu/main.swift | sort) \
     <(cat Sources/FoldMenu/{main,MenuBarEnvironment,MenuStore,FolderViews,AppDelegate}.swift | sort)
```

마지막 `diff`의 차이는 `import` 줄, OS 분기 여섯 줄, `isInMenuBarStrip` 본문, 새 상수 한 줄뿐이어야 한다. 그 밖의 줄이 보이면 이동 중 내용이 바뀐 것이다.

- [ ] **Step 4: 자동 검사와 실기 확인 🖥**

```sh
bash scripts/test.sh && bash scripts/build.sh
```

Task 1 Step 3의 절차에서 메뉴 1개만 확인한다(접힘 → 메뉴 열기·재숨김 → 종료 복구).

- [ ] **Step 5: 커밋**

```sh
git add Sources/FoldMenu
git commit -m "Split main.swift by responsibility; centralize OS branch"
```

---

### Task 3: 결함 A — 파일 권한 부여 후 복구 재시도

**Files:**
- Modify: `Sources/FoldMenu/MenuBarVisibilitySession.swift` (`recoverPreviousSession`), `Sources/FoldMenu/AppDelegate.swift` (`applicationDidFinishLaunching`, `requestNativeMenuBarAccess`)
- Test: `Tests/FoldMenuTests/MenuBarVisibilityTests.swift`

**Interfaces:**
- Produces: `AppDelegate.recoverThenScan()` (private). Task 4가 이 함수 안에서 복구 안내 문구를 표시한다.

- [ ] **Step 1: 실패하는 검사 작성** (`MenuBarVisibilityTests.main()`의 마지막 `print` 앞)

```swift
// 접근이 거부된 복구는 저널을 남기고, 권한을 얻은 뒤 같은 프로세스에서 다시 성공한다.
let exited = Process()
exited.executableURL = URL(fileURLWithPath: "/usr/bin/true")
try exited.run(); exited.waitUntilExit()
final class Gate { var denied = true }
let gate = Gate()
let retryMemory = Memory(try MenuBarVisibilityPreferences.updating(original, changes: ["chosen": false]))
let retryJournal = directory.appendingPathComponent("retry.json")
let retryDriver = MenuBarVisibilityDriver(read: {
    if gate.denied { throw MenuBarVisibilitySession.Failure.noAccess }
    return retryMemory.data
}, write: { retryMemory.data = $0 })
try JSONEncoder().encode(MenuBarVisibilitySession.Record(owner: "previous", pid: exited.processIdentifier,
                                                         originals: ["chosen": true])).write(to: retryJournal)
let retrySession = MenuBarVisibilitySession(journalURL: retryJournal, driver: retryDriver, startRecovery: { _, _, _ in })
do {
    try await retrySession.recoverPreviousSession()
    preconditionFailure("Denied access must not count as recovered")
} catch MenuBarVisibilitySession.Failure.noAccess { }
precondition(FileManager.default.fileExists(atPath: retryJournal.path), "Keep the journal while access is denied")
gate.denied = false
try await retrySession.recoverPreviousSession()
let recovered = try MenuBarVisibilityPreferences.states(retryMemory.data)
precondition(recovered["chosen"] == true)
precondition(!FileManager.default.fileExists(atPath: retryJournal.path))
// 자기 세션의 저널은 "이전 세션"이 아니다. 접힌 채 권한을 다시 부여해도 그대로 둔다.
try await retrySession.hide(["chosen"])
try await retrySession.recoverPreviousSession()
let stillFolded = try MenuBarVisibilityPreferences.states(retryMemory.data)
precondition(stillFolded["chosen"] == false, "Re-granting access while folded must not unfold")
precondition(FileManager.default.fileExists(atPath: retryJournal.path))
try await retrySession.restore()
```

- [ ] **Step 2: 실패 확인**

Run: `bash scripts/test.sh`
Expected: 자기 세션 구간에서 `activeSession` 오류로 `visibility-tests`가 중단된다(앞의 접근 거부 구간은 이미 통과한다).

- [ ] **Step 3: `recoverPreviousSession`에서 자기 세션을 건너뛴다**

저널을 읽은 직후 `record.owner == owner`이면 아무것도 하지 않고 돌아온다. 나머지 판정(다른 PID가 살아 있으면 `activeSession`)은 그대로 둔다.

- [ ] **Step 4: 실행 시 복구 블록을 `recoverThenScan()`으로 묶는다**

`applicationDidFinishLaunching`의 `if let nativeController { Task { … recoverBeforeStartup … startInitialScan … } } else { startInitialScan() }` 블록을 `private func recoverThenScan()`으로 옮기고 그 자리에서 호출한다. `requestNativeMenuBarAccess`의 성공 분기에서 `startInitialScan()` 대신 `recoverThenScan()`을 호출한다.

- [ ] **Step 5: 통과 확인**

Run: `bash scripts/test.sh` → PASS 19줄. `swift build -c release` 성공.

- [ ] **Step 6: 실기 재현 시도 🖥** (사용자와 함께. 파일 선택 창을 사용자가 조작해야 한다)

```sh
defaults export dev.leneu.foldmenu "$SCRATCH/foldmenu-defaults-backup.plist"
open "dist/Fold Menu.app"; sleep 10                      # 접힘 확인
pkill -9 -n -x FoldMenu; pkill -9 -x FoldMenu            # 감시 프로세스 먼저, 그다음 앱
defaults delete dev.leneu.foldmenu menuBarSettingsFileBookmark.v1
open "dist/Fold Menu.app"
```

- 설정 창에 "메뉴바 설정에 접근하지 못했습니다" 메시지가 뜨면 재현된 것이다. 사용자가 **메뉴바 설정 파일 허용**으로 파일을 선택한다. 기대: 재실행 없이 숨겨졌던 항목이 복구된 뒤 다시 접힌다. 오류 메시지가 남지 않는다.
- 메시지 없이 바로 복구되면 이 Mac에서는 접근 거부가 재현되지 않는 것이다. "미재현, 단위 검사만 통과"로 기록한다.
- 어느 쪽이든 북마크가 없어졌으면 사용자가 파일을 다시 허용해 원래 상태로 돌린다. 허용할 수 없으면 앱을 종료하고 `defaults import dev.leneu.foldmenu "$SCRATCH/foldmenu-defaults-backup.plist"`로 되돌린다. 끝난 뒤 저널 유무와 선택 ID를 확인한다.

- [ ] **Step 7: 기록과 커밋**

```sh
git add Sources Tests docs/evidence/native-hardening-2026-12-02.md
git commit -m "Retry previous-session recovery after granting menu-bar file access"
```

---

### Task 4: 결함 B — 설정 행이 사라져도 나머지를 복구

**Files:**
- Modify: `Sources/FoldMenu/MenuBarVisibilityPreferences.swift`, `Sources/FoldMenu/MenuBarVisibilitySession.swift`, `Sources/FoldMenu/NativeMenuBarController.swift`, `Sources/FoldMenu/AppDelegate.swift` (`recoverThenScan`)
- Test: `Tests/FoldMenuTests/MenuBarVisibilityTests.swift`

**Interfaces:**
- Consumes: `AppDelegate.recoverThenScan()` (Task 3).
- Produces:
  - `MenuBarVisibilityPreferences.rowOwners(_ data: Data) throws -> [String: String]` — 각 ID(helper 별칭 포함) → 그 스위치를 가진 행의 번들 ID.
  - `MenuBarVisibilitySession.Record`에 `var rowOwners: [String: String]? = nil` 추가.
  - `@discardableResult func restore() throws -> [String]`, `@discardableResult func recoverPreviousSession() throws -> [String]`, `@discardableResult static func recover(journalURL:driver:expectedOwner:) throws -> [String]` — 반환값은 설정에서 찾지 못해 복구에서 제외한 번들 ID(정렬됨).
  - `NativeMenuBarController.recoverBeforeStartup() async throws -> String` — 사용자 안내 문구, 없으면 `""`.

- [ ] **Step 1: 실패하는 검사 작성** (`MenuBarVisibilityTests.main()`)

```swift
let owners = try MenuBarVisibilityPreferences.rowOwners(docker)
precondition(owners["com.electron.dockerdesktop"] == "com.docker.docker"
             && owners["com.docker.docker"] == "com.docker.docker")

func session(_ memory: Memory, _ name: String) -> (MenuBarVisibilitySession, URL) {
    let url = directory.appendingPathComponent(name)
    let driver = MenuBarVisibilityDriver(read: { memory.data }, write: { memory.data = $0; memory.writes += 1 })
    return (MenuBarVisibilitySession(journalURL: url, driver: driver, startRecovery: { _, _, _ in }), url)
}
// 숨김 중 한 행이 사라지고, 사용자가 다른 앱 스위치를 바꿨다.
let goneMemory = Memory(try domain(row("kept", true) + row("gone", true) + row("other", false)))
let (goneSession, goneJournal) = session(goneMemory, "gone.json")
try await goneSession.hide(["kept", "gone"])
goneMemory.data = try domain(row("kept", false) + row("other", true))
let skipped = try await goneSession.restore()
let goneStates = try MenuBarVisibilityPreferences.states(goneMemory.data)
precondition(skipped == ["gone"], "Report the row that no longer exists")
precondition(goneStates["kept"] == true && goneStates["other"] == true, "Restore what remains; keep concurrent edits")
precondition(!FileManager.default.fileExists(atPath: goneJournal.path), "A vanished row must not block later folds")
// helper 연결만 사라졌고 소유 행은 숨겨진 채 남았다.
let linkMemory = Memory(docker)
let (linkSession, linkJournal) = session(linkMemory, "link.json")
try await linkSession.hide(["com.electron.dockerdesktop"])
linkMemory.data = try domain(row("com.docker.docker", false))
let linkSkipped = try await linkSession.restore()
let linkStates = try MenuBarVisibilityPreferences.states(linkMemory.data)
precondition(linkSkipped.isEmpty)
precondition(linkStates["com.docker.docker"] == true, "Restore the recorded owning row when the helper link is gone")
precondition(!FileManager.default.fileExists(atPath: linkJournal.path))
// 모든 행이 사라졌으면 쓰지 않고 저널만 정리한다.
let emptyMemory = Memory(try domain(row("only", true)))
let (emptySession, emptyJournal) = session(emptyMemory, "empty.json")
try await emptySession.hide(["only"])
emptyMemory.data = try domain(row("unrelated", true))
let writesBefore = emptyMemory.writes
let emptySkipped = try await emptySession.restore()
precondition(emptySkipped == ["only"] && emptyMemory.writes == writesBefore)
precondition(!FileManager.default.fileExists(atPath: emptyJournal.path))
// 0.2.0이 남긴 저널에는 rowOwners가 없다.
let legacy = try JSONDecoder().decode(MenuBarVisibilitySession.Record.self,
                                      from: Data(#"{"owner":"x","pid":1,"originals":{"chosen":true}}"#.utf8))
precondition(legacy.rowOwners == nil && legacy.originals == ["chosen": true])
```

- [ ] **Step 2: 실패 확인**

Run: `bash scripts/test.sh`
Expected: 컴파일 오류(`rowOwners` 없음).

- [ ] **Step 3: `rowOwners` 구현**

`MenuBarVisibilityPreferences.states`와 같은 순회로, 각 행의 `identifiers(_:entry:)` 결과를 그 행의 `identifier(key)`에 대응시킨다. 중복·형식 오류 처리는 `states`와 같다.

- [ ] **Step 4: 세션의 숨김과 복구 변경**

- `Record`에 `var rowOwners: [String: String]? = nil`.
- 첫 `hide`에서 저널을 쓸 때, 같은 읽기 결과로 `rowOwners`를 채운다(대상 번들만).
- `private static func restore(_:at:driver:)`가 `[String]`을 반환한다. 최신 설정을 읽어 저널의 각 키를 ① 같은 키가 있으면 그 키, ② 없고 `rowOwners[키]`가 있으면 그 소유 행, ③ 둘 다 없으면 제외로 나눈다. 대상이 하나라도 있으면 기존대로 `apply(…, forceWrite: true)`, 없으면 쓰지 않는다. 그다음 저널을 지우고 제외 목록을 정렬해 반환한다. 설정 형식을 읽지 못하면 지금처럼 던지고 저널을 남긴다.
- `restore()`, `recoverPreviousSession()`, `recover(journalURL:driver:expectedOwner:)`가 그 값을 그대로 반환한다(`@discardableResult`).

- [ ] **Step 5: 통과 확인**

Run: `bash scripts/test.sh` → PASS 19줄.

- [ ] **Step 6: 제외된 항목을 사용자에게 알린다**

`NativeMenuBarController`에 `private func restoreSession() async throws -> String`을 둔다. `session.restore()`를 호출하고, 제외된 번들을 `managedBundles`에서 빼고(이후 "다시 나타났는지" 확인에서 제외되도록), 제외가 있으면 아래 문구를, 없으면 `""`를 반환한다.

```
시스템 설정에서 찾지 못한 항목 N개는 복구하지 못했습니다. 보이지 않으면 시스템 설정 → 메뉴바에서 켜 주세요.
```

`failOpen`, `restoreLayout`, `restoreForQuit`의 `session.restore()` 호출을 이것으로 바꾸고, 반환된 문구를 그 자리의 `store.message` 뒤에 붙인다(`restoreForQuit`은 `trace`만). `recoverBeforeStartup()`도 같은 문구를 반환하고, `AppDelegate.recoverThenScan()`은 비어 있지 않으면 `store.message`에 넣는다.

- [ ] **Step 7: 빌드와 실기 회귀 🖥**

`bash scripts/build.sh` 후 Task 1 Step 3의 절차 전체. 정상 복구가 그대로인지 본다. 실제 OS가 행을 지우는 상황은 만들 수 없으므로 "행 소실은 단위 검사만 통과"로 기록한다.

- [ ] **Step 8: 커밋**

```sh
git add Sources Tests docs/evidence/native-hardening-2026-12-02.md
git commit -m "Restore remaining switches when a settings row or helper link disappears"
```

---

### Task 5: 결함 C — 접을 수 없는 항목만 건너뛰기

**Files:**
- Modify: `Sources/FoldMenu/NativeVisibilityPolicy.swift`, `Sources/FoldMenu/MenuBarVisibilitySession.swift` (`hide`), `Sources/FoldMenu/NativeMenuBarController.swift` (`collapse`, `activate`), `Sources/FoldMenu/MenuStore.swift`, `Sources/FoldMenu/FolderViews.swift`
- Test: `Tests/FoldMenuTests/NativeVisibilityPolicyTests.swift`, `Tests/FoldMenuTests/MenuBarVisibilityTests.swift`

**Interfaces:**
- Consumes: Task 4의 `restore() -> [String]`.
- Produces:
  - `NativeVisibilityPolicy.Candidate { let id: String; let pid: Int32?; let slotCount: Int; let extrasCount: Int?; let hasSingleHost: Bool }`
  - `NativeVisibilityPolicy.foldable(_ candidates: [Candidate]) -> Set<String>`
  - `@discardableResult func hide(_ bundles: Set<String>, forceWrite: Bool = false) throws -> Set<String>` — 실제로 관리하게 된 번들.
  - `MenuStore.skippedIDs: Set<String>` (`@Published`).

- [ ] **Step 1: 실패하는 정책 검사** (`NativeVisibilityPolicyTests.run()`의 `print` 앞)

```swift
func candidate(_ id: String, pid: Int32?, slots: Int = 1, extras: Int? = 1, single: Bool = true) -> NativeVisibilityPolicy.Candidate {
    .init(id: id, pid: pid, slotCount: slots, extrasCount: extras, hasSingleHost: single)
}
let foldable = NativeVisibilityPolicy.foldable
precondition(foldable([candidate("a:0", pid: 1), candidate("b:0", pid: 2)]) == ["a:0", "b:0"])
precondition(foldable([candidate("a:0", pid: 1), candidate("a:1", pid: 1), candidate("b:0", pid: 2)]) == ["b:0"],
             "Two selected items of one app share one switch; skip both, keep the rest")
precondition(foldable([candidate("a:0", pid: 1, extras: 2), candidate("b:0", pid: 2)]) == ["b:0"],
             "Hiding the app would also hide its unselected item")
precondition(foldable([candidate("a:0", pid: 1, extras: nil)]) == ["a:0"],
             "Hosted apps may not publish AXExtrasMenuBar")
precondition(foldable([candidate("a:0", pid: nil), candidate("b:0", pid: 2, slots: 0),
                       candidate("c:0", pid: 3, single: false)]).isEmpty)
precondition(foldable([]).isEmpty)
```

- [ ] **Step 2: 실패하는 세션 검사** (`MenuBarVisibilityTests.main()`, Task 4의 `session(_:_:)` 헬퍼 사용)

```swift
let mixMemory = Memory(try domain(row("ok", true) + row("off", false)))
let (mixSession, mixJournal) = session(mixMemory, "mix.json")
let managed = try await mixSession.hide(["ok", "off", "norow"])
precondition(managed == ["ok"], "Fold what can be folded")
let mixRecord = try JSONDecoder().decode(MenuBarVisibilitySession.Record.self, from: Data(contentsOf: mixJournal))
precondition(Set(mixRecord.originals.keys) == ["ok"], "Never journal a switch we did not change")
try await mixSession.hide(managed)
do {
    try await mixSession.hide(["ok", "off", "norow"])
    preconditionFailure("Later calls must name exactly the managed set")
} catch MenuBarVisibilitySession.Failure.notManaged { }
let mixWrites = mixMemory.writes
do {
    try await mixSession.reveal("off")
    preconditionFailure("A skipped item is not ours to reveal")
} catch MenuBarVisibilitySession.Failure.notManaged { }
precondition(mixMemory.writes == mixWrites, "Rejecting a skipped item must not write settings")
try await mixSession.restore()
let mixStates = try MenuBarVisibilityPreferences.states(mixMemory.data)
precondition(mixStates["ok"] == true && mixStates["off"] == false, "Never enable a switch the user disabled")
// 접을 수 있는 항목이 없으면 아무것도 쓰지 않고 저널도 만들지 않는다.
let noneWrites = mixMemory.writes
do {
    try await mixSession.hide(["off", "norow"])
    preconditionFailure("Nothing foldable must fail")
} catch MenuBarVisibilitySession.Failure.alreadyDisabled { }
precondition(mixMemory.writes == noneWrites && !FileManager.default.fileExists(atPath: mixJournal.path))
```

기존의 `aliasSession.hide(["unknown"])` → `missingTarget` 검사는 그대로 통과해야 한다.

- [ ] **Step 3: 실패 확인**

Run: `bash scripts/test.sh`
Expected: 컴파일 오류(`Candidate`, `foldable` 없음).

- [ ] **Step 4: `foldable` 구현**

한 후보가 접을 수 있으려면: `pid != nil`, `slotCount > 0`, 같은 `pid`를 가진 다른 후보가 없음, `(extrasCount ?? 1) <= 1`, `hasSingleHost`. 통과한 후보의 `id` 집합을 반환한다.

- [ ] **Step 5: 세션 `hide`가 관리 가능한 번들만 맡는다**

저널이 없을 때: 현재 설정에서 값이 `true`인 번들만 고른다. 고른 것이 없으면 요청 번들이 전부 설정에 없을 때 `MenuBarVisibilityPreferences.Failure.missingTarget`, 그 외에는 `Failure.alreadyDisabled`를 던진다(저널을 쓰기 전). 고른 것만 `originals`와 `rowOwners`에 기록하고 숨긴다. 저널이 있을 때의 동작(키 집합이 다르면 `notManaged`)은 그대로다. 관리하는 번들 집합을 반환한다.

- [ ] **Step 6: 통과 확인**

Run: `bash scripts/test.sh` → PASS 19줄.

- [ ] **Step 7: 컨트롤러와 화면 연결**

`MenuStore`에 `@Published var skippedIDs: Set<String> = []`.

`NativeMenuBarController.collapse()`:
- `store.selected`의 각 항목으로 `Candidate`를 만든다. `pid`는 `AXUIElementGetPid`(실패 시 `nil`), `slotCount`는 `counts[pid] ?? 0`, `extrasCount`는 기존 AX 조회, `hasSingleHost`는 `baseline.singleItems(for:) != nil`. 기존의 항목별 `throw`는 없앤다.
- `foldable` 결과가 비면 `store.message = "접을 수 있는 항목이 없어 펼친 상태를 유지합니다."`로 끝낸다.
- 작업 안에서 `let managed = try await session.hide(bundles)` 후 `managedBundles = managed`, `selectedPIDs = liveManagedPIDs`, `expectedOthers = NativeVisibilityPolicy.counts(baseline.slots, excluding: selectedPIDs.union([getpid()]))`로 다시 계산하고, 번들이 `managed`에 없는 선택 항목의 ID를 `store.skippedIDs`에 넣는다. 그다음 `waitUntilHidden()`.
- 성공 메시지: 건너뛴 것이 없으면 `""`, 있으면 `"접을 수 없는 항목 N개는 메뉴바에 그대로 둡니다."`
- 실행 중인데 스캔에 없는 항목(`missingRunningItem`) 검사는 건드리지 않는다.

`activate(_:)` 맨 앞: 항목의 번들이 `managedBundles`에 없으면 `store.message = "\(item.name)은(는) 접을 수 없어 메뉴바에서 직접 사용해 주세요."`, `showError()`, `return`. `session.reveal`을 호출하지 않는다.

컨트롤러가 `store.collapsed = false`로 만드는 세 곳(`failOpen`, `restoreLayout`, `restoreForQuit`)에서 `store.skippedIDs = []`.

`FolderView`의 항목 버튼: `.disabled(...)` 조건에 `store.skippedIDs.contains(item.id)`를 더하고 `.opacity(store.skippedIDs.contains(item.id) ? 0.35 : 1)`을 붙인다.

- [ ] **Step 8: 빌드와 실기 확인 🖥**

`bash scripts/build.sh` 후 Task 1 Step 3의 절차 전체(정상 접기 회귀).

건너뛰기 실기: `"dist/Fold Menu.app/Contents/MacOS/FoldMenu" --scan-diagnose` 출력에서 인덱스 `[1]`이 있는 앱(메뉴바 항목이 둘 이상)을 찾는다.
- 있으면 사용자와 함께: 편집 모드에서 그 앱의 항목 하나를 폴더 왼쪽에 추가하고 편집을 끝낸다. 기대: 나머지는 숨겨지고, 그 앱은 메뉴바에 남으며, 패널에서 흐리게 보이고, "접을 수 없는 항목 1개…" 메시지가 뜬다. 흐린 항목을 눌러도 다른 항목이 펼쳐지지 않는다. 확인 후 편집으로 원래 선택을 되돌리고 `folderIDs.v2`가 Task 1의 값과 같은지 본다.
- 없으면 "건너뛰기는 단위 검사만 통과"로 기록한다.

- [ ] **Step 9: 커밋**

```sh
git add Sources Tests docs/evidence/native-hardening-2026-12-02.md
git commit -m "Skip unfoldable items instead of aborting the whole fold"
```

---

### Task 6: 27 경로 계측과 측정 기반 판정

**Files:**
- Modify: `Sources/FoldMenu/MenuOperationDiagnostics.swift`, `Sources/FoldMenu/MenuBarEnvironment.swift`, `Sources/FoldMenu/NativeMenuBarController.swift` (`activate`, `validate`), `Sources/FoldMenu/AppDelegate.swift`
- Test: `Tests/FoldMenuTests/MenuOperationDiagnosticsTests.swift`

**Interfaces:**
- Produces:
  - `MenuOperationDiagnostics.onRecord: ((_ stage: String, _ elapsed: TimeInterval) -> Void)?`
  - `let menuFailureFile: URL?` (전역, `MenuBarEnvironment.swift`) — 캐시 디렉터리의 `dev.leneu.foldmenu/last-menu-failure.json`.
  - trace 줄 형식: `stage <이름> <정수>ms`. 메뉴 한 번의 순서: `begin`, `native.revealed`, `native.resolved`, `menu.press`, `menu.opened`, `menu.dismissed`, `native.rehidden`, `native.verified`.

- [ ] **Step 1: 실패하는 검사** (`MenuOperationDiagnosticsTests.run()`의 `print` 앞)

```swift
var hookClock = 100.0
var seen: [(String, TimeInterval)] = []
let hooked = MenuOperationDiagnostics(now: { hookClock })
hooked.onRecord = { seen.append(($0, $1)) }
hooked.record("ignored")
hooked.begin(itemID: "a:0")
hookClock = 100.25
hooked.record("native.revealed")
precondition(seen.map(\.0) == ["begin", "native.revealed"], "Report only stages of a started operation")
precondition(seen[1].1 == 0.25)
```

- [ ] **Step 2: 실패 확인**

Run: `bash scripts/test.sh` → 컴파일 오류(`onRecord` 없음).

- [ ] **Step 3: 훅 구현과 연결**

`record`가 이벤트를 추가한 뒤 `onRecord?(stage, elapsed)`를 부른다. `applicationDidFinishLaunching`에서:

```swift
menuOperationDiagnostics.onRecord = { trace("stage \($0) \(Int(($1 * 1000).rounded()))ms") }
```

`AppDelegate.activate`에 인라인으로 있던 실패 파일 경로를 전역 `menuFailureFile`로 옮기고 그 자리에서 쓴다(26 경로의 동작은 같다).

- [ ] **Step 4: 27 경로에 단계 기록**

`NativeMenuBarController.activate`: 작업 시작에 `menuOperationDiagnostics.begin(itemID: item.id)`, `reveal` 뒤 `native.revealed`, `resolve` 뒤 `native.resolved`, `hide` 뒤 `native.rehidden`, `waitUntilHidden` 뒤 `native.verified`. `defer`에서 `finish()`. `catch`에서 `failOpen` 전에 `try? menuOperationDiagnostics.saveFailure(error, to: menuFailureFile)`(파일이 `nil`이면 생략).

`validate()`: `HostedMenuSnapshot.read()` 전후의 `systemUptime` 차이를 `trace("validate snapshot \(ms)ms")`로 남긴다.

- [ ] **Step 5: 통과 확인**

Run: `bash scripts/test.sh` → PASS 19줄. `bash scripts/build.sh` 성공.

- [ ] **Step 6: 측정 🖥**

```sh
swiftc scripts/verify-native-visibility.swift -o "$SCRATCH/verify"
open --stderr "$LOG" "dist/Fold Menu.app" --args --trace; sleep 10
# 선택 항목 3개 각각에 대해 5회:
for i in 1 2 3 4 5; do "$SCRATCH/verify" "<항목 이름>" <bundle-id>; sleep 2; done
```

단계별 구간:

```sh
grep -o 'stage [a-z.]* [0-9]*ms' "$LOG" | awk '{sub("ms","",$3); if ($2=="begin") prev=0; d[$2]=d[$2]" "($3-prev); prev=$3} END {for (k in d) print k":"d[k]}'
```

각 단계의 15개 값에서 중앙값을 구한다. 이어서:

```sh
D="$HOME/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter"
for i in $(seq 10); do /usr/bin/time -p defaults export "$D" - >/dev/null; done      # real 의 중앙값 = S
top -l 31 -s 2 -pid "$(pgrep -o -x FoldMenu)" -stats cpu,mem                          # 첫 표본 제외 30개 평균 = C
grep -o 'validate snapshot [0-9]*ms' "$LOG"                                           # 중앙값 = V
```

증거 문서에 표로 적는다: 단계별 중앙값, `L_open`(= `native.revealed` + `native.resolved` 구간의 중앙값 합), `S`, `C`, `V`, 메모리, 측정 조건(화면 수, 선택 개수, 전원).

- [ ] **Step 7: 판정**

| 조건 | 조치 |
| --- | --- |
| `C ≥ 1.0%` | `AppDelegate`의 5초 타이머에서 `nativeController.validate()`를 두 번에 한 번만 호출한다(10초 간격). 26 분기는 그대로. 적용 후 Step 6의 유휴 측정을 다시 하고 전후 값을 나란히 적는다. |
| `3·S ≥ 0.3·L_open` 이고 `3·S ≥ 60ms` | **구현하지 않는다.** 수치와 함께 사용자에게 보고한다: 프로세스 내 `CFPreferences`로 바꾸면 프로세스 생성 비용이 사라지지만, 같은 프로세스의 캐시가 "쓰기 후 독립 확인"을 무력화할 수 있어 별도 설계가 필요하다. |
| 둘 다 아님 | 코드를 바꾸지 않는다. "측정 결과 변경 근거 없음"과 수치를 적는다. |

- [ ] **Step 8: 커밋**

```sh
git add Sources Tests docs/evidence/native-hardening-2026-12-02.md
git commit -m "Record native menu stages under --trace; document measured timings"
```

---

### Task 7: CI

**Files:**
- Create: `.github/workflows/ci.yml`

- [ ] **Step 1: 워크플로 작성**

```yaml
name: CI
on:
  push:
    branches: [main]
  pull_request:
jobs:
  test:
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v4
      - run: bash scripts/test.sh
      - run: bash scripts/build.sh
```

`.local-signing/`이 없는 러너에서 `build.sh`는 ad-hoc 서명으로 진행한다.

- [ ] **Step 2: 로컬에서 같은 명령 확인 후 커밋**

```sh
bash scripts/test.sh && bash scripts/build.sh
git add .github/workflows/ci.yml
git commit -m "Run policy tests and release build in CI"
```

- [ ] **Step 3: 원격 실행 확인** (사용자가 push를 승인한 뒤에만)

`gh run watch`로 결과를 본다. 러너 환경 때문에 실패하면 테스트가 아니라 워크플로를 고친다(예: Xcode 버전 지정). 승인 전이면 "CI 원격 실행 미확인"으로 남긴다.

---

### Task 8: 문서 정리와 최종 회귀

**Files:**
- Modify: `CHANGELOG.md`, `README.md`, `docs/project-history-and-architecture.md`, `docs/verification.md`, `docs/evidence/native-hardening-2026-12-02.md`

`docs/releases/v0.2.0.md`는 그 시점의 기록이므로 고치지 않는다.

- [ ] **Step 1: 문서 갱신**

- `CHANGELOG.md`: 맨 위에 `## Unreleased` 절. 고친 결함 세 가지, 구조 분리, CI, 측정 결과(수치와 "변경 없음/있음")를 적는다. 재현하지 못한 실기 항목은 제한으로 적는다.
- `README.md`: 검증 환경에 27.2.1 추가. "같은 앱의 여러 항목은 아직 구분해 숨기지 않습니다" 뒤에 "그런 항목은 건너뛰고 나머지를 접습니다"를 덧붙인다.
- `docs/project-history-and-architecture.md`: 기록 기준 날짜, 4절의 파일 표(분리된 파일 반영), 7절 2번(macOS 27은 0.2.0에서 구현됨, 남은 것은 OS 업데이트마다의 재검증)을 고친다. 진행 순서 표에 2026-12 행을 추가한다.
- `docs/verification.md`: 맨 위의 `Latest repair` / `Optimization follow-up` / `Current follow-up` 세 줄을 "최신 기록" 목록 하나로 합치고 이번 증거 문서를 맨 앞에 둔다. 최종 문서 갱신 날짜를 고친다.

- [ ] **Step 2: 최종 회귀 🖥**

```sh
bash scripts/test.sh && bash scripts/build.sh && git diff --check
```

Task 1 Step 3의 절차 전체를 한 번 더 실행하고, 60초 유휴 뒤 `swift scripts/inspect-hosted-menu.swift`로 숨김이 유지되는지 본다. 끝난 뒤 `folderIDs.v2`가 Task 1의 값과 같은지, 앱 종료 후 저널이 없는지 확인한다.

- [ ] **Step 3: 커밋**

```sh
git add CHANGELOG.md README.md docs
git commit -m "Document macOS 27 hardening and verification scope"
```

완료 후 superpowers:finishing-a-development-branch로 통합 방식을 사용자와 정한다.
