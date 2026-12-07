#!/usr/bin/env python3
"""Creates or updates a Sparkle 2 RSS appcast.xml file."""

import argparse
from datetime import datetime, timezone
from email.utils import format_datetime
import html
import os
import re
import xml.etree.ElementTree as ET

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DC_NS = "http://purl.org/dc/elements/1.1/"

ET.register_namespace("sparkle", SPARKLE_NS)
ET.register_namespace("dc", DC_NS)


def qname(ns: str, tag: str) -> str:
    return f"{{{ns}}}{tag}"


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Update Sparkle appcast.xml")
    parser.add_argument("--appcast", required=True, help="Path to appcast.xml")
    parser.add_argument("--version", help="CFBundleVersion (integer build number)")
    parser.add_argument("--short-version", help="CFBundleShortVersionString")
    parser.add_argument("--min-os", default="13.0", help="Minimum macOS version")
    parser.add_argument("--url", help="Download URL for the DMG")
    parser.add_argument("--signature", help="Sparkle EdDSA signature")
    parser.add_argument("--length", type=int, help="Archive length in bytes")
    parser.add_argument("--notes-url", default="", help="Optional external release notes link")
    parser.add_argument("--full-notes-url", default="", help="Optional full release notes link")
    parser.add_argument("--changelog", default="", help="Path to CHANGELOG.md")
    parser.add_argument("--notes-markdown", default="", help="Path to standalone Markdown release notes")
    parser.add_argument(
        "--refresh-descriptions",
        action="store_true",
        help="Refresh inline <description> on existing appcast items from --changelog",
    )
    parser.add_argument("--max-items", type=int, default=10, help="Max items to keep")

    args = parser.parse_args()
    if args.refresh_descriptions:
        if not args.changelog:
            parser.error("--refresh-descriptions requires --changelog")
    else:
        missing = [
            flag
            for flag, value in (
                ("--version", args.version),
                ("--short-version", args.short_version),
                ("--url", args.url),
                ("--signature", args.signature),
                ("--length", args.length),
            )
            if value is None
        ]
        if missing:
            parser.error(f"the following arguments are required: {', '.join(missing)}")
    return args


def extract_changelog_section(changelog_path: str, version: str) -> str:
    """Extract the Markdown body under '## <version>' up to the next '## ' heading."""
    with open(changelog_path, "r", encoding="utf-8") as fh:
        lines = fh.read().splitlines()

    heading_re = re.compile(rf"^##\s+\[?v?{re.escape(version)}\]?(?:\s|$)")
    next_section_re = re.compile(r"^##\s+")

    capturing = False
    section_lines: list[str] = []
    for line in lines:
        if not capturing:
            if heading_re.match(line.strip()):
                capturing = True
            continue
        if next_section_re.match(line.strip()):
            break
        section_lines.append(line)

    if not capturing:
        raise ValueError(f"Version '{version}' section not found in {changelog_path}")

    body = "\n".join(section_lines).strip()
    if not body:
        raise ValueError(f"Version '{version}' section in {changelog_path} is empty")
    return body


def format_inline(text: str) -> str:
    """Convert inline Markdown (`code`, **bold**, [label](url)) to safe HTML."""
    code_spans: list[str] = []

    def stash_code(match: re.Match[str]) -> str:
        idx = len(code_spans)
        code_spans.append(f"<code>{html.escape(match.group(1), quote=False)}</code>")
        return f"\x00CODE{idx}\x00"

    protected = re.sub(r"`([^`]+)`", stash_code, text)
    escaped = html.escape(protected, quote=True)
    escaped = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", escaped)
    escaped = re.sub(
        r"\[([^\]]+)\]\((https?://[^\s)]+)\)",
        r'<a href="\2">\1</a>',
        escaped,
    )

    for idx, snippet in enumerate(code_spans):
        escaped = escaped.replace(f"\x00CODE{idx}\x00", snippet)
    return escaped


def markdown_to_html(md: str) -> str:
    """Convert a changelog Markdown section to clean HTML for Sparkle <description>."""
    blocks: list[str] = []
    list_items: list[str] = []
    paragraph_lines: list[str] = []

    def flush_list() -> None:
        if list_items:
            items_html = "".join(f"<li>{item}</li>" for item in list_items)
            blocks.append(f"<ul>{items_html}</ul>")
            list_items.clear()

    def flush_paragraph() -> None:
        if paragraph_lines:
            joined = " ".join(paragraph_lines)
            blocks.append(f"<p>{format_inline(joined)}</p>")
            paragraph_lines.clear()

    for raw_line in md.splitlines():
        line = raw_line.strip()
        if not line:
            flush_list()
            flush_paragraph()
            continue

        if line.startswith("#### "):
            flush_list()
            flush_paragraph()
            blocks.append(f"<h4>{format_inline(line[5:].strip())}</h4>")
        elif line.startswith("### "):
            flush_list()
            flush_paragraph()
            blocks.append(f"<h3>{format_inline(line[4:].strip())}</h3>")
        elif line.startswith("- ") or line.startswith("* "):
            flush_paragraph()
            list_items.append(format_inline(line[2:].strip()))
        else:
            flush_list()
            paragraph_lines.append(line)

    flush_list()
    flush_paragraph()
    return "\n".join(blocks)


def resolve_description_html(args: argparse.Namespace, short_version: str) -> str:
    if args.notes_markdown:
        with open(args.notes_markdown, "r", encoding="utf-8") as fh:
            return markdown_to_html(fh.read())
    if args.changelog:
        section = extract_changelog_section(args.changelog, short_version)
        return markdown_to_html(section)
    return ""


