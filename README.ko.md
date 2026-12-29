---
type: guide
status: active
---

# Engineering System

[English](README.md) | **한국어**

- `engsys`: 프로젝트가 한 번 선언한 규칙으로 그 프로젝트를 검사하는 명령
- 규칙: 커밋·merge request 작성법, branch 이름, 문서 구성, 코드 동작을 증명하는 명령
- 판정하는 `engsys` revision도 프로젝트가 고정 → 누가 실행해도 같은 결과

| 시점 | 검사 대상 |
|---|---|
| `git commit` | 커밋 메시지 |
| `git push` | 계약, branch 이름, 문서, 프로젝트 자체 검증 명령 |
| Claude Code의 merge request 생성·수정 | 제목, 본문 |

- 프로젝트에 추가되는 dependency: 없음
- 프로젝트에 남는 것: 계약, lock, `engsys`를 부르는 짧은 hook 세 개, Claude Code에 계약을 알리는 규칙 파일

## 처음 붙일 때

### 1. engsys 활성화 — 컴퓨터당 한 번

```sh
git clone https://github.com/pis-o-cake/engineering-system
cd engineering-system
./install.sh
```

- `install.sh` 변경 범위: shell profile에 PATH 한 줄 추가, 이 clone의 Git hook 등록
- 완료 후 새 터미널 필요
- PATH에서 빼기: 추가된 줄 삭제

### 2. 프로젝트 연결 — 프로젝트당 한 번

```sh
cd /내/프로젝트
engsys setup
```

- 대상: 저장소의 맨 위 디렉토리만 가능. 그 아래에 둔 hook은 Git이 실행하지 않음
- 감지: 검증 명령, branch, 커밋 메시지의 언어. 아직 빈 문서 디렉토리에는 유형 배정. 작성할 계약 전문을 먼저 표시
- 등록 후 멈추는 `.git/hooks`의 기존 hook도 미리 표시
- 변경마다 질문, 마지막에 `engsys doctor` 실행. 질문 생략: `--yes`
- 중단 시: 멈춘 단계, 다음 명령, 전체 출력 파일 표시. 롤백 없음 → 원인 수정 후 재실행
- 직접 할 일
  - `.claude/settings.json`이 이미 있는 프로젝트: 덮지 않음 → [`templates/project/.claude/settings.json`](templates/project/.claude/settings.json)의 hook을 직접 추가. 동작하기 전까지 `engsys check` 실패
  - merge request 양식: 설치하지 않음 → 필요하면 [`templates/project`](templates/project)에서 GitHub용이나 GitLab용 복사

### 3. 생성 파일 commit

```sh
git add .engsys .githooks .claude .gitattributes
git commit -m "build(engsys): Engineering System 계약 추가"
```

### 팀원 할 일

```sh
cd /path/to/engineering-system && ./install.sh
cd /내/프로젝트 && engsys setup
```

- `setup`의 역할: `core.hooksPath` 등록. Git이 commit에 담지 않는 설정이라 clone마다 한 번 필요, 미등록 시 Git hook 전부 미실행
- Claude Code hook: 등록 불필요. commit된 `.claude/settings.json`에서 바로 읽음
- 실제 동작 확인: `engsys doctor` — 커밋 hook과 Claude Code hook에 막아야 할 입력을 넣어 보고, 문제마다 고치는 명령 안내

## 명령

| 명령 | 동작 |
|---|---|
| `engsys check` | 프로젝트의 명령 실행 없이 계약에 선언된 것 전부 판정 |
| `engsys verify` | `check` 후 프로젝트가 선언한 명령 실행, 명령이 남긴 시험 report 판정 |
| `engsys verify --group unit` | 시험 group 하나의 명령 실행(없으면 `commands.verify`), 그 group만 판정 |
| `engsys verify --push` | push가 쓰는 branch의 이름과 각 branch 마지막 commit 검사. `pre-push` hook이 호출 |
| `engsys doctor` | hook과 고정 revision의 동작 여부 보고. 변경 없음 |
| `engsys upgrade` | 내 `engsys`로 프로젝트 판정. `--apply` 시 그 revision으로 고정 |
| `engsys docs new` | 유형별 metadata·제목이 든 문서 생성 |
| `engsys vcs base-branch` | 새 작업의 분기 기준 branch 응답 |
| `engsys vcs check-merge-request` | merge request를 열기 전 제목과 본문 검사 |

- 대상: `setup`·`init`은 현재 디렉토리, 나머지는 현재 디렉토리를 감싼 프로젝트. 다른 프로젝트는 `--project`로 지정
- 전체 옵션: `engsys help`

## 계약

```yaml
commands:
  # 코드가 동작함을 증명하는 명령
  verify: 'npm test'

vcs:
  commit:
    subject-language: 'ko'
    # noun 또는 imperative
    subject-ending: 'noun'
    # 목록 밖 scope 는 거절
    scopes:
      - 'api'
      - 'web'
  branch:
    # env-branch 또는 single-main
    model: 'env-branch'
    # 승격 순서대로
    roles:
      - role: 'development'
        branch: 'develop'
      - role: 'production'
        branch: 'main'
    protected:
      - 'develop'
      - 'main'
    prefixes:
      hotfix: 'hotfix/'
    # 목록 밖 이름은 push 중단
    naming:
      - 'feat/*'
      - 'hotfix/*'
  merge-request:
    target: 'develop'

documentation:
  authoring:
    assign:
      - path: 'docs/adr'
        type: 'decision-record'
```

