"""Read-only Apple aggregate reporting. Python 3.10+, asc CLI, no SDK credentials."""

from __future__ import annotations

import argparse
import csv
import fcntl
import gzip
import hashlib
import html
import io
import json
import re
import subprocess
import sys
from collections import defaultdict
from collections.abc import Iterable, Mapping
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Literal, TypedDict, TypeVar, cast

APP_ID = "6809253424"
REQUEST_ID = "3d6744a6-8d0e-408c-b0b3-1ecd6ec075eb"
ReportKey = Literal["discovery", "downloads", "sessions", "opt_in"]
Spec = TypedDict("Spec", {"prefix": str, "name": str, "days": int})
REPORTS: dict[ReportKey, Spec] = {
    "discovery": {"prefix": "r14", "name": "App Store Discovery and Engagement Standard", "days": 3},
    "downloads": {"prefix": "r3", "name": "App Downloads Standard", "days": 2},
    "sessions": {"prefix": "r8", "name": "App Sessions Standard", "days": 5},
    "opt_in": {"prefix": "r189", "name": "App Opt In", "days": 3},
}
Count = int | None
ReportFields = TypedDict("ReportFields", {
    "App Apple Identifier": str, "App Name": str, "Event": str, "Page Type": str, "Download Type": str,
    "Source Type": str, "Territory": str, "Device": str, "App Version": str,
    "Counts": Count, "Unique Counts": Count, "Sessions": Count, "Total Session Duration": Count,
    "Unique Devices": Count, "Downloading Users": Count, "Users Opting-In": Count,
}, total=False)


class Row(ReportFields):
    Date: str


Manifest = dict[str, str | int]
Instance = TypedDict("Instance", {
    "report_key": ReportKey, "request_type": str, "instance_id": str, "processing_date": str,
    "granularity": str, "rows": list[Row], "segments": list[Manifest],
})
Result = TypedDict("Result", {
    "report_key": ReportKey, "report_id": str, "instances": list[Instance], "new_segments": int,
    "skipped_non_daily_instances": int, "live_daily_instance_count": int, "historical_instances_retained": int,
})
Partition = TypedDict("Partition", {
    "report_key": ReportKey, "date": str, "granularity": str, "processing_date": str,
    "instance_id": str, "rows": list[Row], "provisional": bool,
})
Observation = TypedDict("Observation", {
    "app_id": str, "request_id": str, "report_key": ReportKey, "event_date": str, "processing_date": str,
    "granularity": str, "instance_id": str, "row_index": int, "source_type": str | None, "territory": str | None,
    "device": str | None, "app_version": str | None, "page_type": str | None, "event_type": str,
    "metric_name": str, "metric_value": Count, "additive": bool, "population": str, "raw_fields_json": str,
})
Group = tuple[str, str | None, str | None, str]
GROUP_COLUMNS = ("event_date", "source_type", "territory", "metric_name", "metric_value")
Summary = TypedDict("Summary", {
    "window_start": str | None, "window_end": str | None, "window_days": int, "window_basis": str,
    "observed_metrics": dict[str, Count], "by_date_source_territory": list[dict[str, str | Count]],
    "opt_in_rows": list[dict[str, str | float | None]], "report_availability": dict[str, dict[str, str | Count]],
})
K = TypeVar("K")
NUMERIC_FIELDS = {"Counts", "Unique Counts", "Sessions", "Total Session Duration",
                  "Unique Devices", "Downloading Users", "Users Opting-In"}
CAVEATS = [
    "Missing or suppressed metrics are null, never inferred zero. Published rows do not establish complete population totals.",
    "Latest processingDate replaces the ENTIRE Date partition within one report and granularity. Snapshot and Detailed reports are excluded.",
    "Unique Counts, Unique Devices and opt-in user counts are not added across breakdowns or dates. No user-level join is possible.",
    "First-time downloads are Apple-ID-based Get/Buy actions, not proof of installation or active players. Updates/restores/redownloads are separate.",
    "Product page in download attribution is not a page-view count. Search may include ads; Standard reports do not identify campaign or referring app.",
    "Sessions represent opted-in users and require at least five users for the report. Absence does not prove zero usage or permanent suppression.",
    "Completeness windows: discovery/opt-in 3 days, downloads 2, sessions 5; corrections can arrive later. Fresh dates remain provisional.",
    "Date timezone is not asserted. Release-day aggregates may mix periods. Apple, GA4 web and Firebase app populations must remain separate.",
    "No conversion or retention rate is computed from unmatched dates, sources, user populations, or event versus unique counts.",
]


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def publish(path: Path, value: object) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temp = path.with_suffix(path.suffix + ".tmp")
    text = json.dumps(value, indent=2, ensure_ascii=False) + "\n" if path.suffix == ".json" else str(value)
    temp.write_text(text, encoding="utf-8")
    temp.replace(path)


