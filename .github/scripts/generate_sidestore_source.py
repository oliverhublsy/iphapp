#!/usr/bin/env python3
"""Generate or update a SideStore / AltStore v2 source manifest (apps.json)."""

from __future__ import annotations

import argparse
import hashlib
import json
import plistlib
import re
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def load_plist(path: Path) -> dict[str, Any]:
    with path.open("rb") as f:
        return plistlib.load(f)


def parse_project_yml(path: Path) -> tuple[str, str]:
    """Extract bundle identifier and iOS deployment target from project.yml without PyYAML."""
    text = path.read_text(encoding="utf-8")
    bundle_match = re.search(r"PRODUCT_BUNDLE_IDENTIFIER:\s*([^\s#]+)", text)
    ios_match = re.search(r'iOS:\s*"?([0-9.]+)"?', text)
    bundle_id = bundle_match.group(1).strip('"\'') if bundle_match else "com.example.helloiphone"
    min_ios = ios_match.group(1).strip('"\'') if ios_match else "17.0"
    return bundle_id, min_ios


def extract_privacy_permissions(plist_data: dict[str, Any]) -> dict[str, str]:
    privacy: dict[str, str] = {}
    for key, value in plist_data.items():
        if key.startswith("NS") and key.endswith("UsageDescription") and isinstance(value, str):
            privacy[key] = value
    return privacy


def load_existing_versions(output_path: Path) -> list[dict[str, Any]]:
    if not output_path.exists():
        return []
    try:
        data = json.loads(output_path.read_text(encoding="utf-8"))
        apps = data.get("apps", [])
        if apps and isinstance(apps[0].get("versions"), list):
            return list(apps[0]["versions"])
    except (json.JSONDecodeError, OSError, KeyError, IndexError):
        pass
    return []


def main() -> None:
    parser = argparse.ArgumentParser(description="Update SideStore apps.json source manifest.")
    parser.add_argument("--repo", required=True, help="GitHub repository in owner/name format")
    parser.add_argument("--tag", required=True, help="GitHub release tag, e.g. build-16")
    parser.add_argument("--version", required=True, help="Marketing version, e.g. 1.0.16")
    parser.add_argument("--build-version", required=True, help="Numeric build version, e.g. 16")
    parser.add_argument("--ipa", required=True, type=Path, help="Path to HelloiPhone.ipa")
    parser.add_argument("--info-plist", required=True, type=Path, help="Path to Support/Info.plist")
    parser.add_argument("--project-yml", required=True, type=Path, help="Path to project.yml")
    parser.add_argument("--output", required=True, type=Path, help="Output path for apps.json")
    parser.add_argument("--release-notes", default="", help="Release notes for this build")
    parser.add_argument("--max-versions", type=int, default=10, help="Maximum versions to retain")
    parser.add_argument("--source-branch", default="source", help="Branch hosting apps.json and icon")
    args = parser.parse_args()

    plist_data = load_plist(args.info_plist)
    bundle_id, min_ios = parse_project_yml(args.project_yml)

    app_name = str(plist_data.get("CFBundleDisplayName") or plist_data.get("CFBundleName") or "XiaoO")
    owner = args.repo.split("/", 1)[0]
    raw_base = f"https://raw.githubusercontent.com/{args.repo}/{args.source_branch}"
    icon_url = f"{raw_base}/AppIcon.png"
    download_url = f"https://github.com/{args.repo}/releases/download/{args.tag}/{args.ipa.name}"

    ipa_size = args.ipa.stat().st_size
    ipa_sha256 = sha256_file(args.ipa)
    now_iso = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    notes = args.release_notes.strip() or f"Automated build #{args.build_version}"
    new_entry: dict[str, Any] = {
        "version": args.version,
        "buildVersion": str(args.build_version),
        "date": now_iso,
        "localizedDescription": notes,
        "downloadURL": download_url,
        "size": ipa_size,
        "sha256": ipa_sha256,
        "minOSVersion": min_ios,
    }

    existing_versions = load_existing_versions(args.output)
    filtered = [
        v for v in existing_versions
        if v.get("version") != args.version and str(v.get("buildVersion", "")) != str(args.build_version)
    ]
    versions = [new_entry, *filtered][: args.max_versions]

    source_manifest: dict[str, Any] = {
        "name": f"{app_name} Source",
        "identifier": f"com.{owner.lower()}.iphapp.source",
        "subtitle": f"{app_name} 自动构建源（GitHub Actions）",
        "description": f"由 GitHub Actions 自动编译并发布的 {app_name} iOS 应用更新源，供 SideStore / AltStore 订阅更新。",
        "iconURL": icon_url,
        "website": f"https://github.com/{args.repo}",
        "tintColor": "#0A84FF",
        "apps": [
            {
                "name": app_name,
                "bundleIdentifier": bundle_id,
                "developerName": owner,
                "subtitle": "个人 SwiftUI 工具（足迹热力图、实时天气、蓝牙 BLE）",
                "localizedDescription": (
                    f"{app_name} 是使用 SwiftUI 开发的个人 iPhone 应用，支持足迹热力图记录、实时天气卡片与蓝牙 BLE 设备调试。"
                    "\n\n每次推送到 main 分支后由 GitHub Actions 自动编译并发布到此源。"
                ),
                "iconURL": icon_url,
                "tintColor": "#0A84FF",
                "category": "utilities",
                "versions": versions,
                "appPermissions": {
                    "entitlements": [],
                    "privacy": extract_privacy_permissions(plist_data),
                },
            }
        ],
        "news": [],
    }

    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(
        json.dumps(source_manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"Updated {args.output} with version {args.version} (build {args.build_version}), total {len(versions)} version(s).")


if __name__ == "__main__":
    main()
