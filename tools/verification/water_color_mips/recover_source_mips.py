#!/usr/bin/env python3
"""Copy original cooked BC1 mip bytes into DDS containers in a fresh directory.

Source and project are read-only. No mip generation, image resampling, block
recompression, color conversion or channel flipping. Pillow is used only for
independent first-mip comparison, never to create the output texture.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import io
import json
import math
import struct
import sys
from pathlib import Path

from PIL import Image, ImageChops

REL = Path("Wandering_Sword/Content/JH/MapEditor/Environment/Ocean/Textures")
PARAMETERS = {
    "Coral_Reef_1_Texture": "coral_mask",
    **{f"Foam_{i}_Texture": f"foam_{i}" for i in range(1, 5)},
    **{f"Distortion_{i}_Texture": f"distortion_{i}" for i in range(1, 3)},
    **{f"Water_{i}_Texture": f"water_{i}" for i in range(1, 5)},
}


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def require(ok: bool, message: str) -> None:
    if not ok:
        raise ValueError(message)


def inside(path: Path, root: Path) -> bool:
    return path == root or root in path.parents


def source_file(root: Path, relative: Path) -> Path:
    path = (root / relative).resolve(strict=True)
    require(inside(path, root), f"Source file resolves outside its root: {path}")
    require(path.is_file(), f"Expected a source file: {path}")
    return path


def dds_header(width: int, height: int, mip_count: int, top_bytes: int) -> bytes:
    # DDSD_CAPS|HEIGHT|WIDTH|PIXELFORMAT|MIPMAPCOUNT|LINEARSIZE, legacy BC1.
    values = [124, 0x000A1007, height, width, top_bytes, 0, mip_count] + [0] * 11
    values += [32, 4, struct.unpack("<I", b"DXT1")[0], 0, 0, 0, 0, 0]
    values += [0x00401008, 0, 0, 0, 0]  # TEXTURE|COMPLEX|MIPMAP
    return b"DDS " + struct.pack("<31I", *values)


def compare_first_mip(dds: bytes, png_bytes: bytes) -> dict:
    with Image.open(io.BytesIO(dds)) as source_image, Image.open(io.BytesIO(png_bytes)) as png_image:
        decoded = source_image.convert("RGB")
        current = png_image.convert("RGB")
        require(decoded.size == current.size, "Source DDS and project PNG dimensions differ")
        delta = ImageChops.difference(decoded, current)
        histogram = delta.histogram()
        samples = decoded.width * decoded.height * 3
        absolute_error = sum((i % 256) * count for i, count in enumerate(histogram))
        maximum = max(end for start, end in delta.getextrema())
        return {"decoder": "Pillow DDS loader, RGB comparison", "width": decoded.width,
                "height": decoded.height, "maximum_8bit_error": maximum,
                "mean_8bit_error": absolute_error / samples,
                "byte_identical_rgb": decoded.tobytes() == current.tobytes()}


def prepare_texture(source_root: Path, project_root: Path, name: str, max_error: int) -> tuple[dict, bytes]:
    asset_path = source_file(source_root, Path("decoded") / REL / f"{name}.uasset.json")
    asset_bytes = asset_path.read_bytes()
    asset = json.loads(asset_bytes.decode("utf-8-sig"))
    exports = asset["Exports"]
    require(len(exports) > 0, f"No exports: {asset_path}")
    export = exports[0]
    props = {item["Name"]: item for item in export["Data"]}
    extras = base64.b64decode(export["Extras"], validate=True)
    require(len(extras) >= 40, f"Truncated texture extras: {name}")
    width, height, slices = struct.unpack_from("<III", extras, 24)
    name_length = struct.unpack_from("<i", extras, 36)[0]
    require(0 < name_length < 128 and 40 + name_length + 8 <= len(extras), f"Invalid native format: {name}")
    native_format = extras[40:40 + name_length].rstrip(b"\0").decode("ascii")
    require(native_format == "PF_DXT1", f"Expected PF_DXT1, got {native_format}: {name}")
    require(0 < width <= 16384 and 0 < height <= 16384 and slices == 1, f"Unsupported dimensions: {name}")
    pos = 40 + name_length
    first_mip, count = struct.unpack_from("<II", extras, pos)
    pos += 8
    require(first_mip == 0 and count == int(math.log2(max(width, height))) + 1, f"Incomplete source mip chain: {name}")
    ubulk_path = source_file(source_root, Path("extracted") / REL / f"{name}.ubulk")
    ubulk = ubulk_path.read_bytes()
    blocks, mips = [], []
    output_offset = 128
    for level in range(count):
        require(pos + 24 <= len(extras), f"Truncated mip descriptor: {name}/{level}")
        descriptor_offset = pos
        cooked, flags, elements, size, offset = struct.unpack_from("<IIIIq", extras, pos)
        pos += 24
        require(cooked == 1 and elements == size, f"Unsupported mip descriptor: {name}/{level}")
        if flags == 0x10501:
            require(0 <= offset <= len(ubulk) and size <= len(ubulk) - offset, f"External mip out of bounds: {name}/{level}")
            payload = ubulk[offset:offset + size]
            origin, source_offset = "ubulk", offset
        elif flags == 0x48:
            require(size <= len(extras) - pos, f"Inline mip out of bounds: {name}/{level}")
            payload = extras[pos:pos + size]
            origin, source_offset = "decoded Extras", pos
            pos += size
        else:
            raise ValueError(f"Unsupported bulk flags {flags:#x}: {name}/{level}")
        require(pos + 12 <= len(extras), f"Truncated storage dimensions: {name}/{level}")
        storage_width, storage_height, depth = struct.unpack_from("<III", extras, pos)
        pos += 12
        w, h = max(width >> level, 1), max(height >> level, 1)
        require((storage_width, storage_height, depth) == (max(w, 4), max(h, 4), 1), f"Invalid mip storage: {name}/{level}")
        require(len(payload) == size == max(1, (w + 3) // 4) * max(1, (h + 3) // 4) * 8, f"Invalid BC1 block length: {name}/{level}")
        blocks.append(payload)
        mips.append({"level": level, "width": w, "height": h, "bytes": size,
                     "source": origin, "source_offset": source_offset,
                     "descriptor_offset": descriptor_offset, "bulk_flags": hex(flags),
                     "source_sha256": sha(payload), "dds_offset": output_offset})
        output_offset += size
    dds = dds_header(width, height, count, len(blocks[0])) + b"".join(blocks)
    require(len(dds) == output_offset, f"DDS length mismatch: {name}")
    png_path = source_file(project_root, Path("assets/environment/textures") / f"{name}.png")
    png = png_path.read_bytes()
    comparison = compare_first_mip(dds, png)
    require(comparison["maximum_8bit_error"] <= max_error,
            f"Source/PNG mip0 error {comparison['maximum_8bit_error']} exceeds {max_error}: {name}")
    record = {"name": name, "parameter": PARAMETERS[name], "format": native_format,
              "dds_fourcc": "DXT1", "width": width, "height": height,
              "first_mip": first_mip, "mip_count": count, "bytes": len(dds),
              "sha256": sha(dds), "source_json": str(asset_path),
              "source_json_sha256": sha(asset_bytes), "source_ubulk": str(ubulk_path),
              "source_ubulk_sha256": sha(ubulk), "source_extras_sha256": sha(extras),
              "source_srgb_property_present": "SRGB" in props,
              "source_srgb_property_value": props.get("SRGB", {}).get("Value"),
              "baseline_png": str(png_path), "baseline_png_sha256": sha(png),
              "baseline_resource": f"res://assets/environment/textures/{name}.png",
              "mip0_independent_comparison": comparison, "mips": mips,
              "all_original_mip_bytes_preserved": True}
    return record, dds


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-root", type=Path, required=True, help="Root containing decoded/ and extracted/ original assets")
    parser.add_argument("--project-root", type=Path, required=True, help="Read-only Godot project root containing the existing PNGs")
    parser.add_argument("--output-dir", type=Path, required=True, help="New output directory outside both input roots; must not exist")
    parser.add_argument("--textures", nargs="+", choices=list(PARAMETERS), default=list(PARAMETERS))
    parser.add_argument("--max-mip0-error", type=int, default=0, help="Explicit allowed Pillow RGB rounding difference, default 0")
    args = parser.parse_args(argv)
    source_root = args.source_root.resolve(strict=True)
    project_root = args.project_root.resolve(strict=True)
    output = args.output_dir.resolve()
    require(source_root.is_dir() and project_root.is_dir(), "Input roots must be directories")
    require(not output.exists(), f"Output directory must be new: {output}")
    require(not inside(output, source_root) and not inside(output, project_root), "Output must be outside both read-only input roots")
    require(not inside(source_root, output) and not inside(project_root, output), "Output must not contain either input root")
    require(0 <= args.max_mip0_error <= 2, "Allowed mip0 error must be between 0 and 2")
    require(len(args.textures) == len(set(args.textures)), "Duplicate texture names are not allowed")

    # Validate all sources before creating any output directory.
    prepared = [prepare_texture(source_root, project_root, name, args.max_mip0_error) for name in args.textures]
    output.mkdir(parents=True, exist_ok=False)
    texture_dir = output / "assets/environment/textures"
    texture_dir.mkdir(parents=True)
    records = []
    for record, dds in prepared:
        target = texture_dir / f"{record['name']}_native.dds"
        with target.open("xb") as handle:
            handle.write(dds)
        saved = target.read_bytes()
        require(saved == dds, f"DDS verification failed: {target}")
        for mip in record["mips"]:
            block = saved[mip["dds_offset"]:mip["dds_offset"] + mip["bytes"]]
            require(sha(block) == mip["source_sha256"], f"Saved mip changed: {target}/{mip['level']}")
            mip["dds_sha256"] = sha(block)
            mip["byte_identical"] = True
        record.update(output=str(target), candidate_relative_path=target.relative_to(output).as_posix())
        records.append(record)
    manifest = {"schema": "water_color_source_mips_v1", "source_root": str(source_root),
                "project_root": str(project_root), "output_dir": str(output),
                "tool_sha256": sha(Path(__file__).read_bytes()), "texture_count": len(records),
                "total_dds_bytes": sum(row["bytes"] for row in records),
                "max_mip0_error_allowed": args.max_mip0_error, "textures": records,
                "no_generated_mips": True, "no_resampling": True, "no_recompression": True,
                "no_color_conversion": True, "no_channel_flip": True,
                "source_and_project_read_only": True, "normal_textures_untouched": True,
                "gpu_validated": False,
                "limits": ["The tool packages source blocks and verifies bytes; it does not install or run Godot.",
                           "DDS DXT1 does not encode the shader color-space choice; preserve the existing source_color hint.",
                           "Mip availability does not prove runtime LOD selection or visual improvement."]}
    with (output / "manifest.json").open("x", encoding="utf8") as handle:
        json.dump(manifest, handle, ensure_ascii=False, indent=2)
        handle.write("\n")
    print(json.dumps({"output_dir": str(output), "textures": len(records),
                      "bytes": manifest["total_dds_bytes"], "all_mips_byte_identical": True,
                      "gpu_validated": False}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ValueError, OSError, KeyError, struct.error) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(1)
