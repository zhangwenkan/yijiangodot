"""Independently inspect frozen mip A/B captures; never reclassify strict failures."""
from pathlib import Path
import argparse
import hashlib
import io
import json
import re
import sys

import numpy as np
from PIL import Image

COLOR_PARAMETERS = {"coral_mask", *[f"foam_{i}" for i in range(1, 5)],
                    *[f"distortion_{i}" for i in range(1, 3)], *[f"water_{i}" for i in range(1, 5)]}


def valid_sha(value):
    return isinstance(value, str) and re.fullmatch(r"[0-9a-f]{64}", value) is not None


def valid_hash_map(value):
    return isinstance(value, dict) and bool(value) and all(
        isinstance(path, str) and bool(path) and valid_sha(digest) for path, digest in value.items())


def sha(data):
    return hashlib.sha256(data).hexdigest()


def differences(a, b):
    delta = np.abs(a.astype(np.float64) - b.astype(np.float64))
    mask = np.any(delta != 0, axis=-1)
    ys, xs = np.nonzero(mask)
    return {"changed_pixels": int(mask.sum()), "changed_channels": int(np.count_nonzero(delta)),
            "max_absolute": float(delta.max(initial=0)), "mean_absolute": float(delta.mean()),
            "changed_bbox_xyxy": [int(xs.min()), int(ys.min()), int(xs.max()), int(ys.max())] if xs.size else None}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--input", type=Path, required=True)
    ap.add_argument("--output", type=Path, required=True)
    args = ap.parse_args()
    root = args.input.resolve(strict=True)
    out = args.output.resolve()
    if out.exists():
        raise ValueError("Output directory must be new")
    if out.is_relative_to(root) or root.is_relative_to(out):
        raise ValueError("Audit output must be separate from the read-only input directory")
    report_file = root / "color-mips-report.json"
    raw_report = report_file.read_bytes()
    report = json.loads(raw_report)
    failures, checks, loaded = [], [], {}

    def check(ok, text):
        checks.append({"check": text, "passed": bool(ok)})
        if not ok:
            failures.append(text)

    def file(name):
        path = (root / name).resolve(strict=True)
        if not path.is_relative_to(root):
            raise ValueError("Capture path escapes input directory")
        return path.read_bytes()

    check(report.get("schema") == "water_color_mips_runtime_v1", "report schema")
    check(len(report.get("captures", [])) == 12, "twelve captures")
    sources_before, sources_after = report.get("sources_before"), report.get("sources_after")
    check(valid_hash_map(sources_before) and valid_hash_map(sources_after), "nonempty source hash evidence")
    check(valid_hash_map(sources_before) and sources_before == sources_after, "input hashes preserved")
    check(report.get("controller_restored") is True, "controller restored")
    owner_before, owner_after = report.get("owner_before_pause"), report.get("owner_after_restore")
    owner_fields = {"id", "path", "script", "process_mode", "is_processing", "can_process",
                    "restore_on_exit_tree", "requested_enabled", "exposure_state", "sun_scale",
                    "emissive_normalization", "report", "owner_errors", "materials"}
    owner_evidence = all(isinstance(value, dict) and owner_fields.issubset(value)
                         and bool(value["path"]) and bool(value["script"])
                         and isinstance(value["materials"], list) and bool(value["materials"])
                         and value["owner_errors"] == [] for value in (owner_before, owner_after))
    check(owner_evidence, "complete owner restoration evidence")
    check(owner_evidence and owner_before == owner_after, "owner restored")
    check(report.get("shutdown", {}).get("status") == "restored", "renderer shutdown")
    texture_checks = report.get("texture_checks")
    check(isinstance(texture_checks, list) and len(texture_checks) == 11, "eleven texture checks")
    parameters = []
    for index, texture in enumerate(texture_checks if isinstance(texture_checks, list) else []):
        if not isinstance(texture, dict):
            check(False, f"texture {index} record is an object")
            continue
        parameter = texture.get("parameter")
        parameters.append(parameter)
        label = str(parameter)
        check(isinstance(parameter, str) and parameter in COLOR_PARAMETERS, label + " expected color parameter")
        check(texture.get("baseline_runtime_mip_count_excluding_base") == 0, label + " baseline has no mip chain")
        check(texture.get("size") == [1024, 1024] and texture.get("format") == 17,
              label + " 1024-square Image.FORMAT_DXT1")
        check(texture.get("mip_count_including_base") == 11, label + " complete candidate mip chain")
        check(valid_sha(texture.get("candidate_sha256")) and valid_sha(texture.get("payload_sha256")),
              label + " candidate and payload SHA evidence")
        candidate_path = texture.get("candidate_path")
        check(isinstance(candidate_path, str) and bool(candidate_path)
              and valid_hash_map(sources_before) and sources_before.get(candidate_path) == texture.get("candidate_sha256"),
              label + " candidate hash included in preserved sources")
        mips = texture.get("per_mip")
        check(isinstance(mips, list) and len(mips) == 11, label + " eleven per-mip checks")
        levels = []
        for mip in mips if isinstance(mips, list) else []:
            if not isinstance(mip, dict):
                check(False, label + " mip record is an object")
                continue
            level = mip.get("level")
            level_valid = type(level) in (int, float) and 0 <= level <= 10 and int(level) == level
            check(level_valid, label + " mip level range")
            if level_valid:
                levels.append(int(level))
                side = max(1024 >> int(level), 1)
                check(mip.get("bytes") == max(1, (side + 3) // 4) ** 2 * 8, label + f" mip {int(level)} BC1 size")
            check(valid_sha(mip.get("sha256")) and mip.get("sha256") == mip.get("expected_sha256"),
                  label + " original per-mip SHA equality")
        check(sorted(levels) == list(range(11)), label + " all mip levels unique and present")
    check(len(parameters) == 11 and all(isinstance(p, str) for p in parameters)
          and set(parameters) == COLOR_PARAMETERS, "eleven color parameters unique and complete")
    for row in report.get("captures", []):
        label, w, h = row["label"], int(row["width"]), int(row["height"])
        buffers = {}
        for field, hash_key in [("hdr_file", "hdr_sha256"), ("depth_file", "depth_sha256"),
                                ("ubo_file", "ubo_sha256"), ("png_file", "png_file_sha256")]:
            data = file(row[field])
            check(sha(data) == row[hash_key], label + " " + field + " SHA")
            buffers[field] = data
        check(len(buffers["hdr_file"]) == w * h * 8, label + " HDR length")
        check(len(buffers["depth_file"]) == w * h * 4, label + " depth length")
        check(len(buffers["ubo_file"]) == 5696, label + " full UBO length")
        hdr = np.frombuffer(buffers["hdr_file"], dtype="<f2").reshape(h, w, 4)
        depth = np.frombuffer(buffers["depth_file"], dtype="<f4").reshape(h, w)
        png = np.array(Image.open(io.BytesIO(buffers["png_file"])).convert("RGBA"))
        check(png.shape == (h, w, 4), label + " PNG dimensions")
        check(np.isfinite(hdr).all() and np.isfinite(depth).all(), label + " finite HDR/depth")
        state_bytes = file(row["state"]["file"])
        check(sha(state_bytes) == row["state"]["sha256"], label + " state SHA")
        state = json.loads(state_bytes)
        check(state["owner"]["is_processing"] is False, label + " owner paused")
        check(state["owner"]["owner_errors"] == [], label + " owner shader identity")
        check(state["engine_time_scale"] == 0, label + " time scale frozen")
        loaded[label] = {"row": row, "hdr": hdr, "png": png, "depth": depth,
                         "ubo": buffers["ubo_file"], "state": state}
    pairs = []
    for view in ["harbor-default", "harbor-route-nearby"]:
        for first, second, strict in [
            ("00-baseline", "00-baseline-repeat", True),
            ("01-candidate", "01-candidate-repeat", True),
            ("02-restored", "02-restored-repeat", True),
            ("00-baseline", "02-restored", True),
            ("00-baseline", "02-restored-repeat", True),
            ("00-baseline", "01-candidate", False)]:
            a, b = loaded[view + "-" + first], loaded[view + "-" + second]
            hdr_diff = differences(a["hdr"], b["hdr"])
            png_diff = differences(a["png"], b["png"])
            exact = hdr_diff["changed_channels"] == 0 and png_diff["changed_channels"] == 0
            check(a["ubo"] == b["ubo"], view + " " + first + "/" + second + " full UBO")
            check(np.array_equal(a["depth"], b["depth"]), view + " " + first + "/" + second + " depth")
            if strict:
                check(exact, view + " " + first + "/" + second + " HDR and PNG exact")
            pairs.append({"view": view, "a": first, "b": second, "strict_pair": strict,
                          "exact": exact, "hdr": hdr_diff, "png": png_diff})
    check(isinstance(report.get("failures"), list) and type(report.get("passed")) is bool
          and report["passed"] == (not report["failures"]), "runtime strict flag agrees with failures")
    # These are observations, not a mask proving every changed pixel belongs to Water.
    result = {"schema": "water_color_mips_independent_cpu_v1", "map": report.get("map"),
              "input": str(root), "report_sha256": sha(raw_report), "checks": checks,
              "failures": failures, "pairs": pairs, "runtime_failures": report.get("failures"),
              "runtime_strict_passed": report.get("passed") is True,
              "independent_checks_passed": not failures,
              "passed": not failures and report.get("passed") is True,
              "scope": "Frozen same-view observations; no material-ID mask, native equivalence or art acceptance claim."}
    out.mkdir(parents=True, exist_ok=False)
    (out / "audit.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n", encoding="utf8")
    print(json.dumps({"map": result["map"], "passed": result["passed"], "checks": len(checks),
                      "failures": failures, "runtime_failures": result["runtime_failures"],
                      "candidate_pairs": [p for p in pairs if not p["strict_pair"]]}, ensure_ascii=False, indent=2))
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ValueError, OSError, KeyError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(2)
