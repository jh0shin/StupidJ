# StupidJ · Kotlin 탐색 검증 기록

2026-12-12 · Apple Silicon 16 GiB · macOS · JetBrains Kotlin LSP 271.3588.0 · JDK 25 · Gradle 9.6.0

## 결정과 근거

한 앱에서는 활성 저장소에만 Kotlin 서버를 한 개 두고 같은 저장소의 worktree는 분석 디렉터리를 공유한다. 앱을 열면 기본적으로 가벼운 인덱스를 사용하고 사용자가 ⌘K로 정밀 탐색을 켠다. Gradle import가 빌드 스크립트를 실행할 수 있고 초기에 메모리와 CPU를 많이 쓰기 때문이다. 메모리가 부족하면 ⌘K로 끌 수 있다.

| 확인하고 싶었던 것 | 측정에서 배운 점 | 적용 |
|---|---|---|
| 파일을 전부 다시 파싱해야 하나 | [5개 트리 실험](REPORT.md)에서 추가 14,788개 경로 중 192개만 새로 파싱했다 | 가벼운 모드에서 저장소별 SQLite와 Git blob을 재사용 |
| 같은 이름의 함수를 구분할 수 있나 | 경량 모드는 613개 중 111개에서 복수 후보가 나왔다. [LSP 실험](LSP_REPORT.md)에서는 모두 단일 후보였고 파일명과 함수명이 일치했다 | 정밀 모드에서는 현재 파일 URI와 UTF-16 커서 위치로 정의를 요청한다. 응답이 없을 때 이름만 같은 선언으로 자동 이동하지 않는다 |
| 파일을 복사하기만 해도 되나 | [디스크 알림 실험](measurements/default/disk.log)에서는 전환 18초 뒤에도 이전 행을 반환했다 | 변경 전 didOpen, 변경 후 didChange로 문서를 갱신한다. 삭제 시 디스크에서 제거하고 열린 문서 내용도 비운다 |
| JVM 힙 상한이 실제 메모리인가 | 1152 MiB 힙 설정에도 통합 테스트에서 서버와 Gradle 합산 RSS가 최대 4.38 GiB까지 올라갔다 | 힙 상한과 RSS를 구분하고 여러 서버를 동시에 시작하지 않는다 |

## 앱에 포함한 엔진으로 재측정

[실제 엔진](../Sources/semantic.py)과 [통합 테스트](../Tests/live_lsp.py)는 실험용 클라이언트와 달리 Git 상태와 작업 디렉터리를 읽고 별도 복사본을 만든다. 각 트리의 변경 파일은 Kotlin 140개를 포함한 총 177개다. 아래 시간에는 Git 검사, 변경 복사, LSP 정의 요청과 응답 파일 검증이 들어간다. SwiftUI 렌더링은 제외했다. 매 실행에서 첫 조회 이후 한 서버 PID를 유지했다.

| 실행 | 조회 결과 | 전환 후 정의 응답 | 서버와 Gradle의 최대 합산 RSS |
|---|---|---|---:|
| [1차](measurements/integration/nano-real-1.log) | 669 → 657 → 669 | 6.482초, 12.878초 | 4.07 GiB |
| [2차](measurements/integration/nano-real-2.log) | 669 → 657 → 669 | 14.225초, 1.195초 | 4.38 GiB |
| [3차](measurements/integration/nano-real-3.log) | 669 → 657 → 669 왕복 3회 | 1.107~2.021초, 중앙값 1.183초 | 2.15 GiB |

세 실행에서 **10번의 전환 모두** 예상 파일의 올바른 오버로드 행을 반환했다. 3차는 시작 후 8.34초에 첫 유효 결과가 왔다. 각 실행의 캐시와 서버 준비 상태가 달라 어느 한 번을 일반적인 성능으로 볼 수 없다. 초기에 빈 결과가 오면 테스트는 최대 45회 재시도한다. 실제 앱은 재시도 안내를 표시한다. 이전 실험의 0.90초 중앙값은 변경 목록을 미리 읽어 둔 조건이다. 두 수치를 동일한 지표로 비교하지 않는다.

