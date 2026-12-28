#!/usr/bin/env python3
import html.parser
import json
import pathlib
import re
import subprocess
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parents[1]
FORBIDDEN_ASO_TRADEMARKS = ("snipaste", "cleanshot", "shottr", "snagit", "xnapper")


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

    sips = subprocess.check_output(
        ["sips", "-g", "pixelWidth", "-g", "pixelHeight", "-g", "hasAlpha", str(ROOT / "docs/assets/og-card.jpg")],
        text=True,
    )
    assert "pixelWidth: 1200" in sips and "pixelHeight: 630" in sips and "hasAlpha: no" in sips, (
        f"og-card.jpg invalid dimensions/alpha:\n{sips}"
    )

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
        faq_json_count = 0
        for raw in parser.blocks:
            obj = json.loads(raw)
            nodes = obj.get("@graph", [obj])
            for node in nodes:
                t = node.get("@type")
                if t:
                    types_found.add(t)
                if t == "FAQPage":
                    faq_json_count = len(node.get("mainEntity", []))
        if page == "docs/index.html":
            for req in ["SoftwareApplication", "FAQPage"]:
                assert req in types_found, f"index.html JSON-LD missing {req} (got {types_found})"
            en_faq_block = re.search(
                r'<div class="faq-list" data-language="en">(.*?)</div>\s*<div class="faq-list" data-language="zh-Hans"',
                text,
                re.S,
            )
            zh_faq_block = re.search(
                r'<div class="faq-list" data-language="zh-Hans"[^>]*>(.*?)</div>\s*</section>',
                text,
                re.S,
            )
            assert en_faq_block and zh_faq_block, "index.html missing visible EN/ZH FAQ containers"
            en_q = len(re.findall(r"<h3>", en_faq_block.group(1)))
            zh_q = len(re.findall(r"<h3>", zh_faq_block.group(1)))
            assert faq_json_count == en_q == zh_q >= 5, (
                f"FAQ count mismatch: jsonld={faq_json_count} visible_en={en_q} visible_zh={zh_q}"
            )
            assert "hreflang" not in text, "index.html must not emit client-JS ?lang= hreflang links"
        if page == "docs/privacy.html":
            lowered = text.lower()
            assert "_scboard._tcp" in lowered and "local network" in lowered and "本地网络" in text, (
                "docs/privacy.html must disclose optional Local Network / Bonjour _scboard._tcp whiteboard sharing in EN and ZH"
            )
        print(f"PASS SEO/AEO {page}: canonical={parser.canonicals[0]} jsonld={sorted(types_found)}")

    robots = (ROOT / "docs/robots.txt").read_text(encoding="utf-8")
    for bot in ["OAI-SearchBot", "PerplexityBot", "ClaudeBot", "Sitemap:"]:
        assert bot in robots, f"robots.txt missing {bot}"

    sm_root = ET.fromstring((ROOT / "docs/sitemap.xml").read_text(encoding="utf-8"))
    ns = {"s": "http://www.sitemaps.org/schemas/sitemap/0.9"}
    locs = {el.text.strip() for el in sm_root.findall("s:url/s:loc", ns) if el.text}
    expected_locs = {
        "https://kaylaoneal.github.io/SuperCapture/",
        "https://kaylaoneal.github.io/SuperCapture/support.html",
        "https://kaylaoneal.github.io/SuperCapture/privacy.html",
        "https://kaylaoneal.github.io/SuperCapture/llms.txt",
        "https://kaylaoneal.github.io/SuperCapture/llms-full.txt",
    }
    assert expected_locs.issubset(locs), f"sitemap.xml missing URLs: {expected_locs - locs}"

    llms = (ROOT / "docs/llms.txt").read_text(encoding="utf-8")
    llms_full = (ROOT / "docs/llms-full.txt").read_text(encoding="utf-8")
    assert llms.startswith("# SuperCapture") and "https://kaylaoneal.github.io/SuperCapture/" in llms
    assert llms_full.startswith("# SuperCapture") and "supercapture capture" in llms_full
    print("PASS robots.txt + sitemap.xml (5 URLs) + llms.txt + llms-full.txt + og-card.jpg (1200x630)")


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
        assert name and sub and promo and kw, f"{rel}: one or more ASO sections are empty"
        assert len(name) <= 30, f"{rel}: name too long ({len(name)}): {name}"
        assert len(sub) <= 30, f"{rel}: subtitle too long ({len(sub)}): {sub}"
        assert len(promo) <= 170, f"{rel}: promo too long ({len(promo)})"
        assert len(kw) <= 100, f"{rel}: keywords too long ({len(kw)}): {kw}"
        combined_lower = f"{name}\n{sub}\n{kw}".lower()
        for tm in FORBIDDEN_ASO_TRADEMARKS:
            assert tm not in combined_lower, f"{rel}: forbidden competitor trademark {tm!r} in App Store metadata"
        kw_items = [item.strip().lower() for item in kw.split(",") if item.strip()]
        assert len(kw_items) == len(set(kw_items)), f"{rel}: duplicate keywords found: {kw_items}"
        print(f"PASS ASO {rel}: name={len(name)}/30 sub={len(sub)}/30 promo={len(promo)}/170 kw={len(kw)}/100")


if __name__ == "__main__":
    check_site()
    check_aso()
    print("ALL SEO, AEO & ASO CHECKS PASSED")
