#!/usr/bin/env python3
"""Generate docs/api.html and the homepage facts from pkg.generated.mbti and source docs.

Every public declaration emitted by `moon info` must appear in the API page and must
carry a `///` description in the source, so the generator fails if a symbol is missed.
"""

from __future__ import annotations

import argparse
import html
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "src"
PACKAGE_ORDER = [
    "moonbitstack/mooncrdt",
    "moonbitstack/mooncrdt/spec",
    "moonbitstack/mooncrdt/state",
    "moonbitstack/mooncrdt/doc",
    "moonbitstack/mooncrdt/text",
    "moonbitstack/mooncrdt/tree",
    "moonbitstack/mooncrdt/sync",
    "moonbitstack/mooncrdt/laws",
]
PACKAGE_INFO = {
    "moonbitstack/mooncrdt": (
        "mooncrdt",
        "Root factories for replica ids, counters, observed-remove sets, document replicas, and text replicas.",
    ),
    "moonbitstack/mooncrdt/spec": (
        "mooncrdt/spec",
        "Causal primitives: replica ids, Lamport clocks, hybrid logical clocks, version vectors, and the merge trait.",
    ),
    "moonbitstack/mooncrdt/state": (
        "mooncrdt/state",
        "Concrete state-based CRDT values: grow-only and positive-negative counters, last-writer-wins and multi-value registers, and an observed-remove set.",
    ),
    "moonbitstack/mooncrdt/doc": (
        "mooncrdt/doc",
        "Document CRDT with scalar JSON-style fields, causal state vectors, and a compact LEB128 delta codec.",
    ),
    "moonbitstack/mooncrdt/text": (
        "mooncrdt/text",
        "Collaborative text sequence with deterministic integration, marks, run-length updates, and origin-filtered undo.",
    ),
    "moonbitstack/mooncrdt/tree": (
        "mooncrdt/tree",
        "Cycle-free movable tree CRDT using total-order log replay to reject concurrent cycles.",
    ),
    "moonbitstack/mooncrdt/sync": (
        "mooncrdt/sync",
        "Ephemeral awareness presence table with expiry and Merkle-style digest sync helpers.",
    ),
    "moonbitstack/mooncrdt/laws": (
        "mooncrdt/laws",
        "Proof obligations for counter join laws, clock monotonicity, LWW tie-breaking, tree cycle guards, undo bounds, and awareness clocks.",
    ),
}

TYPE_KEYWORDS = ("struct", "enum", "suberror", "trait", "typealias", "type")
DOC_DECL = re.compile(
    r"^pub(?:\([^)]*\))?\s+(?:(struct|enum|suberror|trait|typealias|type)\s+([A-Za-z_][A-Za-z0-9_]*)"
    r"|fn(?:\s*\[.*?\])?\s+([A-Za-z_][A-Za-z0-9_]*(?:::[A-Za-z_][A-Za-z0-9_]*)?))"
)
MBTI_FN = re.compile(
    r"^pub\s+fn(?:\s*\[.*?\])?\s+([A-Za-z_][A-Za-z0-9_]*(?:::[A-Za-z_][A-Za-z0-9_]*)?)"
)
MBTI_TYPE = re.compile(
    r"^pub(?:\([^)]*\))?\s+(struct|enum|suberror|trait|typealias|type)\s+([A-Za-z_][A-Za-z0-9_]*)"
)
MBTI_IMPL = re.compile(
    r"^pub\s+impl(?:\[[^\]]*\])?\s+.*?\s+for\s+([A-Za-z_][A-Za-z0-9_]*)"
)


@dataclass
class Symbol:
    kind: str
    name: str
    raw: str
    doc: str = ""
    owner: str = ""


@dataclass
class Package:
    path: str
    imports: list[str] = field(default_factory=list)
    values: list[Symbol] = field(default_factory=list)
    errors: list[Symbol] = field(default_factory=list)
    types: list[Symbol] = field(default_factory=list)
    methods: dict[str, list[Symbol]] = field(default_factory=dict)
    impls: dict[str, list[Symbol]] = field(default_factory=dict)


