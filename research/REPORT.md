# 33만 줄 Kotlin 프로젝트로 검토한 StupidJ

[Tolgee Platform 고정 커밋](https://github.com/tolgee/tolgee-platform/tree/0fcebb9dec4bd82aabe48601dcb076910625a2c7)을 20커밋 깊이로 clone했다. backend와 ee에 걸친 Kotlin, Spring 컨트롤러와 서비스, 여러 Gradle 모듈이 선택 이유다. 저장소 빌드 및 Gradle 실행 없이 추적 중인 .kt 파일을 분석했다.

| 범위 | 결과 |
| --- | ---: |
| .kt 전체 | 3,716개, 331,282줄 |
| src/main | 185,732줄 |
| 그 외 경로 | 145,550줄 |
| src/main에서 Spring import가 있는 파일 | 1,259개 |
| Tree-sitter가 오류 또는 누락 노드를 표시한 파일 | 34개 |

줄 수는 공백과 주석을 포함한 개행 수다. 회사 프로젝트의 30만 줄이 운영 코드만 의미한다면 이 표본은 작다. 오류 노드는 Kotlin 컴파일 오류로 단정할 수 없다. 부분 파싱 결과를 표시하고 해당 파일의 선언 누락을 검색으로 보완해야 한다.

## 실제 worktree 5개

macOS arm64, Python 3.9.6, Tree-sitter 0.23.2, tree-sitter-kotlin 1.1.0. 원본과 임시 detached worktree 4개를 순서대로 열었다. 각 HEAD 전체를 git ls-tree로 열거하고 앱 공통 메모리 집합에 처음 등장하는 blob만 디스크에서 읽어 파싱했다. 캐시는 누적되므로 순서를 바꾸면 건수가 달라진다. 임시 트리는 테스트 후 제거했다.

| 순서 | .kt 파일 | 새 파싱 | 목록 조회 ms | 조회 이후 처리 ms |
| --- | ---: | ---: | ---: | ---: |
| HEAD | 3,716 | 3,716 | 16 | 1,014 |
| HEAD 복제 | 3,716 | 0 | 15 | 1 |
| HEAD~2 | 3,693 | 117 | 17 | 63 |
| HEAD~6 | 3,691 | 52 | 14 | 29 |
| HEAD~12 | 3,688 | 23 | 15 | 17 |

추가 14,788개 경로 중 192개만 새로 파싱했다. 최초 처리에는 함수 후보 집계와 호출 표본 추출이 포함되고 이후에는 함수 노드 추출까지만 수행했다. 파일 시스템 캐시는 비우지 않았다. 단일 실행 참고치이며 checkout, 로컬 변경 검사, SQLite 저장, UI 렌더링은 제외했다. 실제 앱의 메모리, CPU 절감률이나 IntelliJ 대비 속도는 아직 모른다. 최근 커밋끼리의 결과라 장기간 분기된 브랜치에는 그대로 적용하기 어렵다.

**결정** — 첫 버전에서는 매번 커밋별 전체 경로와 OID 목록을 읽고 파싱만 공유한다. 이 규모에서는 목록 조회가 15~17ms였다. 커밋 간 diff로 매핑을 합성하는 구현은 보류한다. 경로 목록은 커밋별로, 미저장·수정·삭제 파일은 트리별로 관리한다. 동일 blob이 여러 경로에 있어도 각 경로는 보존한다.

## ⌘B 후보 실험

src/main의 @RestController 문자열이 있는 Controller.kt 117개에서 private val로 타입을 명시하고 직접 import한 *Service의 호출 모양을 정규식으로 추출했다. 함수 선언은 구문 트리에서 추출했다. 총 613개 호출 위치에 대해 다음 결과를 얻었다.

| 후보 규칙 | 단일 후보 | 복수 후보 |
| --- | ---: | ---: |
| 함수 이름 | 234 (38.2%) | 379 |
| 패키지와 클래스까지 일치하는 직접 선언 | 496 (80.9%) | 117 |
| 위 조건에서 private 멤버 제외 | 502 (81.9%) | 111 |

[AnnouncementController](https://github.com/tolgee/tolgee-platform/blob/0fcebb9dec4bd82aabe48601dcb076910625a2c7/backend/api/src/main/kotlin/io/tolgee/api/v2/controllers/AnnouncementController.kt#L37)에서 [AnnouncementService의 선언](https://github.com/tolgee/tolgee-platform/blob/0fcebb9dec4bd82aabe48601dcb076910625a2c7/backend/data/src/main/kotlin/io/tolgee/service/AnnouncementService.kt#L46)으로 연결되는 사례를 확인했다. 반면 SecurityService.checkBranchModify는 세 선언 중 하나가 private이고 나머지 두 개는 인자가 각각 하나와 두 개다. 가시성과 인자 정보가 모두 필요하다.

**한계** — 81.9%는 정답률이 아니다. 쉬운 패턴에 편중돼 있고 반복 호출도 포함한다. 주석, 문자열, 변수 가림과 상속을 검증하지 않았다. 서비스 내부 호출, JPA 상속 메서드, 확장 함수, 타입 추론에는 일반화할 수 없다. 후보가 하나여도 수신 타입이 불확실하면 자동 이동하지 않는다.

**다음 검증** — 서비스 직접 호출, 서비스 내부 및 지역 변수, 오버로드 및 확장 함수, 상속 및 외부 의존성에서 각각 10건을 미리 고른다. IntelliJ로 정답 위치를 기록하고 직접 이동과 후보 선택, 실패를 따로 채점한다. 기본 인자, 이름 있는 인자, vararg가 있으면 인자 수만으로 후보를 제거하지 않는다. 이후 실제 앱에서 5개 트리의 메모리와 유휴 CPU를 재고 언어 서버 도입 여부를 결정한다.

## 재현

research 디렉터리에서 아래 명령을 실행한다. 로컬 tolgee는 고정 커밋의 깨끗한 전용 clone이어야 한다. 새 환경에서는 먼저 위 커밋과 12대 이전까지의 이력을 확보한다.

```sh
python3 -m venv env
env/bin/pip install -r requirements.txt
env/bin/python benchmark.py
```

[최종 실행 기록](results.txt), [private 필터 이전 기록](baseline.txt), [호출별 결과](calls.tsv). TSV 열은 경로, 행, 서비스 타입, 함수명, 이름 후보 수, private 제외 후 타입 일치 후보 수 순이다.