def load_or_create_channel(appcast_path: str) -> tuple[ET.ElementTree, ET.Element]:
    if os.path.exists(appcast_path) and os.path.getsize(appcast_path) > 0:
        tree = ET.parse(appcast_path)
        root = tree.getroot()
        channel = root.find("channel")
        if channel is not None:
            return tree, channel

    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "QuietNotes"
    ET.SubElement(channel, "link").text = "https://quietnotes.vbritvich.ru/"
    ET.SubElement(channel, "description").text = "Updates for QuietNotes"
    ET.SubElement(channel, "language").text = "en"
    return ET.ElementTree(rss), channel


def item_version_key(item: ET.Element) -> tuple[int, str]:
    ver_el = item.find(qname(SPARKLE_NS, "version"))
    raw = (ver_el.text or "0").strip() if ver_el is not None else "0"
    try:
        return (int(raw), raw)
    except ValueError:
        return (0, raw)


def build_item(args: argparse.Namespace) -> ET.Element:
    item = ET.Element("item")
    ET.SubElement(item, "title").text = f"QuietNotes {args.short_version}"
    ET.SubElement(item, "pubDate").text = format_datetime(datetime.now(timezone.utc))
    ET.SubElement(item, qname(SPARKLE_NS, "version")).text = str(args.version)
    ET.SubElement(item, qname(SPARKLE_NS, "shortVersionString")).text = args.short_version
    ET.SubElement(item, qname(SPARKLE_NS, "minimumSystemVersion")).text = args.min_os

    description_html = resolve_description_html(args, args.short_version)
    if description_html:
        if args.full_notes_url:
            ET.SubElement(item, qname(SPARKLE_NS, "fullReleaseNotesLink")).text = args.full_notes_url
        ET.SubElement(item, "description").text = description_html
    else:
        if args.full_notes_url:
            ET.SubElement(item, qname(SPARKLE_NS, "fullReleaseNotesLink")).text = args.full_notes_url
        if args.notes_url:
            ET.SubElement(item, qname(SPARKLE_NS, "releaseNotesLink")).text = args.notes_url

    ET.SubElement(
        item,
        "enclosure",
        {
            "url": args.url,
            "length": str(args.length),
            "type": "application/octet-stream",
            qname(SPARKLE_NS, "edSignature"): args.signature,
        },
    )
    return item


def refresh_item_description(item: ET.Element, changelog_path: str) -> None:
    short_ver_el = item.find(qname(SPARKLE_NS, "shortVersionString"))
    short_version = (short_ver_el.text or "").strip() if short_ver_el is not None else ""
    if not short_version:
        raise ValueError("Existing appcast <item> is missing <sparkle:shortVersionString>")

    description_html = markdown_to_html(extract_changelog_section(changelog_path, short_version))

    rel_notes_tag = qname(SPARKLE_NS, "releaseNotesLink")
    full_notes_tag = qname(SPARKLE_NS, "fullReleaseNotesLink")

    preserved_notes_url = ""
    for rel_el in list(item.findall(rel_notes_tag)):
        if not preserved_notes_url and rel_el.text:
            preserved_notes_url = rel_el.text.strip()
        item.remove(rel_el)

    full_el = item.find(full_notes_tag)
    if preserved_notes_url:
        if full_el is None:
            full_el = ET.Element(full_notes_tag)
            full_el.text = preserved_notes_url
            item.append(full_el)
        elif not (full_el.text or "").strip():
            full_el.text = preserved_notes_url

    desc_el = item.find("description")
    if desc_el is None:
        desc_el = ET.Element("description")
        item.append(desc_el)
    desc_el.text = description_html

    # Place <sparkle:fullReleaseNotesLink> and <description> right before <enclosure>
    # while leaving <enclosure> and all version/pubDate tags intact.
    enclosure_el = item.find("enclosure")
    if enclosure_el is not None:
        item.remove(enclosure_el)
        if full_el is not None:
            item.remove(full_el)
            item.append(full_el)
        item.remove(desc_el)
        item.append(desc_el)
        item.append(enclosure_el)


def write_appcast(tree: ET.ElementTree, appcast_path: str) -> None:
    os.makedirs(os.path.dirname(os.path.abspath(appcast_path)), exist_ok=True)
    ET.indent(tree, space="  ")
    tree.write(appcast_path, encoding="utf-8", xml_declaration=True)
    with open(appcast_path, "a", encoding="utf-8") as fh:
        fh.write("\n")


def main() -> None:
    args = parse_args()
    tree, channel = load_or_create_channel(args.appcast)

    if args.refresh_descriptions:
        for child in list(channel):
            if child.tag == "item":
                refresh_item_description(child, args.changelog)
        write_appcast(tree, args.appcast)
        return

    existing_items: list[ET.Element] = []
    for child in list(channel):
        if child.tag == "item":
            channel.remove(child)
            ver_el = child.find(qname(SPARKLE_NS, "version"))
            ver_text = (ver_el.text or "").strip() if ver_el is not None else ""
            if ver_text != str(args.version):
                existing_items.append(child)

    items = [build_item(args)] + existing_items
    items.sort(key=item_version_key, reverse=True)
    for item in items[: args.max_items]:
        channel.append(item)

    write_appcast(tree, args.appcast)


if __name__ == "__main__":
    main()
