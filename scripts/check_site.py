#!/usr/bin/env python3
"""Mechanical checks for the documentation site, assets, pages, and workflows."""

from __future__ import annotations

import html
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
PAGES = ["index.html", "guide.html", "api.html", "showcase.html"]
REQUIRED = [
    "docs/index.html",
    "docs/guide.html",
    "docs/api.html",
    "docs/showcase.html",
    "docs/assets/logo.svg",
    "docs/assets/site.css",
    "docs/assets/site.js",
    "docs/assets/home.js",
    "docs/assets/showcase.js",
    "scripts/gen_api.py",
    "scripts/check_site.py",
    "scripts/check_snippets.py",
    "scripts/check_engine.js",
    "docs/skills/mooncrdt/SKILL.md",
    ".github/workflows/docs.yml",
    ".github/workflows/ci.yml",
]
GITHUB_URL = "https://github.com/moonbitstack/mooncrdt"
CJK = re.compile(r"[\u3400-\u9fff\uf900-\ufaff]")
EMOJI = re.compile(r"[\U0001f000-\U0001faff\u2600-\u27bf]")
ALLOWED_EXTERNAL = (
    "https://fonts.googleapis.com",
    "https://fonts.gstatic.com",
    "https://github.com/moonbitstack/mooncrdt",
)

issues: list[str] = []


def fail(message: str) -> None:
    issues.append(message)


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def css_blocks(text: str):
    """Yield (selector, body) pairs with nested @-rules flattened by simple brace scanning."""
    i = 0
    n = len(text)
    while i < n:
        while i < n and text[i].isspace():
            i += 1
        if i >= n:
            return
        if text.startswith("/*", i):
            end = text.find("*/", i + 2)
            i = n if end == -1 else end + 2
            continue
        brace = text.find("{", i)
        if brace == -1:
            return
        header = text[i:brace].strip()
        depth = 1
        j = brace + 1
        while j < n and depth > 0:
            if text[j] == "{":
                depth += 1
            elif text[j] == "}":
                depth -= 1
            j += 1
        body = text[brace + 1 : j - 1]
        yield header, body
        if header.startswith("@media") or header.startswith("@supports"):
            yield from css_blocks(body)
        i = j


def strip_supports_not(css: str) -> str:
    marker = "@supports not selector(::-webkit-scrollbar)"
    out = []
    i = 0
    while True:
        pos = css.find(marker, i)
        if pos == -1:
            out.append(css[i:])
            break
        out.append(css[i:pos])
        brace = css.find("{", pos)
        depth = 1
        j = brace + 1
        while j < len(css) and depth > 0:
            if css[j] == "{":
                depth += 1
            elif css[j] == "}":
                depth -= 1
            j += 1
        i = j
    return "".join(out)


def check_required() -> None:
    for rel in REQUIRED:
        if not (ROOT / rel).is_file():
            fail(f"missing required file: {rel}")


def check_ignores_and_engine() -> None:
    gitignore = read(ROOT / ".gitignore")
    if "docs/engine/" not in gitignore:
        fail(".gitignore must ignore docs/engine/")
    moonignore = read(ROOT / ".moonignore")
    if "src/examples/" not in moonignore:
        fail(".moonignore must ignore src/examples/")
    if (ROOT / ".git").exists():
        tracked = subprocess.run(
            ["git", "ls-files", "docs/engine"],
            cwd=ROOT,
            capture_output=True,
            text=True,
        ).stdout.strip()
        if tracked:
            fail(f"generated engine files must not be tracked: {tracked}")


def check_english_and_text() -> None:
    checked = [
        ROOT / "README.md",
        ROOT / "docs" / "skills" / "mooncrdt" / "SKILL.md",
        *sorted(DOCS.rglob("*.html")),
        *sorted(DOCS.rglob("*.js")),
        *sorted(DOCS.rglob("*.css")),
    ]
    forbidden_names = re.compile(r"\b(automerge|yjs|y-js)\b", re.I)
    for path in checked:
        text = read(path)
        label = path.relative_to(ROOT).as_posix()
        if CJK.search(text):
            fail(f"{label}: contains CJK characters; project docs must be English")
        if EMOJI.search(text):
            fail(f"{label}: contains emoji characters")
        if forbidden_names.search(text):
            fail(f"{label}: names an external reference library")
        for marker in ("CHANGE-ME", "lorem ipsum", "TODO:"):
            if marker in text:
                fail(f"{label}: contains placeholder {marker!r}")


