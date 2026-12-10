# Titanium 업스트림 업데이트

`dev/versions.env`가 개발 빌드 기준을 고정한다. `upstream`은 [원본 Titanium](https://github.com/jqssun/android-titanium-browser), `origin`은 개인 포크다. 원본 remote가 없는 환경에서는 검색과 미리보기에 원본 공개 URL을 사용한다.

## 후보 확인

```bash
./dev.sh update
./dev.sh update --preview
./dev.sh update --preview --ref v158.0.8127.107
./dev.sh update --preview --ref main
```

기본값과 `--check`는 GitHub 공식 안정 Release의 실제 태그 커밋을 선택한다. 원본 main과 최근 Git 태그도 출력한다. 새 태그가 있어도 공식 Release가 가리키는 버전을 우선한다. 현재 기반보다 뒤처졌거나 분기한 후보는 자동 적용 대상에서 제외한다. 확인과 미리보기는 임시 Git 저장소에서 실행한다.

미리보기는 Titanium 파일 변경 목록, Vanadium gitlink와 해당 커밋의 태그, Chromium 태그 및 커밋, Chromium DEPS의 depot_tools와 Siso 핀을 표시한다. 원본 `build.sh`가 Vanadium 태그의 첫 네 항목에서 Chromium 버전을 선택하는 규칙을 따른다. `.gclient`의 확장 CRX가 최신 릴리스를 가리키면 실제 릴리스 URL과 SHA-256으로 고정한다. 태그나 레시피 형식이 예상과 다르면 검토가 필요하다는 오류를 출력한다. [GitHub Releases API](https://docs.github.com/en/rest/releases/releases#get-the-latest-release)

`build.sh`, `common.sh`, `patch.sh`, `args.gn`, `.gclient`, `.gitmodules`, `extensions/`, `.github/workflows/`의 변경을 확인한다. 원본은 Vanadium 메인 패치를 필터링·리브랜딩한 뒤 DEPS 동기화 및 Android 훅으로 서브프로젝트 패치, 필터 목록과 확장을 준비한다. `patch.sh`가 Titanium 오버레이를 적용한 뒤 GN, APK/AAB 빌드 및 서명이 이어진다. 개발 경로는 Chromium → Vanadium 메인·서브프로젝트 → Titanium → 개인 패치 순서를 재사용한다.

## 검증 브랜치에 적용

안정 브랜치에서 외부 저장소와 Chromium의 작업을 먼저 저장한다. Chromium `src`와 관리 대상인 V8, 검색 엔진 데이터, DevTools의 수정 및 기록과 다른 HEAD를 검사한다. `TITANIUM_WORKSPACE`를 이미 사용 중이면 아래 안정 브랜치 명령에도 같은 값을 준다.

```bash
./dev.sh update --apply --expect "$REVIEWED_TITANIUM_SHA"
```

`--expect`에는 미리보기에서 확인한 40자리 커밋을 넣는다. 특정 태그나 main을 미리 봤다면 적용할 때도 같은 `--ref`를 준다. 적용은 별도 `titanium-update/<후보-ID>` 브랜치와 워크트리를 만들고, 업스트림 병합 후 `dev/versions.env`에 핀을 기록한다. 계획과 실패 원인은 안정 워크스페이스의 `updates/<후보-ID>/plan.json`에 저장된다.

병합 충돌이 나면 후보 워크트리에서 `git status`로 확인하고, 충돌을 해결한 뒤 `git add`와 `git merge --continue`를 실행한다. 이미 같은 기능을 구현하는 원본 코드와 개인 코드 각각의 의도 및 보안 차이를 검토한다. 후보의 개인 패치를 수정할 경우 수정 사항을 후보 브랜치에 커밋하고 검증을 다시 실행한다. 원래 안정 체크아웃에서 저장된 계획을 재개한다.

```bash
./dev.sh update --apply --candidate "$ID"
```

## 후보 빌드와 캐시

적용 명령이 출력한 체크아웃과 워크스페이스를 사용한다. 후보 스크립트, GitHub Actions, Vanadium 및 Chromium 훅을 검토한 다음 신뢰할 수 있는 로컬 환경에서 실행한다.

```bash
cd "$CANDIDATE_CHECKOUT"
git submodule update --init -- vanadium
VANADIUM_TAG=$(sed -n 's/^VANADIUM_TAG=//p' dev/versions.env)
git -C vanadium fetch --depth=1 origin "refs/tags/${VANADIUM_TAG}:refs/tags/${VANADIUM_TAG}"
export TITANIUM_WORKSPACE="$CANDIDATE_WORKSPACE"
export GIT_CACHE_PATH=/linux/path/gclient-git-cache
./dev.sh sync
./dev.sh patch
./dev.sh build
```

후보는 존재하는 안정 Chromium 핀을 로컬 Git에서 먼저 가져와 후속 fetch에 재사용한다. CRX 해시가 같으면 기존 CRX를 복사하고, `.gclient`가 그대로면 필터 목록과 체크섬을 함께 복사한다. 여러 후보가 같은 `GIT_CACHE_PATH`를 쓰면 gclient Git mirror를 공유한다. 후보의 `sync`와 훅은 해당 워크스페이스의 상태 파일로 한 번만 실행하며, 반복 빌드는 후보의 GN·Siso 출력과 다운로드를 재사용한다.

안정 `out`은 그대로 보관한다. Chromium 버전 또는 작업 경로가 바뀌면 GN 그래프와 Siso 의존성 상태가 다른 소스 및 도구를 참조할 수 있어 새 후보에서 다시 생성한다. 기존 출력 경로를 후보에 연결하면 롤백 시 같은 산출물을 안전하게 쓸 수 없으므로 후보 안에서 증분 빌드한다. `./dev.sh rebuild`는 명시적인 클린 빌드가 필요할 때만 사용한다.

## 빌드 실패 후 수정 및 재개 절차

`--apply`는 후보 워크스페이스에 `chromium-seed`와 재사용 가능한 `inputs/`만 먼저 준비하며, `workspace/src`는 후보 체크아웃에서 `TITANIUM_WORKSPACE="$CANDIDATE_WORKSPACE" ./dev.sh sync`를 실행할 때 생성된다. 따라서 `--verify`를 실행하기 전에 후보 워크스페이스에서 `sync`와 `patch`가 완료되어 있어야 한다.

업데이트 후보 빌드 도중 API 변경 등으로 개인 패치 컴파일 오류가 발생하면 안정 체크아웃(`.titanium-dev/src`)이 아니라 **후보 체크아웃과 후보 워크스페이스**에서 수정·재개한다.

```bash
# 1. 후보 체크아웃에서 개인 패치 수정 후 후보 브랜치에 커밋
cd "$CANDIDATE_CHECKOUT"
git add patches/yeongdu/...
git commit -m "fix: update personal patches for new Chromium API"

# 2. 후보 워크스페이스의 기존 sync/out 증분 캐시를 유지한 채 패치 재적용 및 빌드 재개
export TITANIUM_WORKSPACE="$CANDIDATE_WORKSPACE"
./dev.sh patch
./dev.sh build
./dev.sh sign
```

- `workspace/src`가 아직 생성되지 않은 상태에서 `./dev.sh update --verify --candidate "$ID"`를 실행하면 `dev/update.py`가 누락된 단계(`vanadium` 서브모듈, `sync`, `patch`)와 정확한 복구 명령어를 안내한다. 이때 `workspace/src`를 수동으로 만들거나 안정 `.titanium-dev/src`로 심볼릭 링크하지 않는다(`chromium-seed`를 통해 `./dev.sh sync`가 기존 안정 Chromium 오브젝트를 로컬로 가져온 뒤 새 버전 델타만 fetch한다).
- 후보 빌드가 성공하면 원래 안정 체크아웃에서 아래 검증과 APK 비교를 실행한다.

## 검증과 승격

원래 체크아웃에서 실행한다. 첫 명령은 개인 패치 전체를 후보 Titanium 기준에 재생하고, 같은 파일에 닿는 원본 변경과 개인 XTB의 중복 ID를 검사한다. 겹침이 보이면 해당 경로의 업스트림 보안 변경과 개인 패치의 의도를 각각 검토한다.

```bash
./dev.sh update --verify --candidate "$ID"
./dev.sh update --verify --candidate "$ID" --apk "$SIGNED_CANDIDATE" --previous-apk "$SIGNED_STABLE"
```

두 번째 명령은 실제 GN 인수의 ARM64, 패키지 및 Android 확장 설정과 두 APK의 ABI, 패키지 ID, 서명 인증서, 증가한 `versionCode`를 비교한다. 후보 빌드·서명에는 기존 `dev.sh build`, `sign`, `verify`를 사용한다. Chromium API 컴파일, GRIT의 전체 빌드 검증, 확장 실행 및 개인정보 보호 회귀는 별도 확인이 필요하다.

Galaxy 검증에서 다음을 확인한다.

- 기존 개인 APK에 데이터 유지 업데이트 설치, 일반·시크릿 앱 실행, 빈 상태, 모드 전환, 탭 검색
- 하단 툴바 버튼·높이, 주소창 새로고침·중지, 키보드 위 도메인 줄과 시크릿 표시
- Chrome 웹 스토어, 내장 확장, 일반·시크릿 Dark Reader 및 시크릿 허용 여부에 따른 탭 노출
- `./dev.sh test-privacy --device "$SERIAL"`의 저장소 42개 결과, 시크릿 세션 종료 및 재생성, 화면 보호와 Activity 재생성. [Phase 3C 절차](BUILD.md#phase-3c-개인정보-보호-검증-인계)

모든 필수 검증을 통과한 뒤에만 사람이 안정 브랜치로 병합한다. 자동화 상태의 `patches-checked`와 `apk-checked`는 실제 기기 검증을 포함하지 않는다.

## 이전 상태로 복귀

```bash
./dev.sh update --rollback --candidate "$ID"
```

원래 체크아웃에서 이 명령을 실행한다. 기록한 안정 커밋과 핀, 준비된 안정 Chromium 스택을 확인하고 사용할 경로를 출력한다. 두 워크트리와 워크스페이스가 분리되어 있어 이전 DEPS, GN, 개인 패치와 빌드 출력을 다시 사용한다. 충돌 중인 작업을 포함해 후보는 남겨 두며, 후보 APK와 기기 데이터도 보존한다. 후보가 기기에 설치되어 있다면 이전 APK로의 다운그레이드는 Android 정책을 따른다. 안정 브랜치를 이미 승격했다면 이 명령으로 되감지 않고 검증된 커밋에서 별도 복구 브랜치나 리뷰한 revert를 만든다.

## GitHub Actions와 배포

`upstream-review.yml`은 안정 main에서 GitHub-hosted runner로 메타데이터를 확인한다. 후보가 있으면 신뢰된 main을 기반으로 계획 JSON만 담은 `upstream-review/<후보-ID>` 브랜치를 푸시한다. 원본 코드 체크아웃·실행, 작업 브랜치 병합, 빌드, 서명, NAS 배포는 이 작업에서 실행되지 않는다. `build.yml`은 main에서 검토된 Vanadium gitlink를 사용한다.

향후 승인된 커밋을 대상으로 별도 빌드·서명·배포 워크플로를 연결한다. 빌드와 서명 단계는 승인된 커밋 및 아티팩트 해시를 사용하고, 서명 및 Synology NAS 인증정보는 환경 승인으로 보호한다. 외부 후보 검사는 계속 GitHub-hosted에서 실행하고, self-hosted 빌드 runner는 검토된 코드에 한해 사용한다.
