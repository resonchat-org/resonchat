# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Check the built Pages site, including fragments and links back to this checkout."""

from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urljoin, urlsplit

DOCS = Path(__file__).resolve().parents[1]
SITE = DOCS / "dist"
BASE = "https://resonchat-org.github.io/resonchat/"
REPO = "https://github.com/resonchat-org/resonchat/"


class Page(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.ids = set()
        self.links = set()
        self.sidebar = set()
        self.in_sidebar = False
        self.feed(path.read_text(encoding="utf-8"))
        self.close()

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "nav":
            self.in_sidebar = "sidebar" in attrs.get("class", "").split()
        if "id" in attrs:
            self.ids.add(attrs["id"])
        if tag in ("a", "link", "img", "script"):
            target = attrs.get("href") or attrs.get("src")
            if target:
                self.links.add(target)
                if self.in_sidebar and tag == "a":
                    self.sidebar.add(urljoin(BASE, target))

    def handle_endtag(self, tag):
        if tag == "nav":
            self.in_sidebar = False


def check():
    pages = {}
    for path in SITE.rglob("index.html"):
        slug = path.parent.relative_to(SITE).as_posix()
        pages[urljoin(BASE, slug + "/")] = Page(path)
    errors = []
    for url, page in pages.items():
        if url not in pages[BASE].sidebar:
            errors.append(f"Missing sidebar entry for {url}")
        for link in sorted(page.links):
            target = urlsplit(urljoin(url, link))
            address = target._replace(fragment="", query="").geturl()
            if address.startswith(REPO):
                for prefix in ("blob/main/", "tree/main/", "edit/main/"):
                    if address.startswith(REPO + prefix):
                        source = unquote(address.removeprefix(REPO + prefix))
                        if not (DOCS.parent / source).exists():
                            errors.append(f"{url} links to missing source {source}")
            elif address in pages:
                if target.fragment and unquote(target.fragment) not in pages[address].ids:
                    errors.append(f"{url} links to missing anchor {link}")
            elif target.netloc == urlsplit(BASE).netloc:
                if not address.startswith(BASE) or not (SITE / unquote(address[len(BASE):])).is_file():
                    errors.append(f"{url} links to missing page or asset {link}")
    if errors:
        raise SystemExit("\n".join(errors))
    print(f"Checked navigation, links and anchors on {len(pages)} pages.")


if __name__ == "__main__":
    check()