def source_docs(pkg_dir: Path) -> dict[str, str]:
    docs: dict[str, str] = {}
    for path in sorted(pkg_dir.glob("*.mbt")):
        if path.name.endswith(("_test.mbt", "_wbtest.mbt")):
            continue
        pending: list[str] = []
        for raw_line in path.read_text(encoding="utf-8").splitlines():
            line = raw_line.strip()
            if line == "///|":
                pending = []
                continue
            if line.startswith("///"):
                text = line[3:].strip()
                if text:
                    pending.append(text)
                continue
            if not line or line.startswith("#"):
                continue
            match = DOC_DECL.match(line)
            if match:
                if match.group(1):
                    key = match.group(2)
                else:
                    key = match.group(3)
                if pending and key not in docs:
                    docs[key] = " ".join(pending)
                pending = []
            elif line.startswith("pub ") or line.startswith("pub("):
                pending = []
            elif line.startswith(("fn ", "priv ", "let ", "test ", "extern ", "impl ")):
                pending = []
    return docs


def parse_mbti(path: Path) -> Package:
    lines = path.read_text(encoding="utf-8").splitlines()
    pkg_path = ""
    imports: list[str] = []
    in_imports = False
    for line in lines:
        if line.startswith("package "):
            pkg_path = line.split('"')[1]
        elif line.startswith("import {"):
            in_imports = True
        elif in_imports:
            if line.strip() == "}":
                in_imports = False
            elif '"' in line:
                imports.append(line.strip().strip('",'))
    pkg = Package(pkg_path, imports)
    docs = source_docs(path.parent)
    section = ""
    i = 0
    while i < len(lines):
        line = lines[i]
        stripped = line.strip()
        if stripped in ("// Values", "// Errors", "// Types and methods", "// Type aliases", "// Traits"):
            section = stripped[3:].strip()
            i += 1
            continue
        if not stripped or stripped.startswith("//") or stripped.startswith("#derive"):
            i += 1
            continue
        if stripped.startswith("pub ") or stripped.startswith("pub("):
            if stripped.startswith("pub impl"):
                match = MBTI_IMPL.match(stripped)
                owner = match.group(1) if match else ""
                pkg.impls.setdefault(owner, []).append(Symbol("impl", owner, stripped, "Trait implementation."))
                i += 1
                continue
            type_match = MBTI_TYPE.match(stripped)
            if type_match:
                block = [line]
                while not lines[i].rstrip().endswith("}"):
                    i += 1
                    block.append(lines[i])
                i += 1
                kind, name = type_match.group(1), type_match.group(2)
                doc = docs.get(name)
                if not doc:
                    raise SystemExit(f"missing doc comment for {pkg_path}: {kind} {name}")
                sym = Symbol(kind, name, "\n".join(block).rstrip(), doc)
                if kind == "suberror":
                    pkg.errors.append(sym)
                else:
                    pkg.types.append(sym)
                continue
            fn_match = MBTI_FN.match(stripped)
            if fn_match:
                full = fn_match.group(1)
                doc = docs.get(full)
                if not doc:
                    raise SystemExit(f"missing doc comment for {pkg_path}: fn {full}")
                if "::" in full:
                    owner, method = full.split("::", 1)
                    pkg.methods.setdefault(owner, []).append(Symbol("fn", method, stripped, doc, owner))
                else:
                    pkg.values.append(Symbol("fn", full, stripped, doc))
                i += 1
                continue
        i += 1
    return pkg


def collect_packages() -> list[Package]:
    packages = []
    for mbti in sorted(SRC.rglob("pkg.generated.mbti")):
        parts = set(mbti.relative_to(SRC).parts)
        if "examples" in parts or "snippet_check" in parts:
            continue
        packages.append(parse_mbti(mbti))
    packages.sort(key=lambda p: (PACKAGE_ORDER.index(p.path) if p.path in PACKAGE_ORDER else 999, p.path))
    return packages


def inline_doc(text: str) -> str:
    escaped = html.escape(text, quote=False)
    return re.sub(r"`([^`]+)`", r"<code>\1</code>", escaped)


def signature_html(raw: str) -> str:
    return html.escape(raw, quote=False)


def render_item(sym: Symbol, anchor: str, extra_class: str = "") -> str:
    classes = "api-item" + ((" " + extra_class) if extra_class else "")
    kind_label = "impl" if sym.kind == "impl" else ("method" if "::" in sym.name else sym.kind)
    return (
        f'<article class="{classes}" id="{anchor}">'
        f'<div class="api-head"><a class="api-name" href="#{anchor}">{html.escape(sym.name)}</a>'
        f'<span class="api-kind">{kind_label}</span></div>'
        f'<code class="api-sig">{signature_html(sym.raw)}</code>'
        f'<p class="api-doc">{inline_doc(sym.doc)}</p>'
        f"</article>"
    )


