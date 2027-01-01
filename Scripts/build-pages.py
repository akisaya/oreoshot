"""Render site/index.html from a GitHub releases/latest response on stdin."""

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

SITE = Path(__file__).resolve().parents[1] / "site"
RELEASES = "https://github.com/akisaya/oreoshot/releases"
PLACEHOLDER = re.compile(r"\{\{\s*([^{}]*?)\s*\}\}")


def release_values(release):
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

    return {"DOWNLOAD_URL": download, "RELEASE_URL": f"{RELEASES}/tag/{tag}", "VERSION": tag}


def render(values):
    html = (SITE / "index.html").read_text(encoding="utf-8")
    names = set(PLACEHOLDER.findall(html))
    if unknown := names - values.keys():
        raise SystemExit(f"Unknown placeholders in site/index.html: {', '.join(sorted(unknown))}")
    if missing := values.keys() - names:
        raise SystemExit(f"Missing placeholders in site/index.html: {', '.join(sorted(missing))}")
    html = PLACEHOLDER.sub(lambda match: values[match[1]], html)
    if "{{" in html:
        raise SystemExit("Unclosed placeholder in site/index.html")

    # Version scripts and styles, keeping the query before each SVG fragment.
    for name, suffix in (("icons.svg", "#"), ("style.css", '"'), ("site.js", '"')):
        digest = hashlib.sha256((SITE / name).read_bytes()).hexdigest()[:12]
        html = html.replace(f'"{name}{suffix}', f'"{name}?v={digest}{suffix}')
    return html


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--preview", action="store_true", help="Use the latest release page for offline previews")
    if parser.parse_args().preview:
        latest = f"{RELEASES}/latest"
        values = {"DOWNLOAD_URL": latest, "RELEASE_URL": latest, "VERSION": "最新版"}
    else:
        values = release_values(json.load(sys.stdin))
    sys.stdout.write(render(values))