def parse_rows(data: bytes, app_id: str) -> list[Row]:
    reader = csv.reader(io.StringIO(data.decode("utf-8-sig")), delimiter="\t")
    fields = next(reader, [])
    if len(set(fields)) != len(fields) or not {"Date", "App Apple Identifier"}.issubset(fields):
        raise ValueError("Unexpected report header; no canonical data published")
    rows = []
    for values in filter(bool, reader):
        raw = dict(zip(fields, values, strict=True))
        if raw["App Apple Identifier"] != app_id:
            raise ValueError("Report contains a different app")
        if date.fromisoformat(raw["Date"]).isoformat() != raw["Date"]:
            raise ValueError("Expected a YYYY-MM-DD report date")
        row: dict[str, str | Count] = dict(raw)
        for field in NUMERIC_FIELDS.intersection(raw):
            row[field] = int(raw[field]) if raw[field] else None
        rows.append(cast(Row, row))  # Keep extra Apple dimensions in raw_fields_json.
    return rows


def sorted_rows(rows: Iterable[Mapping[str, object]]) -> list[Mapping[str, object]]:
    return sorted(rows, key=lambda row: json.dumps(row, sort_keys=True))


def canonicalize(instances: Iterable[Instance]) -> list[Partition]:
    """The newest complete daily batch replaces its entire date, across all segments."""
    partitions: dict[tuple[ReportKey, str], Partition] = {}
    for instance in sorted(instances, key=lambda x: (x["processing_date"], x["instance_id"])):
        if instance["request_type"] != "ONGOING" or instance["granularity"] != "DAILY":
            continue
        report, processed = instance["report_key"], instance["processing_date"]
        batches: dict[str, list[Row]] = defaultdict(list)
        for row in instance["rows"]:
            batches[row["Date"]].append(row)
        for day, rows in batches.items():
            previous = partitions.get((report, day))
            if previous and previous["processing_date"] == processed:
                if sorted_rows(previous["rows"]) != sorted_rows(rows):
                    raise ValueError(f"Conflicting same-processing-date batches for {(report, day)}")
                continue
            age = (date.fromisoformat(processed) - date.fromisoformat(day)).days
            partitions[report, day] = Partition(report_key=report, date=day, granularity="DAILY",
                processing_date=processed, instance_id=instance["instance_id"], rows=rows,
                provisional=age < REPORTS[report]["days"])
    return [partitions[key] for key in sorted(partitions)]


def metric_fingerprint(partitions: list[Partition]) -> str:
    # Ignore processing metadata, row order and cosmetic app-name updates.
    normalized = [{"report_key": p["report_key"], "date": p["date"],
                   "rows": sorted_rows({k: v for k, v in row.items() if k != "App Name"} for row in p["rows"])}
                  for p in partitions]
    return digest(json.dumps(normalized, sort_keys=True).encode())


