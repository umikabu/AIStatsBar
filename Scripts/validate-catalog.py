#!/usr/bin/env python3
"""Validates AIStatsBar's parametric catalog.json against schema and security rules."""

from __future__ import annotations

import argparse
import datetime as dt
import json
import math
import pathlib
import re
import ssl
import sys
import urllib.error
import urllib.parse
import urllib.request
from typing import Any

VERSION_PATTERN = re.compile(r"^\d{4}\.\d{2}\.\d{2}\.\d+$")
ALLOWED_FEED_KINDS = {
    "incidentIO",
    "statuspageV2",
    "googleStatusFeeds",
    "httpEndpointProbes",
}


def validate_https_url(raw: Any, context: str, errors: list[str]) -> str | None:
    if not isinstance(raw, str) or not raw.strip():
        errors.append(f"{context}: must be a non-empty HTTPS URL string")
        return None
    candidate = raw.strip()
    parsed = urllib.parse.urlparse(candidate)
    if parsed.scheme.lower() != "https":
        errors.append(f"{context}: URL scheme must be https ({candidate})")
        return None
    if not parsed.netloc or not parsed.hostname:
        errors.append(f"{context}: URL must have a non-empty host ({candidate})")
        return None
    if parsed.username is not None or parsed.password is not None or "@" in parsed.netloc:
        errors.append(f"{context}: URL must not contain embedded credentials ({candidate})")
        return None
    return candidate


def check_finite_price(value: Any, context: str, errors: list[str]) -> None:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        errors.append(f"{context}: price must be a number")
        return
    num = float(value)
    if not math.isfinite(num) or num < 0.0 or num > 500.0:
        errors.append(f"{context}: price {num} outside allowed range [0.0, 500.0]")


def check_int_range(value: Any, min_val: int, max_val: int, context: str, errors: list[str]) -> int | None:
    if isinstance(value, bool) or not isinstance(value, int):
        errors.append(f"{context}: must be an integer")
        return None
    if value < min_val or value > max_val:
        errors.append(f"{context}: value {value} outside range [{min_val}, {max_val}]")
        return None
    return value


