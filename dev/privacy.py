"""Serve a disposable loopback storage test for an installed browser."""

import argparse
import json
import os
from pathlib import Path
import secrets
import shutil
import subprocess
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


STEPS = (
    ("regular-write", "1. 일반 탭에 테스트 값 기록", "regular", "regular"),
    ("incognito-before", "2. 새 시크릿 탭에서 일반 값이 없는지 확인", None, None),
    ("incognito-write", "3. 같은 시크릿 탭에 테스트 값 기록", "incognito", "incognito"),
    ("regular-switch", "4. 기존 일반 탭으로 전환해 일반 값 확인", None, "regular"),
    ("incognito-switch", "5. 기존 시크릿 탭으로 돌아가 시크릿 값 확인", None, "incognito"),
    ("incognito-reopen", "6. 모든 시크릿 탭을 닫고 새 시크릿 탭에서 확인", None, None),
    ("regular-final", "7. 기존 일반 탭에서 일반 값이 유지되는지 확인", None, "regular"),
)
STORES = ("Cookie", "LocalStorage", "SessionStorage", "IndexedDB", "Cache Storage", "Service Worker")


def make_handler(scope, page):
    results = {}
    lock = threading.Lock()
    config = json.dumps({"scope": scope, "steps": STEPS, "stores": STORES}, ensure_ascii=False)
    page = page.replace("/* CONFIG */", config)

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_args):
            pass

        def send_body(self, body, content_type):
            data = body.encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", content_type + "; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.end_headers()
            self.wfile.write(data)

        def valid_host(self):
            return self.headers.get("Host") == f"127.0.0.1:{self.server.server_port}"

        def do_GET(self):
            if not self.valid_host():
                self.send_error(404)
            elif self.path == scope:
                self.send_body(page, "text/html")
            elif self.path in (scope + "worker.js?regular", scope + "worker.js?incognito"):
                self.send_body(
                    'self.addEventListener("install", () => self.skipWaiting());',
                    "text/javascript",
                )
            elif self.path == scope + "results":
                with lock:
                    body = json.dumps(results)
                self.send_body(body, "application/json")
            else:
                self.send_error(404)

        def do_POST(self):
            if not self.valid_host() or self.path != scope + "results":
                self.send_error(404)
                return
            origin = f"http://127.0.0.1:{self.server.server_port}"
            size = self.headers.get("Content-Length", "")
            if (self.headers.get("Origin") != origin
                    or self.headers.get_content_type() != "application/json"
                    or not size.isascii() or not size.isdecimal() or len(size) > 4):
                self.send_error(400)
                return
            try:
                step, row = json.loads(self.rfile.read(int(size)))
                if (step not in {item[0] for item in STEPS}
                        or not isinstance(row, dict) or set(row) != set(STORES)
                        or any(status not in ("PASS", "FAIL", "UNTESTED") for status in row.values())):
                    raise ValueError("Invalid result")
            except (ValueError, TypeError):
                self.send_error(400)
                return
            with lock:
                results[step] = row
            print(step + "  " + "  ".join(f"{name}={row[name]}" for name in STORES), flush=True)
            self.send_body("{}", "application/json")

    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--device", default=os.getenv("TITANIUM_DEVICE") or os.getenv("ANDROID_SERIAL"))
    parser.add_argument("--no-adb", action="store_true", help="Set up adb reverse separately")
    args = parser.parse_args()
    page = Path(__file__).with_name("privacy.html").read_text(encoding="utf-8")
    scope = f"/privacy-{secrets.token_hex(12)}/"
    with ThreadingHTTPServer(("127.0.0.1", 0), make_handler(scope, page)) as server:
        port = f"tcp:{server.server_port}"
        reverse = None
        try:
            if not args.no_adb:
                adb = os.getenv("TITANIUM_ADB") or shutil.which("adb") or shutil.which("adb.exe")
                if not adb:
                    parser.exit(1, "Set TITANIUM_ADB to an ADB executable or use --no-adb.\n")
                serial = args.device or subprocess.check_output([adb, "get-serialno"], text=True).strip()
                command = [adb, "-s", serial, "reverse"]
                subprocess.run([*command, "--no-rebind", port, port], check=True)
                reverse = command
            print(f"Galaxy의 일반 탭과 시크릿 탭에서 같은 URL을 여세요.\n"
                  f"http://127.0.0.1:{server.server_port}{scope}", flush=True)
            if args.no_adb:
                print(f"별도 터미널에서 adb -s SERIAL reverse --no-rebind {port} {port}", flush=True)
            server.serve_forever()
        except KeyboardInterrupt:
            pass
        except (OSError, subprocess.CalledProcessError) as error:
            parser.exit(1, f"ADB setup failed: {error}\n")
        finally:
            if reverse:
                subprocess.run([*reverse, "--remove", port], check=False)


if __name__ == "__main__":
    main()
