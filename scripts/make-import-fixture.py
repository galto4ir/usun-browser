#!/usr/bin/env python3
"""Builds a fake Arc install for the import smoke run (scripts/smoke.sh).

    python3 -I scripts/make-import-fixture.py <dir> <password> <pinned-url> <today-url>

<dir> becomes a stand-in for ~/Library/Application Support with:
  Arc/StorableSidebar.json          one Space "Smoke Space" (🧪, the default profile, a dark
                                    theme of colour #666789 at intensity 0.6 and grain 0.4):
                                    Pinned is <pinned-url>, then folder "Smoke Folder" holding
                                    https://icon.usun.test/ and folder "Smoke Inner" (holding
                                    https://inner.usun.test/); <today-url> in Today; and the
                                    default profile's favorite, <pinned-url>?favorite
  Arc/SidebarItemsFaviconCache/     a 32 x 32 PNG for the https://icon.usun.test/ tab, named
                                    md5 of its item id, as Arc names them
  Arc/User Data/Local State         one browser profile, Default
  Arc/User Data/Default/Bookmarks   one bookmark
  Arc/User Data/Default/History     one visit, a week ago
  Arc/User Data/Default/Cookies     version 24: usun_import=imported for .import.usun.test,
                                    encrypted as Chromium does on macOS with <password>
  Arc/User Data/Default/Login Data  2 saved logins, encrypted the same way (without the
                                    host hash), and a "never save" entry

Everything in it is made up. Standard library only; the AES step runs `openssl`.
"""
import hashlib
import json
import os
import sqlite3
import struct
import subprocess
import sys
import time
import zlib

# Seconds between 1601-01-01 (Chromium's epoch) and 1970-01-01.
CHROMIUM_EPOCH_OFFSET = 11_644_473_600
# Seconds between 1970-01-01 and 2001-01-01 (Arc's dates count from 2001).
REFERENCE_DATE_OFFSET = 978_307_200
DAY = 24 * 3600


def chromium_time(unix_seconds):
    """Microseconds since 1601-01-01 UTC."""
    return int((unix_seconds + CHROMIUM_EPOCH_OFFSET) * 1_000_000)


def encrypt_cookie(value, host_key, password):
    """Chromium's macOS cookie encryption (database version 24): "v10", then AES-128-CBC
    (IV of 16 spaces, PKCS7) over SHA-256(host_key) + value. The key is
    PBKDF2-HMAC-SHA1(password, "saltysalt", 1003 iterations, 16 bytes)."""
    return encrypt(hashlib.sha256(host_key.encode()).digest() + value.encode(), password)


def encrypt(plain, password):
    key = hashlib.pbkdf2_hmac("sha1", password.encode(), b"saltysalt", 1003, 16)
    result = subprocess.run(
        ["openssl", "enc", "-aes-128-cbc", "-nosalt", "-K", key.hex(), "-iv", "20" * 16],
        input=plain, stdout=subprocess.PIPE, check=True,
    )
    return b"v10" + result.stdout


def write_json(path, value):
    with open(path, "w", encoding="utf-8") as file:
        json.dump(value, file, ensure_ascii=False)


# The Pinned tab whose site icon is in Arc's icon cache.
ICON_TAB_ID = "tab-icon"
ICON_TAB_URL = "https://icon.usun.test/"


def make_png(size=32):
    """A size x size RGBA PNG: a solid colour, made with the standard library."""
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)

    rows = b"".join(b"\x00" + bytes([0x66, 0x67, 0x89, 0xFF]) * size for _ in range(size))
    header = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(rows))
            + chunk(b"IEND", b""))


def make_icon_cache(folder):
    """Arc's SidebarItemsFaviconCache: files named md5(item id, lowercased), no extension."""
    os.makedirs(folder)
    name = hashlib.md5(ICON_TAB_ID.lower().encode()).hexdigest()
    with open(os.path.join(folder, name), "wb") as file:
        file.write(make_png())


def make_sidebar(path, pinned_url, today_url, now):
    def entry(identifier, model):
        """An id followed by its model, as Arc alternates them."""
        return [identifier, {"value": dict(model, id=identifier)}]

    def tab(identifier, url, title, last_active=None):
        saved = {"savedURL": url, "savedTitle": title}
        if last_active is not None:
            saved["timeLastActiveAt"] = last_active
        return entry(identifier, {"childrenIds": [], "title": None, "data": {"tab": saved}})

    def folder(identifier, title, children):
        """A Pinned folder: Arc's list item."""
        return entry(identifier, {"childrenIds": children, "title": title, "data": {"list": {}}})

    def container(identifier, children, kind=None):
        kind = kind or {"spaceItems": {"_0": "smoke-space"}}
        data = {"itemContainer": {"containerType": kind}}
        return entry(identifier, {"childrenIds": children, "title": None, "data": data})

    space = entry("smoke-space", {
        "title": "Smoke Space",
        "profile": {"default": True},
        "customInfo": {
            "iconType": {"emoji_v2": "🧪"},
            # As Arc writes it. #666789, dark content, intensity 0.6, grain 0.4.
            "windowTheme": {"background": {"single": {"_0": {
                "contentOverBackgroundAppearance": "dark",
                "isVibrant": True,
                "style": {"color": {"_0": {"blendedSingleColor": {"_0": {
                    "color": {"red": 0x66 / 255, "green": 0x67 / 255, "blue": 0x89 / 255, "alpha": 1,
                              "colorSpace": "extendedSRGB"},
                    "modifiers": {"intensityFactor": 0.6, "noiseFactor": 0.4, "overlay": "grain"},
                }}}}},
            }}}},
        },
        "containerIDs": ["pinned", "smoke-pinned", "unpinned", "smoke-unpinned"],
    })
    items = (
        container("smoke-pinned", ["tab-pinned", "folder-smoke"])
        + tab("tab-pinned", pinned_url, "Usun Smoke OK")
        + folder("folder-smoke", "Smoke Folder", [ICON_TAB_ID, "folder-inner"])
        + tab(ICON_TAB_ID, ICON_TAB_URL, "Usun Icon")
        + folder("folder-inner", "Smoke Inner", ["tab-inner"])
        + tab("tab-inner", "https://inner.usun.test/", "Usun Inner")
        + container("smoke-unpinned", ["tab-today"])
        + tab("tab-today", today_url, "Usun Tab Two", last_active=now - REFERENCE_DATE_OFFSET - 3600)
        # Favorites (Arc's top apps) belong to the Arc profile, not to the Space.
        + container("smoke-top-apps", ["tab-favorite"], {"topApps": {"_0": {"default": True}}})
        + tab("tab-favorite", pinned_url + "?favorite", "Usun Smoke OK")
    )
    write_json(path, {"version": 1, "sidebarSyncState": {
        "container": {"value": {"orderedSpaceIDs": ["smoke-space"]}},
        "spaceModels": space,
        "items": items,
    }})