def check_readme() -> None:
    readme = read(ROOT / "README.md")
    for needle in (
        'src="docs/assets/logo.svg"',
        "https://moonbitstack.github.io/mooncrdt/",
        "https://moonbitstack.github.io/mooncrdt/guide.html",
        "https://moonbitstack.github.io/mooncrdt/api.html",
        "https://mooncakes.io/docs/moonbitstack/mooncrdt",
    ):
        if needle not in readme:
            fail(f"README.md: missing entry {needle}")


def check_logo() -> None:
    path = DOCS / "assets" / "logo.svg"
    text = read(path)
    try:
        root = ET.fromstring(text)
    except ET.ParseError as exc:
        fail(f"logo.svg is not valid XML: {exc}")
        return
    if not root.tag.endswith("svg"):
        fail("logo.svg root is not <svg>")
    if root.tag != "{http://www.w3.org/2000/svg}svg":
        fail("logo.svg must declare the SVG namespace")
    if "viewBox" not in root.attrib:
        fail("logo.svg needs a viewBox")
    if "<rect" in text:
        fail("logo.svg must not use a rectangular container")
    paths = re.findall(r'<path\b[^>]*\bd="([^"]+)"', text)
    rounded = 'stroke-linejoin="round"' in text
    if not any("C" in d for d in paths) and not rounded:
        fail("logo.svg should use smooth cubic curves or rounded joins")
    if "url(#strandA)" not in text or "url(#strandB)" not in text:
        fail("logo.svg should carry both replica gradients")
    if "url(#joinGrad)" not in text or 'mask="url(#joinAperture)"' not in text:
        fail("logo.svg should fuse the replicas at a gradient join core with an aperture")


def check_css() -> None:
    css = read(DOCS / "assets" / "site.css")
    if "@supports selector(::-webkit-scrollbar)" not in css:
        fail("site.css: missing @supports selector(::-webkit-scrollbar) block")
    if "@supports not selector(::-webkit-scrollbar)" not in css:
        fail("site.css: missing @supports not selector(::-webkit-scrollbar) fallback")
    without_fallback = strip_supports_not(css)
    for prop in ("scrollbar-width", "scrollbar-color"):
        if re.search(r"(?<![\w-])" + prop + r"\s*:", without_fallback):
            fail(f"site.css: {prop} may only appear inside @supports not selector(::-webkit-scrollbar)")
    fallback = css.replace(without_fallback, "", 1)
    for prop in ("scrollbar-width", "scrollbar-color"):
        if prop not in fallback:
            fail(f"site.css: fallback block should set {prop}")
    if "html.at-top" not in css:
        fail("site.css: page scrollbar should hide at the top")
    for selector, body in css_blocks(css):
        has_side = re.search(r"(?<![\w-])border-(?:left|top)\s*:", body)
        radius = re.search(r"border-radius\s*:\s*([^;]+)", body)
        if has_side and radius and radius.group(1).strip() not in ("0", "0px"):
            fail(f"site.css: single-side border with rounded radius in {selector!r}")
        if radius:
            value = radius.group(1).strip()
            if value not in ("0", "0px", "0 0", "0px 0px"):
                fail(f"site.css: unexpected border-radius {value!r} in {selector!r}")
    required_css = [
        "user-select: none",
        "user-select: text",
        "-webkit-user-drag: none",
        "font-variant-ligatures: no-contextual",
        "prefers-reduced-motion: reduce",
        "minmax(0, 1fr)",
        "@media (width <=",
        "overflow-wrap: anywhere",
        "font-variant-ligatures: no-contextual",
    ]
    for needle in required_css:
        if needle not in css:
            fail(f"site.css: missing required pattern {needle!r}")
    if "scrollbar-width" in without_fallback:
        fail("site.css: standard scrollbar property leaked outside fallback")