def validate_catalog(data: Any) -> tuple[list[str], list[str]]:
    errors: list[str] = []
    urls_to_probe: list[tuple[str, str]] = []

    if not isinstance(data, dict):
        return ["Top-level catalog JSON must be an object"], urls_to_probe

    required_top_keys = {
        "schemaVersion",
        "catalogVersion",
        "updatedAt",
        "refreshIntervalDays",
        "effortSuffixes",
        "claudeCompaction",
        "providerContextDefaults",
        "modelContextRules",
        "modelPricing",
        "providerPresets",
        "providerDisplayNames",
        "serviceStatusFeeds",
    }
    missing = sorted(required_top_keys - set(data.keys()))
    if missing:
        errors.append(f"Missing required top-level keys: {', '.join(missing)}")

    if data.get("schemaVersion") != 1:
        errors.append(f"schemaVersion must be 1 (got {data.get('schemaVersion')!r})")

    catalog_version = data.get("catalogVersion")
    if not isinstance(catalog_version, str) or not VERSION_PATTERN.match(catalog_version):
        errors.append("catalogVersion must match YYYY.MM.DD.N (e.g. 2026.12.07.1)")

    updated_at = data.get("updatedAt")
    if not isinstance(updated_at, str) or not updated_at.strip():
        errors.append("updatedAt must be an ISO-8601 timestamp string")
    else:
        try:
            iso = updated_at.replace("Z", "+00:00")
            dt.datetime.fromisoformat(iso)
        except ValueError:
            errors.append(f"updatedAt is not a valid ISO-8601 timestamp: {updated_at!r}")

    check_int_range(data.get("refreshIntervalDays"), 1, 90, "refreshIntervalDays", errors)

    effort_suffixes = data.get("effortSuffixes")
    if not isinstance(effort_suffixes, list) or not all(
        isinstance(s, str) and s.strip() for s in effort_suffixes
    ):
        errors.append("effortSuffixes must be an array of non-empty strings")

    # Validate claudeCompaction
    claude = data.get("claudeCompaction")
    if not isinstance(claude, dict):
        errors.append("claudeCompaction must be an object")
    else:
        buf = check_int_range(claude.get("autoCompactBufferTokens"), 1000, 500_000, "claudeCompaction.autoCompactBufferTokens", errors)
        def1m = check_int_range(claude.get("default1MAutoCompactWindowTokens"), 100_000, 10_000_000, "claudeCompaction.default1MAutoCompactWindowTokens", errors)
        std = check_int_range(claude.get("standardContextWindowTokens"), 4000, 10_000_000, "claudeCompaction.standardContextWindowTokens", errors)
        ext = check_int_range(claude.get("extendedContextWindowTokens"), 100_000, 10_000_000, "claudeCompaction.extendedContextWindowTokens", errors)
        if std and ext and ext < std:
            errors.append("claudeCompaction.extendedContextWindowTokens must be >= standardContextWindowTokens")
        if buf and def1m and def1m <= buf:
            errors.append("claudeCompaction.default1MAutoCompactWindowTokens must exceed autoCompactBufferTokens")
        patterns = claude.get("extended1MModelPatterns")
        if not isinstance(patterns, list) or not patterns or not all(isinstance(p, str) and p.strip() for p in patterns):
            errors.append("claudeCompaction.extended1MModelPatterns must be a non-empty array of strings")

    # Validate providerContextDefaults
    ctx_defaults = data.get("providerContextDefaults")
    if not isinstance(ctx_defaults, dict):
        errors.append("providerContextDefaults must be an object")
    else:
        if "default" not in ctx_defaults:
            errors.append("providerContextDefaults must include a 'default' entry")
        for provider_id, spec in ctx_defaults.items():
            if not isinstance(spec, dict):
                errors.append(f"providerContextDefaults.{provider_id} must be an object")
                continue
            win = check_int_range(spec.get("contextWindowTokens"), 4000, 10_000_000, f"providerContextDefaults.{provider_id}.contextWindowTokens", errors)
            thresh = check_int_range(spec.get("compactThresholdTokens"), 1000, 10_000_000, f"providerContextDefaults.{provider_id}.compactThresholdTokens", errors)
            if win and thresh and thresh > win:
                errors.append(f"providerContextDefaults.{provider_id}: compactThresholdTokens ({thresh}) > contextWindowTokens ({win})")

    # Validate modelContextRules
    ctx_rules = data.get("modelContextRules")
    if not isinstance(ctx_rules, list):
        errors.append("modelContextRules must be an array")
    else:
        seen_ctx_ids: set[str] = set()
        for idx, rule in enumerate(ctx_rules):
            prefix = f"modelContextRules[{idx}]"
            if not isinstance(rule, dict):
                errors.append(f"{prefix} must be an object")
                continue
            rid = rule.get("id")
            if not isinstance(rid, str) or not rid.strip():
                errors.append(f"{prefix}.id must be non-empty string")
            elif rid in seen_ctx_ids:
                errors.append(f"{prefix}.id duplicates '{rid}'")
            else:
                seen_ctx_ids.add(rid)
            pats = rule.get("matchPatterns")
            if not isinstance(pats, list) or not pats or not all(isinstance(p, str) and p.strip() for p in pats):
                errors.append(f"{prefix}.matchPatterns must be a non-empty array of strings")
            win = check_int_range(rule.get("contextWindowTokens"), 4000, 10_000_000, f"{prefix}.contextWindowTokens", errors)
            thresh = check_int_range(rule.get("compactThresholdTokens"), 1000, 10_000_000, f"{prefix}.compactThresholdTokens", errors)
            if win and thresh and thresh > win:
                errors.append(f"{prefix}: compactThresholdTokens ({thresh}) > contextWindowTokens ({win})")

    # Validate modelPricing
    pricing_entries = data.get("modelPricing")
    if not isinstance(pricing_entries, list) or not pricing_entries:
        errors.append("modelPricing must be a non-empty array")
    else:
        seen_pricing_ids: set[str] = set()
        for idx, entry in enumerate(pricing_entries):
            prefix = f"modelPricing[{idx}]"
            if not isinstance(entry, dict):
                errors.append(f"{prefix} must be an object")
                continue
            eid = entry.get("id")
            if not isinstance(eid, str) or not eid.strip():
                errors.append(f"{prefix}.id must be a non-empty string")
            elif eid in seen_pricing_ids:
                errors.append(f"{prefix}.id duplicates '{eid}'")
            else:
                seen_pricing_ids.add(eid)
            pid = entry.get("providerID")
            if not isinstance(pid, str) or not pid.strip():
                errors.append(f"{prefix}.providerID must be a non-empty string")
            pats = entry.get("matchPatterns")
            if not isinstance(pats, list) or not pats or not all(isinstance(p, str) and p.strip() for p in pats):
                errors.append(f"{prefix}.matchPatterns must be a non-empty array of strings")
            check_finite_price(entry.get("inputPerMillionUSD"), f"{prefix}.inputPerMillionUSD", errors)
            check_finite_price(entry.get("outputPerMillionUSD"), f"{prefix}.outputPerMillionUSD", errors)
            if entry.get("cacheReadPerMillionUSD") is not None:
                check_finite_price(entry.get("cacheReadPerMillionUSD"), f"{prefix}.cacheReadPerMillionUSD", errors)
            if entry.get("cacheWritePerMillionUSD") is not None:
                check_finite_price(entry.get("cacheWritePerMillionUSD"), f"{prefix}.cacheWritePerMillionUSD", errors)

    # Validate providerPresets
    presets = data.get("providerPresets")
    if not isinstance(presets, dict):
        errors.append("providerPresets must be an object")
    else:
        for key, cfg in presets.items():
            prefix = f"providerPresets.{key}"
            if not isinstance(cfg, dict):
                errors.append(f"{prefix} must be an object")
                continue
            if not isinstance(cfg.get("providerID"), str) or not cfg["providerID"].strip():
                errors.append(f"{prefix}.providerID must be non-empty")
            validate_https_url(cfg.get("endpointURL"), f"{prefix}.endpointURL", errors)
            if cfg.get("apiKeyConsoleURL") is not None:
                console_url = validate_https_url(cfg.get("apiKeyConsoleURL"), f"{prefix}.apiKeyConsoleURL", errors)
                if console_url:
                    urls_to_probe.append((f"{prefix}.apiKeyConsoleURL", console_url))
            if not isinstance(cfg.get("authHeaderName"), str) or not cfg["authHeaderName"].strip():
                errors.append(f"{prefix}.authHeaderName must be non-empty")
            if not isinstance(cfg.get("authPrefix"), str):
                errors.append(f"{prefix}.authPrefix must be a string")
            headers = cfg.get("additionalHeaders")
            if not isinstance(headers, dict) or not all(
                isinstance(k, str) and isinstance(v, str) for k, v in headers.items()
            ):
                errors.append(f"{prefix}.additionalHeaders must be a string->string map")

    # Validate providerDisplayNames
    display_names = data.get("providerDisplayNames")
    if not isinstance(display_names, dict) or not all(
        isinstance(k, str) and k.strip() and isinstance(v, str) and v.strip()
        for k, v in display_names.items()
    ):
        errors.append("providerDisplayNames must map non-empty strings to non-empty strings")

    # Validate serviceStatusFeeds
    feeds = data.get("serviceStatusFeeds")
    if not isinstance(feeds, list):
        errors.append("serviceStatusFeeds must be an array")
    else:
        for idx, feed in enumerate(feeds):
            prefix = f"serviceStatusFeeds[{idx}]"
            if not isinstance(feed, dict):
                errors.append(f"{prefix} must be an object")
                continue
            pids = feed.get("providerIDs")
            if not isinstance(pids, list) or not pids or not all(isinstance(p, str) and p.strip() for p in pids):
                errors.append(f"{prefix}.providerIDs must be a non-empty array of strings")
            kind = feed.get("kind")
            if kind not in ALLOWED_FEED_KINDS:
                errors.append(f"{prefix}.kind must be one of {sorted(ALLOWED_FEED_KINDS)}")
                continue
            page_url = validate_https_url(feed.get("pageURL"), f"{prefix}.pageURL", errors)
            if page_url:
                urls_to_probe.append((f"{prefix}.pageURL", page_url))

            if kind == "incidentIO":
                host = feed.get("host")
                if not isinstance(host, str) or not host.strip() or "://" in host or "/" in host:
                    errors.append(f"{prefix}.host must be a bare hostname for incidentIO")
                else:
                    urls_to_probe.append((f"{prefix}.proxy", f"https://{host.strip()}/proxy/{host.strip()}"))
            elif kind == "statuspageV2":
                summary_url = validate_https_url(feed.get("summaryURL"), f"{prefix}.summaryURL", errors)
                if summary_url:
                    urls_to_probe.append((f"{prefix}.summaryURL", summary_url))
            elif kind == "googleStatusFeeds":
                subfeeds = feed.get("feeds")
                if not isinstance(subfeeds, list) or not subfeeds:
                    errors.append(f"{prefix}.feeds must be a non-empty array for googleStatusFeeds")
                else:
                    for sidx, sf in enumerate(subfeeds):
                        sprefix = f"{prefix}.feeds[{sidx}]"
                        f_url = validate_https_url(sf.get("feedURL"), f"{sprefix}.feedURL", errors)
                        validate_https_url(sf.get("baseURL"), f"{sprefix}.baseURL", errors)
                        if f_url:
                            urls_to_probe.append((f"{sprefix}.feedURL", f_url))
                        products = sf.get("products")
                        if not isinstance(products, list) or not products:
                            errors.append(f"{sprefix}.products must be a non-empty array")
            elif kind == "httpEndpointProbes":
                probes = feed.get("probes")
                if not isinstance(probes, list) or not probes:
                    errors.append(f"{prefix}.probes must be a non-empty array for httpEndpointProbes")
                else:
                    for pidx, pr in enumerate(probes):
                        pprefix = f"{prefix}.probes[{pidx}]"
                        if not isinstance(pr.get("id"), str) or not pr["id"].strip():
                            errors.append(f"{pprefix}.id must be non-empty")
                        if not isinstance(pr.get("name"), str) or not pr["name"].strip():
                            errors.append(f"{pprefix}.name must be non-empty")
                        p_url = validate_https_url(pr.get("url"), f"{pprefix}.url", errors)
                        if p_url:
                            urls_to_probe.append((f"{pprefix}.url", p_url))

    for field_name in ("mcpServerDescriptions", "builtInToolDescriptions"):
        desc_map = data.get(field_name)
        if desc_map is not None:
            if not isinstance(desc_map, dict) or not all(
                isinstance(k, str) and k.strip()
                and isinstance(v, str) and v.strip() and len(v.strip()) <= 280
                for k, v in desc_map.items()
            ):
                errors.append(
                    f"{field_name} must map non-empty strings to non-empty strings (<= 280 chars)"
                )

    return errors, urls_to_probe


