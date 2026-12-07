#!/usr/bin/env python3
"""Creates or updates a Sparkle 2 RSS appcast.xml file."""

import argparse
from datetime import datetime, timezone
from email.utils import format_datetime
import os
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
    parser.add_argument("--version", required=True, help="CFBundleVersion (integer build number)")
    parser.add_argument("--short-version", required=True, help="CFBundleShortVersionString")
    parser.add_argument("--min-os", default="13.0", help="Minimum macOS version")
    parser.add_argument("--url", required=True, help="Download URL for the DMG")
    parser.add_argument("--signature", required=True, help="Sparkle EdDSA signature")
    parser.add_argument("--length", required=True, type=int, help="Archive length in bytes")
    parser.add_argument("--notes-url", default="", help="Optional release notes link")
    parser.add_argument("--max-items", type=int, default=10, help="Max items to keep")
    return parser.parse_args()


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


def main() -> None:
    args = parse_args()
    tree, channel = load_or_create_channel(args.appcast)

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

    os.makedirs(os.path.dirname(os.path.abspath(args.appcast)), exist_ok=True)
    ET.indent(tree, space="  ")
    tree.write(args.appcast, encoding="utf-8", xml_declaration=True)
    with open(args.appcast, "a", encoding="utf-8") as fh:
        fh.write("\n")


if __name__ == "__main__":
    main()