def row_measures(key: ReportKey, row: Row) -> list[tuple[str, Count, bool]]:
    """Only event counts and durations are additive across dimensions."""
    match key, row:
        case "discovery", {"Event": event, "Page Type": page, "Counts": count, "Unique Counts": unique}:
            event = event.casefold()
            metric = {"impression": "impression_events", "tap": "tap_events",
                      "page view": "page_view_events"}.get(event, "discovery_other_events")
            if event == "page view" and page.casefold() == "product page":
                metric = "product_page_view_events"
            return [(metric, count, True), ("unique_counts_in_row", unique, False)]
        case "downloads", {"Download Type": kind, "Counts": count}:
            return [("download_" + re.sub(r"[^a-z0-9]+", "_", kind.casefold()).strip("_"), count, True)]
        case "sessions", {"Sessions": sessions, "Total Session Duration": duration, "Unique Devices": devices}:
            return [("session_events", sessions, True), ("session_duration_seconds", duration, True),
                    ("unique_devices_in_row", devices, False)]
        case "opt_in", {"Downloading Users": users, "Users Opting-In": opted}:
            return [("downloading_users_in_row", users, False), ("users_opting_in_in_row", opted, False)]
    raise ValueError(f"Unexpected {key} report fields")


def observations(partitions: list[Partition], app_id: str, request_id: str) -> list[Observation]:
    output: list[Observation] = []
    populations = {"sessions": "Apple opted-in usage", "opt_in": "Apple first-time downloaders"}
    for p in partitions:
        key = p["report_key"]
        for index, row in enumerate(p["rows"]):
            raw = json.dumps(row, sort_keys=True, ensure_ascii=False)
            for metric, value, additive in row_measures(key, row):
                output.append(Observation(app_id=app_id, request_id=request_id, report_key=key, event_date=row["Date"],
                    processing_date=p["processing_date"], granularity="DAILY", instance_id=p["instance_id"],
                    row_index=index, source_type=row.get("Source Type") or None, territory=row.get("Territory") or None,
                    device=row.get("Device") or None, app_version=row.get("App Version") or None,
                    page_type=row.get("Page Type") or None, event_type=row.get("Event") or row.get("Download Type") or key,
                    metric_name=metric, metric_value=value, additive=additive,
                    population=populations.get(key, "Apple App Store aggregate"), raw_fields_json=raw))
    return output


def summarize(partitions: list[Partition], days: int = 7, *, data: list[Observation] | None = None) -> Summary:
    if data is None:
        data = observations(partitions, APP_ID, REQUEST_ID)
    end = max((row["event_date"] for row in data), default="")
    start = (date.fromisoformat(end) - timedelta(days=days - 1)).isoformat() if end else ""
    grouped: dict[Group, Count] = {}
    totals: dict[str, Count] = {}

    def add(target: dict[K, Count], key: K, value: Count) -> None:
        # One suppressed value makes the entire sum unknown.
        current = target.get(key, 0)
        target[key] = None if current is None or value is None else current + value

    for obs in data:
        if obs["additive"] and obs["event_date"] >= start:
            key = (obs["event_date"], obs["source_type"], obs["territory"], obs["metric_name"])
            add(grouped, key, obs["metric_value"])
            add(totals, obs["metric_name"], obs["metric_value"])
    opt_in_rows: list[dict[str, str | float | None]] = []
    for p in partitions:
        if p["report_key"] != "opt_in" or not start <= p["date"] <= end:
            continue
        for row in p["rows"]:
            users, opted = row.get("Downloading Users"), row.get("Users Opting-In")
            opt_in_rows.append({"event_date": row["Date"], "downloading_users_in_row": users,
                "users_opting_in_in_row": opted, "rate_in_row": opted / users if users and opted is not None and 0 <= opted <= users else None})
    return {"window_start": start or None, "window_end": end or None, "window_days": days,
            "window_basis": "Latest published report Date label; missing dates are not filled with zeros; timezone not inferred",
            "observed_metrics": {"impression_events": totals.get("impression_events"),
                "first_time_downloads": totals.get("download_first_time_download"),
                "product_page_view_events": totals.get("product_page_view_events"),
                "session_events": totals.get("session_events"), "session_duration_seconds": totals.get("session_duration_seconds"),
                "unique_users": None, "active_devices": None, "opt_in_rate": None,
                "conversion_rate": None, "retention": None},
            "by_date_source_territory": [dict(zip(GROUP_COLUMNS, (*k, grouped[k]), strict=True))
                                         for k in sorted(grouped, key=lambda key: tuple(map(str, key)))],
            "opt_in_rows": opt_in_rows,
            "report_availability": {key: {"published_row_count": sum(len(p["rows"]) for p in partitions if p["report_key"] == key),
                "latest_event_date": max((p["date"] for p in partitions if p["report_key"] == key), default=None),
                "completeness_days": spec["days"]} for key, spec in REPORTS.items()}}


