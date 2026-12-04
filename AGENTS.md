# Titanium Android 작업 지침

- 기준 리비전과 빌드·복구 절차는 `dev/versions.env` 및 `docs/BUILD.md`에 있다. 버전 변경은 Titanium, Vanadium gitlink, Chromium 커밋, Chromium DEPS 도구 핀을 함께 검토한다.
- ARM64 개발 빌드는 `./dev.sh build`로 실행한다. 같은 워크스페이스의 Chromium, DEPS, Siso 출력을 재사용한다. 배포는 원본 `build.sh`와 GitHub Actions 경로를 사용한다.
- 주 개발 환경은 Arch Linux WSL2다. `/etc/os-release`와 `./dev.sh setup`으로 호스트를 확인·설치한다. Chromium 툴체인은 고정 DEPS를 사용하며 Ubuntu는 배포와 호환성 대안에 사용한다.
- 소스 적용 순서는 Chromium → 필터링·리브랜딩한 Vanadium 메인 패치 → Vanadium 서브프로젝트 패치 → Titanium → 개인 패치다. 이미 준비한 체크아웃에 원본 `patch.sh`를 직접 재실행하지 않는다.
- 개인 소스 변경은 `patches/yeongdu/`의 기능별 파일로 관리한다. 개인 빌드 기본값(패키지 ID `io.github.unemployed_union.yeongdubrowser`, 프로젝트명 `YeongduBrowser`, 수정 버전 `YEONGDU_REVISION`)은 `dev/yeongdu.env`에, 개인 아이콘 원본은 `res/yeongdu/`에 둔다. Chromium 체크아웃, APK/AAB, 로그와 키는 Git 밖에 둔다. 원본 업스트림 `args.gn` 기본 패키지는 `io.github.jqssun.helium`으로 유지한다.
- 장시간 빌드와 다운로드는 사용자가 직접 실행한다. AI는 반복적인 `tail`, `sleep`, `ps`, `pgrep` 호출로 완료를 기다리지 않는다.
- 코드 수정과 가벼운 검증을 마치면 사용자가 실행할 정확한 `dev.sh` 명령을 안내하고 종료한다. 사용자가 빌드 결과를 전달하면 작업을 재개한다.
- 실패 시 `./dev.sh errors`의 오류와 주변 문맥을 먼저 분석한다. 짧은 정적 검사와 단위 테스트는 AI가 실행할 수 있다.
- 실제 빌드나 실기기에서 확인한 항목만 검증 완료로 보고한다. 설치는 사용자가 요청한 경우에 수행하며 기존 앱 삭제나 데이터 초기화는 자동 실행하지 않는다.