[측정 파일](measurements/integration/)에서 nano-real은 응답 로그, nano-mem은 약 1초 간격으로 기록한 Unix 시각, PID, RSS(KiB), CPU(%) 순서다. 같은 시각의 RSS를 합해 최댓값을 계산했다. 공유 페이지 중복이 가능하며 StupidJ, Python, OS 캐시는 제외했다.

## 화면에서 직접 검증한 순서

1. ⇧⌘O로 research/lab/analysis를 열고 ⌘O로 AllKeysController.kt를 연다. ⌘K로 이 테스트 저장소의 LSP를 켠다.
2. main에서 67행의 keyService.getDisabledLanguages 호출에 ⌘B를 누르면 KeyService.kt의 단일 인자 선언 669행으로 이동했다. 화면에 표시된 엔진 시간은 1,901 ms였다.
3. 상단 브랜치 메뉴에서 4796ef79를 선택했다. 177개 경로를 899 ms에 동기화했다. 같은 호출의 ⌘B가 728 ms에 657행을 반환했다. ⌘[로 호출부에 돌아왔다. UI의 동기화 응답과 선언 조회는 개별 요청이다.
4. ⌘K로 서버를 끄고 기본 트리로 돌아왔다. 기본 탭과 커서 위치가 복원됐다. 줄 번호 배경이 탭과 본문까지 덮던 문제는 그리기 영역을 제한해 수정하고 다시 확인했다.

## 다시 실행하기

준비된 두 실험용 worktree를 사용한다. 앱에서 해당 저장소의 LSP를 먼저 끈다. 실제 테스트는 Gradle 코드를 실행할 수 있으며 런타임과 Gradle 캐시는 research/lab 안에 있다.

```zsh
cd /Users/junho/Documents/nano-editor
./setup-lsp.sh --tolgee
.venv/bin/python -m unittest discover -s Tests -v
.venv/bin/python -m Tests.tolgee
.venv/bin/python -m Tests.live_lsp
python3 research/summarize.py research/measurements/{default,tuned,idle}
```

다른 Mac에서 실험용 checkout이 없는 경우에만 아래 명령으로 준비한다. 현재 컴퓨터에는 이미 존재한다.

```zsh
git clone --no-checkout https://github.com/tolgee/tolgee-platform.git research/tolgee
git -C research/tolgee checkout --detach 0fcebb9dec4bd82aabe48601dcb076910625a2c7
git clone --no-local research/tolgee research/lab/analysis
git -C research/lab/analysis worktree add --detach ../alt 4796ef790b5e8077870c39614e9706d1d57c448e
```

자동 테스트 8개가 통과했다. 그중 [4개](../Tests/test_semantic.py)는 가짜 LSP와 실제 Git으로 로컬 수정, 파일 추가·삭제·복구, 다른 트리 응답 배제, 빌드 변경 중단, 잠금 및 경로 검사를 수행한다. 실제 JVM 검증은 live_lsp로 따로 실행한다.

## 운영 제약

- 같은 저장소에서 신뢰할 수 있는 worktree끼리만 사용한다. Gradle 설정이나 JDK 선택 관련 파일이 달라지면 서버를 중단한다. 환경 변수, 외부 경로, 사내 의존성 구성의 모든 변화를 자동 판별하지는 못한다.
- 복사본은 Git의 일반 추적 파일과 ignore되지 않은 새 Kotlin·Java 및 일부 빌드 파일을 포함한다. .git, 심볼릭 링크, submodule 내부, ignored 파일, 별도 생성 코드가 필요한 빌드는 실패할 수 있다. 원래 저장소에 종속된 절대 경로나 Git 메타데이터를 요구하는 경우도 마찬가지다.
- 현재 앱은 저장한 Kotlin 코드에서 현재 트리 안에 실재하는 대상만 연다. 라이브러리 소스, 빈 주입 관계 및 생성 코드로의 이동은 보장하지 않는다. 프로토콜 응답의 파일과 행이 일치해도 IntelliJ와 동등한 정확도를 입증한 것은 아니다.
- 종료 시 분석 복사본을 정리하며 비정상 종료 시 ~/Library/Caches/StupidJ/lsp 아래 남을 수 있다. 서버를 끈 뒤 Gradle 데몬이 유휴 종료까지 남을 수 있다. 지속적인 파일 감시나 자동 유휴 종료는 구현하지 않았다.