def render_type(sym: Symbol, anchor: str) -> str:
    return (
        f'<article class="api-item api-type" id="{anchor}">'
        f'<div class="api-head"><a class="api-name" href="#{anchor}">{html.escape(sym.name)}</a>'
        f'<span class="api-kind">{sym.kind}</span></div>'
        f'<p class="api-doc">{inline_doc(sym.doc)}</p>'
        f'<pre class="api-signature-block">{signature_html(sym.raw)}</pre>'
        f"</article>"
    )


def render_api(packages: list[Package]) -> tuple[str, int]:
    nav = []
    sections = []
    total_symbols = 0
    for pkg in packages:
        label, desc = PACKAGE_INFO.get(pkg.path, (pkg.path, ""))
        last = pkg.path.rsplit("/", 1)[-1]
        pkg_anchor = "pkg-" + last
        entries = []
        values = sorted(pkg.values, key=lambda s: s.name)
        errors = sorted(pkg.errors, key=lambda s: s.name)
        types = sorted(pkg.types, key=lambda s: s.name)
        count = len(values) + len(errors) + len(types)
        for owner in pkg.methods:
            count += len(pkg.methods[owner])
        count += sum(len(v) for v in pkg.impls.values())
        total_symbols += len(values) + len(errors) + len(types)
        for owner in pkg.methods:
            total_symbols += len(pkg.methods[owner])

        if values:
            entries.append('<div class="api-group-label">Values</div>')
            for sym in values:
                anchor = "fn-" + last + "-" + sym.name
                entries.append(render_item(sym, anchor))
        if errors:
            entries.append('<div class="api-group-label">Errors</div>')
            for sym in errors:
                anchor = "type-" + last + "-" + sym.name
                entries.append(render_type(sym, anchor))
        if types or pkg.methods or pkg.impls:
            entries.append('<div class="api-group-label">Types and methods</div>')
            shown = set()
            for sym in types:
                anchor = "type-" + last + "-" + sym.name
                entries.append(render_type(sym, anchor))
                shown.add(sym.name)
                for method in sorted(pkg.methods.get(sym.name, []), key=lambda s: s.name):
                    entries.append(
                        render_item(
                            method,
                            "method-" + last + "-" + sym.name + "-" + method.name,
                            "api-member",
                        )
                    )
                for imp in pkg.impls.get(sym.name, []):
                    entries.append(
                        render_item(
                            imp,
                            "impl-" + last + "-" + sym.name + "-" + str(len(shown)),
                            "api-member",
                        )
                    )
            for owner in sorted(set(pkg.methods) | set(pkg.impls)):
                if owner in shown:
                    continue
                for method in sorted(pkg.methods.get(owner, []), key=lambda s: s.name):
                    entries.append(
                        render_item(
                            method,
                            "method-" + last + "-" + owner + "-" + method.name,
                            "api-member",
                        )
                    )
                for imp in pkg.impls.get(owner, []):
                    entries.append(render_item(imp, "impl-" + last + "-" + owner, "api-member"))

        imports = "".join(f"<li><code>{html.escape(dep)}</code></li>" for dep in pkg.imports)
        import_note = (
            f'<p class="api-doc"><span class="api-kind">imports</span></p><ul class="api-imports">{imports}</ul>'
            if imports
            else ""
        )
        nav.append(
            f'<a href="#{pkg_anchor}">{html.escape(label)}<span>{count}</span></a>'
        )
        sections.append(
            f'<section class="api-package" id="{pkg_anchor}">'
            f'<div class="api-pkg-head"><h2>{html.escape(label)}</h2><code>{html.escape(pkg.path)}</code></div>'
            f'<p class="api-pkg-desc">{html.escape(desc)}</p>'
            f"{import_note}"
            + "".join(entries)
            + "</section>"
        )

    body = f'''  <main>
    <div class="wrap" style="padding-top:clamp(2.2rem,5vw,4rem)">
      <p class="eyebrow">API reference</p>
      <h1 class="display" style="font-size:clamp(2.3rem,5vw,4rem);margin:.65rem 0 1rem">Every public signature.</h1>
      <p class="lede" style="margin-bottom:1.8rem">Generated from each package's declared interface and its documentation comments. Filter by name, type, or phrase; every package is listed in dependency order.</p>
    </div>
    <div class="wrap" style="padding-bottom:clamp(2rem,4vw,3rem)">
      <div class="api-toolbar">
        <div class="field">
          <label class="field-label" for="apiFilter">Filter symbols</label>
          <input class="input" id="apiFilter" type="search" placeholder="gcounter, delta, hlc, OrSet..." autocomplete="off" spellcheck="false">
        </div>
        <span class="count" id="apiCount">{total_symbols} entries</span>
      </div>
      <div class="api-layout">
        <nav class="api-nav" aria-label="Packages">{''.join(nav)}</nav>
        <div>
          <div class="api-empty" id="apiEmpty">No public symbols match this filter.</div>
          {''.join(sections)}
        </div>
      </div>
    </div>
  </main>'''
    return shell(
        "API reference — mooncrdt",
        "Complete API reference for mooncrdt, generated from package interfaces and source documentation comments.",
        body,
        "api.html",
    ), total_symbols