def check_html_pages() -> None:
    for name in PAGES:
        path = DOCS / name
        text = read(path)
        if not text.lstrip().startswith("<!DOCTYPE html>"):
            fail(f"{name}: missing doctype")
        if '<html lang="en"' not in text:
            fail(f"{name}: missing <html lang=\"en\">")
        if not re.search(
            r'<link rel="icon" type="image/svg\+xml" href="data:image/svg\+xml,[^"]*xmlns=\'http://www\.w3\.org/2000/svg\'[^"]*"',
            text,
        ):
            fail(f"{name}: favicon data URI must include xmlns with single quotes")
        if 'href="assets/site.css"' not in text:
            fail(f"{name}: missing stylesheet link")
        if '<script src="assets/site.js" defer></script>' not in text:
            fail(f"{name}: missing site.js")
        if '<img src="assets/logo.svg"' not in text:
            fail(f"{name}: header logo missing")
        if text.count(GITHUB_URL) < 2:
            fail(f"{name}: needs a GitHub entry near both top and bottom")
        for target in ("index.html", "guide.html", "api.html", "showcase.html"):
            if f'href="{target}"' not in text:
                fail(f"{name}: missing navigation link to {target}")
        if 'aria-current="page"' not in text:
            fail(f"{name}: active navigation item is not marked")
        if "data-theme-choice=\"system\"" not in text or 'data-theme-choice="scheduled"' not in text:
            fail(f"{name}: theme switcher with system and scheduled modes is incomplete")
        if 'id="tzInput"' not in text:
            fail(f"{name}: timezone input missing")
        if "class=\"site-header\"" not in text or "class=\"site-footer\"" not in text:
            fail(f"{name}: header or footer missing")
        # Local references resolve.
        for attr, value in re.findall(r'\b(href|src)="([^"]+)"', text):
            if value.startswith(("http://", "https://", "data:", "#", "mailto:")):
                if value.startswith(("http://", "https://")):
                    if not value.startswith(ALLOWED_EXTERNAL):
                        fail(f"{name}: unexpected external {attr}: {value}")
                continue
            clean = value.split("#", 1)[0].split("?", 1)[0]
            if not clean:
                continue
            target = (path.parent / clean).resolve()
            if not target.exists():
                fail(f"{name}: broken local {attr} {value!r}")
        # No inline event handlers or remote scripts.
        if re.search(r"<script[^>]+src=\"https?://", text):
            fail(f"{name}: remote scripts are not allowed")
        if re.search(r"\son[a-z]+\s*=", text):
            fail(f"{name}: inline event handlers are not allowed")
        # Script module wiring.
        if name == "index.html" and 'src="assets/home.js"' not in text:
            fail("index.html: live demo module missing")
        if name == "showcase.html" and 'src="assets/showcase.js"' not in text:
            fail("showcase.html: showcase module missing")
    home = read(DOCS / "assets" / "home.js")
    if "engine/mooncrdt.js" not in home or "mooncrdtRun" not in home:
        fail("home.js must drive the compiled engine (engine/mooncrdt.js)")
    showcase = read(DOCS / "assets" / "showcase.js")
    for needle in ("engine/mooncrdt.js", "mooncrdtRun", "reverse", "Reconnect & sync"):
        if needle not in showcase:
            fail(f"showcase.js: missing {needle!r}")
    site_js = read(DOCS / "assets" / "site.js")
    for needle in (
        "sessionStorage",
        "scheduled",
        "Intl.DateTimeFormat",
        "prefers-color-scheme",
        "dragstart",
        "metaKey",
        "closest(\"pre\")",
        "data-theme-choice",
    ):
        if needle not in site_js:
            fail(f"site.js: missing {needle!r}")
    if "localStorage" in site_js or "localStorage" in home or "localStorage" in showcase:
        fail("site scripts must use sessionStorage, not localStorage")


def mbti_public_items() -> list[tuple[str, str, list[str]]]:
    """Return (package, name, doc_lines) for every documented public symbol."""
    items = []
    for mbti in sorted((ROOT / "src").rglob("pkg.generated.mbti")):
        if "examples" in mbti.parts or "snippet_check" in mbti.parts:
            continue
        pkg = re.search(r'package "([^"]+)"', read(mbti)).group(1)
        lines = read(mbti).splitlines()
        i = 0
        while i < len(lines):
            line = lines[i].strip()
            if line.startswith("pub ") or line.startswith("pub("):
                if line.startswith("pub impl"):
                    i += 1
                    continue
                if re.match(r"^pub(?:\([^)]*\))?\s+(?:struct|enum|suberror|trait|type)\b", line):
                    name = re.search(r"\b(?:struct|enum|suberror|trait|type)\s+([A-Za-z_][A-Za-z0-9_]*)", line).group(1)
                    while not lines[i].rstrip().endswith("}"):
                        i += 1
                    items.append((pkg, name, []))
                else:
                    match = re.match(r"^pub\s+fn(?:\s*\[.*?\])?\s+([A-Za-z_][A-Za-z0-9_]*(?:::[A-Za-z_][A-Za-z0-9_]*)?)", line)
                    if match:
                        items.append((pkg, match.group(1), []))
            i += 1
    return items


