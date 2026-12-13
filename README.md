# StupidJ

macOS 14 이상에서 사용하는 개인용 Kotlin 리뷰 에디터. SwiftUI와 AppKit으로 화면을 구성하고, 요청할 때만 로컬 Python 도우미가 Git CLI, SQLite, Tree-sitter를 실행한다. 회사 소스 업로드나 외부 분석 서비스 연결은 없다. Git 훅이나 Gradle 스크립트는 별도로 실행될 수 있으므로 신뢰하는 저장소를 사용한다.

## 실행

Finder에서 StupidJ.app을 연다. 현재 빌드는 이 폴더의 .venv를 참조한다. 프로젝트 폴더를 이동했거나 앱을 다시 빌드하려면 Xcode와 Python 3.9가 있는 Mac의 zsh에서 아래 명령을 실행한다.

```zsh
cd /path/to/StupidJ
./build.sh
open "StupidJ.app"
```

## 프로젝트 탭

File → Open Project 또는 상단 프로젝트 이름을 눌러 저장소를 연다. 빈 창에서는 첫 프로젝트를 열고, 이후에는 macOS 창 탭을 추가한다. 이미 열린 저장소를 선택하면 해당 탭으로 이동한다. 프로젝트마다 파일 탭, 편집 중인 내용, 탐색 기록과 Kotlin LSP 설정을 따로 유지한다.

- ⇧⌘[ / ⇧⌘]로 이전·다음 프로젝트 탭으로 이동한다.
- ⌘W로 파일을 닫고 ⇧⌘W로 프로젝트를 닫는다.
- 탭을 밖으로 드래그해 창을 분리하고 Window 메뉴의 Merge All Windows로 다시 합친다.
- ⌘Q로 종료하면 다음 실행 때 열려 있던 프로젝트와 선택한 탭을 복원한다. 분리한 창은 한 창으로 모인다. 직접 닫은 프로젝트는 복원하지 않는다. 실행 인자로 경로를 지정하면 해당 프로젝트만 연다.

## Kotlin 정밀 탐색