@dataclass
class Asc:
    evidence: Path
    executable: str = "asc"
    timeout: int = 45

    def call(self, arguments: list[str], name: str) -> dict[str, Any]:
        # Never echo signed segment URLs or auth material to logs/errors.
        try:
            output = subprocess.check_output([self.executable, "analytics", *arguments], stderr=subprocess.PIPE, timeout=self.timeout)
            value: dict[str, Any] = json.loads(output)
        except subprocess.TimeoutExpired:
            raise RuntimeError(f"{name}: ASC timed out after {self.timeout}s; not retried") from None
        except subprocess.CalledProcessError as error:
            raise RuntimeError(f"{name}: ASC exited {error.returncode}; no mutation attempted") from None
        except ValueError:
            raise RuntimeError(f"{name}: ASC returned invalid JSON") from None
        publish(self.evidence / (name + ".json"), value)
        return value


def segment_cache(root: Path, segment_id: str, metadata: Manifest | None = None,
                  raw_source: Path | None = None, app_id: str = APP_ID) -> tuple[Manifest, list[Row]] | None:
    folder = root / "cache" / "segments" / segment_id
    manifest, raw, text = folder / "manifest.json", folder / "report.txt.gz", folder / "report.txt"
    if manifest.exists():
        value: Manifest = json.loads(manifest.read_bytes())
        decoded = text.read_bytes()
        if (value["segment_id"] != segment_id or digest(decoded) != value["decoded_sha256"]
                or digest(raw.read_bytes()) != value["raw_sha256"]):
            raise ValueError(f"Cached segment {segment_id} failed hash verification")
        return value, parse_rows(decoded, app_id)
    if raw_source is None:
        return None
    data = raw_source.read_bytes()
    decoded = gzip.decompress(data)
    rows = parse_rows(decoded, app_id)
    folder.mkdir(parents=True, exist_ok=True)
    raw.write_bytes(data)
    text.write_bytes(decoded)
    value = {**(metadata or {}), "segment_id": segment_id, "raw_sha256": digest(data),
             "decoded_sha256": digest(decoded), "raw_bytes": len(data), "decoded_bytes": len(decoded), "row_count": len(rows)}
    publish(manifest, value)
    return value, rows


def seed_cache(root: Path, seed: Path | None, app_id: str) -> int:
    if seed is None or not seed.exists():
        return 0
    baseline = json.loads(seed.read_bytes())
    if "downloaded_reports" not in baseline and "data" in baseline:
        seed = seed.parent / Path(baseline["data"])
        baseline = json.loads(seed.read_bytes())
    if baseline.get("app_id") != app_id:
        raise ValueError("Seed baseline app does not match")
    count = 0
    for entry in baseline.get("downloaded_reports", []):
        if entry["request_type"] != "ONGOING":
            continue
        source = Path(entry.get("evidence_directory", seed.parent)) / entry["raw_file"]
        if not source.exists():
            continue
        if digest(source.read_bytes()) != entry["raw_sha256"]:
            raise ValueError("Historical seed hash mismatch")
        if segment_cache(root, entry["segment_id"], app_id=app_id) is None:
            segment_cache(root, entry["segment_id"], {"seed_file": str(source.resolve())}, source, app_id)
            count += 1
    return count


def retain_history(previous_results: list[Result], results: list[Result]) -> list[Result]:
    """The API expires old instances. Keep locally verified historical batches."""
    previous = {r["report_key"]: r["instances"] for r in previous_results}
    merged: list[Result] = []
    for result in results:
        old = {i["instance_id"]: i for i in previous.get(result["report_key"], [])}
        live = {i["instance_id"]: i for i in result["instances"]}
        merged.append({**result, "live_daily_instance_count": len(live),
                       "historical_instances_retained": len(old.keys() - live.keys()),
                       "instances": list((old | live).values())})
    return merged


