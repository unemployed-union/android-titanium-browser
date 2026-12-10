"""Serve a local loopback download regression test for an installed browser."""

import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import io
import os
import re
import secrets
import shutil
import subprocess
import sys
import threading
import time
from urllib.parse import quote
import xml.etree.ElementTree as ET
import zipfile


DEFAULT_PACKAGE = "io.github.unemployed_union.yeongdubrowser"


def build_payloads():
    """Return deterministic test download payloads with sizes and SHA-256 digests."""
    txt = b"YeongduBrowser Phase 5C download regression payload.\n" * 4
    png = (
        b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01"
        b"\x08\x02\x00\x00\x00\x90wS\xde\x00\x00\x00\x0cIDATx\x9cc\xf8\xcf\xc0"
        b"\x00\x00\x03\x01\x01\x00\x18\xdd\x8d\xb0\x00\x00\x00\x00IEND\xaeB`\x82"
    )
    pdf = b"%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n"
    zbuf = io.BytesIO()
    with zipfile.ZipFile(zbuf, "w", zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("hello.txt", "hello from zip\n")
    zip_data = zbuf.getvalue()
    korean = "한글 파일명 다운로드 검증 페이로드\n".encode("utf-8")
    blob_data = b"YeongduBrowser blob download test\n"

    specs = {
        "txt": ("yeongdu_dl_test.txt", "text/plain", txt, "ASCII + Content-Length"),
        "png": ("yeongdu_dl_test.png", "image/png", png, "PNG image"),
        "pdf": ("yeongdu_dl_test.pdf", "application/pdf", pdf, "PDF document"),
        "zip": ("yeongdu_dl_test.zip", "application/zip", zip_data, "ZIP archive"),
        "korean": (
            "영두_다운로드_테스트.txt",
            "text/plain; charset=utf-8",
            korean,
            "Korean UTF-8 filename*",
        ),
    }
    blob_spec = {
        "filename": "yeongdu_dl_blob.txt",
        "mime": "text/plain",
        "data": blob_data,
        "sha256": hashlib.sha256(blob_data).hexdigest(),
        "size": len(blob_data),
    }
    enriched = {}
    for key, (filename, mime, data, label) in specs.items():
        enriched[key] = {
            "filename": filename,
            "mime": mime,
            "data": data,
            "size": len(data),
            "sha256": hashlib.sha256(data).hexdigest(),
            "label": label,
        }
    return enriched, blob_spec


def build_html(scope, payloads, blob_spec):
    rows = []
    for key, spec in payloads.items():
        rows.append(
            f'<li><a id="dl_{key}" href="{scope}{key}">{spec["label"]}</a> '
            f'<code>{spec["filename"]}</code> ({spec["size"]} B, '
            f'sha256: <code>{spec["sha256"][:12]}...</code>)</li>'
        )
    rows.append(
        f'<li><button id="dl_blob" onclick="dlBlob()">Blob URL 다운로드</button> '
        f'<code>{blob_spec["filename"]}</code> ({blob_spec["size"]} B, '
        f'sha256: <code>{blob_spec["sha256"][:12]}...</code>)</li>'
    )
    items_html = "\n".join(rows)
    return f"""<!doctype html>
<html lang="ko">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>YeongduBrowser Download Test</title>
<style>
  body {{ font-family: sans-serif; margin: 16px; line-height: 1.5; }}
  code {{ background: #eee; padding: 1px 4px; border-radius: 3px; }}
  li {{ margin: 10px 0; }}
  button {{ font-size: 16px; padding: 6px 12px; }}
</style>
</head>
<body>
  <h1>YeongduBrowser 다운로드 검증</h1>
  <p>일반 탭, 시크릿 탭, 사용자 지정 폴더, 앱 전용 폴더, 매번 묻기 상태에서 각각 테스트하세요.</p>
  <ul>
    {items_html}
  </ul>
  <script>
    function dlBlob() {{
      const blob = new Blob(["YeongduBrowser blob download test\\n"], {{type: "text/plain"}});
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = "{blob_spec["filename"]}";
      document.body.appendChild(a);
      a.click();
      setTimeout(() => URL.revokeObjectURL(url), 5000);
    }}
    if (location.search.includes("blob=1")) {{
      window.addEventListener("load", () => setTimeout(dlBlob, 400));
    }}
  </script>
</body>
</html>
"""


def make_handler(scope, payloads, blob_spec, state):
    html = build_html(scope, payloads, blob_spec)

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_args):
            pass

        def valid_host(self):
            return self.headers.get("Host") == f"127.0.0.1:{self.server.server_port}"

        def do_GET(self):
            if not self.valid_host():
                self.send_error(404)
                return
            path_only = self.path.split("?", 1)[0]
            if path_only == scope or path_only == scope.rstrip("/"):
                body = html.encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                self.wfile.write(body)
                with state["lock"]:
                    state["requests"].append(self.path)
                return

            if path_only.startswith(scope):
                key = path_only[len(scope):]
                spec = payloads.get(key)
                if spec:
                    data = spec["data"]
                    self.send_response(200)
                    self.send_header("Content-Type", spec["mime"])
                    self.send_header("Content-Length", str(spec["size"]))
                    self.send_header("Cache-Control", "no-store")
                    if key == "korean":
                        self.send_header(
                            "Content-Disposition",
                            f'attachment; filename="yeongdu_ko_fallback.txt"; '
                            f"filename*=UTF-8''{quote(spec['filename'])}",
                        )
                    else:
                        self.send_header(
                            "Content-Disposition",
                            f'attachment; filename="{spec["filename"]}"',
                        )
                    self.end_headers()
                    self.wfile.write(data)
                    with state["lock"]:
                        state["requests"].append(path_only)
                    print(f"[HTTP] served {path_only} ({spec['filename']}, {spec['size']}B)", flush=True)
                    return

            self.send_error(404)

    return Handler