기본 서버는 Rust로 작성된 [kotlin-analyzer 1.3.0](https://github.com/bash-spbu/kotlin-analyzer/tree/v1.3.0)이다. Kotlin 프로젝트를 열 때 확인 없이 LSP가 자동 시작된다. Gradle 스크립트가 실행될 수 있으므로 신뢰하는 저장소만 연다. ⌘K로 현재 프로젝트 창에서 일시적으로 끌 수 있고 다시 열면 자동 시작된다. 회색은 꺼짐, 주황은 요청 중, 초록은 서버 연결 상태다. 초기 로딩 중 ⌘B 결과가 비면 초기화 후 최대 12초 구간에서 자동 재조회한다. 상태 표시의 partial build model은 일부 빌드 정보를 가져오지 못해 외부 타입이나 의존성 탐색이 불완전할 수 있다는 뜻이다. ⌘K로 끄면 가벼운 탐색으로 돌아온다.

현재 Mac에는 의존성이 준비돼 있다. Apple Silicon에서 새로 구성할 때는 ./setup-lsp.sh로 서버와 JDK 25를 설치한다. Tolgee 검증에는 ./setup-lsp.sh --tolgee를 사용한다. 앱이 research/lab의 런타임과 별도 Gradle 캐시를 참조하므로 이 폴더를 삭제하지 않는다. 다른 JDK는 앱을 시작하는 환경의 NANO_JAVA_HOME으로 지정한다.

기존 JetBrains 서버로 비교할 때는 앱을 완전히 종료한 뒤 프로젝트 루트에서 다음을 실행한다. 기본 서버로 돌아갈 때는 앱을 종료하고 Finder로 다시 연다.

```zsh
NANO_KOTLIN_SERVER=jetbrains ./setup-lsp.sh
NANO_KOTLIN_SERVER=jetbrains "StupidJ.app/Contents/MacOS/StupidJ"
```

[현재 서버의 worktree 일괄 갱신과 통합 측정](research/RUST_LSP_REPORT.md#stupidj-통합-결과)

Kotlin LSP의 초기 복사와 반복 조회 변경 검사는 Rust 도우미가 가속한다. 빌드 시 PATH의 rustc 또는 research/lab/rust의 로컬 도구를 사용하며, 둘 다 없으면 Python과 Git으로 동작한다. [이전 JetBrains 구간별 성능 측정과 재현 방법](research/LSP_PERFORMANCE.md)

[검증 결과·제약·재현 방법](research/INTEGRATION.md) · [기존 경량 인덱스 실험](research/REPORT.md) · [LSP 실험](research/LSP_REPORT.md)

## 리뷰와 수정

- 왼쪽 아이콘으로 Project, Find, Git을 전환한다. 같은 아이콘을 다시 누르면 접힌다. Project 상단의 조준점은 열린 파일을 표시하고 옆 버튼은 폴더를 접는다. 탭마다 닫기 버튼이 있고 하단에 현재 경로와 줄 번호가 표시된다.

- ⌘−와 ⌘=로 편집기와 사이드바 등 작업 화면 전체를 10%씩 축소·확대한다(70~150%). ⌘0으로 100%로 돌아간다. 배율은 재실행 후에도 유지된다.
- File → Open Project로 Git 저장소 루트를 선택한다. 왼쪽 상단 메뉴에서 기존 worktree를 전환한다. 외부 checkout이나 worktree 생성 후 ⌘R로 갱신한다. 트리별 탭과 선택 위치를 저장하며 이동 기록은 전환 시 초기화한다.
- ⌘1로 프로젝트 트리를, ⌘9로 Git 패널을 열고 닫는다.
- ⇧⌘O 또는 ⌘P로 파일을 찾는다. 여러 단어를 공백으로 구분한다. ⇧⌘F는 선택한 텍스트로 현재 worktree에서 검색하며 입력할 때마다 첫 200건을 보여준다. 팝업에서는 ↑↓로 선택하고 Return으로 열거나 Esc로 닫는다.
- Tolgee에서 AnnouncementController.kt 38행의 isAnnouncementExpired에 커서를 놓고 ⌘B를 누르면 AnnouncementService.kt 46행으로 이동한다. 복수 후보는 커서 옆 팝업에서 시그니처와 경로를 확인하고 선택한다. ⌘[와 ⌘]로 이동하고 ⌘W로 탭을 닫는다.
- ⌘S로 UTF-8 파일을 저장한다. 4 MB 이상 파일, 심볼릭 링크, 바이너리는 편집 대상에서 제외한다. 미저장 변경은 이동 전에 저장하거나 폐기해야 한다. 디스크 변경이 감지되면 저장을 차단하므로 편집 내용을 별도로 복사하고 새로고침한다.
- Git에서 기준 브랜치를 선택해 공통 조상에서 HEAD까지의 diff를 읽는다. 로컬 파일 옆 Diff는 staged와 unstaged 변경을 보여준다. … 메뉴에서 파일 단위로 stage/unstage하고 Git actions에서 전체 staged 커밋, HEAD 되돌리기, 현재 브랜치 및 현재 파일 이름 변경을 실행한다. 파일 변경은 git mv이며 코드 참조는 수정하지 않는다. 되돌리기는 깨끗한 트리에서 부모가 하나인 최신 커밋만 지원한다.
- ktlint는 실행 가능한 gradlew가 있으면 ./gradlew ktlintCheck를, 없으면 PATH의 ktlint를 실행한다. 확인 후 실행하고 종료 시 로그 마지막 512 KB를 보여준다. Terminal은 현재 worktree에서 macOS 터미널을 연다.

## 한계와 검증

경량 모드의 타입 해석은 소스 선언과 명시적 타입, import를 이용한 추정이다. 단일 후보도 오답일 수 있다. 컴파일러 기반 해석, 의존성 소스, 생성 코드, 상속 및 확장 함수의 정밀 분석은 지원하지 않는다. 구문 강조는 정규식 기반이다. 인덱스는 ~/Library/Caches/StupidJ에 저장하며 트리별 파일 목록과 Git 상태를 매 탐색 시 재확인한다. 지속적인 파일 감시는 하지 않는다.

```zsh
.venv/bin/python -m unittest discover -s Tests -v
.venv/bin/python -m Tests.tolgee
```

두 번째 검사는 [실험 보고서](research/REPORT.md)의 고정 커밋과 calls.tsv가 필요하다. 613개 호출 중 502개에서 예상 클래스명과 일치하는 단일 후보, 111개에서 복수 후보를 확인했다. 실제 IntelliJ 정답률이나 5개 트리의 UI 성능은 아직 측정하지 않았다.

### Kotlin 사용처와 탐색 기록

- Kotlin 함수 선언명에서 ⌘B를 누르면 호출과 함수 참조 후보를 표시한다. private 최상위 함수는 같은 파일, private 멤버는 해당 클래스 본문, 지역 함수는 선언 블록 안에서 찾는다. 그 외에는 현재 worktree를 검색한다. 이름과 구문을 기준으로 하므로 오버로드나 수신 타입이 다른 동명 함수가 포함될 수 있다.
- 클래스, enum 클래스 또는 enum 항목의 선언명에서 ⌘B를 누르면 현재 worktree의 .kt와 .kts 파일에서 사용처 후보를 찾는다. 한 건도 목록으로 열리며 경로나 코드로 필터링하고 Enter로 이동할 수 있다. 결과가 없으면 상태 표시줄에 0건으로 표시한다.
- LSP 설정과 관계없이 Kotlin 구문 트리에서 같은 이름의 식별자를 찾으므로 동명 타입이나 항목이 섞일 수 있고 별칭으로 참조한 코드는 누락될 수 있다.
- 마우스 뒤로·앞으로 버튼(AppKit 3·4)은 ⌘[와 ⌘]의 탐색 기록을 공유한다.
