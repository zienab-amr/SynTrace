"""Exercise a built Flutter release on loopback. No credentials or API writes."""
import json
import shutil
import statistics
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Thread
from urllib.parse import urlsplit

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[1] / "build" / "web"
ROUTES = {
    "/": "/intro",
    "/projects": "/login",
    "/login": "/login",
    "/forgot-password": "/forgot-password",
    "/signup": "/signup",
    "/dashboard": "/login",
}


class StaticApp(SimpleHTTPRequestHandler):
    def do_GET(self):
        if urlsplit(self.path).path in ROUTES:
            self.path = "/index.html"
        super().do_GET()

    def log_message(self, *_):
        pass


def check(browser, host, width, height):
    context = browser.new_context(
        viewport={"width": width, "height": height}, has_touch=width < 600,
        is_mobile=width < 600, service_workers="block",
    )
    page = context.new_page()
    errors = []
    page.on("pageerror", lambda exc: errors.append(str(exc)[:240]))
    page.add_init_script("""
        window.addEventListener('flutter-first-frame', () => {
            window.firstFlutterFrameMs = Math.round(performance.now());
        }, {once: true});
    """)
    cold = []
    for index, route in enumerate(["/", "/", "/", *list(ROUTES)[1:]]):
        page.goto(host + route, wait_until="domcontentloaded")
        page.wait_for_function("window.firstFlutterFrameMs !== undefined", timeout=45000)
        page.wait_for_function("path => location.pathname === path", arg=ROUTES[route])
        page.wait_for_function("document.querySelector('flutter-view') !== null")
        page.evaluate("() => new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => r(true))))")
        first = page.evaluate("window.firstFlutterFrameMs")
        if route == "/":
            cold.append(first)
        print(json.dumps(dict(width=width, path=route, landed=urlsplit(page.url).path,
                              first_frame_ms=first, initial=index == 0)), flush=True)
        if errors:
            raise RuntimeError(errors)
    print(f"STARTUP {width}px cold_ms={cold[0]} repeat_median_ms={statistics.median(cold[1:])}")
    context.close()


def main():
    if not (ROOT / "main.dart.js").is_file():
        raise SystemExit("Build the Flutter web release first")
    print("main.dart.js bytes", (ROOT / "main.dart.js").stat().st_size)
    chrome = shutil.which("google-chrome") or shutil.which("chromium")
    with ThreadingHTTPServer(("127.0.0.1", 0), partial(StaticApp, directory=str(ROOT))) as server:
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            with sync_playwright() as pw:
                browser = pw.chromium.launch(executable_path=chrome, headless=True)
                for size in [(390, 844), (1366, 768)]:
                    check(browser, f"http://127.0.0.1:{server.server_port}", *size)
                browser.close()
        finally:
            server.shutdown()


if __name__ == "__main__":
    main()