def probe_urls(urls: list[tuple[str, str]]) -> list[str]:
    failures: list[str] = []
    seen: set[str] = set()
    ctx = ssl.create_default_context()
    for label, url in urls:
        if url in seen:
            continue
        seen.add(url)
        req = urllib.request.Request(url, method="HEAD", headers={"User-Agent": "AIStatsBarCatalogValidator/1.0"})
        try:
            with urllib.request.urlopen(req, timeout=8, context=ctx) as resp:
                if resp.status >= 500:
                    failures.append(f"{label} ({url}) -> HTTP {resp.status}")
        except urllib.error.HTTPError as exc:
            if exc.code == 405:
                try:
                    get_req = urllib.request.Request(url, method="GET", headers={"User-Agent": "AIStatsBarCatalogValidator/1.0"})
                    with urllib.request.urlopen(get_req, timeout=8, context=ctx) as resp:
                        if resp.status >= 500:
                            failures.append(f"{label} ({url}) -> HTTP {resp.status}")
                except Exception as inner:
                    failures.append(f"{label} ({url}) -> {inner}")
            elif exc.code >= 500:
                failures.append(f"{label} ({url}) -> HTTP {exc.code}")
        except Exception as exc:
            failures.append(f"{label} ({url}) -> {exc}")
    return failures