def make_bookmarks(path, now):
    def folder(name, children=()):
        return {"type": "folder", "name": name, "children": list(children)}

    bookmark = {
        "type": "url", "name": "Usun Import Bookmark", "url": "https://import.usun.test/bookmark",
        "date_added": str(chromium_time(now - 30 * DAY)),
    }
    write_json(path, {"version": 1, "roots": {
        "bookmark_bar": folder("Bookmarks Bar", [bookmark]),
        "other": folder("Other Bookmarks"),
        "synced": folder("Mobile Bookmarks"),
    }})


def make_history(path, now):
    database = sqlite3.connect(path)
    database.execute("""
        CREATE TABLE urls (
          id INTEGER PRIMARY KEY AUTOINCREMENT, url LONGVARCHAR, title LONGVARCHAR,
          visit_count INTEGER DEFAULT 0 NOT NULL, typed_count INTEGER DEFAULT 0 NOT NULL,
          last_visit_time INTEGER NOT NULL, hidden INTEGER DEFAULT 0 NOT NULL
        )""")
    database.execute(
        "INSERT INTO urls (url, title, visit_count, last_visit_time, hidden) VALUES (?, ?, ?, ?, 0)",
        ("https://import.usun.test/history", "Usun Import History", 3, chromium_time(now - 7 * DAY)),
    )
    database.commit()
    database.close()


def make_cookies(path, password, now):
    host_key = ".import.usun.test"
    database = sqlite3.connect(path)
    database.executescript("""
        CREATE TABLE meta (key LONGVARCHAR NOT NULL UNIQUE PRIMARY KEY, value LONGVARCHAR);
        CREATE TABLE cookies (
          creation_utc INTEGER NOT NULL, host_key TEXT NOT NULL, top_frame_site_key TEXT NOT NULL,
          name TEXT NOT NULL, value TEXT NOT NULL, encrypted_value BLOB NOT NULL, path TEXT NOT NULL,
          expires_utc INTEGER NOT NULL, is_secure INTEGER NOT NULL, is_httponly INTEGER NOT NULL,
          has_expires INTEGER NOT NULL, samesite INTEGER NOT NULL
        );
        INSERT INTO meta (key, value) VALUES ('version', '24');
        """)
    # Secure, not HttpOnly, SameSite=Lax (1), expires in 30 days.
    database.execute(
        """INSERT INTO cookies (creation_utc, host_key, top_frame_site_key, name, value, encrypted_value, path,
             expires_utc, is_secure, is_httponly, has_expires, samesite)
           VALUES (?, ?, '', 'usun_import', '', ?, '/', ?, 1, 0, 1, 1)""",
        (chromium_time(now - DAY), host_key, encrypt_cookie("imported", host_key, password),
         chromium_time(now + 30 * DAY)),
    )
    database.commit()
    database.close()


def make_login_data(path, password):
    database = sqlite3.connect(path)
    database.execute("""
        CREATE TABLE logins (origin_url VARCHAR NOT NULL, username_value VARCHAR, password_value BLOB,
          blacklisted_by_user INTEGER NOT NULL, scheme INTEGER NOT NULL, date_created INTEGER NOT NULL,
          date_last_used INTEGER NOT NULL)""")
    database.executemany("INSERT INTO logins VALUES (?, ?, ?, ?, 0, 13300000000000000, 0)", [
        ("https://a.example/login", "ann", encrypt(b"smoke-a", password), 0),
        ("https://b.example/", "bob", encrypt(b"smoke-b", password), 0),
        ("https://never.example/", "", b"", 1),
    ])
    database.commit()
    database.close()


def main():
    if len(sys.argv) != 5:
        sys.exit("usage: make-import-fixture.py <dir> <password> <pinned-url> <today-url>")
    root, password, pinned_url, today_url = sys.argv[1:]
    now = time.time()
    profile = os.path.join(root, "Arc", "User Data", "Default")
    os.makedirs(profile)
    make_sidebar(os.path.join(root, "Arc", "StorableSidebar.json"), pinned_url, today_url, now)
    make_icon_cache(os.path.join(root, "Arc", "SidebarItemsFaviconCache"))
    write_json(os.path.join(root, "Arc", "User Data", "Local State"),
               {"profile": {"info_cache": {"Default": {"name": "Smoke"}}}})
    make_bookmarks(os.path.join(profile, "Bookmarks"), now)
    make_history(os.path.join(profile, "History"), now)
    make_cookies(os.path.join(profile, "Cookies"), password, now)
    make_login_data(os.path.join(profile, "Login Data"), password)


if __name__ == "__main__":
    main()