def shell(title: str, desc: str, body: str, active: str) -> str:
    def nav_link(href: str, label: str) -> str:
        current = ' aria-current="page"' if href == active else ""
        return f'<a class="node-link" href="{href}"{current}><span class="diamond" aria-hidden="true"></span>{label}</a>'

    return f'''<!DOCTYPE html>
<html lang="en" data-theme-pref="system" data-theme="light">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>{html.escape(title)}</title>
  <meta name="description" content="{html.escape(desc)}">
  <link rel="icon" type="image/svg+xml" href="data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 64 64'%3E%3Cdefs%3E%3ClinearGradient id='g' x1='0' y1='1' x2='1' y2='0'%3E%3Cstop offset='0' stop-color='%230d9488'/%3E%3Cstop offset='.52' stop-color='%232dd4bf'/%3E%3Cstop offset='1' stop-color='%23f59e0b'/%3E%3C/linearGradient%3E%3C/defs%3E%3Cg transform='translate(0 16) scale(.3333)'%3E%3Cpath d='M62 7 L103 48 62 89 21 48Z' fill='none' stroke='%2314b8a6' stroke-width='12.5' stroke-linejoin='round'/%3E%3Cpath d='M130 7 L171 48 130 89 89 48Z' fill='none' stroke='%23f59e0b' stroke-width='12.5' stroke-linejoin='round'/%3E%3Cpath fill-rule='evenodd' d='M96 29 L115 48 96 67 77 48Z M96 40 L104 48 96 56 88 48Z' fill='url(%23g)'/%3E%3C/g%3E%3C/svg%3E">
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
  <link href="https://fonts.googleapis.com/css2?family=IBM+Plex+Mono:wght@400;500&family=IBM+Plex+Sans:wght@400;500;600&family=Syne:wght@600;700;800&display=swap" rel="stylesheet">
  <link rel="stylesheet" href="assets/site.css">
  <script>
    (function () {{
      try {{
        var p = sessionStorage.getItem("mooncrdt-theme") || "system";
        var t = p;
        if (p === "system") {{
          t = matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
        }} else if (p === "scheduled") {{
          var z = sessionStorage.getItem("mooncrdt-tz") || Intl.DateTimeFormat().resolvedOptions().timeZone;
          var h = parseInt(new Intl.DateTimeFormat("en-GB", {{ hour: "2-digit", hourCycle: "h23", timeZone: z }}).format(new Date()), 10);
          t = h >= 7 && h < 19 ? "light" : "dark";
        }}
        document.documentElement.setAttribute("data-theme-pref", p);
        document.documentElement.setAttribute("data-theme", t);
      }} catch (e) {{
        document.documentElement.setAttribute("data-theme", "light");
      }}
    }})();
  </script>
</head>
<body>
  <header class="site-header">
    <div class="wrap header-inner">
      <a class="brand" href="index.html" aria-label="mooncrdt home">
        <img src="assets/logo.svg" alt="" width="62" height="31">
        <span class="brand-word">
          <b>mooncrdt</b>
          <span>join-semilattice crdt</span>
        </span>
      </a>
      <nav class="nav" aria-label="Primary">
        {nav_link("index.html", "Home")}
        {nav_link("guide.html", "Guide")}
        {nav_link("api.html", "API")}
        {nav_link("showcase.html", "Showcase")}
        <a class="node-link repo" href="https://github.com/moonbitstack/mooncrdt" rel="noopener">
          <svg viewBox="0 0 16 16" aria-hidden="true"><path d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82a7.65 7.65 0 0 1 2-.27c.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.01 8.01 0 0 0 16 8c0-4.42-3.58-8-8-8z"/></svg>
          GitHub
        </a>
      </nav>
      <div class="theme-bar" role="group" aria-label="Color theme">
        <button class="theme-btn" type="button" data-theme-choice="system" aria-pressed="true" title="Follow system theme" aria-label="Follow system theme">
          <svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="8"/><path d="M12 4a8 8 0 0 1 0 16z" fill="currentColor" stroke="none"/></svg>
        </button>
        <button class="theme-btn" type="button" data-theme-choice="light" aria-pressed="false" title="Light theme" aria-label="Light theme">
          <svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>
        </button>
        <button class="theme-btn" type="button" data-theme-choice="dark" aria-pressed="false" title="Dark theme" aria-label="Dark theme">
          <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M20 14.5A8.5 8.5 0 0 1 9.5 4 7 7 0 1 0 20 14.5z"/></svg>
        </button>
        <button class="theme-btn" type="button" data-theme-choice="scheduled" aria-pressed="false" title="Light 07:00–19:00, dark otherwise" aria-label="Scheduled theme">
          <svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="8"/><path d="M12 7v5l3 2"/></svg>
        </button>
      </div>
      <label class="tz-field" for="tzInput">
        <span>Zone</span>
        <input id="tzInput" type="text" inputmode="text" autocomplete="off" spellcheck="false" value="UTC" aria-label="IANA time zone">
      </label>
    </div>
  </header>

{body}

  <footer class="site-footer">
      <div class="wrap footer-grid">
        <div class="footer-brand">
          <a class="footer-lockup" href="index.html">
            <img src="assets/logo.svg" alt="" width="58" height="29">
            <b>mooncrdt</b>
          </a>
          <p>Join-semilattice CRDTs for MoonBit. Pure in-memory core, state-vector deltas, four compiled targets.</p>
        </div>
        <nav class="footer-col" aria-label="Documentation">
          <span>Documentation</span>
          <a href="index.html">Home</a>
          <a href="guide.html">Guide</a>
          <a href="api.html">API</a>
          <a href="showcase.html">Showcase</a>
        </nav>
        <nav class="footer-col" aria-label="Project">
          <span>Project</span>
          <a href="https://github.com/moonbitstack/mooncrdt" rel="noopener">github.com/moonbitstack/mooncrdt</a>
          <span class="footer-note">Apache-2.0</span>
          <span class="footer-note">moonbitstack collection</span>
        </nav>
      </div>
      <div class="wrap footer-base">
        <span>Semilattice CRDTs / MoonBit</span>
        <span>No transport lock-in</span>
      </div>
    </footer>
  <script src="assets/site.js" defer></script>
</body>
</html>
'''