- 필수: `commands.verify`
- 선언하지 않은 것: 검사 없음. `engsys`가 읽지 않는 key: 오류
- 전체 key와 쓸 수 있는 값: [`lib/project.rules`](lib/project.rules)
- 지원 문법: YAML의 일부 — 들여쓴 key와 목록, 한 줄에 쓴 값, `[a, b]`. 주석은 별도 줄에만. 그 밖의 표기는 줄 번호와 함께 거절(건너뛴 선언은 통과한 것처럼 보이기 때문)
- OS마다 명령이 다를 때(Python 가상환경 등): `verify` 옆에 `verify-macos`·`verify-linux`·`verify-windows` 추가

| `vcs` 아래의 key | 쓰임 |
|---|---|
| `branch.naming` | 목록 밖 이름의 branch를 쓰는 push 중단 |
| `branch.protected` | `naming`에 적지 않아도 되는 이름. 직접 push를 막는 것은 Git 서버의 몫 |
| `branch.prefixes` | `engsys vcs base-branch`의 답: 이름이 `hotfix` 접두사로 시작하면 production branch, 아니면 첫 역할의 branch |
| `merge-request` | 선언하면 merge request 검사 시작. `target`은 사람과 도구가 읽는 값이며 실제 요청의 대상과 비교하지 않음 |

### 시험

- 배경: 명령은 돌려야 할 시험 파일을 열지 않고도 통과 가능 → 시험 파일마다 무엇이 돌리는지 `tests`에 선언

```yaml
tests:
  unit:
    paths: ['src/', 'tests/unit/']
    # commands.verify 가 쓰는 JUnit XML
    report: 'reports/unit.xml'
  web:
    paths: ['web/']
    command: 'cd web && npm test'
    report: 'web/reports/unit.xml'
  integration:
    paths: ['tests/integration/']
    ci-job: 'integration'
  e2e:
    paths: ['tests/e2e/']
    not-automatic: '실제 휴대폰 필요, 배포 전 수동 실행'
```

| group마다 하나 | 뜻 |
|---|---|
| `report` | `verify`가 이 파일 삭제 → 이 파일을 쓰는 명령 실행 → 바로 판독. group의 모든 파일에 실제로 돈 시험 필요. group마다 다른 파일, Git ignore 대상이어야 함 |
| `ci-job` | CI job이 실행. 확인 범위: `.github/workflows`나 `.gitlab-ci.yml`에 job이 정의돼 있는지 |
| `not-automatic` | 자동 실행 없음과 그 이유 |

- 이름으로 찾는 시험: Python·JavaScript·TypeScript. 어느 group에도 없으면 `engsys check` 실패
  - Python: `test_*.py`, `*_test.py`, `tests.py`
  - JavaScript·TypeScript: `*.test.ts`, `*-test.ts`, `*_test.ts`, `test.ts`, `test` 대신 `spec`인 이름, `__tests__/` 안의 모든 스크립트
- 그 밖의 이름(`test/cart.js`, `check.bats`): 자동으로 찾지 못함 → `paths`에 직접 지정, 언어 무관

| 경로 | 가리키는 시험 |
|---|---|
| `'tests/'` | 그 아래에서 이름으로 찾은 시험 |
| `'test/cart.js'` | 그 파일 |
| `'tests/*.bats'` | 맞는 파일 전부. `*`는 `/`를 포함한 모든 글 |

- 경로가 겹칠 때: 더 긴 쪽 우선 → 넓은 group에서 파일 하나만 분리 가능
- report의 조건: 시험마다 어느 파일의 것인지 표시. 작성 기능은 많은 시험 도구에 내장

```sh
pytest --junitxml=reports/unit.xml
vitest run --reporter=default --reporter=junit --outputFile.junit=reports/unit.xml
```

### 커밋, branch, merge request

- 정본: [commit contract](packages/vcs-gov/commit-contract.yaml) — 헤더 형식, type 목록, 길이 제한, merge request 절. 프로젝트 몫은 위 예시의 값뿐
- branch 이름: 표준 미보유 → 역할 선언 전에는 `engsys vcs base-branch` 응답 없음
- merge request 본문: Git 밖에 있어 Git hook으로 검사 불가 → `gh pr`·`glab mr`의 생성·수정 직전에 Claude Code hook이 검사. 터미널·브라우저·API로 연 요청은 검사 밖
- 본문 전달: 앞선 명령이 써 둔 파일로만 가능
- 제목: 커밋 헤더와 같은 형식
- 본문: 아래 네 절을 이 순서로. `Co-Authored-By`와 `Generated with` 금지

```markdown
## 요약
## 변경 사항
## 검증
## 영향 및 후속 작업
```

