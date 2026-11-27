#!/usr/bin/env python3
"""Builds a fake Arc install for the import smoke run (scripts/smoke.sh).

    python3 -I scripts/make-import-fixture.py <dir> <password> <pinned-url> <today-url>

<dir> becomes a stand-in for ~/Library/Application Support with:
  Arc/StorableSidebar.json          one Space "Smoke Space" (🧪, colour #00c2ff, the default
                                    profile): <pinned-url> pinned, <today-url> in Today; and
                                    the default profile's favorite, <pinned-url>?favorite
  Arc/User Data/Local State         one browser profile, Default
  Arc/User Data/Default/Bookmarks   one bookmark
  Arc/User Data/Default/History     one visit, a week ago
  Arc/User Data/Default/Cookies     version 24: usun_import=imported for .import.usun.test,
                                    encrypted as Chromium does on macOS with <password>
  Arc/User Data/Default/Login Data  2 saved logins (made up; they must never be imported)

Everything in it is made up. Standard library only; the AES step runs `openssl`.
"""
import hashlib
import json
import os
import sqlite3
import subprocess
import sys
import time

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
    key = hashlib.pbkdf2_hmac("sha1", password.encode(), b"saltysalt", 1003, 16)
    plain = hashlib.sha256(host_key.encode()).digest() + value.encode()
    result = subprocess.run(
        ["openssl", "enc", "-aes-128-cbc", "-nosalt", "-K", key.hex(), "-iv", "20" * 16],
        input=plain, stdout=subprocess.PIPE, check=True,
    )
    return b"v10" + result.stdout


def write_json(path, value):
    with open(path, "w", encoding="utf-8") as file:
        json.dump(value, file, ensure_ascii=False)


def make_sidebar(path, pinned_url, today_url, now):
    def entry(identifier, model):
        """An id followed by its model, as Arc alternates them."""
        return [identifier, {"value": dict(model, id=identifier)}]

    def tab(identifier, url, title, last_active=None):
        saved = {"savedURL": url, "savedTitle": title}
        if last_active is not None:
            saved["timeLastActiveAt"] = last_active
        return entry(identifier, {"childrenIds": [], "title": None, "data": {"tab": saved}})

    def container(identifier, children, kind=None):
        kind = kind or {"spaceItems": {"_0": "smoke-space"}}
        data = {"itemContainer": {"containerType": kind}}
        return entry(identifier, {"childrenIds": children, "title": None, "data": data})

    space = entry("smoke-space", {
        "title": "Smoke Space",
        "profile": {"default": True},
        "customInfo": {
            "iconType": {"emoji_v2": "🧪"},
            "windowTheme": {"primaryColorPalette": {"midTone": {"red": 0, "green": 0.76, "blue": 1, "alpha": 1}}},
        },
        "containerIDs": ["pinned", "smoke-pinned", "unpinned", "smoke-unpinned"],
    })
    items = (
        container("smoke-pinned", ["tab-pinned"])
        + tab("tab-pinned", pinned_url, "Usun Smoke OK")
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


def make_login_data(path):
    database = sqlite3.connect(path)
    database.executescript("""
        CREATE TABLE logins (origin_url VARCHAR NOT NULL, username_value VARCHAR, password_value BLOB);
        INSERT INTO logins VALUES ('https://a.example/', 'ann', X'763130'), ('https://b.example/', 'bob', X'763130');
        """)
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
    write_json(os.path.join(root, "Arc", "User Data", "Local State"),
               {"profile": {"info_cache": {"Default": {"name": "Smoke"}}}})
    make_bookmarks(os.path.join(profile, "Bookmarks"), now)
    make_history(os.path.join(profile, "History"), now)
    make_cookies(os.path.join(profile, "Cookies"), password, now)
    make_login_data(os.path.join(profile, "Login Data"))


if __name__ == "__main__":
    main()
