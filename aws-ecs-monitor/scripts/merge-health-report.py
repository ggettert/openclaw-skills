#!/usr/bin/env python3
"""merge-health-report.py — merge per-component JSON blobs into a single ecs-health-v0 envelope.

Reads one or more JSON blobs from stdin (newline-separated or concatenated),
identifies each blob by its keys, merges them, and emits one ecs-health-v0
envelope to stdout.

Usage:
    {
      scripts/ecs-health.sh --json my-cluster --region us-west-2
      scripts/probe-endpoint.sh --json https://api.example.com/health
      scripts/ssl-check.sh --json api.example.com
      ECS_CLUSTER=my-cluster scripts/cloudwatch-logs.sh diagnose --json --minutes 30
    } | scripts/merge-health-report.py --json

Exit codes:
    0  — healthy (overall_status == "healthy")
    1  — degraded or critical
    2  — no valid JSON blobs received on stdin
"""

import argparse
import json
import sys
from datetime import datetime, timezone


def _utcnow() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _parse_blobs(raw: str) -> list[dict]:
    """Parse stdin into a list of JSON objects (handles concatenated JSON)."""
    blobs: list[dict] = []
    decoder = json.JSONDecoder()
    pos = 0
    raw = raw.strip()
    while pos < len(raw):
        # Skip whitespace / newlines between blobs
        while pos < len(raw) and raw[pos] in " \t\r\n":
            pos += 1
        if pos >= len(raw):
            break
        try:
            obj, end = decoder.raw_decode(raw, pos)
            if isinstance(obj, dict):
                blobs.append(obj)
            pos = end
        except json.JSONDecodeError:
            pos += 1  # skip one char and try again
    return blobs


def _classify_blob(blob: dict) -> str:
    """Best-effort blob type detection based on key presence."""
    keys = set(blob.keys())
    if "cluster" in keys and "services" in keys and "targets" in keys:
        return "ecs_health"
    if "url" in keys and "http_status" in keys and "response_time_ms" in keys:
        return "endpoint"
    if "host" in keys and "days_to_expiry" in keys:
        return "cert"
    if "errors_categorized" in keys:
        return "log_diagnose"
    if "service" in keys and "log_group" in keys:
        return "log_pull"
    return "unknown"


def _merge(blobs: list[dict]) -> dict:
    cluster = "unknown"
    region = "unknown"
    generated_at = _utcnow()

    services: list[dict] = []
    targets: list[dict] = []
    endpoints: list[dict] = []
    certs: list[dict] = []
    errors_categorized: dict = {}
    restart_events: list[dict] = []
    alb_noise_filtered_count = 0
    raw_parts: dict = {}

    status_scores: list[str] = []

    for blob in blobs:
        kind = _classify_blob(blob)
        raw_parts[kind] = blob

        if kind == "ecs_health":
            cluster = blob.get("cluster", cluster)
            region = blob.get("region", region)
            generated_at = blob.get("generated_at", generated_at)
            services = blob.get("services", [])
            targets = blob.get("targets", [])
            status_scores.append(blob.get("overall_status", "healthy"))
            # Independent target rollup: "empty"/"error"/"degraded" all count as
            # at least "degraded" — "empty" means no registered targets serving traffic
            if any(t.get("health") in ("empty", "error", "degraded") for t in targets):
                status_scores.append("degraded")

            # Also pick up any logs stashed inside ecs_health blob
            logs_block = blob.get("logs", {})
            if logs_block:
                errors_categorized.update(logs_block.get("errors_categorized", {}))
                restart_events.extend(logs_block.get("restart_events", []))
                alb_noise_filtered_count += logs_block.get("alb_noise_filtered_count", 0)

        elif kind == "endpoint":
            endpoints.append({
                "url":              blob.get("url"),
                "http_status":      blob.get("http_status"),
                "response_time_ms": blob.get("response_time_ms"),
                "ok":               blob.get("ok", True),
            })
            if not blob.get("ok", True):
                status_scores.append("degraded")

        elif kind == "cert":
            days = blob.get("days_to_expiry")
            ok   = blob.get("ok", True)
            certs.append({
                "host":           blob.get("host"),
                "days_to_expiry": days,
                "ok":             ok,
            })
            if not ok:
                status_scores.append("degraded")

        elif kind == "log_diagnose":
            cat = blob.get("errors_categorized", {})
            for k, v in cat.items():
                errors_categorized[k] = errors_categorized.get(k, 0) + v
            restart_events.extend(blob.get("restart_events", []))
            alb_noise_filtered_count += blob.get("alb_noise_filtered", 0)
            if blob.get("has_issues"):
                status_scores.append("degraded")

    # Overall status: worst wins
    _STATUS_RANK = {"healthy": 0, "degraded": 1, "critical": 2}
    overall = "healthy"
    for s in status_scores:
        if _STATUS_RANK.get(s, 0) > _STATUS_RANK.get(overall, 0):
            overall = s

    return {
        "cluster":        cluster,
        "region":         region,
        "generated_at":   generated_at,
        "overall_status": overall,
        "services":       services,
        "targets":        targets,
        "endpoints":      endpoints,
        "certs":          certs,
        "logs": {
            "errors_categorized":     errors_categorized,
            "restart_events":         restart_events,
            "alb_noise_filtered_count": alb_noise_filtered_count,
        },
        "raw": raw_parts,
    }


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Merge per-component JSON blobs into an ecs-health-v0 envelope"
    )
    parser.add_argument("--json", action="store_true",
                        help="Emit JSON to stdout (default; flag kept for pipeline consistency)")
    args = parser.parse_args()

    raw = sys.stdin.read()
    blobs = _parse_blobs(raw)

    if not blobs:
        print("merge-health-report.py: no valid JSON blobs received on stdin", file=sys.stderr)
        return 2

    report = _merge(blobs)
    print(json.dumps(report, indent=2))

    return 0 if report["overall_status"] == "healthy" else 1


if __name__ == "__main__":
    sys.exit(main())
