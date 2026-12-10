# Titanium Android ARM64 개발 빌드

Phase 0의 기준은 Titanium `b6a348897bff951d4990563c700856784b9f8e1e`다. 개발 경로는 이 리비전의 기능과 GN 설정을 사용하며 ARM64용 `chrome_public_apk` 하나를 빌드한다.

## 저장소와 원본 빌드

| 위치 | 역할 |
| --- | --- |
| `build.sh`, `common.sh` | 배포 빌드, Vanadium 필터링과 리브랜딩, APK 및 AAB 서명 |
| `patch.sh`, `res/` | Titanium 소스 변경과 아이콘 리소스 |
| `args.gn`, `.gclient` | 패키지 ID, GN 인수, Android 의존성과 훅 |
| `vanadium/`, `.gitmodules` | Git 링크로 고정된 GrapheneOS Vanadium 서브모듈과 패치 |
| `extensions/` | 내장 확장의 다운로드, APK 자산 선언과 런타임 로더 |
| `.github/workflows/build.yml` | 배포 빌드, GitHub Release와 provenance attestation |
| `dev/`, `patches/yeongdu/` | 배포판 감지와 ARM64 개발 빌드, 개인 Chromium 패치 |
| `.titanium-dev/` | 로컬 `src/`, `depot_tools/`, `inputs/`, `state/`, `logs/`, `artifacts/` |

원본 `build.sh`는 `git -C vanadium describe --tags`의 처음 네 숫자 그룹을 Chromium 버전으로 사용한다. `common.sh`에서 CI 시크릿을 파일로 디코딩하고 Ubuntu 패키지 및 i386 `libgcc-s1`을 설치한다. Chromium 태그를 얕게 받아 체크아웃한 뒤 Vanadium 메인 패치에서 Trichrome, 일부 언어·PDF·설정·UI 패치 등을 제외한다. 나머지의 `VANADIUM`, `Vanadium`, `vanadium`을 Titanium 이름으로 치환하고 `git am`으로 적용한다. 원본은 이 작업을 서브모듈 디렉터리에서 직접 수행하며 `.gitmodules`는 `shallow = true`와 `ignore = dirty`를 설정한다.

원본 `.gclient`는 `src`를 `managed: False`로 두고 Android와 PGO 프로필을 활성화한다. 텔레메트리 의존성과 ANGLE의 `VK-GL-CTS` 체크아웃을 제외한다. `gclient sync -D --no-history --nohooks` 뒤에 `gclient runhooks`를 호출한다. Titanium의 루트 훅은 EasyList 계열 3개 파일 병합, Vanadium의 V8 및 검색엔진 데이터 패치, 내장 확장 다운로드를 수행한다. Chromium `DEPS` 훅도 실행된다. 이어 Chromium 호스트 의존성을 설치하고 `patch.sh`를 실행한다. `patch.sh`는 리소스, Manifest, 플래그, DevTools, 확장 지원과 일반·시크릿 창의 Titanium 동작을 적용한다. `PATCHED=1`은 해당 프로세스에만 설정되며 일부 `sed` 삽입은 재실행 시 중복된다.

배포 빌드는 `out/Default`에서 `chrome_public_apk`를 ARM32로 빌드한 뒤 같은 출력의 `target_cpu`를 `arm64`로 바꾸고 `chrome_public_apk`와 `chrome_public_bundle`을 빌드한다. SDK `apksigner`로 두 APK에 서명하고 `jarsigner`로 AAB에 서명해 `out/release`에 둔다. `common.sh`는 `LOCAL_TEST_JKS`를 `local.properties`, `STORE_TEST_JKS`를 JKS로 디코딩한다. 원본 서명 함수는 설정을 `source`하고 비밀번호를 프로세스 인수로 넘긴다. 개발 서명은 별도 명령에서 처리한다.

원본 Actions는 수동 실행 또는 매월 1일과 17일 UTC 자정에 시작한다. 기본 runner는 `self-hosted`다. 배포는 main에 고정된 Vanadium gitlink를 사용한다. APK/AAB의 이름에 타임스탬프를 붙이고 GitHub Release를 게시한 뒤 provenance attestation을 생성한다. Actions에서 개발 빌드를 실행할 때는 Ubuntu 호스트 패키지와 충분한 여유 공간을 갖춘 runner에서 고정된 fork 리비전을 체크아웃하고 `./dev.sh setup`, `./dev.sh sync`, `./dev.sh patch`, `./dev.sh build` 순으로 호출한다.

### 패키지 ID와 내장 확장

`args.gn`의 `chrome_public_manifest_package = "io.github.jqssun.helium"`이 기본 패키지다. Chromium `chrome/android/chrome_public_apk_tmpl.gni`가 공개 브라우저의 `_manifest_package`로 이 값을 선택해 `chrome/android/java/AndroidManifest.xml`의 `{{ manifest_package }}`와 Android 패키징에 전달한다. Chromium 템플릿 자체의 기본값은 `org.chromium.chrome`이다. `TITANIUM_PACKAGE_ID`로 테스트 ID를 선택할 수 있다. APK 검사 단계는 `aapt dump badging`으로 실제 패키지를 확인한다.

원본 `.gclient`는 `releases/latest/download/titanium.crx`를 가리킨다. `extensions/bundle.py`가 CRX3의 signed header에서 확장 ID를, `manifest.json`에서 버전을 읽고 `bundled.json`과 GN asset 항목을 만든다. `patch.sh`가 생성물을 `src/titanium/dist/`에 복사하고 `chrome/android/BUILD.gn`에 연결한다. `external_pref_loader.cc`가 `stage_bundled_extensions.inc`를 호출하면 `assets/extensions/`의 인덱스와 CRX가 사용자 데이터 아래 외부 확장 디렉터리에 스테이징되고 인덱스가 외부 확장 설정에 합쳐진다. 개발 빌드는 체크섬을 검증한 `v0.0.1` CRX를 같은 번들러에 전달한다.

