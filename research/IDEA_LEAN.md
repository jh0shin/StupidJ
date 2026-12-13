# IntelliJ IDEA 경량 프로필 실험

2026-12-13 · IDEA 2026.3.1 IU-263.8311.190 · macOS arm64 · Tolgee 0fcebb9

## 실행

StupidJ 루트에서 아래 명령으로 실험용 복제본을 연다.

```zsh
./research/idea-lean.sh "$PWD/research/lab/idea-test/gui-project"
```

다른 디렉터리를 인자로 줄 수도 있다. 일반 IntelliJ는 기존처럼 앱에서 연다. 실험 프로필은 research/lab/lean-profile 아래 설정, 캐시, 플러그인, 로그를 분리한다. 프로젝트의 .idea 파일은 분리하지 않으므로 복제본 사용을 권장한다. [비활성화 목록](measurements/idea-lean/disabled_plugins.txt)은 첫 실행 시에만 복사한다. IDE가 일부 항목을 자동 변경할 수 있다.

Git과 터미널 플러그인의 로드는 확인했다. Java 플러그인은 비활성화를 요청해도 로드되어 실행 스크립트 목록에서 뺐다. Kotlin, Gradle, JavaScript, Docker, Spring, AI 등은 제외했다. 이 프로필은 파일 탐색과 텍스트 편집용이다. kotlin-analyzer 연결은 포함하지 않는다.

## 측정 조건

[앞선 실험](IDEA_COMPARISON.md)과 같은 GUI 프로젝트 복제본으로 매번 새 프로필에서 AllKeysController.kt를 열었다. Gradle 동기화와 SDK 설정 없이 측정했다. 약 1초 간격으로 수집한 IDE 메인 PID의 RSS 중 26~35번째 표본의 중앙값과 전체 최대치를 MiB 단위로 표시한다. 인덱싱 시간은 시작부터 마지막 exit dumb mode 로그까지다. 사용자 편집 반응 속도와 장시간 메모리는 측정하지 않았다. macOS의 물리 메모리 사용량은 약 38초 시점 vmmap의 Physical footprint로 따로 기록했다. 자식 프로세스는 제외했다.

| 설정 | RSS 중앙값 | 최대 RSS | 물리 메모리 | 인덱싱 종료 |
|---|---:|---:|---:|---:|
| Kotlin + Gradle 끔 | 1,930 | 2,306 | 1.8G | 12.78초 |
| 추가 플러그인 끔 | 1,383 | 1,541 | 1.1G | 7.56초 |
| 추가 비활성화 + 힙 768 MiB | 1,472 | 1,641 | 1.1G | 6.20초 |
| 추가 비활성화 + 힙 512 MiB 등 1차 | 1,380 | 1,505 | 1.2G | 6.16초 |
| 추가 비활성화 + 힙 512 MiB 등 2차 | 1,419 | 1,425 | 1.1G | 8.69초 |
| 추가 비활성화 + API만 복제 | 1,354 | 1,616 | 1.0G | 4.41초 |

512 MiB 조건은 TieredStopAtLevel=1, ActiveProcessorCount=4, JCEF 비활성화 옵션을 함께 지정했다. 힙 축소의 추가 이득이 명확하지 않아 실행 스크립트는 기본 JVM 옵션을 유지한다. 768 MiB 실행에서는 beforeFileOpened만 확인되어 파일 열림 완료는 미확인이다. 마지막 행은 실행 스크립트로 backend/api의 Kotlin 파일 378개만 포함한 별도 모듈 복제본을 열었다. 다른 모듈을 검색할 수 없게 되는 점에 유의한다.

[측정 자료](measurements/idea-lean/)에서 python3 compare.py로 집계할 수 있다. measure, tight, gui는 원래 실험 폴더와 프로세스 종료를 전제로 하는 기록용 스크립트다. 일반 실행은 위의 idea-lean.sh를 사용한다. 구성별 1~2회 단기 관측이므로 수치 차이를 일반화하기 어렵다.
