# Yeongdu Chromium 패치

한 기능에 한 파일을 두고 적용 순서대로 `0001-feature.patch`, `0002-feature.patch`처럼 명명한다. `git format-patch`로 내보내며 파일 경로는 Chromium `src/` 기준이다. 생성, 충돌 복구, 업스트림 업데이트 절차는 [빌드 문서](../../docs/BUILD.md)를 참고한다.
