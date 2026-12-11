# YeongduBrowser 개인 아이콘 리소스

이 디렉터리는 최종 개인 앱 아이콘을 Chromium 소스 트리 및 업스트림 `res/`와 분리해 관리하기 위한 위치다.

## 현재 상태

- 영두브라우저 전용 **Orbital Compass** (딥 네이비 + 시안/일렉트릭 블루 그라데이션) 전체 아이콘 세트가 배치되어 있다.
- `./dev.sh patch` 또는 `./dev.sh build` 실행 시 `generate-icons.sh`가 `res/yeongdu/` 원본에서 `mipmap-*`, `themed_app_icon.xml`, `ic_chrome.xml`을 자동 생성·반영한다.
- 커스텀 파일을 제거하면 기존 Titanium 생성 아이콘을 유지한다.

## 아이콘 교체 방법

원본 이미지 파일을 이 디렉터리(`res/yeongdu/`)에 배치한 뒤 `./dev.sh patch` 또는 `./dev.sh build`를 실행하면 `generate-icons.sh`가 모든 해상도(`mdpi`~`xxxhdpi`)의 리소스를 자동 생성·반영한다.

| 파일명 (선택) | 용도 | 생성 대상 (Chromium `src/` 기준) |
| --- | --- | --- |
| `icon.svg` 또는 `icon.png` | 기본 런처·마스터 아이콘 (최소 512×512 권장) | `mipmap-*/app_icon.png` (48~192px), 별도 지정이 없으면 `layered_app_icon*.png`에도 사용 |
| `foreground.svg` 또는 `foreground.png` | Adaptive Icon 전경 (안전 영역 66% 권장) | `mipmap-*/layered_app_icon.png` (108~432px) |
| `background.svg` 또는 `background.png` | Adaptive Icon 배경 (라운드 아이콘 포함) | `mipmap-*/layered_app_icon_background.png` (108~432px) |
| `themed_app_icon.xml` | Android 13+ Monochrome / 테마 아이콘 (90dp Android VectorDrawable) | `chrome/android/java/res_titanium_base/drawable/themed_app_icon.xml` |
| `ic_chrome.xml` | 상태바·알림용 소형 단색 아이콘 (24dp VectorDrawable) | `components/browser_ui/styles/android/java/res/drawable/ic_chrome.xml` (구버전은 `chrome/android/java/res/drawable/ic_chrome.xml`) |

## 참고 리소스 매핑

- **Adaptive Icon / Splash Screen**: `chrome/android/java/res_base/drawable/ic_launcher.xml` 및 `ic_launcher_round.xml`이 `@mipmap/layered_app_icon`, `@mipmap/layered_app_icon_background`, `@drawable/themed_app_icon`을 참조한다. Android 12+ 스플래시 화면은 `android:icon` (`@drawable/ic_launcher`)을 자동으로 사용한다.
- **시크릿 모드 아이콘**: Phase 1에서는 기존 Chromium 시크릿 아이콘(`incognito_simple`, `shortcut_incognito`)을 유지한다.
- **업스트림 호환**: 업스트림 `res/icon.sh`와 `res/icon.svg`는 변경하지 않으므로 `.titanium-dev/state/recipe`가 유지되고 증분 빌드가 재사용된다.