def check_api() -> None:
    api = read(DOCS / "api.html")
    pages = 0
    for pkg, name, _ in mbti_public_items():
        pages += 1
        short = name.split("::")[-1]
        if f">{html.escape(short)}</a>" not in api and f'>{html.escape(name)}</a>' not in api:
            fail(f"api.html: missing public symbol {pkg} {name}")
    if pages < 50:
        fail(f"api.html: parsed too few interface symbols ({pages}); mbti parser may be stale")
    if "<p class=\"api-doc\"></p>" in api:
        fail("api.html: found an empty documentation paragraph")
    if "api-name" not in api:
        fail("api.html: missing generated symbol entries")
    # Check every package appears.
    for pkg in (
        "moonbitstack/mooncrdt",
        "moonbitstack/mooncrdt/spec",
        "moonbitstack/mooncrdt/state",
        "moonbitstack/mooncrdt/doc",
        "moonbitstack/mooncrdt/text",
        "moonbitstack/mooncrdt/tree",
        "moonbitstack/mooncrdt/sync",
        "moonbitstack/mooncrdt/laws",
    ):
        if f"<code>{pkg}</code>" not in api:
            fail(f"api.html: missing package {pkg}")


def check_guide() -> None:
    guide = read(DOCS / "guide.html")
    blocks = re.findall(r'<pre data-lang="mbt">', guide)
    if len(blocks) < 7:
        fail(f"guide.html: expected at least 7 MoonBit blocks, found {len(blocks)}")
    outputs = re.findall(r'<pre class="output">', guide)
    if len(outputs) < 7:
        fail(f"guide.html: expected at least 7 real output blocks, found {len(outputs)}")
    index = read(DOCS / "index.html")
    if not re.search(r"<!-- @facts:start -->\s*(?:<div class=\"fact\">.*?</div>\s*)+<!-- @facts:end -->", index):
        fail("index.html: generated facts block missing")


def check_workflows() -> None:
    docs_yml = read(ROOT / ".github" / "workflows" / "docs.yml")
    for needle in (
        "name: Docs",
        "ubuntu-26.04",
        "actions/configure-pages@v6",
        "actions/upload-pages-artifact@v5",
        "actions/deploy-pages@v5",
        "python3 scripts/gen_api.py",
        "python3 scripts/check_snippets.py",
        "python3 scripts/check_site.py",
        "node scripts/check_engine.js",
        "moon build --target js",
        "docs/engine/mooncrdt.js",
    ):
        if needle not in docs_yml:
            fail(f"docs.yml: missing {needle!r}")
    if "gh-pages" in docs_yml:
        fail("docs.yml: must deploy via Pages workflow, not gh-pages")
    ci_yml = read(ROOT / ".github" / "workflows" / "ci.yml")
    for needle in (
        "moon check --target all --deny-warn",
        "moon build --target all",
        "moon test --target all",
        "moon prove src/laws",
        "python3 scripts/check_snippets.py",
        "python3 scripts/check_site.py",
        "ubuntu-26.04",
    ):
        if needle not in ci_yml:
            fail(f"ci.yml: missing {needle!r}")
    rel = read(ROOT / ".github" / "workflows" / "release.yml")
    if "docs/skills/" not in rel:
        fail("release.yml: skills publication step missing")


def check_skill() -> None:
    path = DOCS / "skills" / "mooncrdt" / "SKILL.md"
    text = read(path)
    if not text.startswith("---\nname: mooncrdt\n"):
        fail("SKILL.md: frontmatter must start with name: mooncrdt")
    if "description:" not in text:
        fail("SKILL.md: description missing")
    if "```moonbit" not in text:
        fail("SKILL.md: needs at least one moonbit example block")


def main() -> int:
    check_required()
    check_ignores_and_engine()
    check_english_and_text()
    check_readme()
    check_logo()
    check_css()
    check_html_pages()
    check_api()
    check_guide()
    check_workflows()
    check_skill()
    if issues:
        for item in issues:
            print("FAIL: " + item)
        print(f"{len(issues)} site checks failed")
        return 1
    print("site checks OK: pages, assets, API coverage, workflow wiring")
    return 0


if __name__ == "__main__":
    sys.exit(main())
