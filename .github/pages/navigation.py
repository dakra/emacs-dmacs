"""Add a sidebar and a search button to the HTML manuals.

Usage: navigation.py DIRECTORY

DIRECTORY has the start page index.html, and one subdirectory for each
manual with the pages that makeinfo wrote.  The sidebar shows the chapters
from the table of contents of the manual, and the sections around the page.
"""

import html
import re
import sys
from html.parser import HTMLParser
from pathlib import Path

SITE = "/emacs-dmacs/"
MANUALS = {"gpu": "GPU", "emacs": "Emacs", "elisp": "Emacs Lisp"}

# This comes first, so that manual.css can override it.
HEAD = f"""\
<head>
<link rel="stylesheet" href="{SITE}pagefind/pagefind-component-ui.css">
<script src="{SITE}pagefind/pagefind-component-ui.js" type="module"></script>"""

SEARCH = f"""\
<pagefind-config bundle-path="{SITE}pagefind/" base-url="{SITE}"></pagefind-config>
<pagefind-modal>
<pagefind-modal-header><pagefind-input></pagefind-input></pagefind-modal-header>
<pagefind-modal-body>
<pagefind-summary></pagefind-summary>
<pagefind-results hide-sub-results></pagefind-results>
</pagefind-modal-body>
<pagefind-modal-footer><pagefind-keyboard-hints></pagefind-keyboard-hints></pagefind-modal-footer>
</pagefind-modal>
"""


class Contents(HTMLParser):
    """Read the table of contents into a tree of [href, title, children]."""

    def __init__(self, page):
        super().__init__()
        self.root = ["", "", []]
        self.path = [self.root]
        self.in_link = False
        self.feed(page)

    def handle_starttag(self, tag, attrs):
        if tag == "li":
            entry = ["", "", []]
            self.path[-1][2].append(entry)
            self.path.append(entry)
        elif tag == "a" and dict(attrs).get("href"):
            self.path[-1][0] = dict(attrs)["href"]
            self.in_link = True

    def handle_endtag(self, tag):
        if tag == "li":
            self.path.pop()
        elif tag == "a":
            self.in_link = False

    def handle_data(self, data):
        if self.in_link:
            self.path[-1][1] += data


def contains(entry, name):
    return entry[0].split("#")[0] == name or any(contains(e, name) for e in entry[2])


def render(entries, name):
    items = []
    for entry in entries:
        href, title, children = entry
        current = ' aria-current="page"' if href == name else ""
        items.append(f'<li><a href="{html.escape(href)}"{current}>'
                     f"{html.escape(title)}</a>"
                     + (render(children, name)
                        if children and contains(entry, name) else "")
                     + "</li>")
    return "<ul>" + "\n".join(items) + "</ul>"


def sidebar(manual, contents, name):
    others = " ".join(
        f'<a href="../{m}/index.html"'
        + (' aria-current="true"' if m == manual else "") + f">{title}</a>"
        for m, title in MANUALS.items())
    return f"""\
<input type="checkbox" id="contents-toggle">
<label for="contents-toggle">Contents</label>
<nav class="sidebar">
<p><a href="../index.html">Manuals of emacs-dmacs</a></p>
<pagefind-modal-trigger></pagefind-modal-trigger>
<p class="manuals">{others}</p>
{render(contents, name)}
</nav>
<script>
{{
  const nav = document.querySelector(".sidebar");
  const current = nav.querySelector("[aria-current=page]");
  if (current) nav.scrollTop = current.offsetTop - nav.clientHeight / 3;
}}
</script>
{SEARCH}"""


def main(directory):
    start = directory / "index.html"
    page = start.read_text("utf-8").replace("<head>", HEAD, 1)
    page = page.replace(
        "</h1>", f"</h1>\n<pagefind-modal-trigger></pagefind-modal-trigger>\n{SEARCH}", 1)
    start.write_text(page, "utf-8")
    for manual, manual_title in MANUALS.items():
        index = (directory / manual / "index.html").read_text("utf-8")
        toc = index[index.index('<div class="contents">'):]
        contents = Contents(toc[:toc.index("</div>")]).root[2]
        for path in (directory / manual).glob("*.html"):
            page = path.read_text("utf-8")
            if 'http-equiv="Refresh"' in page:
                continue
            title = re.search(r"<title>(.*?)(?: \([^()]*\))?</title>", page)[1]
            # The index pages have every term, so the search leaves them out.
            search = "" if "printindex" in page else (
                f' data-pagefind-body data-pagefind-meta="title:'
                f'{title} ({manual_title})"')
            page = page.replace("<html>", '<html lang="en">', 1)
            page = page.replace("<head>", HEAD, 1)
            page = re.sub(
                r"(<body[^>]*>)",
                lambda m: (m[1] + "\n" + sidebar(manual, contents, path.name)
                           + f"<main{search}>"),
                page, count=1)
            page = page.replace("</body>", "</main>\n</body>", 1)
            path.write_text(page, "utf-8")


main(Path(sys.argv[1]))
