#!/usr/bin/env python3
import html.parser
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]


class ScriptJSONLDExtractor(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self._in_jsonld = False
        self._buf = []
        self.blocks = []
        self.meta = {}
        self.canonicals = []
        self.title = ""
        self._in_title = False

    def handle_starttag(self, tag, attrs):
        ad = dict(attrs)
        if tag == "script" and ad.get("type") == "application/ld+json":
            self._in_jsonld = True
            self._buf = []
        elif tag == "title":
            self._in_title = True
        elif tag == "meta":
            key = ad.get("name") or ad.get("property")
            if key and "content" in ad:
                self.meta[key] = ad["content"]
        elif tag == "link" and ad.get("rel") == "canonical" and "href" in ad:
            self.canonicals.append(ad["href"])

    def handle_endtag(self, tag):
        if tag == "script" and self._in_jsonld:
            self._in_jsonld = False
            self.blocks.append("".join(self._buf).strip())
        elif tag == "title":
            self._in_title = False

    def handle_data(self, data):
        if self._in_jsonld:
            self._buf.append(data)
        elif self._in_title:
            self.title += data


def check_site():
    required_files = [
        "docs/index.html",
        "docs/support.html",
        "docs/privacy.html",
        "docs/robots.txt",
        "docs/sitemap.xml",
        "docs/llms.txt",
        "docs/llms-full.txt",
        "docs/assets/og-card.jpg",
    ]
    for rel in required_files:
        p = ROOT / rel
        if not p.is_file() or p.stat().st_size == 0:
            raise SystemExit(f"FAIL: missing or empty SEO/AEO file: {rel}")

    for page in ["docs/index.html", "docs/support.html", "docs/privacy.html"]:
        text = (ROOT / page).read_text(encoding="utf-8")
        parser = ScriptJSONLDExtractor()
        parser.feed(text)
        assert parser.title.strip(), f"{page}: empty <title>"
        assert parser.canonicals, f"{page}: missing canonical link"
        for key in ["description", "og:title", "og:description", "og:url", "og:image", "twitter:card"]:
            assert key in parser.meta and parser.meta[key].strip(), f"{page}: missing meta {key}"
        assert parser.blocks, f"{page}: missing JSON-LD structured data"
        types_found = set()
        for idx, raw in enumerate(parser.blocks):
            obj = json.loads(raw)
            if "@graph" in obj:
                for node in obj["@graph"]:
                    if "@type" in node:
                        types_found.add(node["@type"])
            elif "@type" in obj:
                types_found.add(obj["@type"])
        if page == "docs/index.html":
            for req in ["SoftwareApplication", "FAQPage"]:
                assert req in types_found, f"index.html JSON-LD missing {req} (got {types_found})"
        print(f"PASS SEO/AEO {page}: canonical={parser.canonicals[0]} jsonld={sorted(types_found)}")

    robots = (ROOT / "docs/robots.txt").read_text(encoding="utf-8")
    for bot in ["OAI-SearchBot", "PerplexityBot", "ClaudeBot", "Sitemap:"]:
        assert bot in robots, f"robots.txt missing {bot}"
    print("PASS robots.txt + sitemap.xml + llms.txt + llms-full.txt")


def extract_section(text: str, prefix: str) -> str:
    lines = text.splitlines()
    for i, line in enumerate(lines):
        if line.startswith(prefix) and i + 1 < len(lines):
            return lines[i + 1].strip()
    raise SystemExit(f"FAIL: section {prefix!r} not found")


def check_aso():
    specs = [
        ("AppStore/Copy/metadata_en.md", "## App Name", "## Subtitle", "## Promotional Text", "## Keywords"),
        ("AppStore/Copy/metadata_zh.md", "## 应用名称", "## 副标题", "## 宣传文本", "## 关键词"),
        ("AppStore/Copy/metadata_zh_hant.md", "## 應用名稱", "## 副標題", "## 宣傳文字", "## 關鍵字"),
    ]
    for rel, h_name, h_sub, h_promo, h_kw in specs:
        p = ROOT / rel
        if not p.is_file():
            raise SystemExit(f"FAIL: missing ASO file {rel}")
        text = p.read_text(encoding="utf-8")
        name = extract_section(text, h_name)
        sub = extract_section(text, h_sub)
        promo = extract_section(text, h_promo)
        kw = extract_section(text, h_kw)
        assert len(name) <= 30, f"{rel}: name too long ({len(name)}): {name}"
        assert len(sub) <= 30, f"{rel}: subtitle too long ({len(sub)}): {sub}"
        assert len(promo) <= 170, f"{rel}: promo too long ({len(promo)})"
        assert len(kw) <= 100, f"{rel}: keywords too long ({len(kw)}): {kw}"
        print(f"PASS ASO {rel}: name={len(name)}/30 sub={len(sub)}/30 promo={len(promo)}/170 kw={len(kw)}/100")


if __name__ == "__main__":
    check_site()
    check_aso()
    print("ALL SEO, AEO & ASO CHECKS PASSED")