```sh
engsys vcs check-merge-request pr-body.md --title 'fix(api): 만료 토큰 거절'
gh pr create --title 'fix(api): 만료 토큰 거절' --body-file pr-body.md
glab mr create -t 'fix(api): 만료 토큰 거절' -d "$(cat pr-body.md)"
```

- 마지막 절에 남은 작업을 적으면 추적 항목 링크(`#12` 등) 필수. 남은 작업으로 보는 말과 링크 형식의 정본은 commit contract. 항목이 실제로 있는지는 확인하지 않음

### tracker

```yaml
vcs:
  tracker:
    # github 또는 gitlab
    provider: 'gitlab'
    project: 'group/thing'
    default-assignee: 'someone'
    # allowed 또는 ask
    agent:
      create: 'allowed'
      close: 'ask'
```

- `engsys vcs tracker`: 남은 작업의 기록 위치, agent가 묻지 않고 할 수 있는 일 표시
- 위험 수용·기한 약속: 언제나 사람 몫
- 항목의 필수 정보와 종료 조건: [tracker contract](packages/vcs-gov/tracker-contract.yaml)

### 문서

- 경로별 유형 배정: `documentation.authoring`
- 유형별 독자, 답할 질문, 필수 metadata·절: [document types](packages/docs-gov/document-types.yaml)

```sh
engsys docs new --type decision-record cache-strategy
engsys docs check
```

- `docs new`: 문서가 답할 질문만 적고 절은 비워 둠 → 작성 전에는 검사 불통과
- `docs check`: 검사하지 않은 문서 수도 함께 표시
- 글의 질: 명령으로 판정하지 않음. 작성자와 검토자의 기준은 [editorial criteria](packages/docs-gov/editorial.md)

## 고정 revision

- `.engsys/lock.yaml`: 이 프로젝트를 판정할 `engsys` revision
- PATH의 `engsys`: 그 revision을 cache에 풀고 명령을 넘기는 역할 → 이 저장소를 pull해도 프로젝트 결과 불변

```sh
git -C /path/to/engineering-system pull
engsys upgrade --project /내/프로젝트            # 검사만, 쓰기 없음
engsys upgrade --project /내/프로젝트 --apply    # lock 작성
```

- 이후: `engsys verify` 실행, lock commit
- 버전: `engsys`의 동작이 바뀐 `main`마다 tag 하나. 목록과 바뀐 점은 `git tag -n`으로 확인
  - 첫째 자리: 프로젝트의 계약이나 파일을 고쳐야 통과. 둘째 자리: 검사·key·명령 추가. 셋째 자리: 결함 수정
  - lock에는 commit을 기록. tag는 다른 commit으로 옮길 수 있기 때문
- `engsys doctor` 안내: 내 clone이 마지막으로 받은 `origin/main`에 새 revision이 있을 때, lock의 revision이 `origin/main`에 없을 때(GitHub의 어느 branch에 남아 있는 동안만 팀원이 받을 수 있음)
- Git hook은 건너뛰기 가능 → 계약·문서·시험을 확실히 하려면 CI에서 다시 판정. 커밋 메시지와 branch 이름은 hook만 검사
- `--revision HEAD`: push와 같은 판정. 명령이 파일을 고치거나 Git이 무시하지 않는 파일을 남기면 실패(commit에 없는 내용을 판정한 것이므로)

```sh
git clone --quiet https://github.com/pis-o-cake/engineering-system "$HOME/engineering-system"
"$HOME/engineering-system/bin/engsys" verify --revision HEAD
```

## Windows

- 실행 환경: Git Bash 전용. PowerShell·CMD의 `The term 'engsys' is not recognized`는 셸 선택 오류
- 첫 활성화: `sh install.sh`. 경로 형식: `/d/work/myapp`
- 줄 끝: Git for Windows는 CRLF로 checkout할 수 있고, `sh`는 그런 hook을 실행하지 못함 → `setup`이 `.gitattributes`에 hook과 계약을 LF로 두는 설정 추가, 없으면 `engsys check` 실패

## 이 저장소 개발

- 시험의 전제: `python3`. 프로젝트에는 불필요

```sh
sh tests/run.sh      # 전체 시험, 여러 개 동시 실행
bin/engsys verify    # 이 저장소의 계약 검사 후 시험
```

- `pre-push` hook이 두 번째 명령 실행. CI 없음 → 통과는 개발자 컴퓨터에서 얻은 결과
- 이 저장소의 판정 코드: 자기 working tree. 다른 프로젝트에서 시험할 때: `ENGSYS_USE_CHECKOUT=1`
- `engsys`의 동작을 바꾼 병합 뒤: 버전 tag 추가 ([ADR 0030](docs/adr/0030-versions-are-tags-on-main.md))

```sh
git fetch origin
git tag -a v1.2.3 origin/main -m '이 버전으로 올린 프로젝트가 겪는 변화'
git push origin v1.2.3
```

- [현재 구조](docs/architecture/README.md) · [결정 기록](docs/adr) · [초기 설계](docs/design/0001-foundation.md)