def collect_report(key: ReportKey, spec: Spec, asc: Asc, root: Path, request_id: str, app_id: str) -> Result:
    report_id = spec["prefix"] + "-" + request_id
    report = asc.call(["reports", "view", "--report-id", report_id, "--output", "json"], key + "-report")["data"]
    if report["attributes"]["name"] != spec["name"]:
        raise ValueError(f"{key}: configured report ID name changed; inspect before collecting")
    links = asc.call(["reports", "links", "--report-id", report_id, "--paginate", "--output", "json"], key + "-instances")
    instances: list[Instance] = []
    downloaded = skipped = 0
    for instance_id in dict.fromkeys(link["id"] for link in links["data"]):
        instance = asc.call(["instances", "view", "--instance-id", instance_id, "--output", "json"], instance_id + "-instance")
        attributes = instance["data"]["attributes"]
        date.fromisoformat(attributes["processingDate"])
        if attributes["granularity"] != "DAILY":
            skipped += 1
            continue
        segments = asc.call(["instances", "links", "--instance-id", instance_id, "--paginate", "--output", "json"], instance_id + "-segments")["data"]
        if not segments:
            raise ValueError(f"{instance_id}: published daily instance has no segments")
        rows, manifests = [], []
        # Paginated links can repeat. Deduplicate IDs, never rows within distinct segments.
        for segment_id in dict.fromkeys(segment["id"] for segment in segments):
            cached = segment_cache(root, segment_id, app_id=app_id)
            if cached is None:
                target = asc.evidence / (segment_id + ".txt.gz")
                asc.call(["download", "--request-id", request_id, "--instance-id", instance_id,
                          "--segment-id", segment_id, "--output", str(target), "--output-format", "json"], segment_id + "-download")
                cached = segment_cache(root, segment_id, {"request_id": request_id, "report_id": report_id,
                    "instance_id": instance_id, "downloaded_at_utc": datetime.now(timezone.utc).isoformat()}, target, app_id)
                downloaded += 1
            assert cached is not None
            manifest, batch = cached
            rows.extend(batch)  # Every segment contributes; no arbitrary matching-row dedup.
            manifests.append(manifest)
        for row in rows:
            row_measures(key, row)  # Reject malformed batches even if a newer instance supersedes them.
        instances.append({"report_key": key, "request_type": "ONGOING", "instance_id": instance_id,
                          "processing_date": attributes["processingDate"], "granularity": "DAILY",
                          "rows": rows, "segments": manifests})
    return {"report_key": key, "report_id": report_id, "instances": instances,
            "new_segments": downloaded, "skipped_non_daily_instances": skipped,
            "live_daily_instance_count": len(instances), "historical_instances_retained": 0}


def write_csv(path: Path, rows: Iterable[Mapping[str, object]], columns: Iterable[str]) -> None:
    with path.open("w", newline="", encoding="utf-8") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(columns))
        writer.writeheader()
        writer.writerows(rows)


def show(value: object) -> str:
    return "Unavailable" if value is None else str(value)


class CheckedSummary(Summary):
    checked_at_utc: str


def render_report(summary: CheckedSummary) -> str:
    def table(rows: Iterable[Mapping[str, object]]) -> str:
        return "".join("| " + " | ".join(show(v).replace("|", "\\|") for v in row.values()) + " |\n" for row in rows)

    text = f"# Prism Roll acquisition baseline\n\nChecked {summary['checked_at_utc']}. Apple aggregate data only.\n\n"
    text += f"Published Date window: {summary['window_start']} to {summary['window_end']}. Missing dates are not zeros.\n\n"
    text += "| Metric | Observed value |\n| --- | ---: |\n"
    text += "".join(f"| {k.replace('_', ' ')} | {show(v)} |\n" for k, v in summary["observed_metrics"].items())
    text += "\n| Date | Source | Territory | Metric | Value |\n| --- | --- | --- | --- | ---: |\n"
    text += table(summary["by_date_source_territory"])
    if summary["opt_in_rows"]:
        text += "\n| Date | First-time users in row | Opted-in users in row | Rate in row |\n| --- | ---: | ---: | ---: |\n"
        text += table(summary["opt_in_rows"])
    text += "\n" + "\n".join("- " + caveat for caveat in CAVEATS)
    text += "\n\nFull raw-field observations, provenance, hashes and report partitions accompany this report. BigQuery exports contain aggregates only.\n"
    return text