def update_facts(packages: list[Package], total_symbols: int) -> str:
    index_path = ROOT / "docs" / "index.html"
    text = index_path.read_text(encoding="utf-8")
    laws = next((len(p.values) for p in packages if p.path == "moonbitstack/mooncrdt/laws"), 0)
    facts = [
        (str(len(packages)), "packages"),
        (str(total_symbols), "public symbols"),
        ("4", "compiled targets"),
        (str(laws), "join laws"),
    ]
    cells = [
        f'        <div class="fact"><b>{value}</b><span>{label}</span></div>'
        for value, label in facts
    ]
    block = "<!-- @facts:start -->\n" + "\n".join(cells) + "\n        <!-- @facts:end -->"
    new_text, count = re.subn(
        r"<!-- @facts:start -->.*?<!-- @facts:end -->", block, text, flags=re.S
    )
    if count != 1:
        raise SystemExit("docs/index.html is missing the @facts markers")
    return new_text


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true", help="verify generated files are current")
    args = parser.parse_args()

    packages = collect_packages()
    api_html, total_symbols = render_api(packages)
    index_new = update_facts(packages, total_symbols)

    api_path = ROOT / "docs" / "api.html"
    index_path = ROOT / "docs" / "index.html"
    if args.check:
        stale = []
        if not api_path.exists() or api_path.read_text(encoding="utf-8") != api_html:
            stale.append("docs/api.html")
        if index_path.read_text(encoding="utf-8") != index_new:
            stale.append("docs/index.html")
        if stale:
            print("out of date: " + ", ".join(stale))
            return 1
        print(f"api docs current: {len(packages)} packages, {total_symbols} public symbols")
        return 0

    api_path.write_text(api_html, encoding="utf-8", newline="\n")
    index_path.write_text(index_new, encoding="utf-8", newline="\n")
    print(f"wrote docs/api.html: {len(packages)} packages, {total_symbols} public symbols")
    return 0


if __name__ == "__main__":
    sys.exit(main())