이 CRX의 Manifest V3는 `background.js` 서비스 워커와 `popup.html`을 지정한다. 서비스 워커는 다운로드 이벤트와 컨텍스트 메뉴를 처리한다. `options.html`에는 외부 다운로드 관리자 전달, 쿠키 및 헤더 전달 선택, Opera 및 Edge 확장 마켓 설정이 있다. Manifest에는 해당 마켓의 Declarative Net Request 규칙과 Edge용 콘텐츠 스크립트가 등록돼 있다. 확장의 실행 여부는 기기에서 확인한다. [Titanium Extension 릴리스](https://github.com/jqssun/android-titanium-extension/releases/tag/v0.0.1)

## 버전과 호스트 준비

| 입력 | 개발 빌드 핀 |
| --- | --- |
| Titanium 기준 | `b6a348897bff951d4990563c700856784b9f8e1e` |
| Chromium 태그 | `158.0.8127.107` |
| Chromium 커밋 | `03768130ff041b65ae5b9ec12e4f1902756ffb44` |
| Vanadium 태그 | `158.0.8127.107.0` |
| Vanadium 커밋 | `5e0db42336624b5bd95c3f1985c9dc722c528543` |
| depot_tools | Chromium `DEPS`의 `b86fc981b72ab966f8260f73b4eca600b3b12677` |
| Siso | Chromium `DEPS`의 `git_revision:dfc32e4edca158cff2b64a1658ee3940f0116b3a` |
| Titanium CRX SHA-256 | `9374d141153c7d2f5218ac9b96d0bc290818f19a0c5df774728a04664d397974` |

기본 개발 환경은 WSL2의 Arch Linux x86_64다. `wsl -l -v`와 `cat /etc/os-release`로 현재 배포판을 확인하고 VS Code Remote WSL에서 Arch의 Linux 파일시스템에 있는 저장소를 연다. Chromium과 Titanium 경로에는 공백이 없어야 한다. Phase 0 실측은 Ryzen 9 7900 12코어·24스레드, WSL RAM 23 GiB, 스왑 16 GiB, 초기 Linux 디스크 여유 842 GiB다. Chromium 공식 Android 가이드는 최소 100 GB의 여유 공간과 16 GB 이상 RAM을 권장한다. 스크립트의 공간 기준은 초기 100 GiB와 준비 이후 20 GiB다. 기본 병렬 작업 수는 논리 CPU와 가용 RAM으로 계산한다. OS용 2 GiB와 작업당 약 1.5 GiB를 기준으로 하며, `TITANIUM_JOBS`로 조정할 수 있다. 메모리가 부족하면 `TITANIUM_JOBS=8`로 같은 출력에서 재시도할 수 있다. [Chromium Android 빌드 가이드](https://chromium.googlesource.com/chromium/src/+/main/docs/android_build_instructions.md)

```bash
sudo pacman -S --needed git curl python
./dev.sh setup
./dev.sh sync
./dev.sh patch
bash dev/build.sh toolchain
./dev.sh build
```

`dev/host-deps.sh`는 `/etc/os-release`로 배포판을 감지한다. Arch에서는 고정 Chromium의 공식 Arch 절에 있는 `base-devel`, Python, Perl, gperf, NSS/NSPR, ALSA, GLib, GTK, Cairo, D-Bus, Xvfb 등의 패키지와 Titanium의 ImageMagick, librsvg, Pillow, 압축 도구를 `pacman -S --needed`로 설치한다. pacman 기본 서명 정책과 기존 미러 설정을 사용한다. 패키지 파일이 404라면 로컬 DB가 가리키는 동일한 버전과 서명을 [Arch Linux Archive](https://archive.archlinux.org/)에서 확보하거나 시스템 업데이트를 별도 관리 작업으로 계획한다. [고정 Chromium의 Arch 가이드](https://chromium.googlesource.com/chromium/src/+/03768130ff041b65ae5b9ec12e4f1902756ffb44/docs/linux/build_instructions.md#arch-linux)

원본 Titanium `build.sh`에는 `apt-get`, `dpkg --add-architecture i386`, Ubuntu식 패키지명이 하드코딩되어 있다. Chromium의 `build/install-build-deps.sh`도 `install-build-deps.py`를 실행하는 래퍼다. Python 스크립트가 `lsb_release`로 Debian 또는 지원 Ubuntu 코드를 확인하고 `apt-cache`, `dpkg-query`, `apt-get`으로 패키지를 설치한다. `--unsupported` 옵션도 같은 패키지 도구를 사용한다. Ubuntu runner에서는 `bash dev/build.sh host-deps`가 Ubuntu용 기본 패키지와 고정 Chromium의 공식 설치 스크립트를 실행한다. 기존 배포 Actions는 원본 Ubuntu 경로를 사용한다.

Clang 및 lld는 `third_party/llvm-build/Release+Asserts/`, JDK는 `third_party/jdk/current/`, Android 공개 SDK와 NDK는 각각 `third_party/android_sdk/public/`과 `third_party/android_toolchain/ndk/`에 설치된다. Android 대상은 NDK sysroot, Linux 호스트 도구는 Chromium의 Debian Bullseye sysroot를 사용한다. 고정 리비전의 GN 설정은 SDK 플랫폼 `37.2`와 build-tools `37.0.0`을 선택한다. `toolchain`은 호스트 glibc 정보, 고정 GN·Siso·Clang·lld·JDK·SDK 시작 여부와 NDK의 ARM64 헤더 컴파일을 점검한다. 호스트의 시스템 Clang이나 Android SDK를 별도로 지정할 필요가 없다.

Arch에서 실행 파일의 SONAME 요구사항을 현재 호스트 패키지로 해결하기 어렵다면 Ubuntu 24.04의 별도 WSL 배포판 또는 Ubuntu 컨테이너에서 같은 Linux 파일시스템의 소스를 사용할 수 있다. 컨테이너에는 호스트 사용자와 같은 UID로 작업 디렉터리를 연결한다. 같은 체크아웃으로 동시에 빌드하지 않는다. Phase 0에서 추가한 Ubuntu 24.04는 Arch의 프로젝트를 `/mnt/wsl/titanium-phase0`에 연결한 상태에서 의존성을 내려받았고, Arch 빌드가 그 다운로드를 재사용했다.

`sync`는 고정 Chromium, Vanadium 메인과 서브프로젝트 패치, DEPS 및 훅을 준비한다. Vanadium 패치가 동기화와 훅 순서에 관여한다. `patch`는 준비된 체크아웃에 Titanium과 개인 패치를 적용한다.

1. 고정 Chromium 태그와 커밋, `chrome/VERSION`을 대조한다.
2. Vanadium 메인 패치를 임시 디렉터리에 복사해 배포용 필터와 이름 치환을 적용한다.
3. `.gclient`의 Android 설정을 사용해 `gclient sync --no-history --nohooks`를 실행한다.
4. CRX와 필터 목록 입력을 확인한다. V8, 검색엔진 데이터의 시작 HEAD를 Chromium Git 링크와 대조한 뒤 Vanadium의 서브프로젝트 훅을 실행한다. 원본 훅에서 건너뛴 `[tmp]`, `[upstream]` 패치는 로그에 표시된다.
5. Chromium `DEPS` 훅을 실행하고 `patch.sh`를 적용한다. Chromium 및 DevTools의 최종 커밋을 기록하고 Manifest와 확장 자산 연결을 검사한다.
6. `patches/yeongdu/`의 `.patch`를 파일명순으로 적용한다. 개인 패치에 충돌이 나면 `git am`을 중단하고 직전 스택으로 복귀한다.

EasyList 계열의 목록은 첫 성공 바이트를 `inputs/filter_lists_easylist.txt`에 저장하고 곁에 SHA-256 기록을 둔다. Phase 0에서 받은 스냅숏의 SHA-256은 `e351da3d8ab404eeade2bd28b5e68a38c27864f9fe63f409577f351eee5e3`이다. runner 간에 같은 입력을 쓰려면 두 파일을 함께 복사한다. 빈 `inputs/`에서 시작하면 원본과 같은 URL의 당시 목록을 받는다. APK 바이트 단위 재현에는 목록 스냅숏과 호스트 도구·서명 조건도 필요하다.

### 체크아웃과 증분 출력 재사용

`TITANIUM_WORKSPACE=/linux/path/titanium-dev`로 별도 경로를 지정할 수 있다. 초기 `src/`의 클린 Chromium 체크아웃이 고정 커밋이라면 기존 소스와 일치하는 의존성을 재사용한다. 이미 개발 스크립트로 준비한 환경의 `src/`를 옮길 때는 `state/`, `inputs/`, `depot_tools/`와 함께 보관한다. 원본 배포 스크립트로 수정한 체크아웃은 새 워크스페이스에 격리한다.

```bash
./dev.sh build
TITANIUM_JOBS=8 ./dev.sh build
./dev.sh rebuild
```

소스 준비는 완료한 `gclient sync`, 훅, Titanium 패치 상태를 재사용한다. 동기화 기본 동시 작업 수는 8이며 서버가 요청을 제한하면 `TITANIUM_SYNC_JOBS=2`로 낮출 수 있다. `autoninja`가 `src/out/TitaniumDevARM64/`의 Siso 상태와 이전 컴파일 결과를 재사용한다. `build`는 GN 인수가 같으면 생성된 그래프를 재사용한다. 소스가 요구하는 그래프 갱신은 autoninja가 처리한다. `rebuild`는 `gn clean`으로 개발 출력만 정리하고 같은 체크아웃으로 다시 빌드한다. 추가 워크스페이스의 Git 다운로드를 공유하려면 depot_tools의 `GIT_CACHE_PATH`를 Linux 디스크의 mirror 경로로 지정한다. 로컬 재사용은 Siso 기본 동작을 사용한다. [Chromium Siso 문서](https://chromium.googlesource.com/chromium/src/+/main/docs/siso_tips.md)

## 개인 패치 만들기

Chromium 개발 체크아웃에서 기능 브랜치를 만들어 변경을 커밋한다. 대상 파일만 인덱스에 올려 DEPS Git 링크가 포함되지 않도록 한다. 아래 예시는 마지막 커밋을 `git am`이 읽는 메일 형식으로 내보낸다.

```bash
read -r patch_digest build_head < .titanium-dev/state/personal
git -C .titanium-dev/src switch -c work/new-feature
# src의 파일을 수정한다.
git -C .titanium-dev/src add -- path/to/changed_file
git -C .titanium-dev/src commit -m 'Implement feature'
git -C .titanium-dev/src format-patch -1 --stdout > patches/yeongdu/0001-feature.patch
git -C .titanium-dev/src switch --detach "$build_head"
./dev.sh build
```

새 파일도 경로를 지정해 `git add`한다. Git 작성자 정보가 필요하면 Chromium 체크아웃에 로컬로 설정한다. 패치는 Chromium `src/` 기준 상대 경로를 사용한다. 별도 DEPS 저장소에서의 개인 변경은 해당 저장소의 기준 커밋과 적용 순서를 정의한 뒤 추가한다. GitHub에는 개인 소스 변경을 `patches/yeongdu/`의 패치로 반영한다.

## APK 서명 및 설치

빌드 산출물은 `artifacts/<package>/158.0.8127.107-arm64-v8a-build.apk`다. Chromium GN 기본은 소스 내 `chromium-debug.keystore`를 사용한다. 다음 명령은 저장소와 워크스페이스 외부에 있는 키를 사용해 별도 `*-signed.apk`를 만든다. 비밀번호는 `apksigner` 프롬프트에 입력하거나 자동화에서 `TITANIUM_STORE_PASSWORD`와 `TITANIUM_KEY_PASSWORD`로 주입한다. 개인 서명은 빌드 로그를 생성하지 않는다. [Android apksigner](https://developer.android.com/tools/apksigner)

```bash
export TITANIUM_KEYSTORE=/secure/path/morphe-export.p12
export TITANIUM_KEY_ALIAS='<existing-alias>'
./dev.sh sign
./dev.sh install --device "$SERIAL"
# 또는 증분 빌드 → 서명 → 설치
./dev.sh run --device "$SERIAL"
```

Morphe의 PKCS12 내보내기 또는 호환 JKS에 개인키와 인증서가 있다면 재사용할 수 있다. JDK의 `keytool -list -v -keystore "$TITANIUM_KEYSTORE" -alias "$TITANIUM_KEY_ALIAS"`에서 `PrivateKeyEntry`와 인증서 SHA-256을 확인한다. BKS처럼 호환성 확인이 필요한 포맷은 원본을 보존하고 별도 PKCS12 내보내기를 사용한다. 기존 Morphe APK가 있다면 `apksigner verify --print-certs`의 인증서 SHA-256과 비교한다. Phase 0에서 사용자의 기존 키나 APK로 이 검사를 수행하지 않았다. [Morphe 키 내보내기](https://github.com/MorpheApp/morphe-manager/blob/main/docs/backup-and-keystore.md)

같은 패키지의 업데이트에는 기존 앱과 호환되는 서명과 Android가 허용하는 `versionCode`가 필요하다. 원본 Titanium과 함께 설치하려면 예를 들어 `export TITANIUM_PACKAGE_ID=io.github.yeongdu.titanium.dev`로 설정하고 같은 값으로 빌드, 서명, 검증한다. 이 경우 설치 데이터가 분리된다. [Android 앱 서명](https://developer.android.com/studio/publish/app-signing)

`SERIAL`은 `adb devices -l`에 표시되는 시리얼이다. `TITANIUM_DEVICE` 또는 `ANDROID_SERIAL`로 지정할 수도 있다. 대상 지정 없이 실행하려면 연결되고 인증된 기기가 하나여야 한다. Linux ADB는 USB/IP로 연결할 수 있다. Windows ADB를 사용할 때는 `TITANIUM_ADB=adb.exe` 또는 SDK의 `adb.exe`를 WSL 절대 경로(예: `/mnt/c/…/platform-tools/adb.exe`)로 지정한다. WSL 경로는 스크립트에서 `wslpath`로 Windows 경로로 변환한다. 설치는 `adb install -r`로 수행한다. Android가 서명 충돌이나 다운그레이드를 거부하면 명령이 실패하며 기존 데이터는 보존된다. [WSL USB 연결](https://learn.microsoft.com/windows/wsl/connect-usb)

이전 스크립트에서 만든 APK도 첫 `./dev.sh build`를 성공시켜 현재 빌드 기록을 만든 뒤 서명한다. 최신 빌드가 실패했거나 중단되면 이전 서명 APK가 남아 있어도 `sign`과 `install`이 거부된다. 서명된 파일은 빌드 식별자와 두 APK의 SHA-256으로 대조한다.

기기에서 일반 창과 시크릿 창으로 같은 테스트 페이지를 열고 시크릿 방문 기록이 일반 기록에 남지 않는지 확인한다. `chrome://extensions`에서 내장 Titanium 확장의 설치와 팝업 동작을 확인한다. 별도 테스트 확장을 설치하고 실행한 뒤 시크릿 허용 설정에 따른 동작을 확인한다. 빌드를 두 번 실행해 작업 재사용 여부와 두 번째 실행 시간을 기록한다.

## 실패 복구와 공간 관리

- `./dev.sh status`는 체크아웃과 패치 상태, 워크스페이스 잠금, 최근 빌드 결과를 읽는다. `./dev.sh errors`는 최근 빌드에서 실제 오류 후보와 주변 문맥을 추려 공유하기 쉽게 출력한다.
- 터미널의 실시간 출력은 `logs/`에 저장한다. 각 빌드의 `.result` 파일에 시작·종료 시각(epoch), 소요 시간, 종료 코드, APK 경로와 체크섬을 남긴다. 대화형 터미널에서 완료 시 벨을 울리며 `TITANIUM_NOTIFY=0`으로 끈다.
- `state/pending`이 있으면 단계 이름과 시작 커밋을 확인하고 해당 저장소에서 `git status`를 확인한다. 진행 중인 `git am`은 관련 저장소에서 `git am --abort`로 끝낸다. 중단 시 만든 커밋은 `git branch <recovery-name> HEAD`로, 워킹 트리 수정은 경로를 검토한 뒤 별도 stash나 패치로 보존한다.
- 메인 Vanadium 단계는 `src`, 서브프로젝트 단계는 `src/v8`과 `src/third_party/search_engines_data/resources`, Titanium 단계는 `src`와 `src/third_party/devtools-frontend/src`를 각각 `pending`의 시작 커밋과 대조한다. 개인 단계의 복귀점은 `pending`에 기록된 직전 개인 HEAD다. Titanium 단계가 만든 미추적 `src/titanium/dist/`와 필터 파일은 별도 경로에 옮겨 둔다. 완료 상태 파일이 이미 만들어진 경우에는 해당 커밋과 체크아웃을 대조한다. HEAD와 상태 파일이 일치하는 것을 확인한 뒤 `pending`을 백업 경로로 옮기고 재실행한다.
- `df -h .`과 Windows VHDX 호스트 볼륨을 확인한다. `du -sh .titanium-dev/{src,src/out,depot_tools,artifacts,logs}`로 사용량을 구분한다. `clean`으로 개발 출력을 정리할 수 있다. 서명 APK, 패치, 필터 스냅숏과 체크섬을 별도 디스크 또는 NAS에 보관할 수 있다.
- 워크스페이스 한 곳에서 스크립트 한 개만 실행된다. 여러 runner가 동시에 빌드한다면 각자 워크스페이스를 쓴다.

## 업스트림 업데이트와 Phase 1 탐색

업스트림 감지, 후보 워크트리, 롤백 및 실기기 검증 절차는 [Titanium 업데이트 문서](UPDATE.md)에 있다. `./dev.sh update --local`은 현재 기준에 개인 패치만 다시 검사한다.

| 분야 | Chromium `src/` 기준 경로 |
| --- | --- |
| Android 앱 GN, Manifest, Java | `chrome/android/BUILD.gn`, `chrome/android/java/` |
| 일반 창, 탭, 메뉴 | `chrome/android/java/src/org/chromium/chrome/browser/`의 `ChromeTabbedActivity.java`, `tabbed_mode/`, `tabmodel/` |
| 시크릿 정책, 프로필 | `chrome/browser/incognito/android/`, `chrome/browser/profiles/` |
| 확장 설치 및 로딩 | `chrome/browser/extensions/`, `chrome/browser/download/download_crx_util.cc`, `extensions/browser/` |
| Android 확장 툴바와 팝업 | `chrome/browser/ui/android/toolbar/`, `chrome/browser/ui/android/extensions/` |
| Vanadium에서 온 초기화와 설정 | `titanium/chromium_src/`, `titanium/android_config/` |

## Phase 0 실측 기록

2026-12-03 KST 환경의 호스트 glibc는 2.44, 시스템 Python은 3.14.10이었다. Arch 패키지 설치 중 미러에서 파일이 빠진 `libcups 2:2.4.20-1`과 `gtk-update-icon-cache 1:4.24.1-1`은 같은 버전의 패키지와 서명을 공식 Arch 아카이브에서 받아 pacman으로 설치했다. 고정 Chromium의 Clang 및 lld 24.0.0 개발 버전이 이 환경에서 실행됐고 동적 라이브러리 누락이 없었다. ImageMagick 7.1과 librsvg로 원본 아이콘 변환을 시험했다.

고정 Chromium 태그와 커밋, `chrome/VERSION`을 대조했고 Vanadium 메인 패치 292개를 적용했다. CRX 체크섬과 번들러 출력에서 내장 확장의 ID `jlbggdgofbcndkkdimpeccablefilpkm`, 버전 `0.0.1`을 확인했다. 별도 Git 시험 저장소에서는 개인 패치 재적용, 충돌과 형식 오류 후의 이전 상태 복귀를 확인했다.

ARM64 시험용 공유 라이브러리를 링크하고 고정 SDK의 `aapt`로 작은 검증 APK를 조립했다. 고정 JDK 25.0.5와 임시 PKCS12 키로 개발 서명 명령을 시험했고 APK Signature Scheme v3, 패키지 ID, ARM64 라이브러리와 내장 CRX의 체크섬을 검증했다. 이 결과의 대상은 시험 APK다.

Ubuntu에서 먼저 실행한 의존성 동기화는 Chromium Git 서버의 HTTP 429로 중단됐다. Arch에서 기존 체크아웃을 그대로 사용해 Git 동시 작업을 줄이고 HTTP/1.1로 재시도해 동기화와 Chromium 훅을 완료했다. 실제 빌드 체크아웃에서 V8 패치 4개, 검색엔진 데이터 패치 3개를 적용했고 Titanium 오버레이와 DevTools 변경을 검증했다. 첫 GN 실행에서 depot_tools의 `python3_bin_reldir.txt` 누락을 확인해 고정 체크아웃에 공식 `ensure_bootstrap`을 실행하도록 개발 스크립트를 보완했다.

재시도에서 `target_cpu = "arm64"`, `target_os = "android"`, 기본 패키지 ID를 넣은 GN 설정을 생성했고 Siso가 `chrome_public_apk` 컴파일을 시작했다. 최초 컴파일은 12개 병렬 작업으로 진행했다. 약 4만 개 작업을 처리한 뒤 Siso를 정상 중단하고 `TITANIUM_JOBS=18`로 재실행했다. 재실행에서 Chromium 다운로드, 패치, Siso의 컴파일 결과를 재사용했고 초기 남은 작업 수는 약 3만 2천 개였다.

완성 파일은 `.titanium-dev/artifacts/io.github.jqssun.helium/158.0.8127.107-arm64-v8a-build.apk`다. 실제 APK에서 다음을 확인했다.

| 항목 | 결과 |
| --- | --- |
| 패키지와 버전 | `io.github.jqssun.helium`, `158.0.8127.107`, versionCode `812710774` |
| SDK | 최소 29, 대상 36 |
| ABI | `arm64-v8a`, AArch64 ELF 라이브러리 7개 |
| 내장 확장 | Titanium `0.0.1` 인덱스 및 CRX SHA-256 일치 |
| 서명 | Chromium 개발 키, `apksigner`의 APK Signature Scheme v2 검증 통과 |
| 용량 | 337,931,139바이트 |
| SHA-256 | `9d224b94b5aa4c83d98292acb4dcf91948c4e54b6610bc0351b4a821455182a9` |
| 증분 빌드 | Siso 14.13초, 리소스 생성 작업 1개, APK SHA-256 동일 |

로컬 로그는 `logs/build-20261203-195745-h8Qq5J`와 증분 실행의 `logs/build-20261203-210256-pHvIlU`다. Windows ADB의 최종 `devices -l`에는 연결된 기기가 없었다. Galaxy 설치, 앱 실행, 일반·시크릿 창 동작, 확장 설치 및 실행은 기기 연결 후 검증할 항목이다.

## Phase 1: YeongduBrowser 독립 및 브랜딩

Phase 1에서는 Phase 0의 체크아웃(`.titanium-dev/`)과 Siso 증분 출력을 유지한 채, 원본 Titanium(`io.github.jqssun.helium`)과 동시 설치 가능한 독립 개인 브라우저 `YeongduBrowser`(`영두브라우저`)의 브랜딩·패키지 ID·아이콘 파이프라인·버전 관리·개인 서명 체계를 구축했다.

### 개인 설정 분리 (`dev/yeongdu.env`)

업스트림 `dev/versions.env`, `args.gn`, `res/`를 직접 수정하면 `.titanium-dev/state/recipe` 해시가 변경되어 기존 워크스페이스 재사용이 차단되므로, 개인 기본값은 `dev/yeongdu.env`로 분리했다.

| 변수 | 기본값 | 설명 |
| --- | --- | --- |
| `YEONGDU_PROJECT_NAME` | `YeongduBrowser` | APK 파일명 접두사 (`YeongduBrowser-{ChromiumVersion}-r{Revision}-arm64.apk`) |
| `YEONGDU_APP_NAME_EN` | `YeongduBrowser` | 영문 앱 이름 |
| `YEONGDU_APP_NAME_KO` | `영두브라우저` | 한국어 앱 이름 |
| `YEONGDU_PACKAGE_ID` | `io.github.unemployed_union.yeongdubrowser` | 개발 빌드 기본 패키지 ID (`TITANIUM_PACKAGE_ID`로 재정의 가능) |
| `YEONGDU_REVISION` | `1` | 현재 Chromium 버전에 대한 개인 수정 리비전 |

### 개인 패치 구성 (`patches/yeongdu/`)

| 패치 파일 | 범위 및 역할 |
| --- | --- |
| `0001-branding-app-name-and-strings.patch` | `res_titanium_base/values/channel_constants.xml`(영문) 및 `values-ko/channel_constants.xml`(한국어) 추가, `chrome/android/BUILD.gn` 등록, Android UI용 `.grd` 8개와 한국어 `_ko.xtb` 8개의 사용자 표시 `Titanium` 문자열을 `YeongduBrowser`/`영두브라우저`(조사 보정 포함)로 변경. Chromium·Vanadium·Titanium 저작권/라이선스 고지 유지 |
| `0002-package-id-independence.patch` | `chrome/android/java/AndroidManifest.xml`에서 Vanadium의 `<original-package android:name="org.chromium.chrome" />` 제거 |
| `0003-version-display-about-settings.patch` | `AboutChromeSettings.java`에서 `ext_version_enabled` 5자리 `versionName`(`158.0.8127.107.1`)이 존재할 때 설정의 브라우저 정보 화면에 `(r1)` 접미사 표시 |

### 패키지 ID 독립성 분석

Phase 0 병합 매니페스트(`AndroidManifest.merged.xml`)와 관련 Java/XML 소스를 점검한 결과:

- **자동 분리 항목**: `package`, signature permission 5종(`CHILD_SERVICE`, `READ_WRITE_BOOKMARK_FOLDERS`, `TOS_ACKED`, `C2D_MESSAGE`, `DEBUG`), `ContentProvider` 9종(`FileProvider`, `DownloadFileProvider`, `DropDataProvider`, `ClipboardTextDataProvider`, `PdfContentProvider`, `ChromeBrowserProvider`, `PageContentProvider`, `ScreenshotContentProvider`, `AutofillThirdPartyModeContentProvider`), `ChromeTabbedActivity2` `taskAffinity`, `launchershortcuts.xml`의 `targetPackage`는 모두 `{{ manifest_package }}`로 생성된다. Java 코드(`FileProviderHelper`, `DownloadFileProvider` 등)도 런타임 `ContextUtils.getApplicationContext().getPackageName()`을 사용한다.
- **내부 Java 패키지 유지**: `org.chromium.chrome.*`, `app.titanium.*` 등 내부 클래스·패키지명은 변경하지 않는다.
- **패키지·서명 변경에 따른 공식 서비스 제한사항**:
  - **Google Play Services / GMS 서명 검증 기능**: Google 계정 동기화, Google Safe Browsing 확장 기능, 일부 GMS 내부 브로드캐스트(`com.google.android.gms.permission.INTERNAL_BROADCAST`)는 공식 Chrome 서명이 아니므로 제한된다.
  - **Digital Asset Links / 앱 링크 / WebAPK**: `assetlinks.json`에 등록되지 않은 패키지/서명이므로 제3자 도메인의 자동 앱 링크 검증이나 Google Play 기반 WebAPK 민팅 서버를 사용할 수 없다(일반 PWA 바로가기 및 로컬 설치는 정상 동작).
  - **패스키 / Credential Manager**: Android 14+ Credential Manager API 및 기본 패스키 제공자 연동은 지원되나, Google Password Manager의 공식 Chrome 전용 특권 경로는 서명 차이로 제한될 수 있다.
  - **Native Messaging / 외부 앱 통신**: 외부 앱이나 확장이 패키지명·서명을 명시적으로 허용 목록에 두는 경우 `io.github.unemployed_union.yeongdubrowser`와 개인 인증서 SHA-256을 등록해야 한다.
  - 보안 정책, 인증서 검증, Digital Asset Links를 우회하지 않는다.

### 아이콘 리소스 관리 (`res/yeongdu/`)

- `res/yeongdu/generate-icons.sh`가 `apply_personal()` 단계에서 자동 호출된다.
- 최종 아이콘 파일이 없으면 Titanium 기본 아이콘을 유지하므로 즉시 빌드 가능하다.
- 추후 `res/yeongdu/`에 `icon.svg`(또는 `icon.png`), 선택적으로 `foreground.svg`/`background.svg`, `themed_app_icon.xml`, `ic_chrome.xml`을 배치한 뒤 `./dev.sh patch` 또는 `./dev.sh build`를 실행하면 `mdpi`~`xxxhdpi` 전체 해상도가 자동 생성·반영된다. 상세 규격은 [res/yeongdu/README.md](../res/yeongdu/README.md)에 있다.

### 버전 관리 방식

- `chrome/VERSION`(`158.0.8127.107`)은 수정하지 않는다. `0003`은 Android 패키지 버전이 소스 버전에 숫자 리비전을 붙인 형식이면 네이티브 `GetVersionNumber()`에서 소스 버전만 반환한다. Web Store 버전 API와 확장 업데이트 요청은 그 값을 사용한다.
- `dev/build.sh`는 `YEONGDU_REVISION > 0`일 때 Vanadium이 제공하는 GN 옵션 `ext_version_enabled = true`, `ext_version_increment = "$YEONGDU_REVISION"`을 `out/TitaniumDevARM64/args.gn`에 추가한다.
- 결과물:
  - `android:versionName`: `158.0.8127.107.1`
  - `android:versionCode`: `(BUILD * 1000 + PATCH + YEONGDU_REVISION) * 100 + ABI_SUFFIX` (`r0`→`...107xx`, `r1`→`...108xx`, `r2`→`...109xx`)
  - 설정 → 영두브라우저 정보: `영두브라우저 158.0.8127.107 (r1)`
  - APK 파일명: `YeongduBrowser-158.0.8127.107-r1-arm64.apk` / `YeongduBrowser-158.0.8127.107-r1-arm64-signed.apk`
- **업스트림 업데이트 주의**: Chromium 패치 번호가 1만 증가(`107`→`108`)했는데 이전 버전에서 `YEONGDU_REVISION >= 2`를 사용했다면 `PATCH + YEONGDU_REVISION`이 이전 `versionCode`보다 커지도록 `YEONGDU_REVISION`을 조정해야 다운그레이드 오류 없이 업데이트 설치된다.

### 개인 서명 키 확인 및 서명 (`./dev.sh check-key`, `./dev.sh sign`)

기존 Morphe PKCS12(`.p12`) 또는 JKS(`.jks`) 키를 저장소·워크스페이스 외부 경로에 두고 사용한다.

```bash
export TITANIUM_KEYSTORE=/secure/path/morphe-export.p12
export TITANIUM_KEY_ALIAS='<existing-alias>'
# 선택: 비밀번호 파일 사용 (또는 미설정 시 대화형 프롬프트 입력)
# export TITANIUM_STORE_PASS_FILE=/secure/path/store.pass
# export TITANIUM_KEY_PASS_FILE=/secure/path/key.pass

# 1. 키 형식, PrivateKeyEntry, SHA-256 지문 확인 (로그 파일 미생성)
./dev.sh check-key

# 2. 증분 빌드 → 개인 서명 → 실기기 설치
./dev.sh build
./dev.sh sign
./dev.sh install --device "$SERIAL"
```

- `check-key`와 `sign`은 `tee` 빌드 로그 밖에서 실행되며 비밀번호 환경변수(`TITANIUM_STORE_PASSWORD`, `TITANIUM_KEY_PASSWORD`, `*_PASS_FILE`)는 빌드 서브셸에 전달되지 않는다.
- BKS(`.bks`) 파일은 `apksigner`가 직접 지원하지 않으므로 원본을 보존한 채 Morphe에서 PKCS12로 내보낸 사본을 사용한다.
- 향후 GitHub Actions에서는 base64 시크릿을 러너 임시 경로에 디코딩하고 `TITANIUM_STORE_PASSWORD`/`TITANIUM_KEY_PASSWORD` 또는 `*_PASS_FILE`로 주입해 동일한 `./dev.sh sign` 경로를 재사용할 수 있다.

## Phase 2: 하단 툴바 구현 및 커스터마이징

Phase 2에서는 기존 Morphe 프로젝트(`/mnt/e/Project/YeongduTitanium`, 읽기 전용 참고)의 하단 툴바 요구사항과 분석 결과를 바이트코드 우회 없이 Chromium 158의 네이티브 `AndroidBottomBar`·`ActionRegistry`·`BottomControlsMediator`·`AppearanceSettingsFragment` 구조로 이식했다.

### Morphe 구현 대비 네이티브 이식 의사결정

- **바이너리 우회 제거**: Morphe에서는 바이트코드 제약으로 `ActionId.GLIC (5)`을 뒤로 가기로, `ActionId.NEW_TAB (4)`을 앞으로 가기로 재사용하고 `BottomBarBridge`/`WeakHashMap`을 썼으나, 소스 수준에서는 Chromium에 이미 존재하는 `ActionId.BACK_BUTTON (3)`을 그대로 활용하고 `ActionId.FORWARD_BUTTON (6)`을 정식 추가했다.
- **의존성 비순환 설계**: `actions:java`가 `bottombar:config_java`에 의존하므로 `BottomBarConfigUtils`의 저장 포맷은 숫자 인덱스 하드코딩 대신 의미 있는 문자열 토큰(`back`, `forward`, `home`, `tab_switcher`, `app_menu`, `new_tab`)을 사용하고, `bottombar:java`에서 `ActionId.*` 상수로 매핑해 GN 순환 의존성과 업스트림 `ActionId` 번호 변경 리스크를 차단했다.
- **높이 및 버튼 구성 실시간 반영**: `BottomBarMediator`가 수명 기간 동안 `OnSharedPreferenceChangeListener`를 유지하여 `Chrome.BottomBar.HeightDp`(48dp/56dp)와 `Chrome.BottomBar.ButtonOrder` 변경 시 브라우저 재시작 없이 `BottomBarView`·`BottomControlsMediator`·`BrowserControlsSizer`에 즉시 반영한다.

### Phase 2 개인 패치 구성 (`patches/yeongdu/`)

| 패치 파일 | 책임 및 주요 변경 |
| --- | --- |
| `0004-bottombar-enable-and-omnibox-independence.patch` | `kAndroidBottomBar` / `sAndroidBottomBar` 기본 활성화, 기본 높이 `48dp`, `ChromePreferenceKeys`(`BOTTOM_BAR_HEIGHT_DP`, `BOTTOM_BAR_BUTTON_ORDER`), `BottomBarConfigUtils` 커스터마이징 API, `ToolbarVariationUtils.shouldBackButtonBeInOmnibox()`로 하단 바에 뒤로 버튼이 있을 때 상단 주소창의 중복 뒤로 버튼 숨김 |
| `0005-bottombar-compact-height-and-insets.patch` | `dimens.xml`의 `bottom_bar_button_padding_vertical`을 `0dp`로 정리, `BottomBarUtils.getBottomBarHeight()`가 상·하단 주소창 위치와 무관하게 `48dp`/`56dp`를 View·Compositor·`BrowserControlsSizer`에 일관 적용, `BottomBarButtonContainer` 슬롯 단위 `TouchDelegate`로 전체 셀 터치 영역 확보, `BottomBarView` 리플/테마/지연 인플레이트 시 세로 패딩 복원 차단, `HEIGHT_DP` 실시간 리사이즈 |
| `0006-bottombar-nav-buttons-and-layout.patch` | `ActionId.FORWARD_BUTTON (6)` 추가, `ActionUtils`에 `arrow_back_24px`/`arrow_forward_24px`(24dp) 등록, `bottom_bar_layout.xml` 기본 5버튼 배치(`뒤로 → 앞으로 → 홈 → 탭 전환 → 메뉴`), `BottomBarView.applyButtonOrder()` 동적 순서 재배치, `ToolbarManager`의 `mToolbarTabController.back()/forward()` 및 `onBackPressStateChanged()` 연동으로 일반·시크릿 창별 탐색 기록 상태 즉시 동기화 |
| `0007-bottombar-customization-settings.patch` | `AppearanceSettingsFragment`에 `하단 툴바 맞춤설정` 항목 추가, `BottomBarSettingsFragment` 신설(높이 `48dp`/`56dp` 선택, 6개 버튼 표시·숨김 및 좌/우 순서 변경, `기본 설정 복원`), `SettingsFragmentRegistry`·`SearchIndexProviderRegistry`·`chrome_java_sources.gni`·`chrome_java_resources.gni` 등록, 영문·한국어(GRIT fingerprint ID) 문자열 추가 |

### WindowInsets·스크롤·일반/시크릿 모드 동작

- **WindowInsets / Edge-to-Edge**: `BottomBarView`는 순수 바 높이(`48dp`/`56dp`)만 가지며, 시스템 내비게이션 바(제스처 힌트 표시/숨김, 3버튼, 가로 화면) 인셋은 외부 `BottomControlsMediator`(`EdgeToEdgeController.getBottomInsetPx()`)가 `BottomControlsProperties.BOTTOM_PADDING`으로 적용한다. 키보드 표시 및 전체 화면 동영상 진입 시 `BottomControlsMediator`가 자동으로 하단 바를 숨긴다.
- **일반·시크릿 호환성**: 두 모드는 동일한 `BottomBarConfigUtils` 설정(높이, 버튼 구성·순서)을 공유하면서 각 창의 `ToolbarManager`·`LocationBarModel`·`ToolbarTabControllerImpl`·`TabModelSelector`·`ThemeColorProvider` 인스턴스를 독립적으로 사용한다. 일반·시크릿 Activity 통합은 Phase 3~4 범위다.

### Phase 2 사전 검증 기록

- `./dev.sh update --local`: Titanium 기준(`2efde655...`) 대비 개인 패치 7개(`0001`~`0007`) 충돌 없음 통과
- `./dev.sh patch` 2회 연속 실행: 7개 패치 정상 적용(`b4438ec4...`) 및 중복 적용 없음(멱등성) 확인
- `gn gen out/TitaniumDevARM64` 및 `gn check` (`//chrome/browser/ui/android/bottombar:*`, `//chrome/browser/ui/android/actions:*`): 100,585개 타깃 생성 및 의존성 검사 통과
- XML/GRDP/XTB 파싱, 수정된 Java 파일 8개 import 및 `R.string.bottom_bar_*`·`R.string.cancel` 심볼 정적 검사 통과
- **미검증(사용자 빌드·실기기 테스트 대기)**: `autoninja` 증분 컴파일, 개인 키 서명, Galaxy ARM64 실기기 UI/제스처/스크롤/일반·시크릿 동작 확인

## Phase 3A: 일반 모드와 시크릿 모드 단일 Activity 통합 (핵심 기반)

Phase 3A에서는 기존 Titanium의 강제 별도 시크릿 창(`shouldOpenIncognitoAsWindow()`) 구조를 제거하고, Chromium 158의 네이티브 `SupportedProfileType.MIXED`·`TabModelSelector`·OTR `Profile` 기반 단일 Activity / 단일 Task 통합을 구현했다. 기존 Morphe 프로젝트(`/mnt/e/Project/YeongduTitanium/HANDOFF.md`, Phase 4.5~5.5 분석 결과, 읽기 전용 참고)에서 확인된 핵심 리스크(OTR 스토리지 누수, 단일 프로필 확장 툴바 바인딩, `MIXED` 창 활성 포커스 충돌)를 소스 수준에서 해결했다.

### Titanium 원인 분석 및 설계 의사결정

- **별도 시크릿 Activity 분리 원인**: 업스트림 Titanium `patch.sh` 134행이 `IncognitoUtils.shouldOpenIncognitoAsWindow()` 선두에 `if (true) return true;`를 주입해 폰에서도 시크릿 모드가 별도 `ChromeTabbedActivity` / 별도 Android Task(최근 실행 앱 카드 2개)로 열렸다. 또한 `patch.sh` 173행이 앱 메뉴에 별도 일반 창 전환 항목(`R.id.incognito_toggle_menu_id`)을 무조건 추가했다.
- **네이티브 `MIXED` 단일 Activity 복원**: 강제 `if (true) return true;`를 제거하면 스마트폰 및 폴더블(< 10인치)에서 Chromium 원본 `SupportedProfileType.MIXED`가 동작한다. 단일 `ChromeTabbedActivity`·단일 Android Task 안에서 `TabModelSelectorImpl`이 일반 `TabModel`과 지연 생성 `IncognitoTabModelImpl`(OTR `Profile`)을 함께 보유하며, Hub 탭 스위처(`PaneId.TAB_SWITCHER` ↔ `PaneId.INCOGNITO_TAB_SWITCHER`)와 메뉴(`새 탭` / `새 시크릿 탭`)로 양방향 전환이 가능하다.
- **최근 실행 앱 스냅샷 보호(`FLAG_SECURE`)**: Chromium 네이티브 `IncognitoTabbedSnapshotController`가 `TabModelSelector.getCurrentTabModelSupplier()`와 `LayoutType.HUB`를 관찰하여 시크릿 표시 중에만 `FLAG_SECURE`(또는 Android 13+ `setRecentsScreenshotEnabled(false)`)를 적용하고 일반 복귀 시 해제한다.
- **치명적 OTR 프로필·스토리지 누수 수정**:
  - Titanium `patch.sh` 133행(`extensions/browser/process_manager.cc`)이 OTR 프로필에서도 확장 백그라운드 호스트를 기동하게 만들었고, `patch.sh` 186~191행(`profile_destroyer.cc`)이 `crbug.com/40274462` UAF 회피용으로 `if (HasLiveWebContentsForBrowserContext(profile)) return;`을 삽입했다.
  - 이로 인해 마지막 시크릿 탭을 닫을 때 확장 백그라운드 `WebContents`나 종료 중인 탭/팝업 `WebContents`가 남아 있으면 OTR `Profile` 파기가 영구 중단되어 `StoragePartition`(Cookies, LocalStorage, SessionStorage, IndexedDB, CacheStorage)이 앱 강제 종료 전까지 잔존하는 프라이버시 결함이 발생했다.
  - 수정: `ProfileDestroyer::DestroyOTRProfileWhenAppropriateWithTimeout()`에서 OTR `extensions::ProcessManager`의 백그라운드 호스트를 `CloseBackgroundHosts()`로 정리한다. `WebContents` 정리가 남아 있으면 `base::WeakPtr<Profile>`을 사용해 100ms 간격으로 최대 20회 검사하며, 살아 있는 `WebContents`가 있으면 안전 검사에서 파기를 보류한다. 시크릿 세션 종료 후 저장소 삭제는 실기기에서 별도로 검증한다.
  - Java 측 `IncognitoProfileDestroyer`도 마지막 시크릿 탭 종료 시점에 시크릿 모델이 아직 활성 상태였던 경우 `mPendingDestroyProfile`을 보관했다가 일반 모델로 전환되는 즉시 `ProfileManager.destroyWhenAppropriate()`를 호출하도록 보강했다(새 시크릿 탭 생성 시 즉시 취소).
- **`MIXED` 모드 확장 툴바 재바인딩 및 활성 창 포커스 수정**:
  - `ToolbarManager`는 초기 `TabModel`의 `Profile`(일반)에 `ExtensionsToolbarCoordinator`를 1회만 바인딩하고 `getTabCreator(false)`를 하드코딩했다. 이를 `mCurrentTabModelObserver`와 `IncognitoTabModelObserver`에 연동해 일반 ↔ 시크릿 전환 시 기존 `ChromeAndroidTaskFeature`를 제거(`ChromeAndroidTask.removeFeature()`)하고 `R.id.extensions_toolbar_container`를 동일 위치·`LayoutParams`의 `ViewStub`으로 교체한 뒤 활성 `Profile`과 `getTabCreator(profile.isOffTheRecord())`로 재바인딩하도록 수정했다.
  - `ChromeAndroidTaskImpl.IncognitoTabModelObserverImpl.didBecomeEmpty()`에서 OTR `AndroidBrowserWindow` 파기 전에 `removeAllFeaturesForProfile(incognitoProfile)`을 먼저 호출해 네이티브 `BrowserWindowInterface` UAF를 차단했다.
  - `AndroidBaseWindow.isActive()`가 `MIXED` 모드에서 일반·시크릿 두 창 모두 `true`를 반환하던 문제를 `ChromeAndroidTaskImpl.isBrowserWindowActive()`로 수정해 현재 선택된 `TabModel`의 `AndroidBrowserWindow`만 활성으로 보고하도록 했다.
- **Phase 2 하단 툴바 재바인딩**: `ToolbarManager.onTabOrModelChanged()`에서 `updateBottomBarNavigationButtons()`를 호출해 일반 ↔ 시크릿(및 NTP 포함) 전환 즉시 하단 바 뒤로/앞으로 활성 상태가 동기화되도록 보강했다. `BottomBarMediator`(테마/틴트), `TabSwitcherActionProvider`(탭 카운트), `HomeButtonCoordinator`(모드 유지), `MenuButtonCoordinator`는 `TabModelSelector`와 `ThemeColorProvider`를 통해 자동 동기화된다.

### Phase 3A 개인 패치 구성 (`patches/yeongdu/`)

| 패치 파일 | 책임 및 주요 변경 |
| --- | --- |
| `0008-incognito-single-activity-mixed-mode.patch` | `IncognitoUtils.shouldOpenIncognitoAsWindow()`의 Titanium 강제 `if (true) return true;` 제거, `TabbedAppMenuPropertiesDelegate`의 `incognito_toggle_menu_id` 항목(2곳)을 `separateIncognitoWindow` 조건으로 제한 |
| `0009-incognito-otr-profile-destruction-fix.patch` | `profile_destroyer.cc`에서 OTR `ProcessManager::CloseBackgroundHosts()` 선행 종료 + `WeakPtr<Profile>` 기반 제한 재시도로 OTR `Profile`/`StoragePartition` 누수 및 UAF 동시 해결, `chrome/browser/profiles/BUILD.gn`에 `enable_extensions_core`용 `//extensions/browser` 의존성 추가, `IncognitoProfileDestroyer.java` 지연 파기 보강 |
| `0010-incognito-mixed-extensions-and-toolbar-rebind.patch` | `ChromeAndroidTask.removeFeature()` 추가, `ChromeAndroidTaskImpl`에서 `didBecomeEmpty()` 시 프로필 스코프 피처 선행 제거 및 `isBrowserWindowActive()` 추가, `AndroidBaseWindow.isActive()`의 `MIXED` 활성 창 판별 수정, `ToolbarManager`의 `ExtensionsToolbarCoordinator` 프로필별 재바인딩(`getTabCreator(isOffTheRecord)`) 및 `onTabOrModelChanged()` 하단 바 뒤로/앞으로 동기화 |

### Phase 3A 사전 검증 기록

- `./dev.sh update --local`: Titanium 기준(`2efde655...`) 대비 개인 패치 10개(`0001`~`0010`) 충돌 없음 통과
- `./dev.sh patch` 2회 연속 실행: 10개 패치 정상 적용(`ea35ff99f3db00972b14bc0883dab631f7b79136`) 및 중복 적용 없음(멱등성) 확인
- `gn gen out/TitaniumDevARM64`: 100,585개 타깃 생성 통과
- `gn check out/TitaniumDevARM64` (`//chrome/browser/profiles:profile_manager_impl`, `//chrome/browser/incognito:java`, `//chrome/browser/ui/browser_window/internal:*`): 헤더 및 타깃 의존성 검사 통과
- Java/C++ 심볼·시그니처 정적 검사(`MonotonicObservableSupplier.addSyncObserver`, `IncognitoTabModelObserver`, `ChromeAndroidTask.isDestroyed`, `ProcessManagerFactory::GetForBrowserContextIfExists` 등) 통과
- **미검증(사용자 빌드·실기기 테스트 대기)**: `autoninja` 증분 컴파일, 개인 키 서명, Galaxy ARM64 실기기에서 일반↔시크릿 전환·단일 Task·`FLAG_SECURE`·5종 스토리지 격리 및 마지막 시크릿 탭 종료 후 초기화 검증, 확장 팝업/아이콘 프로필별 동작 확인

### 이후 세션(Phase 3B / 3C / 4)으로 연기된 항목

- 일반 ↔ 시크릿 전환 세부 애니메이션 및 UX 다듬기
- 시크릿 빈 상태(Empty Pane) 화면 디자인 개선 및 상시 시크릿 탭 스위처 진입 UI
- 현재 페이지를 반대 모드(일반 ↔ 시크릿)에서 여는 부가 메뉴 기능
- 확장 프로그램 브리지 심화 개선(예: Dark Reader 시크릿 컨텍스트 브리지 등 실기기 재현 후 대응)
- 광범위한 리팩토링 및 UI 완성도 향상

## Phase 3B: 일반·시크릿 모드 전환 UI 및 애니메이션 개선

Phase 3B에서는 Phase 3A의 단일 Activity / 단일 Task(`SupportedProfileType.MIXED`) 및 OTR 파기 수정 구조를 그대로 유지하면서, Chrome 스타일의 Hub 전환 UI·애니메이션·시크릿 빈 상태·배경색 통일·현재 페이지 모드 변경 기능을 Chromium 네이티브 컴포넌트 중심으로 구현했다. (참고: Phase 3A의 실기기 컴파일·동작 검증은 아직 미실행 상태이며, Phase 3A~3B 통합 증분 빌드로 함께 검증할 수 있다.)

### 설계 및 Chromium 재사용 범위

- **모드 전환 버튼 위치 통일 (`0011`)**: `HubToolbarView`의 Material `TabLayout`(`[TAB_SWITCHER, INCOGNITO_TAB_SWITCHER]`)과 고정 순서를 그대로 재사용하되, `IncognitoTabSwitcherPane`이 시크릿 탭이 0개일 때도 `mReferenceButtonDataSupplier`를 `null`로 비우지 않고 상시 유지하도록 수정했다. 이로써 일반/시크릿 모드, 탭 개수, 제목 길이, 세로/가로 화면과 무관하게 전환 버튼의 X/Y 좌표가 고정된다. 동시에 `shouldEagerlyCreateCoordinator()`는 실제 시크릿 탭이 1개 이상일 때만 `true`를 반환해 빈 상태에서 불필요한 코디네이터 생성을 피한다.
- **시크릿 빈 상태 화면 (`0011`)**: 시크릿 탭이 0개이고 재인증 화면이 표시되지 않을 때, `IncognitoTabSwitcherPane` 루트 뷰에 중앙 정렬 빈 상태 컨테이너를 표시한다. Chromium `R.drawable.ic_incognito`, 간결한 안내 및 개인정보 보호 고지, Chromium `ButtonCompat`(`FilledButtonThemeOverlay`, `R.drawable.new_tab_icon`, `R.string.button_new_incognito_tab`, 500ms 중복 클릭 방지)을 배치하며, `WindowInsetsCompat`(시스템 바 + 디스플레이 컷아웃) 하단·좌우 패딩을 적용해 상단 Hub 툴바와 하단 시스템 내비게이션 사이의 실제 콘텐츠 영역 중앙에 정렬한다. 빈 상태 진입만으로는 시크릿 탭을 강제 생성하지 않는다.
- **Chrome 스타일 전환 애니메이션 및 배경색 통일 (`0012`)**:
  - Chromium 158에 내장된 `HubPaneSwipeCoordinator`·`HubPaneSwipeAnimator`(좌우 슬라이드 + 빠른 전환 시 `forceFinishAnimation()` + 스와이프 전환)와 `HubColorMixer`/`SingleHubViewColorBlend`를 그대로 재사용한다.
  - `HubPaneSwipeAnimator.animateSlideTransition()`에서 레이아웃 전(`containerWidth <= 0`) 또는 Android 시스템 애니메이션 비활성화(`!ValueAnimator.areAnimatorsEnabled()`) 시 이전 뷰 제거·`translationX` 초기화·새 뷰 부착·완료 콜백(`progress=1f`, `onAnimationEnd`)을 동기 실행해 뷰 잔존 및 상태 불일치를 방지했다.
  - `HubCoordinator`의 루트 컨테이너(`mMainHubParent`)에도 `SingleHubViewColorBlend`(`HubColors.getBackgroundColor`)를 등록해 상단 상태바, Hub 툴바, 탭 목록/빈 상태, 하단 제스처/내비게이션 영역(One UI 제스처 힌트 숨김 포함)이 하나의 통일된 배경색으로 부드럽게 보간되도록 했다.
  - Phase 2 하단 툴바는 기존 정책(`BottomBarConfigUtils.shouldShowOnGts() == false`)에 따라 Hub 진입 시 `BottomBarMediator`가 숨기며 `HubBottomToolbarCoordinator`가 생성되지 않아 하단 빈 공간을 예약하지 않는다.
- **현재 페이지를 다른 모드에서 열기 (`0013`)**:
  - 앱 메뉴(`TabbedAppMenuPropertiesDelegate`, 서브메뉴 유무 양쪽 경로)의 `새 시크릿 탭` 바로 아래에 `open_in_other_mode_menu_id` 항목을 추가했다.
  - 보안 정책: `http`/`https` 스킴이면서 내장 자격 증명(`username`/`password`)이 없는 유효한 `GURL`일 때만 노출·실행된다. 기존 `WebContents` 이전 없이 대상 프로필의 `TabCreator.createNewTab(new LoadUrlParams(urlSpec), TabLaunchType.FROM_CHROME_UI, null)`로 새 탭만 생성하며, 쿠키·인증 정보·POST 본문·저장소는 전달하지 않고 기존 탭을 유지한다.
  - 시크릿 → 일반 전환 시에는 Chromium `ModalDialogManager`(`SimpleModalDialogController`) 확인 대화상자로 방문 기록 저장 가능성을 고지하고 명시적 `열기` 선택 시에만 일반 탭을 연다.

### Phase 3B 개인 패치 구성 (`patches/yeongdu/`)

| 패치 파일 | 책임 및 주요 변경 |
| --- | --- |
| `0011-hub-incognito-switcher-and-empty-state.patch` | `IncognitoTabSwitcherPane`의 모드 전환 버튼 상시 유지, 시크릿 탭 0개 시 중앙 정렬 빈 상태(아이콘·안내·개인정보 고지·디바운스 `ButtonCompat`·`WindowInsetsCompat` 패딩), 영문·한국어 GRIT 문자열 추가 |
| `0012-hub-mode-transition-animation-and-surface.patch` | `HubPaneSwipeAnimator`의 시스템 애니메이션 비활성화/레이아웃 전 안전 전환 처리, `HubCoordinator` 루트 컨테이너 `SingleHubViewColorBlend` 배경색 통일 |
| `0013-open-current-page-in-other-mode.patch` | `ids.xml`의 `open_in_other_mode_menu_id`, `TabbedAppMenuPropertiesDelegate` 메뉴 노출(스킴·자격증명 필터링), `ChromeTabbedActivity.openCurrentPageInOtherMode()` 새 탭 생성 및 시크릿→일반 `ModalDialogManager` 확인 대화상자, 영문·한국어 GRIT 문자열 추가 |

### Phase 3B 사전 검증 기록

- `./dev.sh update --local`: Titanium 기준(`2efde655...`) 대비 전체 13개 개인 패치(`0001`~`0013`) 충돌 없음 통과
- `./dev.sh patch` 2회 연속 실행: 13개 패치 적용(`ec3bb2c4304bcf3bf7f499a9dc6e2cc3328d5e0e`) 및 멱등성 확인
- XML 파싱 및 중복 번역 ID 검증: `android_chrome_strings.grd`, 수정된 한국어 `.xtb` 8개(`android_chrome_strings_ko.xtb` 포함), `ids.xml` 정상 통과
- GRIT 단독 빌드 검증: `out/TitaniumDevARM64/siso_failed_commands.sh`(`//chrome/browser/ui/android/strings:ui_strings_grd__grit_grit`) 재실행 종료 코드 0 확인 (`0013`은 기존 `R.string.open_download_dialog_open_text` 재사용으로 중복 ID `4881695831933465202` 제거)
- `gn check out/TitaniumDevARM64` (`//chrome/browser/hub/internal:*`, `//chrome/android/features/tab_ui:*`): 헤더·의존성 검사 통과
- **미검증(사용자 빌드·실기기 테스트 대기)**: `autoninja` 증분 컴파일, 개인 키 서명, Galaxy ARM64 실기기 UI/애니메이션/One UI 제스처 힌트/회전/프라이버시 검증 및 UI 단위 테스트 실행(`chrome_junit_tests`)

## Phase 3B.2 Chrome 웹 스토어 호환성

Chromium 158의 Android `GetVersionNumber()`는 APK의 `versionName`을 읽는다. Phase 1에서 추가한 다섯 번째 버전 필드가 `chrome.webstorePrivate.getFullChromeVersion()`에도 전달됐다. Chrome 웹 스토어의 버전 비교는 이 API의 응답을 UA보다 우선 사용하고, 숫자로 된 다섯 필드 문자열을 해석하지 못한다. 영두브라우저 수정 전 APK의 Galaxy 응답은 `158.0.8127.107.1`이었고, 같은 소스 버전의 Titanium 기준 APK는 `158.0.8127.107`이었다.

Titanium은 웹 스토어 호스트에 데스크톱 사이트 설정을 적용한다. `is_desktop_android=true`에서 생성되는 `ENABLE_DESKTOP_ANDROID_EXTENSIONS=1`, `ENABLE_EXTENSIONS_CORE=1`, `ENABLE_EXTENSIONS=0`은 정상 조합이다. 수정 전 Galaxy에서도 데스크톱 UA와 Client Hints, 설치 API 및 Dark Reader의 `Chrome에 추가` 버튼을 확인했다.

개인 서명 설정을 불러온 뒤 `./dev.sh run --device "$SERIAL"`로 빌드, 서명, 업데이트 설치를 실행한다. 일반 탭에서 다음 순서로 확인한다.

1. `chrome://version`의 Chromium 버전이 `158.0.8127.107`이고, 설정의 앱 정보에 개인 리비전이 표시되는지 확인한다.
2. `chrome://extensions` 관리 화면에서 내장 Titanium Extension이 표시되는지 확인하고 메뉴에서 해당 확장 프로그램을 열어 본다.
3. [Dark Reader의 웹 스토어 페이지](https://chromewebstore.google.com/detail/dark-reader/eimadpbcbfnmbkopoojfekhnkhdbieeh)를 열어 `Chrome에 추가`를 누르고, 설치 확인 대화상자에서 승인한다. `chrome://extensions`에서 Dark Reader가 설치되고 활성화됐는지 확인한다.
4. `https://example.com/`을 열고 확장 프로그램 메뉴에서 Dark Reader 팝업을 연다. Dark Reader를 켜고 끄면서 페이지 색이 바뀌는지 확인한다.

수정 후 APK에서 위 설치·실행 절차는 아직 검증하지 않았다. 설치가 막히면 업데이트 안내가 뜨는 위치, 설치 버튼 및 확인 대화상자 표시 여부, `chrome://version`의 값을 함께 기록한다.

## Phase 4A MIXED 모드 확장 창 호환성

Morphe의 `DARK_READER_FIX.md`에는 11월 28일 Galaxy 진단에서 시크릿 탭 이벤트가 도착했지만 `tabs.query`와 `windows.getAll`에 시크릿 창이 나타나지 않았다고 기록되어 있다. 툴바 재바인딩과 창 우선순위만 바꾼 실험에서는 누락이 남았다. 컨트롤러를 등록한 빌드에서 Dark Reader Dynamic, 팝업과 사이트별 토글이 복구됐고, 후속 5.4.1은 포커스를 수정했다. 저장소 초기화는 별도 5.5 빌드에서 실측했다. 참고 경로는 `/mnt/e/Project/YeongduTitanium`이다.

Chromium `158.0.8127.107`에도 같은 등록 공백이 있었다. `ChromeActivity`는 시작 프로필로 `ExtensionWindowControllerBridge`를 만들고, 이후 생성된 창은 `ChromeAndroidTaskImpl`에서 `TabModel`과 브라우저 컬렉션에만 연결했다. `0014`는 시작 시 이미 존재하는 창과 나중에 생성되는 창 모두에 `Profile`·Activity 키로 기존 브리지를 등록한다. 마지막 시크릿 탭 종료 시 해당 창의 기능만 정리하고, JNI 컨트롤러를 `TabModel`과 네이티브 창을 해제하기 전에 제거한다.

`tabs.query`와 `tabs.get`은 기존 컨트롤러와 탭 모델을 사용한다. `windows.getAll`과 `windows.getCurrent`는 같은 컨트롤러 목록에서 정상 창과 시크릿 창을 구분한다. `windows.getLastFocused`와 `tabs.query({lastFocusedWindow: true})`는 실제 브라우저 창의 활성화 순서를 사용한다. 포커스 알림도 동일한 창의 기존 JNI 브리지를 통해 보낸다. 탭 이벤트 라우터, `CanOperateOnWindow`, 시크릿 허용 및 spanning/split 검사, OTR 프로필·저장소는 기존 경로를 사용한다.

Titanium 기준에 개인 패치 14개를 대조하고 개발 체크아웃에도 적용했다. 변경 Java 타입 검사, JNI 생성, 변경 C++의 ARM64 구문 검사와 포커스 알림 순서의 호스트 검사를 통과했다. Galaxy의 기존 APK에서 Dark Reader 서비스 워커는 확인했지만 DevTools 연결이 끊겨 이전·수정 APK의 런타임 API 응답을 대조하지 못했다.

### Galaxy 확인 절차

개인 서명 설정을 불러온 뒤 증분 빌드와 업데이트 설치를 실행한다.

```bash
./dev.sh run --device "$SERIAL"
```

별도 터미널에서 기존 합성 페이지 서버를 실행하고, 빌드에 사용한 ADB로 포트를 연결한다.

```bash
PYTHONDONTWRITEBYTECODE=1 python3 /mnt/e/Project/YeongduTitanium/experiments/phase52/navigation_fixture.py
```

```bash
"${TITANIUM_ADB:-adb}" -s "$SERIAL" reverse tcp:8787 tcp:8787
```

1. 일반·시크릿 탭에서 각각 `http://127.0.0.1:8787/nav/a`와 `http://localhost:8787/nav/b`를 연다. Dark Reader를 Dynamic으로 설정하고 실제 페이지 배경과 텍스트, 팝업의 현재 도메인, 한 사이트만 끄고 켰을 때의 화면 변화를 확인한다. 새로고침·뒤로/앞으로·두 호스트 이동과 여러 차례 모드 전환 후 같은 항목을 다시 확인한다.
2. Morphe `experiments/phase52/api-probe`의 **Sample now**로 활성 탭의 ID·창 ID·모드·합성 URL을 대조한다. 확장 워커에서 `windows.getAll`·`getCurrent`·`getLastFocused`도 개별 조회하고, 탭 전환·이동·닫기에서 `tabs.onActivated`·`onUpdated`·`onRemoved`와 `windows.onFocusChanged`를 확인한다. 마지막 시크릿 탭 종료 후 이전 창·탭 ID가 반환되지 않는지 확인한다. 같은 개별 호출을 시크릿 허용을 끈 상태와 split 테스트 확장에서도 확인한다.
3. 같은 호스트의 일반 탭 `/set/regular-4a`와 시크릿 탭 `/set/otr-4a`에 서로 다른 합성 값을 기록한다. `/check/<label>`에서 쿠키, Local Storage, Session Storage, IndexedDB, Cache Storage의 격리를 확인한다. 마지막 시크릿 탭 종료 후 즉시 재진입하는 경우와 잠시 뒤 재진입하는 경우에서 다섯 값 모두 비고 일반 값이 유지되는지 확인한다. 다른 시크릿 창이 열려 있다면 그 창의 저장소가 유지되는지도 별도로 확인한다.

검증을 마치면 `"${TITANIUM_ADB:-adb}" -s "$SERIAL" reverse --remove tcp:8787`로 연결을 해제한다. 같은 Chromium 버전의 순정 Titanium을 비교할 때는 같은 Dark Reader 버전과 사이트 접근 설정을 사용한다. 실기기 렌더링, 확장 이벤트 및 split 검증은 대기 중이다. OTR 종료 후 합성 저장소 검증 결과는 아래 Phase 3C에 기록했다.

## Phase 3C 개인정보 보호 검증 인계

- Phase 3A의 `TabModelSelector`는 일반·시크릿 모델을 따로 사용한다. Phase 3B의 빈 화면은 Hub UI이며, 그 화면만으로 OTR 파기를 판단할 수 없다. Phase 4A의 `ChromeActivity`와 `ChromeAndroidTaskImpl`은 창 기능을 프로필·Activity별로 등록하고 시크릿 네이티브 창 해제 전에 제거한다. Activity 종료 경로에는 창 관찰자 해제도 있다. `tabs_api.cc`, `windows_util.cc`, `windows_event_router.cc`의 시크릿 접근 필터는 유지된다.
- **재현 시 심각도 높음.** `IncognitoProfileDestroyer.java`는 빈 시크릿 모델이 아직 활성인 경우 요청을 보류한다. `chrome/browser/profiles/profile_destroyer.cc`는 같은 OTR의 `WebContents`가 약 2초의 재시도 한도를 넘겨 남으면 요청을 중단한다. 한도 이후에 `WebContents`가 사라져도 이 타이머에서 재요청하지 않는다. 새 탭을 닫기 직후 열거나, 마지막 탭을 닫고 빈 화면에 머문 뒤 열어 각각 대조한다. 잔존을 재현하면 모델 비활성화, 마지막 OTR `WebContents` 파괴, `Profile` 파기 완료를 함께 추적한다. 확보한 근거에 따라 기존 종료 조건을 재검사하는 수명주기 콜백을 검토한다.
- **관찰자 수명 확인 대기.** `IncognitoProfileDestroyer`의 현재 모델 콜백에는 명시적 해제와 대기 프로필 초기화가 보이지 않는다. `TabModelSelectorBase.destroy()` 경로에서 supplier와 selector의 수명이 함께 끝나는지, Activity 재생성 뒤 프로필 참조가 남는지 확인해야 한다. 코드만으로 누수를 확정하지 않았다.
- 읽기 전용 Morphe 자료 `/mnt/e/Project/YeongduTitanium/DARK_READER_FIX.md`에서 Phase 5.4.1의 저장소 잔존과 Phase 5.5의 다섯 저장소 초기화를 확인했다. 해당 기록은 다른 APK의 결과이며, YeongduBrowser의 Service Worker를 포함한 결과는 아래에 별도로 기록했다.

### Galaxy 저장소 결과

2026-12-04 기록. 사용자가 Galaxy 실기기에서 `test-privacy`를 실행했고, 보고된 7단계 × 6종 저장소 **42개 항목이 모두 PASS**였다.

| 단계 | Cookie | LocalStorage | SessionStorage | IndexedDB | Cache Storage | Service Worker |
| --- | --- | --- | --- | --- | --- | --- |
| `regular-write` | PASS | PASS | PASS | PASS | PASS | PASS |
| `incognito-before` | PASS | PASS | PASS | PASS | PASS | PASS |
| `incognito-write` | PASS | PASS | PASS | PASS | PASS | PASS |
| `regular-switch` | PASS | PASS | PASS | PASS | PASS | PASS |
| `incognito-switch` | PASS | PASS | PASS | PASS | PASS | PASS |
| `incognito-reopen` | PASS | PASS | PASS | PASS | PASS | PASS |
| `regular-final` | PASS | PASS | PASS | PASS | PASS | PASS |

같은 합성 사이트에서 모드 간 저장소 격리, 일반·시크릿 전환 후 각 값의 보존, 모든 시크릿 탭을 닫고 연 새 탭에서 이전 값이 보이지 않는 것, 기존 일반 탭 값의 보존을 확인했다. 이번 실행에서는 시크릿 세션 종료 후 저장소 잔존이 재현되지 않았다. Service Worker 판정 범위는 합성 URL의 등록과 활성 스크립트다.

재진입까지 걸린 시간과 APK 빌드 식별자는 보고에 포함되지 않았다. 즉시·지연 재진입 비교, 다른 시크릿 창이 남은 경우, Activity 재생성은 별도 시험 대상이다. OTR `Profile`의 실제 파기 완료와 `StoragePartition`, Native Browser, Window Controller, Observer 및 Callback의 객체 수명은 직접 관찰하지 않았다. 프로필 파기 로직과 타임아웃은 그대로 유지한다.

### 설치된 APK의 저장소 시험

```bash
./dev.sh test-privacy --device "$SERIAL"
```

필요하면 기존 설치 명령과 같은 `TITANIUM_ADB`로 Linux ADB 또는 Windows `adb.exe` 경로를 지정한다. 도구는 임시 루프백 포트와 URL을 만들고 `adb reverse`를 연결한다. 기존 포워딩이 있는 포트는 덮어쓰지 않으며 Ctrl+C로 종료하면 자신이 만든 포워딩을 제거한다. 수동 연결에는 `./dev.sh test-privacy --no-adb`를 실행해 출력된 포트와 명령을 사용한다. Windows ADB가 WSL 루프백 서버에 연결하지 못하면 Windows Python으로 같은 `dev/privacy.py`를 실행해 서버와 ADB를 같은 호스트에 둔다.

1. 출력된 URL을 일반 탭과 새 시크릿 탭에 직접 열고 화면의 1~7번을 순서대로 실행한다. 1·4·7번은 같은 일반 탭, 2·3·5번은 같은 시크릿 탭에서 실행한다. 6번은 모든 시크릿 탭을 닫은 뒤 빈 화면에서 새 탭을 만들어 실행한다. 앱 강제 종료, 데이터 삭제, 기존 탭 복제는 시험 절차에 포함하지 않는다.
2. 여섯 저장소 모두에 대해 기록 성공, 교차 읽기 방지, 단순 전환 후 보존, 종료 후 초기화, 일반 값 보존을 확인한다. `UNTESTED`는 미실행 또는 API 미지원이다. 일반 탭을 비운 뒤 시작할 필요는 없다. 실행마다 합성 URL과 키가 새로 생성된다. Service Worker는 루프백 보안 컨텍스트에서 해당 실행의 등록과 활성 스크립트를 검사한다. 새 탭의 빈 SessionStorage만으로 전체 세션 초기화를 판정할 수 없다.
3. 빠른 재진입과 지연 재진입은 도구를 각각 새로 실행해 비교한다. 페이지 표와 터미널에는 이번 실행의 단계별 결과가 표시된다. 실패가 발생한 시점의 결과를 보관하고 일반·시크릿 탭을 정확히 선택했는지 대조한다. 시험 서버는 메모리에 결과를 저장하며 기존 사이트 저장소를 지우지 않는다.

### 남은 실기기 검증

1. **확장 권한.** Phase 4A의 `navigation_fixture.py`와 기존 Morphe `experiments/phase52/api-probe`를 재사용한다. 시크릿 허용을 끄고 일반 워커에서 `tabs.query`, 창 목록과 포커스 이벤트에 시크릿 탭·창 ID나 URL이 나타나지 않는지 확인한다. 허용한 spanning과 split 확장을 따로 시험해 각 컨텍스트에서 `tabs.query`와 `windows.getCurrent`의 탭·창 ID가 허용 범위 및 실제 활성 창과 일치하는지 확인한다. 모드를 왕복한 뒤 마지막 시크릿 탭을 닫고, 닫힌 탭·창 ID를 더 이상 조회할 수 없는지 확인한다. 기존 프로브는 spanning이므로 split 결과는 별도로 기록한다.
2. **화면 보호.** 합성 시크릿 페이지와 빈 Hub에서 시스템 스크린샷 및 최근 앱 미리보기를 확인한다. 시크릿 잠금을 켠 뒤 앱을 백그라운드에 보냈다가 복귀해 잠금 해제 전 페이지와 미리보기에 시크릿 콘텐츠가 노출되지 않는지 확인한다.
3. **Activity 수명주기.** `test-privacy`에서 일반·시크릿 값을 기록한 뒤 회전·테마 변경과 백그라운드 복귀를 시험한다. 재생성 여부는 Activity 수명주기 로그에서 확인하고, 같은 탭의 양쪽 값과 모드 전환을 다시 검사한다. 마지막 시크릿 탭을 닫아 이전 창·탭 ID가 사라지는지 프로브로 대조하고, 새 시크릿 탭에서 6번과 기존 일반 탭에서 7번을 실행한다. 객체 수명 확인에는 마지막 OTR `WebContents` 해제, `Profile` 파기 완료, 창과 관찰자 해제를 보여 주는 추적이 별도로 필요하다.

**Phase 3C 미완료.** Galaxy 저장소 시험은 통과했다. 확장 권한, 화면 보호, Activity 및 OTR 객체 수명주기 확인이 남아 있다.

## Phase 5A 주소창 새로고침과 시크릿 배지

- `0015-omnibox-inline-reload.patch`는 휴대폰 `LocationBarPhone`에 기존 `ReloadButtonCoordinator`를 연결한다. 주소창의 오른쪽 제약 목록에 버튼을 넣어 URL이 그 앞에서 끝난다. 현재 탭의 로딩 상태와 `ToolbarTabController.stopOrReloadCurrentTab()`을 사용하며, HTTP(S) 페이지를 보는 동안에만 표시한다. 주소 입력 및 포커스 전환, NTP, Hub, 내부 페이지에서는 숨긴다. 태블릿 전용 레이아웃은 기존 툴바 새로고침 버튼을 계속 사용한다.
- `0016-omnibox-incognito-badge.patch`는 일반 브라우저의 기존 `StatusView` 배지를 실제 시크릿 탭에 표시한다. 사이트 정보와 연결 상태는 각각 기존 아이콘과 메뉴 경로를 유지하며, 위험한 연결에서는 배지보다 경고 표시가 우선한다. 주소창을 아래로 이동할 때도 같은 뷰를 사용한다.

개인 서명 설정을 불러온 뒤 `./dev.sh run --device "$SERIAL"`로 증분 빌드와 설치를 실행한다. Galaxy에서 다음을 확인한다.

1. 일반·시크릿 HTTP(S) 탭에서 새로고침하고, 로딩 중 중지 아이콘이 나타나는지 확인한다. 중지와 자연 완료 양쪽에서 새로고침 아이콘이 복원되고, 로딩 중인 탭과 끝난 탭을 오갈 때 상태가 맞는지 확인한다.
2. 주소 입력과 키보드 종료, NTP, 마지막 시크릿 탭 종료와 빈 Hub, 새 시크릿 탭 열기를 차례로 확인한다. URL과 아이콘이 겹치지 않고 입력 삭제·음성 검색 버튼이 기존처럼 표시되는지 확인한다.
3. 사이트 정보 열기, 안전하지 않은 연결 표시, 라이트·다크 테마와 회전 후의 배지, 상단·하단 주소창 배치, 하단 툴바의 뒤로 가기를 확인한다. Phase 3C 저장소 시험의 회귀 여부는 기존 `./dev.sh test-privacy --device "$SERIAL"`로 별도 확인한다.

이 절차의 실기기 결과는 검증 대기다.

### 시크릿 빈 Hub의 탭 검색

`0017-hub-empty-incognito-tab-search.patch`는 `0012`에서 추가한 빈 탭 수 기반 검색창 숨김을 제거한다. 시크릿 Hub는 탭이 있을 때와 비어 있을 때 같은 `HubToolbarView`의 검색창을 같은 높이와 위치에 표시한다. 휴대폰 검색창과 넓은 화면의 검색 버튼 구분은 기존 화면 너비 정책을 따른다. 중앙 새 시크릿 탭 버튼과 Hub 모드 전환은 기존 경로를 사용한다.

빈 시크릿 Hub에서 검색을 누르면 기존 탭 검색 레이아웃과 결과 없음 화면을 사용한다. 이 경로에는 프로필 공급자와 자동완성 연결이 없으며, 입력 내용은 검색 세션을 닫으면 버린다. 시크릿 탭이 있는 검색은 기존 검색 UI를 사용하며, 실행 도중 마지막 시크릿 탭이 닫히면 프로필을 새로 만들지 않고 검색 화면을 닫는다.

Phase 5A와 함께 `./dev.sh run --device "$SERIAL"`로 설치한 뒤 시크릿 탭이 없는 상태와 있는 상태의 Hub 검색창 위치·크기를 비교한다. 마지막 탭 닫기, 첫 탭 생성, 일반·시크릿 왕복, Hub 재진입에서 자동 페이드와 크기 변화가 없는지 확인한다. 빈 시크릿 검색에서 일반 탭에만 있는 제목을 입력해 결과 없음이 표시되는지 확인하고, 검색을 닫아도 시크릿 탭이 생성되지 않는지 확인한다. 키보드·뒤로 가기, 시크릿 잠금과 Phase 3C 저장소 회귀는 실기기 확인 대상이다.

### Phase 5A.1 주소창 첫 표시와 좌우 아이콘 정렬

`0018-omnibox-edge-icon-alignment.patch`는 주소창이 최초 URL을 그리기 전에 새로고침 상태를 반영한다. 새 탭 페이지의 네이티브 뷰가 웹 탐색 중 잠시 남거나 포커스 애니메이션이 진행 중이라는 이유로 버튼을 지연시키던 조건을 제거했다. 실제 URL 편집과 화면에 보이는 입력 버튼은 우선하며, 휴대폰 인라인 버튼은 탭의 페이지 로딩 상태를 따른다.

휴대폰 주소창 양 끝의 시크릿 아이콘과 새로고침 버튼은 같은 Chromium 액션 크기 및 수직 제약을 사용한다. 시크릿 벡터는 그려지는 경계에 맞춰 크기와 중심을 조정했다. 사이트 정보와 연결 경고는 기존 상태 아이콘에 남기고, 위험한 연결에서는 시크릿 아이콘을 숨긴다. 가운데 정렬 모드의 URL 측정과 선택 버튼 배치에는 양 끝 아이콘 영역을 반영한다.

`./dev.sh run --device "$SERIAL"`로 증분 설치 후 느린 웹 탐색, 앱 시작·탭 복원, 일반·시크릿 전환, 주소 입력 종료 및 스크롤 후 복귀를 확인한다. 주소창 첫 표시에서 새로고침 또는 중지가 보이는지와 상태 변경 중 URL 너비가 유지되는지를 확인한다. 시크릿 탭에서 회전·테마·상단/하단 주소창을 바꾸고 양쪽 아이콘 중심, 긴 URL 및 사이트 정보 접근도 대조한다. 실제 프레임과 렌더링은 Galaxy 검증 대기다.

### Phase 5A.2 키보드 위 사이트 주소 표시

`0019-omnibox-mini-origin-incognito-icon.patch`는 Chromium이 같은 주소창을 키보드 위의 사이트 주소 표시에 재사용할 때 적용된다. 기존 `MiniOriginMode`가 활성화되면 새로고침·중지 버튼과 주소창 양 끝 배치에 쓰이는 시크릿 아이콘을 숨긴다. 시크릿 탭의 축소 표시에는 도메인 텍스트 앞에 기존 시크릿 벡터를 18dp 크기와 4dp 간격으로 배치한다. 벡터의 그려지는 영역이 위로 치우친 만큼 아래로 0.4dp 보정한다. 아이콘과 텍스트의 너비를 함께 측정하고 기존 도메인 가운데 정렬을 사용한다.

`./dev.sh run --device "$SERIAL"`로 증분 설치 후 하단 주소창에서 일반·시크릿 탭의 웹페이지 입력란과 주소창을 각각 눌러 본다. 키보드 위 도메인 줄의 아이콘과 정렬을 비교하고, 로딩 중에도 이 줄에 중지 아이콘이 나타나지 않는지 확인한다. 키보드를 닫자마자 일반 주소창에 새로고침 또는 중지 아이콘이 돌아오는지 확인한다. 회전, 테마 변경 및 주소창 위치 변경 후에도 같은 동작을 확인한다.

## Phase 5C 다운로드 실패 수정 및 사용자 지정 다운로드 위치

개인 패치 `0001`~`0019`에는 다운로드 관련 변경이 없었으며, 내장 `titanium.crx`도 기본 비활성화(`DEFAULT_SETTINGS.enabled = false`) 상태였다. 원인은 Chromium `158.0.8127.107`·Vanadium·Titanium(`inline-pdf-v2`, 업스트림 이슈 #410) 조합의 저장·경로 처리 공백에 있다. 이번 작업 시점에 Galaxy 기기가 `adb`로 연결되지 않아(`adb devices -l` 비어 있음) 실기기 logcat 재현은 수행하지 못했고 코드 정적 분석으로 원인을 특정했다.

- **`0020-download-mediastore-fix-and-privacy.patch`**: `ProcessInitializationHandler.handlePostNativeInitializationFollowingActivityInit()`에서 `DownloadCollectionBridge.setDownloadDelegate(new DownloadDelegateImpl())`를 즉시 등록해 첫 다운로드의 `DetermineLocalPath()` 전 누락을 방지했다. `DownloadCollectionBridge`는 비-HTTP(S) 출처·리퍼러(`blob:`, `data:` 등), 파라미터 포함/비표준 MIME, 빈·특수 문자 파일명을 정제하고 `MediaStoreUtils.createPending()` 실패 시 `application/octet-stream`으로 1회 폴백한다. `ChromeDownloadManagerDelegate`와 `components/download/internal/common/download_utils.cc`는 시크릿(`OffTheRecord`) 다운로드와 SavePackage에서 `MediaStore`로 전달하는 `original_url`/`referrer_url`을 빈 `GURL()`로 치환한다. `file_paths.xml`에 `<external-files-path name="app_downloads" path="Download/" />`와 `<external-files-path name="private_downloads" path="PrivateDownloads/" />`를 추가했고, `DownloadPrefs` 생성 시 다른 패키지의 `/Android/data/<old_pkg>/` 경로만 현재 앱 기본 경로로 안전 전환한다.
- **`0021-download-saf-custom-location-engine.patch`**: `CustomDownloadLocationUtils.java`를 `//chrome/browser/download/android:file_provider_java`에 추가해 `ACTION_OPEN_DOCUMENT_TREE`의 지속 읽기/쓰기 권한(`takePersistableUriPermission`)과 `DocumentsContract` 기반 파일 생성·중복 확인을 처리한다. `DirectoryOption`에 `CUSTOM_SAF(3)`, `APP_PRIVATE(4)`, `SYSTEM_PICKER(5)`를 추가하고, `DownloadDirectoryProvider`가 공용 `Download`(센티넬 `PathUtils.getDownloadsDirectory()`), 사용자 지정 SAF 센티넬(`.saf_custom`), 명시적 앱 전용 폴더(`PrivateDownloads`), SD 카드를 함께 제공하도록 했다. `DownloadCollectionBridge`·`DownloadDelegate`·`DownloadPathReservationTracker`·`download_utils.cc`를 연결해 사용자 지정 SAF 폴더는 `DownloadDocumentUriBridge`의 `ParcelFileDescriptor` 직접 스트리밍을 사용하고, 앱 전용 폴더는 공용 `MediaStore` 게시 대상에서 제외한다(`ShouldPublishDownload = false`).
- **`0022-download-location-settings-and-prompt-ui.patch`**: `DownloadSettings.shouldHideLocationPromptPref()`가 `inline-pdf-v2` 및 SD 카드 부재 환경에서도 `location_prompt_enabled`("다운로드 전에 각 파일의 저장 위치 확인")를 숨기지 않도록 수정했다. 설정 화면과 `DownloadDirectoryAdapter`에서 `Android/data/...` 원시 경로 대신 `내부 저장소/Download`, `사용자 지정 폴더`, `앱 전용 다운로드 폴더` 등 사람이 읽을 수 있는 레이블을 표시한다. `DownloadLocationDialogCoordinator`는 `updateWithDirectories(dirs)`로 비동기 스피너 레이스를 제거했고, 매번 확인 다이얼로그에서 `다른 위치에서 선택…`(`ACTION_CREATE_DOCUMENT`)과 만료된 SAF 권한 재인증 피커를 지원하며, `DownloadTargetDeterminer::RequestConfirmationDone()`이 `content://` URI 확정 직후 `STATE_RESERVE_VIRTUAL_PATH`로 되돌아가지 않도록 보완했다. `android_chrome_strings.grd` 및 `android_chrome_strings_ko.xtb`에 8개 UI 문자열을 추가했다.

`WRITE_EXTERNAL_STORAGE`, `MANAGE_EXTERNAL_STORAGE`, `requestLegacyExternalStorage`, `exported="true"` 등 Scoped Storage 우회 권한/플래그는 추가하지 않았다. 또한 `dev/versions.env`, `args.gn`, `patch.sh`, `common.sh`, `build.sh`, `.gclient`, `extensions/`는 수정하지 않았다.

### 검증 현황 (Phase 5C)

- **검증 완료(정적·구성·리소스 생성)**:
  - `./dev.sh update --local`: 22개 패치 전체 통과(Titanium `2efde655fdd50b23fee47e2dfb73ddac9f9a44e9`, exit 0)
  - `./dev.sh patch` 연속 2회: 멱등 적용 통과(개인 스택 HEAD `473912312e1cc3f24bf90f6af1081a306647b9b2`, exit 0)
  - `gn gen --root=.titanium-dev/src .titanium-dev/src/out/TitaniumDevARM64`: `100585` 타깃 생성 통과
  - `gn check` (`//chrome/browser/download/android:file_provider_java`, `//chrome/browser/download/android:java`, `//components/download/internal/common:internal_java`, `//components/download/internal/common:internal`, `//chrome/browser/download:*`): 5개 타깃 모두 `Header dependency check OK`
  - 단독 GRIT 생성(`tools/grit/grit.py`로 `ui_strings_grd` 생성): `ui_strings_grd.resources.zip` 내 `values/android_chrome_strings.xml` 및 `values-ko/android_chrome_strings.xml`에 신규 8개 문자열 키 포함 확인
  - Java 미사용 import/신규 private 필드 스캔, 금지 권한 토큰 검사, 레시피 불변 파일 확인 통과
- **미검증(사용자 빌드·실기기 테스트 필요)**: `autoninja` 전체 증분 컴파일(`chrome_public_apk`), 개인 키 서명, Galaxy 실기기에서의 MediaStore 공용 `Download` 저장/파일 앱 노출/리네임/재시도, SAF 사용자 지정 폴더 지속 권한 및 권한 철회 시 오류 안내(무음 폴백 금지), 매번 저장 위치 확인 + `ACTION_CREATE_DOCUMENT`, 앱 전용 폴더 `FileProvider` 열기, 시크릿 MediaStore URL 미노출 및 Phase 3C 회귀 여부

### Galaxy 확인 절차

1. `./dev.sh build`로 ARM64 증분 빌드를 실행한 뒤 `./dev.sh sign` 및 `./dev.sh install --device "$SERIAL"`(또는 `./dev.sh run --device "$SERIAL"`)로 업데이트 설치한다.
2. **기본 다운로드(공용 `Download`)**: 일반 탭·시크릿 탭에서 일반 파일, 대용량 파일, 리다이렉트·blob 다운로드와 페이지 저장을 수행해 실패 없이 완료되고 Android 기본 `Files`/`내 파일 > Download`에 표시되는지, 시크릿 파일 메타데이터(`content://media/external/downloads`의 URI/Referrer 등)가 남지 않는지 확인한다.
3. **설정 UI 및 사용자 지정 SAF 폴더**: `설정 > 다운로드`에서 `다운로드 위치`가 `내부 저장소/Download`로 표시되는지 확인하고, `사용자 지정 폴더`를 선택해 `ACTION_OPEN_DOCUMENT_TREE`로 임의 폴더 지정 → 앱 재시작 후 다운로드 저장 → Android 파일 관리자에서 폴더 권한 해제/이동 후 무음 폴백 없이 오류 안내가 뜨는지 확인한다.
4. **앱 전용 폴더 및 매번 묻기**: `앱 전용 다운로드 폴더` 저장 및 다운로드 내역에서 열기(`FileProvider`)를 확인하고, `파일을 저장할 위치 확인` 스위치를 켠 뒤 `다른 위치에서 선택…`(`ACTION_CREATE_DOCUMENT`) 저장을 확인한다.
5. **회귀 확인**: 기존 주소창, 하단 툴바, 혼합 모드 전환, `./dev.sh test-privacy --device "$SERIAL"` 저장소 격리 시험에 이상이 없는지 확인한다.

## Phase 5C.1 실기기 진단 및 Titanium 확장 다운로드 가드

Galaxy 실기기(`SM-S948N`, ADB 시리얼 `R5KL60EA60Z`, Android 17 / API 37)에 설치된 `io.github.unemployed_union.yeongdubrowser`(`versionName=158.0.8127.107.1`, `versionCode=812710874`, `targetSdk=36`)에서 SHA-256 일치(`2ebbca03f2e46539d3ed3f3e18db16a2365c7edf173c72018f363fd90195871b`)를 확인한 뒤 실시간 logcat과 MediaStore·파일 체크섬을 대조해 근본 원인을 특정했다.

- **실제 최초 실패 지점**: 내장 Titanium 확장(`jlbggdgofbcndkkdimpeccablefilpkm`, `titanium.crx`)의 `Redirect downloads` 설정이 켜진 상태에서 `packageName`이 비어 있거나 미설치 패키지일 때도 `chrome.downloads.onCreated` 리스너가 먼저 `await cancelAndErase(item.id)`를 호출해 Chromium 다운로드를 취소·삭제했다(`logcat`: `"[Titanium] redirecting download ..."` → `"[Titanium] no package configured for custom manager; ignoring"`). 외부 취소가 다운로드 위치 선택 창(`다운로드 위치 선택`) 표시 직후 발생하면 `DownloadDialogBridge`가 대화상자를 닫지 않아 이후 다운로드가 `DUPLICATE_DIALOG` 상태로 막히는 부작용도 함께 발생했다.
- **Phase 5C 엔진 검증(확장 가로채기 비활성·blob 상태)**: 확장 리디렉션을 끈 뒤 공용 `Download`(TXT 228B, PNG 69B, PDF 45B, ZIP 133B, 한글 파일명 `테스트_파일.txt` 50B, Blob 34B), 사용자 지정 SAF(`/sdcard/Documents/YeongduDLTest/test_small.txt`), 앱 전용 폴더(`PrivateDownloads`), `ACTION_CREATE_DOCUMENT`, 시크릿 MediaStore URL 차단(`download_uri=NULL`, `referer_uri=NULL`) 모두 SHA-256 일치로 정상 저장됨을 실기기에서 확인했다.
- **`0022` 보완 및 신규 `0023-download-titanium-extension-guard-and-dialog-fix.patch`**:
  - `0022`(`DownloadLocationPreference.java`): `사용자 지정 폴더 (<이름>) <이름>` 중복 요약을 제거했다.
  - `0023`: Android에서 `ExtensionDownloadsEventRouter::OnDownloadCreated()`가 Titanium 확장으로 `downloads.onCreated`를 보낼 때 `StorageFrontend`로 `enabled`와 `packageName`을 조회하고, `DownloadDialogBridge::IsPackageInstalled()`(`PackageUtils.isPackageInstalled()`)로 대상 패키지 설치 여부를 확인한 경우에만 이벤트를 전달한다(미설정·미설치 시 경고 로그만 남기고 Chromium 다운로드 유지). 또한 `DownloadDialogBridge`가 `DownloadItem::Observer`를 구현해 다운로드가 외부에서 취소·파기되면 표시 중이던 위치 선택 대화상자를 자동으로 닫는다.
- **회귀 테스트 도구**: `./dev.sh test-download`([download_test.py](../dev/download_test.py))를 추가해 `--device SERIAL --auto` 또는 대화형 모드로 파일 크기·SHA-256·MediaStore 상태를 점검할 수 있게 했다.

### 검증 현황 (Phase 5C.1)

- **검증 완료(패치·구성·도구)**: `./dev.sh update --local` 23개 패치 통과, `./dev.sh patch` 연속 2회 멱등 적용(개인 스택 HEAD `33b858c85f1ac6c87aadf0e2a190b83a249d09b6`), `gn gen`(`100585` 타깃), `gn check`(`//chrome/browser/download/android:java`, `//chrome/browser/download:*`, `//chrome/browser/extensions:*`) 모두 `Header dependency check OK`, Java/권한/레시피 불변 감사, `py_compile`/`bash -n`/`./dev.sh test-download --help` 통과
- **미검증(재빌드·재설치 후 확인 필요)**: `0023` 및 `0022` 보완이 포함된 APK 증분 컴파일(`autoninja`)·서명·실기기 설치 후 동작(Titanium `Redirect downloads`가 켜지고 패키지 미지정/미설치인 상태에서 일반·시크릿 다운로드 유지, 유효한 외부 다운로더 패키지 연동 유지, `./dev.sh test-download --device R5KL60EA60Z --auto` 재검증)

## Phase 5D — 하단 툴바 메뉴 바로가기 버튼 추가 및 커스터마이징

App Menu 주요 항목을 `설정 > 디자인 > 하단 툴바 맞춤설정`(`BottomBarSettingsFragment`)에서 하단 툴바 버튼으로 직접 추가·숨김·순서 변경할 수 있도록 **`0024-bottombar-menu-shortcut-buttons.patch`**를 추가했다. 기본 5버튼 배치(`뒤로 · 앞으로 · 홈 · 탭 전환 · 메뉴`)와 기존 사용자의 저장된 `BOTTOM_BAR_BUTTON_ORDER`는 변경하지 않는다.

- **아키텍처**:
  - `ActionId`(`7`~`25`)·`ActionUtils`·`BottomBarConfigUtils`(`MENU_SHORTCUT_BUTTONS`, `ALL_CUSTOMIZABLE_BUTTONS`)에 19개 메뉴 바로가기 액션을 등록했다.
  - `bottom_bar_layout.xml`과 `BottomBarProperties`에 19개 슬롯을 정적 복제하지 않고, `BottomBarView.getOrCreateDynamicContainer(@ActionId)`가 `bottom_bar_generic_template` 기반 `BottomBarButtonContainer`를 동적 생성해 리플·틴트·48dp/56dp 동적 패딩·터치 델리게이트·`applyButtonOrder()` 정렬을 그대로 재사용하도록 구성했다.
  - `BottomBarButtonManager`는 `visibilityPropertyKey`가 `null`인 동적 바로가기 액션의 가시성을 컨테이너 뷰에 직접 반영한다.
  - `ToolbarManager`는 `initBottomBarMenuShortcutActions()` 및 `updateBottomBarMenuShortcutButtons()`를 통해 `MenuOrKeyboardActionController.onMenuOrKeyboardAction(id, true)`(또는 새로고침/중지 `mToolbarTabController.stopOrReloadCurrentTab()`, 확장 프로그램 팝업/관리 분기)와 탭·프로필·북마크·로딩 상태별 아이콘/레이블/활성화 상태를 실시간 동기화한다.
- **지원 19개 메뉴 바로가기**: `새 시크릿 탭`, `다른 모드에서 열기`, `새로고침/중지`, `이 페이지 북마크`, `북마크`, `방문 기록`, `다운로드`, `최근 탭`, `확장 프로그램`, `공유`, `페이지에서 찾기`, `번역`, `데스크톱 사이트`, `확대/축소`, `인터넷 사용 기록 삭제`, `앱 설치`, `다크 테마`, `인쇄`, `설정`
- **문자열**: `android_chrome_ext_strings.grdp`에 `IDS_BOTTOM_BAR_BUTTON_OPEN_IN_OTHER_MODE`(`Open in other mode`), `android_chrome_strings_ko.xtb`에 GRIT ID `1469467797316588455`(`다른 모드에서 열기`)를 추가했다.

### 검증 현황 (Phase 5D)

- **검증 완료(패치·구성·리소스 생성·정적 감사)**:
  - `./dev.sh update --local`: 24개 패치 전체 통과(Titanium `2efde655fdd50b23fee47e2dfb73ddac9f9a44e9`, exit 0)
  - `./dev.sh patch` 연속 2회: 멱등 적용 통과(개인 스택 HEAD `e70094edfd71ef39af4b2128b6fb564cb1b1ad2`, exit 0)
  - `gn gen --root=.titanium-dev/src .titanium-dev/src/out/TitaniumDevARM64`: `100585` 타깃 생성 통과
  - `gn check` (`//chrome/browser/ui/android/actions:java`, `//chrome/browser/ui/android/bottombar:config_java`, `//chrome/browser/ui/android/bottombar:java`, `//chrome/android:chrome_java`): 4개 타깃 모두 `Header dependency check OK`
  - 단독 GRIT 생성(`ui_strings_grd__grit_grit`): `ui_strings_grd.resources.zip` 내 `values`/`values-ko`에 `bottom_bar_button_open_in_other_mode` 생성 확인 및 `android_chrome_strings_ko.xtb` 중복 ID 0건 확인(`total=2187`, `unique=2187`)
  - 수정 Java 파일 10개 미사용 import 스캔(0건) 및 레시피 불변 파일(`dev/versions.env`, `args.gn`, `patch.sh`, `common.sh`, `build.sh`, `.gclient`, `extensions/`) 무변경 확인
- **미검증(사용자 빌드·실기기 테스트 필요)**: `autoninja` 전체 증분 컴파일(`chrome_public_apk`), APK 서명, Galaxy 실기기(`SM-S948N`, `R5KL60EA60Z`)에서의 UI 배치·아이콘/리플·각 메뉴 동작 및 일반/시크릿 모드 전환 시 활성화 상태 검증

## Titanium v159.0.8154.58 후보 개인 패치 이식 (`bb64dfe8acd0-9374d141153c`)

후보 체크아웃(`.titanium-dev/updates/bb64dfe8acd0-9374d141153c/checkout`, Titanium `bb64dfe8acd0`, Chromium `159.0.8154.58` / `dddaafb376ca`, Vanadium `159.0.8154.58.0` / `f776abbd70ba`)에서 `0001`~`0024` 개인 패치 스택 전체를 Titanium 159 기준(`5c1a89cca0`)으로 이식했다.

- **이식·재생성이 필요했던 패치(16개)**:
  - `0001`: Chromium 159 신규/변경 문자열을 보존하면서 `<message>` 본문(`Titanium` → `YeongduBrowser`) 및 `_ko.xtb` `<translation>` 본문(`Titanium` → `영두브라우저` + 조사 일치)을 재생성
  - `0004`, `0005`, `0006`, `0007`: 159 신규 플래그(`kAndroidBookmarkBarUiController`, `BOTTOM_BAR_DEFAULT_PIN_STATE`), `BottomBarProperties`/`BottomBarViewBinder`의 `ON_LONG_CLICK_LISTENER`, `AppearanceSettingsFragment`의 `PREF_GLIC_BOTTOM_BAR_BUTTON_SWITCH` 및 `ToolbarManager.enableBottomControls` 문맥에 맞게 리베이스
  - `0008`, `0010`, `0014`: `IncognitoUtils.shouldOpenIncognitoAsWindow()`의 `@CalledByNative`, 159에 업스트림 반영된 `ChromeAndroidTaskImpl.removeAllFeaturesForActivityAndProfile()`, `ChromeActivity.onDestroy()`의 `onActivityDestroyStarted()` 문맥에 맞게 리베이스
  - `0011`, `0012`, `0017`: `android_chrome_strings.grd` 신규 문자열, Hub 스와이프/검색창 전환(`mSearchBoxTransitionOffset`, `mIgnoreSearchBoxClicks`) 문맥에 맞게 리베이스
  - `0015`, `0016`, `0018`, `0019`, `0024`: `TopToolbarCoordinator`, `StatusCoordinator`(`mFuseboxPlusButtonIphController`), `dimens.xml`, `ToolbarManager`(`ReaderModeTabUtils`) 문맥에 맞게 리베이스 (`0024`의 `PropertyModel.@Nullable WritableBooleanPropertyKey` 5곳 및 `stopOrReloadCurrentTab(/* ignoreCache= */ false)` 유지)
- **무충돌 통과 패치(8개)**: `0002`, `0003`, `0009`, `0013`, `0020`, `0021`, `0022`, `0023`
- **검증 완료(후보 워크스페이스)**: `TITANIUM_WORKSPACE=$CAND_WORK ./dev.sh update --local`(24/24 통과), `./dev.sh patch` 연속 2회(개인 스택 HEAD `91e9a84e7732b38b7ac715ad0ac7b3695c3be403`, 멱등 통과), 19개 XML/GRD/GRDP/XTB 파싱·중복 XTB ID 0건, `gn gen`(`101414` 타깃), `gn check` 4개 타깃 `Header dependency check OK`, `ui_strings_grd__grit_grit` 단독 GRIT 생성(exit 0)
- **미검증(사용자 실행 필요)**: 후보 브랜치 커밋, `chrome_public_apk` 전체 증분 빌드·서명, `./dev.sh update --verify --candidate bb64dfe8acd0-9374d141153c --apk ... --previous-apk ...`, Galaxy 실기기 회귀 검증(`main` 병합 미확정)