def write_dashboard(path: Path, summary: CheckedSummary) -> None:
    def esc(value: object) -> str:
        return html.escape(show(value))

    def table(rows: Iterable[Mapping[str, object]]) -> str:
        return "".join("<tr>" + "".join(f"<td>{esc(v)}</td>" for v in row.values()) + "</tr>" for row in rows)

    cards = "".join(f"<article><small>{esc(k.replace('_', ' '))}</small><strong>{esc(v)}</strong></article>" for k, v in summary["observed_metrics"].items())
    rows = table(summary["by_date_source_territory"])
    notes = "".join(f"<li>{esc(note)}</li>" for note in CAVEATS)
    optin = table(summary["opt_in_rows"])
    optin_table = f"<h2>Opt-in by published row</h2><table><tr><th>Date</th><th>Downloaders</th><th>Opted in</th><th>Rate</th></tr>{optin}</table>" if optin else ""
    path.write_text(f'''<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Prism Roll acquisition</title><style>
body{{font:16px/1.5 system-ui;background:#f4f6fb;color:#172037;max-width:1180px;margin:40px auto;padding:0 24px}}h1{{font-size:36px;letter-spacing:-1px}}.cards{{display:grid;grid-template-columns:repeat(auto-fit,minmax(190px,1fr));gap:12px}}article{{background:white;padding:20px;border-radius:12px}}small{{display:block;color:#56657d}}strong{{display:block;font-size:28px;margin-top:6px}}table{{border-collapse:collapse;background:white;width:100%;margin:28px 0}}th,td{{text-align:left;padding:12px;border-bottom:1px solid #dde3ed}}.table{{overflow:auto}}li{{margin-bottom:9px}}header p{{color:#56657d}}a{{color:#2454bb}}</style>
<header><h1>Prism Roll acquisition</h1><p>Apple aggregate baseline · checked {esc(summary['checked_at_utc'])}</p><p>Published Date labels {esc(summary['window_start'])} – {esc(summary['window_end'])}. Partial coverage; missing ≠ zero.</p></header><section class="cards">{cards}</section><div class="table"><table><thead><tr><th>Date</th><th>Source</th><th>Territory</th><th>Metric</th><th>Value</th></tr></thead><tbody>{rows}</tbody></table></div>{optin_table}<h2>Interpretation</h2><ul>{notes}</ul><p><a href="summary.json">Summary JSON</a> · <a href="observations.csv">Observations CSV</a> · <a href="report.md">Report</a></p></html>''')


Run = TypedDict("Run", {
    "checked_at_utc": str, "daily_instance_count": int, "new_segments_downloaded": int,
    "historical_segments_seeded": int, "canonical_row_count": int, "data_changed": bool,
    "observed_metrics": dict[str, Count], "output": str,
})


