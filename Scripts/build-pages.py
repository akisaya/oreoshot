"""Render site/index.html from a GitHub releases/latest response on stdin."""

import hashlib
import json
import re
import sys
from pathlib import Path

SITE = Path(__file__).resolve().parents[1] / "site"
RELEASES = "https://github.com/akisaya/oreoshot/releases"


def render(release):
    tag = release["tag_name"]
    if release["draft"] or release["prerelease"] or not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
        raise SystemExit(f"Expected a published stable release, got {tag!r}")

    filename = f"OreoShot-{tag[1:]}-macOS-arm64.zip"
    download = f"{RELEASES}/download/{tag}/{filename}"
    if not any(
        asset["name"] == filename
        and asset["state"] == "uploaded"
        and asset["size"] > 0
        and asset["browser_download_url"] == download
        for asset in release["assets"]
    ):
        raise SystemExit(f"No completed upload for {filename}")

    html = (SITE / "index.html").read_text(encoding="utf-8")
    # Local previews link to the latest release until Pages verifies the ZIP.
    button = f'data-download href="{RELEASES}/latest"'
    label = f'data-version href="{RELEASES}/latest">最新版</a>'
    if html.count(button) != 2 or html.count(label) != 1:
        raise SystemExit("Expected two download buttons and one version label in site/index.html")
    html = html.replace(button, f'data-download href="{download}"')
    html = html.replace(label, f'data-version href="{RELEASES}/tag/{tag}">{tag}</a>')

    # Version scripts and styles, keeping the query before each SVG fragment.
    for name, suffix in (("icons.svg", "#"), ("style.css", '"'), ("site.js", '"')):
        digest = hashlib.sha256((SITE / name).read_bytes()).hexdigest()[:12]
        html = html.replace(f'"{name}{suffix}', f'"{name}?v={digest}{suffix}')
    return html


if __name__ == "__main__":
    sys.stdout.write(render(json.load(sys.stdin)))