def main() -> int:
    default_catalog = (
        pathlib.Path(__file__).resolve().parent.parent
        / "Sources"
        / "AIStatsBarCore"
        / "Resources"
        / "catalog.json"
    )
    parser = argparse.ArgumentParser(description="Validate AIStatsBar catalog.json")
    parser.add_argument("--file", type=pathlib.Path, default=default_catalog, help="Path to catalog.json")
    parser.add_argument("--check-urls", action="store_true", help="Probe HTTPS status & console URLs (warnings only)")
    parser.add_argument("--strict-urls", action="store_true", help="Fail if any probed URL is unreachable or returns >= 500")
    args = parser.parse_args()

    if not args.file.is_file():
        print(f"Error: Catalog file not found at {args.file}", file=sys.stderr)
        return 1

    try:
        raw_text = args.file.read_text(encoding="utf-8")
        data = json.loads(raw_text)
    except Exception as exc:
        print(f"Error: Failed to parse JSON in {args.file}: {exc}", file=sys.stderr)
        return 1

    errors, urls = validate_catalog(data)
    if errors:
        print(f"Catalog validation failed ({len(errors)} error(s)):", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    if args.check_urls or args.strict_urls:
        probe_failures = probe_urls(urls)
        if probe_failures:
            stream = sys.stderr if args.strict_urls else sys.stdout
            prefix = "ERROR" if args.strict_urls else "Warning"
            print(f"{prefix}: {len(probe_failures)} URL probe issue(s):", file=stream)
            for issue in probe_failures:
                print(f"  - {issue}", file=stream)
            if args.strict_urls:
                return 1

    print(
        f"Catalog valid: version={data['catalogVersion']} "
        f"models={len(data['modelPricing'])} "
        f"contextRules={len(data['modelContextRules'])} "
        f"presets={len(data['providerPresets'])} "
        f"statusFeeds={len(data['serviceStatusFeeds'])}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