def run(args: argparse.Namespace) -> Run:
    root: Path = args.output.resolve()
    root.mkdir(parents=True, exist_ok=True)
    with (root / ".collector.lock").open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError("Another acquisition collector is already running") from None
        folder = root / "runs" / datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
        folder.mkdir(parents=True)
        asc = Asc(folder / "api", args.asc, args.timeout)
        try:
            previous = json.loads((root / "latest.json").read_bytes()) if (root / "latest.json").exists() else {}
            if previous.get("app_id", args.app) != args.app or previous.get("request_id", args.request_id) != args.request_id:
                raise ValueError("Output directory belongs to another app/request; choose a separate directory")
            seeded = seed_cache(root, args.seed_baseline, args.app)
            request_data = asc.call(["requests", "--app", args.app, "--paginate", "--output", "json"], "requests")
            request: dict[str, object] = next((r["attributes"] for r in request_data["data"] if r["id"] == args.request_id), {})
            if request.get("accessType") != "ONGOING" or request.get("stoppedDueToInactivity") is not False:
                raise ValueError("Existing ongoing request missing/stopped; no request created")
            with ThreadPoolExecutor(max_workers=len(REPORTS)) as pool:
                jobs = [pool.submit(collect_report, key, spec, asc, root, args.request_id, args.app)
                        for key, spec in REPORTS.items()]
            errors = [str(error) for job in jobs if (error := job.exception())]
            if errors:
                raise RuntimeError("; ".join(errors))
            prior = json.loads((root / previous["run"] / "ingestion-manifest.json").read_bytes()) if previous else []
            results = retain_history(prior, [job.result() for job in jobs])
            instances = [instance for result in results for instance in result["instances"]]
            partitions = canonicalize(instances)
            obs = observations(partitions, args.app, args.request_id)
            metrics = summarize(partitions, args.days, data=obs)
            fingerprint = digest(json.dumps(partitions, sort_keys=True).encode())
            metrics_fingerprint = metric_fingerprint(partitions)
            checked: CheckedSummary = {**metrics, "checked_at_utc": datetime.now(timezone.utc).isoformat()}
            latest = {"app_id": args.app, "request_id": args.request_id, "checked_at_utc": checked["checked_at_utc"],
                      "canonical_sha256": fingerprint, "data_changed": previous.get("canonical_sha256") != fingerprint,
                      "metrics_sha256": metrics_fingerprint, "metrics_changed": previous.get("metrics_sha256") != metrics_fingerprint}
            stats = Run(checked_at_utc=checked["checked_at_utc"], daily_instance_count=len(instances),
                        new_segments_downloaded=sum(r["new_segments"] for r in results), historical_segments_seeded=seeded,
                        canonical_row_count=sum(len(p["rows"]) for p in partitions), data_changed=latest["data_changed"],
                        observed_metrics=metrics["observed_metrics"], output=str(folder))
            publish(folder / "summary.json", {**metrics, **latest, **{k: v for k, v in stats.items() if k != "output"},
                "schema_version": 1, "status": "partial_baseline_available" if partitions else "reports_unavailable",
                "report_count": len(REPORTS), "live_daily_instance_count": sum(r["live_daily_instance_count"] for r in results),
                "errors": [], "caveats": CAVEATS, "mutations_performed": False})
            publish(folder / "partitions.json", partitions)
            publish(folder / "ingestion-manifest.json", results)
            write_csv(folder / "observations.csv", obs, Observation.__annotations__)
            with (folder / "observations.jsonl").open("w", encoding="utf-8") as stream:
                stream.writelines(json.dumps(row, ensure_ascii=False) + "\n" for row in obs)
            write_csv(folder / "daily-source-territory.csv", metrics["by_date_source_territory"], GROUP_COLUMNS)
            (folder / "report.md").write_text(render_report(checked))
            write_dashboard(folder / "dashboard.html", checked)
            run_path = folder.relative_to(root)
            target = str(run_path / "dashboard.html")
            publish(root / "dashboard.html", f'<!doctype html><meta charset="utf-8"><meta http-equiv="refresh" content="0;url={target}"><title>Prism Roll acquisition</title><a href="{target}">Open latest acquisition dashboard</a>')
            publish(root / "latest.json", {**latest, "run": str(run_path),
                                           "summary": str(run_path / "summary.json"), "dashboard": target})
            return stats
        except Exception as error:
            publish(folder / "failure.json", {"checked_at_utc": datetime.now(timezone.utc).isoformat(), "error": str(error),
                      "previous_latest_retained": True, "mutations_performed": False})
            raise


def main() -> int:
    repo = Path(__file__).resolve().parents[3]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=repo / "ios/release/acquisition")
    parser.add_argument("--seed-baseline", type=Path, default=repo / "ios/release/growth-2026-09-16/baseline/latest.json")
    parser.add_argument("--app", default=APP_ID)
    parser.add_argument("--request-id", default=REQUEST_ID)
    parser.add_argument("--days", type=int, default=7)
    parser.add_argument("--timeout", type=int, default=45)
    parser.add_argument("--asc", default="asc")
    args = parser.parse_args()
    if not 1 <= args.days <= 366 or not 1 <= args.timeout <= 120:
        parser.error("days must be 1–366 and timeout 1–120 seconds")
    try:
        print(json.dumps(run(args), indent=2))
    except (OSError, RuntimeError, ValueError, LookupError, TypeError, EOFError, csv.Error) as error:
        print(f"Acquisition collection failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