def find_adb(explicit_device):
    adb = os.getenv("TITANIUM_ADB") or shutil.which("adb") or shutil.which("adb.exe")
    if not adb:
        raise RuntimeError("Set TITANIUM_ADB to an ADB executable or use --no-adb.")
    serial = explicit_device or subprocess.check_output([adb, "get-serialno"], text=True).strip()
    if not serial or serial == "unknown":
        raise RuntimeError("No active ADB device found; pass --device SERIAL.")
    return adb, serial


def run_adb_shell(adb, serial, shell_cmd, check=True):
    return subprocess.run(
        [adb, "-s", serial, "shell", shell_cmd],
        text=True,
        capture_output=True,
        check=check,
    )


def maybe_confirm_dialog(adb, serial, package):
    """If the download confirmation dialog is open, tap its positive button by resource-id."""
    dump_res = run_adb_shell(
        adb,
        serial,
        "uiautomator dump /sdcard/.yeongdu_dl_ui.xml >/dev/null 2>&1 "
        "&& cat /sdcard/.yeongdu_dl_ui.xml; rm -f /sdcard/.yeongdu_dl_ui.xml",
        check=False,
    )
    xml_text = dump_res.stdout or ""
    idx = xml_text.find("<?xml")
    if idx < 0:
        return False
    try:
        root = ET.fromstring(xml_text[idx:])
    except ET.ParseError:
        return False
    pos_id = f"{package}:id/positive_button"
    for node in root.iter("node"):
        if node.attrib.get("resource-id") == pos_id and node.attrib.get("clickable") == "true":
            m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node.attrib.get("bounds", ""))
            if m:
                x = (int(m.group(1)) + int(m.group(3))) // 2
                y = (int(m.group(2)) + int(m.group(4))) // 2
                run_adb_shell(adb, serial, f"input tap {x} {y}", check=False)
                return True
    return False


def verify_device_downloads(adb, serial, package, target_dir, expected_files):
    """Check existence, byte size, and SHA-256 of expected files on the Android device."""
    failures = []
    for key, spec in expected_files:
        remote_path = f"{target_dir.rstrip('/')}/{spec['filename']}"
        res = run_adb_shell(
            adb,
            serial,
            f"stat -c '%s' '{remote_path}' 2>/dev/null && sha256sum '{remote_path}' 2>/dev/null",
            check=False,
        )
        lines = [ln.strip() for ln in (res.stdout or "").splitlines() if ln.strip()]
        if res.returncode != 0 or len(lines) < 2:
            failures.append(f"{key}: missing at {remote_path}")
            print(f"[FAIL] {key}: missing at {remote_path}")
            continue
        actual_size = int(lines[0])
        actual_hash = lines[1].split()[0]
        ok = actual_size == spec["size"] and actual_hash == spec["sha256"]
        status = "PASS" if ok else "FAIL"
        print(
            f"[{status}] {key}: {remote_path} size={actual_size}/{spec['size']} "
            f"sha256={actual_hash[:12]}..."
        )
        if not ok:
            failures.append(
                f"{key}: mismatch size={actual_size}/{spec['size']} sha={actual_hash}"
            )
    return failures


def verify_mediastore_and_logs(adb, serial, package, filenames, check_incognito_clean=False):
    query = run_adb_shell(
        adb,
        serial,
        "content query --uri content://media/external/downloads "
        "--projection _id:_display_name:_size:is_pending:owner_package_name:relative_path:download_uri:referer_uri",
        check=False,
    )
    rows = (query.stdout or "").splitlines()
    for name in filenames:
        matched = [r for r in rows if f"_display_name={name}," in r]
        print(f"[MediaStore] {name}: {len(matched)} row(s)")
        for r in matched:
            print(f"  {r}")
            if "is_pending=1" in r:
                print(f"[WARN] {name} still has is_pending=1")
            if check_incognito_clean and f"owner_package_name={package}" in r:
                if "download_uri=NULL" not in r or "referer_uri=NULL" not in r:
                    print(f"[FAIL] Incognito metadata leaked in MediaStore row: {r}")
    logs = run_adb_shell(adb, serial, "logcat -d", check=False).stdout or ""
    titanium_redirects = [
        ln for ln in logs.splitlines()
        if "[Titanium] redirecting download" in ln or "no package configured for custom manager" in ln
    ]
    if titanium_redirects:
        print("[WARN] Detected Titanium extension intercept log lines:")
        for ln in titanium_redirects[-10:]:
            print(" ", ln)


