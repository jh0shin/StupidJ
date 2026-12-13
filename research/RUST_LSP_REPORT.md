# Tolgee에서 Rust Kotlin LSP 비교

2026-12-13 · macOS arm64 · kmp-lsp 0.27.0 · kotlin-analyzer 1.3.0

두 서버 중 StupidJ의 선언 이동 기본 후보는 kotlin-analyzer다. 기존 JetBrains 기록과 613건 모두 같은 파일명과 행을 반환했다. 다만 140개 파일을 한꺼번에 갱신하는 비용이 크므로 통합 전 전환 방식을 최적화할 필요가 있다.

| 지표 | kmp-lsp | kotlin-analyzer |
|---|---:|---:|
| 프로세스 시작부터 첫 단일 정답까지 1차 / 2차 | 1.33 / 0.48초 | 9.27 / 0.54초 |
| 같은 위치 30회 중앙값 1차 / 2차 | 0.103 / 0.149ms | 0.241 / 0.241ms |
| 2차 613건 중앙값 / p95 | 0.24 / 10.31ms | 0.06 / 3.42ms |
| JetBrains 단일 목적지와 일치 | 548/613 | 613/613 |
| 전환 후 첫 조회 정답 | 0/12 | 12/12 |
| 재조회 포함 전환 성공 | 11/12 | 12/12 |
| 서버 RSS 최대 관측값 1차 / 2차 | 1759 / 3707 MiB | 321 / 211 MiB |

## 실험 조건과 해석

- 연구용 Tolgee 복제본 0fcebb9의 추적 파일 6,163개, 비교 트리 4796ef7. 두 서버를 순차로 두 번씩 실행했다. 2차는 인덱스와 Gradle 모델 캐시를 재사용했고 613건 및 별도 예제도 추가했다. 1차에도 기존 Gradle 캐시는 유지했다. 1차에 kotlin-analyzer가 시스템 gradle을 찾지 못해 2차에는 로컬 Gradle 9.6.0을 PATH에 추가했다. 주 모델은 495개 라이브러리를 읽었으나 추가 빌드 5개는 플러그인 해석 단계에서 실패했다. 외부 라이브러리 분석은 미검증이다.
- stdio 직접 요청으로 앱 UI와 최초 복사를 제외했다. [기존 측정](LSP_PERFORMANCE.md)과 시간 범위가 다르다. 약 100ms 간격 재조회로 AllKeysController.kt 67행에서 KeyService.kt 669행 단일 응답을 확인했다. kmp-lsp 1차 최초 응답은 0.43초에 후보 6개였다. 두 서버 모두 각 실행의 반복 30건이 모두 맞았다.
- 매 실행 3왕복 동안 Kotlin 파일 140개를 디스크와 열린 버퍼에 동기화했다. kmp-lsp는 매번 이전 행을 반환했고 2차 마지막 복귀 때는 1.5초 재시도 구간 내 정답을 확인하지 못했다. 개별 요청이 길어져 실제 대기는 2.68초였다. 이후 표본 재조회에서는 복구됐다. 동기화 시작부터 정답까지 성공 건 중앙값은 1차 약 0.71초, 2차 약 0.46초였다. kotlin-analyzer는 두 실행 모두 약 2.66초에 올바른 행(657 또는 669)을 반환했다. 추가·삭제한 ImageUploadFacade 탐색은 두 서버 모두 12회 통과했다.
- 2차 613건은 [기존 JetBrains 기록](measurements/rust-lsp/jetbrains.tsv)과 호출 위치 및 파일명·행을 대조했다. kmp-lsp의 나머지 65건은 복수 후보였다. 수동 검증한 정답률이나 Kotlin 전체 정확도를 의미하지 않는다. 미저장 버퍼의 동명 foo 호출은 kmp-lsp 1/3, kotlin-analyzer 3/3이었다. 변경 직후 요청이라 인덱스 지연도 영향을 줄 수 있다. List<Person>.map 내부 it.department는 각각 후보 2개와 Person의 단일 속성을 반환했다.
- 약 0.1초 간격 서버 PID RSS로 종료 대기까지 포함하며 Gradle JVM과 자식 프로세스는 제외했다. kmp-lsp는 2차 전환 중에도 2 GiB를 넘었고 shutdown 인자를 거부해 종료 대기 후 종료 처리를 했다. 최대값은 평상시 사용량과 다르다.
- [원자료와 2차 스크립트](measurements/rust-lsp/)에 로그, RSS, 행별 결과, 릴리스 SHA-256을 보관했다. full.py는 전용 lab/analysis의 파일을 임시로 덮어쓰므로 사용자 작업본에서 실행하지 않는다. 실행 후 두 연구용 트리의 git status가 깨끗함을 확인했다.

## StupidJ 통합 결과

기본 서버를 kotlin-analyzer 1.3.0으로 변경했다. 기존 JetBrains 백엔드는 환경 변수로 선택할 수 있다. 서버 포크는 만들지 않았다. [서버의 on_watched_files 구현](https://github.com/bash-spbu/kotlin-analyzer/blob/v1.3.0/crates/kotlin-analyzer/src/server/mod.rs#L1629-L1684)은 한 알림의 파일들을 읽은 다음 가상 파일 시스템 변경을 한 번에 반영한다. 열린 문서는 건너뛰기 때문에 변경된 열린 문서만 먼저 닫고, 미러에 반영한 생성·변경·삭제 목록을 한 번에 전송한다. 다음 조회 시 해당 문서를 다시 연다. 기존 JetBrains 개별 문서 전송은 유지한다.

| 통합 측정 | 결과 |
|---|---:|
| Gradle 모델 캐시가 있는 첫 요청 (미러 복사 포함) | 954ms |
| 같은 호출 30회 중앙값 | 5.61ms |
| worktree 6회 전환 후 첫 정답 | 6/6 |
| 전환 중앙값 / 최대 | 128 / 177ms |
| 앱 번들 통신 경로에서 613건 중앙값 | 3.74ms |
| 기존 JetBrains 파일명 및 행 일치 | 613/613 |
| KeyService.kt를 열어 둔 상태로 전환 | 121 / 118ms |

[통합 구간 측정](measurements/rust-lsp/integrated.jsonl)과 [앱 번들 재생 결과](measurements/rust-lsp/app-replay.log)는 별도 실행이다. 초기 2.66초 실험과 파일 전달 및 측정 경로가 다르다. 첫 요청 954ms에는 캐시 없는 Gradle 모델 생성 시간이 포함되지 않는다. 첫 모델 생성 시 [초기 실험](measurements/rust-lsp/batch.jsonl)에서는 빈 응답이 반복돼 초기화 후 12초 동안 빈 결과를 자동 재조회하도록 했다. 현재 앱 환경은 루트 Gradle wrapper를 사용하고 독립 gradle 실행 파일이 없어 하위 빌드 5개를 따로 내보내지 못했다. 하위 빌드에 루트 모델을 재사용하려면 실제 독립 빌드와 구별해야 하므로 일괄 제외하지 않았다. Swift 화면 렌더링 및 키보드 이벤트는 측정에서 제외했다.

프로젝트 루트에서 신뢰하는 연구용 Tolgee 복제본 두 개와 기존 JetBrains 표본이 준비된 경우 다음과 같이 재현한다.

```zsh
./setup-lsp.sh --tolgee
./build.sh
.venv/bin/python -m unittest discover -s Tests
.venv/bin/python -m Tests.profile_lsp
.venv/bin/python -m Tests.analyzer_replay
```
