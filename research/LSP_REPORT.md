# 하나의 Kotlin 서버로 Tolgee 두 버전 탐색하기

**판정** — Gradle 구성이 같은 두 버전 사이에서 한 서버로 선언 위치를 바꾸는 데 성공했다. 디스크 동기화 뒤 LSP 문서 버퍼도 갱신해야 했다. StupidJ의 기본 ⌘B는 그대로 두고, 아래 실험은 별도 클라이언트로 수행했다.

> 이후 앱에 ⌘K 선택 기능으로 연동했다. [앱 엔진 측정 및 실제 UI 검증](INTEGRATION.md)을 함께 참고한다.

## 실험 조건

- Apple Silicon, RAM 16 GiB. [JetBrains Kotlin LSP v271.3588.0](https://github.com/Kotlin/kotlin-lsp/releases/tag/kotlin-lsp/v271.3588.0)의 macOS arm64 독립 배포본을 SHA-256 대조 후 stdio로 실행했다. Gradle 9.6.0, JDK 25, 별도 GRADLE_USER_HOME, Gradle JVM 힙 상한 1800 MiB, workers 3개를 사용했다. Tolgee 빌드 설정이 요구하는 Docker CLI는 로컬 경로에만 두었다.
- [A 커밋](https://github.com/tolgee/tolgee-platform/commit/0fcebb9dec4bd82aabe48601dcb076910625a2c7)과 [B 커밋](https://github.com/tolgee/tolgee-platform/commit/4796ef790b5e8077870c39614e9706d1d57c448e)의 Kotlin 파일 차이는 수정 117개와 추가 23개다. A의 .kt 파일은 총 3,716개다. 원래 clone과 별도로 실험용 clone과 detached worktree를 준비했다. 서버는 실험용 clone 한 경로만 읽는다. 매 실행 중에는 서버 PID 한 개를 유지했다.
- 두 버전 모두 AllKeysController.kt 67행에서 KeyService.getDisabledLanguages를 인자 하나로 호출한다. 올바른 선언은 A에서 669행, B에서 657행이고 다른 오버로드는 A에서 661행, B에서 649행이다. 두 설정 모두 A→B→A를 세 번 반복했다.
- RSS는 ps로 약 1초 간격으로 관측했다. 합산값은 같은 시각의 서버와 Gradle 데몬 RSS 합계이며 공유 페이지를 중복 계산할 수 있다. 앱 UI, 운영체제 파일 캐시, Python 클라이언트는 제외했다. 각 설정 한 번씩 순차 실행했으므로 캐시와 초기 인덱싱 상태도 다르다.

## 실패와 재검증

처음 Gradle import는 Docker CLI 부재로 실패했다. CLI 준비 후 의존성을 받는 실행에서 서버 초기화 응답은 1.27초였지만 첫 유효한 선언은 125.4초에 도착했다. 일부 다운로드가 앞선 시도에서 끝난 상태였고, JDK 준비와 Gradle wrapper 다운로드는 이 시간에 포함되지 않는다.

디스크의 140개 파일을 교체하고 workspace/didChangeWatchedFiles를 보낸 첫 실험에서는 18초 안에 B의 올바른 위치를 얻지 못했다. 서버 로그에서 해당 알림에 대한 핸들러가 없음을 확인했다. 당시 초기 인덱싱 부하도 컸으므로 이 방식이 항상 실패한다고 일반화할 수 없다.

다음 실행부터는 변경 대상 140개를 textDocument/didOpen으로 등록한 뒤 디스크 교체와 함께 버전 번호를 증가시켜 didChange로 전문을 전달했다. B에서 없어진 파일은 디스크에서 제거하고 열린 문서 내용을 빈 문자열로 바꿨다. A로 돌아오면 복원했다. 추가로 제한 설정에서 ImageUploadFacade 타입을 참조하는 테스트 코드를 미저장 버퍼에 넣었다. B에서 대상이 사라지고 A에서 다시 나타나는 것을 확인했다. A에 전혀 없던 신규 경로가 B에 생기는 반대 방향은 별도 검증이 필요하다.

## 측정 결과

| 측정 | 서버 기본값 | 힙 1152 MiB, ActiveProcessorCount 4 |
|---|---:|---:|
| 의존성 캐시 사용 시 첫 올바른 선언 | 8.70초 | 6.09초 |
| 서버 최대 관측 RSS | 3.53 GiB | 1.40 GiB |
| 서버와 Gradle 합산 최대 관측 RSS | 4.30 GiB | 2.28 GiB |
| 6회 전환 중앙값 | 1,005 ms | 901 ms |
| 전환 범위 | 845~1,590 ms | 788~1,230 ms |
| 613개 정의 요청 중앙값 | 6.92 ms | 6.96 ms |
| 정의 요청 p95 | 203.55 ms | 221.85 ms |

전환 시간은 메모리에 미리 읽어 둔 차이 파일의 디스크 교체, 버퍼 전송, 정답 확인과 같은 위치 재조회 4회를 포함한다. Git diff 계산, 사전 로딩, 변경 대상 최초 didOpen, UI 렌더링은 빠져 있다. 정의 요청 시간에는 해당 문서 열기 전송 시간이 포함되지 않으며 613개 질의는 전환을 마치고 A에서 수행했다. ActiveProcessorCount는 JVM이 인식하는 프로세서 수이며 CPU 사용률의 강제 상한은 아니다.

## 제한 설정 반복 및 유휴 상태

[추가 실행](measurements/idle/probe.log)에서도 6회 전환과 타입 삭제·복원이 모두 정확했다. 전환 중앙값 902 ms, 613개 요청 p95 215 ms, 서버 최대 RSS 1.45 GiB, Gradle 합산 최대 2.34 GiB였다. 60초 유휴 구간 후반 약 30초간 두 프로세스의 CPU 합계는 1초 단위 ps 표본 평균 약 0.83%였다. 메모리는 약 2.34 GiB로 유지됐다. 유휴 후 첫 요청은 189 ms에 669행을 반환했다. 실제 도입 시 다른 작업의 메모리 압박이 크면 유휴 종료가 유리하다.

## 정확도 해석

- 사용자가 든 service.foo(), repositoryA.foo(), repositoryB.foo()를 같은 파일에 넣어 서버가 서로 다른 세 선언을 선택함을 확인했다.
- 기존 [호출 표본](calls.tsv) 613개 모두 단일 결과가 왔다. 예상 타입의 단순 이름과 파일명이 대응하고 반환 행에 함수 이름이 있었다. 기존 방식에서 복수 후보였던 111개도 포함된다. 두 설정에서 613건의 파일명과 행 번호는 같았다.
- 이 검사는 오버로드별 IntelliJ 정답 대조가 아니다. 613건은 명시적 서비스 타입이 있는 컨트롤러로 한정되며, 수신 객체가 연쇄 호출의 반환값인 사례, Java, JPA 상속 메서드, 생성 코드, Spring 빈 추적은 평가하지 않았다.

## 재실행

준비된 로컬 실험 폴더에서만 실행한다. 테스트 중 research/lab/analysis 및 alt는 편집하지 않는다. 네트워크 의존성과 Gradle 프로젝트 코드를 실행하므로 회사 저장소를 자동으로 import하지 않는다.

```zsh
cd /Users/junho/Documents/nano-editor
IJ_JAVA_OPTIONS='-Xmx1152m -XX:ActiveProcessorCount=4' NANO_IDLE=60 ./research/run-lsp.sh
python3 research/summarize.py research/lab research/measurements/{default,tuned}
```

[실험 클라이언트](probe.py) · [실행 스크립트](run-lsp.sh) · [기본 실행](measurements/default/probe.log) · [제한 실행](measurements/tuned/probe.log) · [613건 상세 결과](measurements/tuned/replay.tsv) · [디스크 알림 실험](measurements/default/disk.log)

## 앱에 적용할 조건

1. 사용자가 신뢰한 저장소에 한해 정밀 탐색을 켠다. 전역으로 서버 한 개만 유지한다. 빌드 설정, JDK, Gradle 버전, 의존성 잠금 파일이 바뀌면 기존 모델을 재사용하지 않는다.
2. 요청마다 트리와 세대 번호를 붙인다. 전환 중 이전 응답은 버리고, 대상 URI를 현재 트리로 변환한 뒤 실제 파일과 행을 다시 확인한다. 검증할 수 없으면 자동 이동을 보류한다.
3. 이번 실험은 변경 경로를 미리 아는 경우다. 실사용 전 미추적 파일, 새 경로, 삭제와 재생성, 미저장 변경, 빠른 연속 전환, 변경 버퍼 누적과 정리를 검증한다. 언어 서버가 준비 중이면 기존 경량 검색을 사용할 수 있게 한다.