def run_auto(adb, serial, package, port, scope, payloads, blob_spec, target_dir):
    run_adb_shell(adb, serial, "logcat -c", check=False)
    targets = [(k, payloads[k]) for k in ("txt", "png", "pdf", "zip", "korean")]
    for key, _spec in targets:
        url = f"http://127.0.0.1:{port}{scope}{key}"
        subprocess.run(
            [adb, "-s", serial, "shell", "am", "start", "-a", "android.intent.action.VIEW", "-d", url, "-p", package],
            check=True,
            stdout=subprocess.DEVNULL,
        )
        time.sleep(1.2)
        if maybe_confirm_dialog(adb, serial, package):
            time.sleep(1.2)

    blob_url = f"http://127.0.0.1:{port}{scope}?blob=1"
    subprocess.run(
        [adb, "-s", serial, "shell", "am", "start", "-a", "android.intent.action.VIEW", "-d", blob_url, "-p", package],
        check=True,
        stdout=subprocess.DEVNULL,
    )
    time.sleep(1.5)
    if maybe_confirm_dialog(adb, serial, package):
        time.sleep(1.5)

    expected = targets + [("blob", blob_spec)]
    failures = verify_device_downloads(adb, serial, package, target_dir, expected)
    verify_mediastore_and_logs(adb, serial, package, [s["filename"] for _, s in expected])
    return 1 if failures else 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", default=os.getenv("TITANIUM_DEVICE") or os.getenv("ANDROID_SERIAL"))
    parser.add_argument("--no-adb", action="store_true", help="Set up adb reverse separately")
    parser.add_argument("--package", default=DEFAULT_PACKAGE, help="Target browser package ID")
    parser.add_argument("--target-dir", default="/sdcard/Download", help="Directory to check on device")
    parser.add_argument("--auto", action="store_true", help="Trigger all payloads via ADB and verify")
    parser.add_argument("--cleanup", action="store_true", help="Remove test files from target-dir on exit")
    parser.add_argument("--incognito-check", action="store_true", help="Check MediaStore rows have NULL URLs")
    args = parser.parse_args()

    payloads, blob_spec = build_payloads()
    scope = f"/dltest-{secrets.token_hex(8)}/"
    state = {"lock": threading.Lock(), "requests": []}

    with ThreadingHTTPServer(("127.0.0.1", 0), make_handler(scope, payloads, blob_spec, state)) as server:
        port_arg = f"tcp:{server.server_port}"
        adb = None
        serial = None
        reverse_added = False
        exit_code = 0
        try:
            if not args.no_adb:
                adb, serial = find_adb(args.device)
                subprocess.run([adb, "-s", serial, "reverse", "--no-rebind", port_arg, port_arg], check=True)
                reverse_added = True

            if args.auto:
                if args.no_adb:
                    parser.exit(2, "--auto cannot be combined with --no-adb\n")
                thread = threading.Thread(target=server.serve_forever, daemon=True)
                thread.start()
                exit_code = run_auto(
                    adb, serial, args.package, server.server_port, scope, payloads, blob_spec, args.target_dir
                )
            else:
                url = f"http://127.0.0.1:{server.server_port}{scope}"
                print(f"테스트 URL (일반/시크릿 탭): {url}", flush=True)
                if args.no_adb:
                    print(f"별도 터미널에서 실행: adb -s SERIAL reverse --no-rebind {port_arg} {port_arg}", flush=True)
                print("Ctrl+C를 누르면 기기 파일 체크섬과 MediaStore 상태를 요약합니다.", flush=True)
                server.serve_forever()
        except KeyboardInterrupt:
            if adb and serial and not args.no_adb:
                print("\n--- 기기 검증 결과 ---")
                expected = [(k, payloads[k]) for k in payloads] + [("blob", blob_spec)]
                verify_device_downloads(adb, serial, args.package, args.target_dir, expected)
                verify_mediastore_and_logs(
                    adb,
                    serial,
                    args.package,
                    [s["filename"] for _, s in expected],
                    check_incognito_clean=args.incognito_check,
                )
        except (RuntimeError, OSError, subprocess.CalledProcessError) as err:
            parser.exit(1, f"Download test failed: {err}\n")
        finally:
            if args.cleanup and adb and serial and not args.no_adb:
                names = [s["filename"] for s in payloads.values()] + [blob_spec["filename"]]
                quoted = " ".join(f"'{args.target_dir.rstrip('/')}/{n}'" for n in names)
                run_adb_shell(adb, serial, f"rm -f {quoted}", check=False)
            if reverse_added and adb and serial:
                subprocess.run([adb, "-s", serial, "reverse", "--remove", port_arg], check=False)
        sys.exit(exit_code)


if __name__ == "__main__":
    main()
