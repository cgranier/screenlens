#!/usr/bin/env python3
"""Run Tesseract OCR on a screenshot or cropped region and emit word boxes or plain text."""

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.parse

MAX_WORDS = 3000
MAX_TEXT_CHARS = 32000
MAX_CODES = 12
MIN_CONF = 20.0
MAX_FULLSCREEN_OCR_DIM = 1440
_ZBAR_POINT_RE = re.compile(r"([+-]?\d+),([+-]?\d+)")


def _tesseract_env() -> dict[str, str]:
    """Pin Tesseract OpenMP threads to 1 to avoid multi-thread spinlock/timeout hangs on Linux."""
    env = os.environ.copy()
    env["OMP_THREAD_LIMIT"] = "1"
    return env


def _read_png_dimensions(data_or_path: bytes | str) -> tuple[int, int]:
    import struct
    if isinstance(data_or_path, bytes):
        header = data_or_path[:24]
    else:
        with open(data_or_path, "rb") as f:
            header = f.read(24)
    if len(header) < 24 or header[:8] != b"\x89PNG\r\n\x1a\n":
        return 0, 0
    w, h = struct.unpack(">II", header[16:24])
    return int(w), int(h)


def is_safe_web_url(value: str) -> bool:
    raw = str(value or "").strip()
    if not raw or len(raw) > 2048:
        return False
    if any(ch.isspace() or ord(ch) < 32 for ch in raw):
        return False
    try:
        parsed = urllib.parse.urlparse(raw)
    except ValueError:
        return False
    return parsed.scheme.lower() in ("http", "https") and bool(parsed.netloc) and "." in parsed.netloc


def parse_zbar_polygon_output(output: str) -> list[dict]:
    codes: list[dict] = []
    seen: set[tuple[str, int, int]] = set()
    for raw_line in (output or "").splitlines():
        line = raw_line.strip()
        if not line:
            continue
        parts = line.split(":", 2)
        if len(parts) < 3:
            continue
        code_type = parts[0].strip()
        poly_spec = parts[1].strip()
        payload = parts[2].strip()
        if not payload:
            continue
        pts = [(int(x), int(y)) for x, y in _ZBAR_POINT_RE.findall(poly_spec)]
        if pts:
            xs = [p[0] for p in pts]
            ys = [p[1] for p in pts]
            x, y = max(0, min(xs)), max(0, min(ys))
            w, h = max(1, max(xs) - x), max(1, max(ys) - y)
        else:
            x, y, w, h = 0, 0, 0, 0
        dedupe_key = (payload, x, y)
        if dedupe_key in seen:
            continue
        seen.add(dedupe_key)
        codes.append(
            {
                "type": code_type[:40],
                "data": payload[:2048],
                "isUrl": is_safe_web_url(payload),
                "x": x,
                "y": y,
                "w": w,
                "h": h,
            }
        )
        if len(codes) >= MAX_CODES:
            break
    return codes


def scan_barcodes(image_path: str) -> list[dict]:
    zbar = shutil.which("zbarimg")
    if not zbar or not image_path or not os.path.isfile(image_path):
        return []
    try:
        proc = subprocess.run(
            [zbar, "--quiet", "--nodbus", "--polygon", image_path],
            capture_output=True,
            text=True,
            timeout=3,
        )
    except (OSError, subprocess.TimeoutExpired):
        return []
    # zbarimg returns 0 on match and 4 when no barcodes are found.
    if proc.returncode not in (0, 4):
        return []
    return parse_zbar_polygon_output(proc.stdout)


def parse_crop(spec: str) -> tuple[int, int, int, int]:
    parts = [int(p.strip()) for p in spec.split(",")]
    if len(parts) != 4 or parts[2] <= 0 or parts[3] <= 0:
        raise ValueError(f"invalid crop spec: {spec}")
    return parts[0], parts[1], parts[2], parts[3]


def parse_tsv(tsv_text: str) -> list[dict]:
    words: list[dict] = []
    lines = tsv_text.splitlines()
    if len(lines) <= 1:
        return words

    for line in lines[1:]:
        cols = line.split("\t")
        if len(cols) < 12:
            continue
        if cols[0] != "5":  # Word level only.
            continue
        text = cols[11].strip()
        if not text:
            continue
        try:
            conf = float(cols[10])
            x = int(cols[6])
            y = int(cols[7])
            w = int(cols[8])
            h = int(cols[9])
            block = int(cols[2])
            par = int(cols[3])
            line_num = int(cols[4])
        except ValueError:
            continue
        if conf < MIN_CONF or w <= 0 or h <= 0:
            continue
        words.append(
            {
                "text": text[:200],
                "x": x,
                "y": y,
                "w": w,
                "h": h,
                "block": block,
                "par": par,
                "line": line_num,
                "conf": round(conf, 1),
            }
        )
        if len(words) >= MAX_WORDS:
            break
    return words


def is_dark_region(image_path: str, crop: tuple[int, int, int, int] | None = None) -> bool:
    """Fast luminance probe (<30ms) to detect dark-mode backgrounds for OCR negation."""
    cmd = ["magick", image_path]
    if crop is not None:
        x, y, w, h = crop
        cmd.extend(["-crop", f"{w}x{h}+{x}+{y}", "+repage"])
    cmd.extend(["-resize", "64x64!", "-colorspace", "Gray", "-format", "%[fx:mean]", "info:"])
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=5)
        if proc.returncode == 0 and proc.stdout.strip():
            return float(proc.stdout.strip()) < 0.5
    except (OSError, ValueError, subprocess.TimeoutExpired):
        pass
    return False


def cropped_png_bytes(
    image_path: str,
    crop: tuple[int, int, int, int],
    upscale: bool = False,
    enhance: bool = False,
) -> bytes:
    x, y, w, h = crop
    geometry = f"{w}x{h}+{x}+{y}"
    cmd = ["magick", image_path, "-crop", geometry, "+repage"]
    if enhance:
        dark = is_dark_region(image_path, crop)
        cmd.extend(["-colorspace", "Gray"])
        if dark:
            cmd.append("-negate")
        max_side = max(w, h)
        if upscale or max_side <= 1200:
            cmd.extend(["-resize", "200%", "-gaussian-blur", "0x0.6"])
        elif max_side <= 1800:
            cmd.extend(["-resize", "150%", "-gaussian-blur", "0x0.5"])
        cmd.extend(["-normalize", "-bordercolor", "white", "-border", "16"])
    elif upscale:
        cmd.extend(["-resize", "200%"])
    cmd.append("png:-")
    proc = subprocess.run(cmd, capture_output=True, timeout=12)
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.decode("utf-8", "replace").strip() or "magick crop failed")
    return proc.stdout


def run_tesseract_text(tess_input: str, input_bytes: bytes | None, langs: str, psm: str) -> str:
    cmd = [
        "tesseract",
        tess_input,
        "stdout",
        "--oem",
        "1",
        "--psm",
        psm,
        "-l",
        langs,
        "--dpi",
        "300",
        "-c",
        "preserve_interword_spaces=1",
    ]
    proc = subprocess.run(cmd, input=input_bytes, capture_output=True, env=_tesseract_env(), timeout=20)
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", "replace").strip() or "tesseract failed"
        raise RuntimeError(err)
    return proc.stdout.decode("utf-8", "replace").strip()[:MAX_TEXT_CHARS]


def extract_text_with_fallbacks(
    image_path: str,
    crop_tuple: tuple[int, int, int, int] | None,
    langs: str,
) -> str:
    if crop_tuple is None:
        dark = is_dark_region(image_path, None)
        if dark:
            cmd = ["magick", image_path, "-colorspace", "Gray", "-negate", "-normalize", "png:-"]
            proc = subprocess.run(cmd, capture_output=True, timeout=12)
            if proc.returncode == 0 and proc.stdout:
                return run_tesseract_text("stdin", proc.stdout, langs, "3")
        return run_tesseract_text(image_path, None, langs, "3")

    enhanced_bytes = cropped_png_bytes(image_path, crop_tuple, enhance=True)
    for psm in ("6", "11"):
        text = run_tesseract_text("stdin", enhanced_bytes, langs, psm)
        if text:
            return text
    return ""


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("image")
    parser.add_argument("--crop", action="append", default=[], help="x,y,w,h in image pixels (repeatable)")
    parser.add_argument("--text-only", action="store_true")
    parser.add_argument("--copy", action="store_true")
    args = parser.parse_args()

    if not os.path.isfile(args.image):
        print(json.dumps({"ok": False, "error": "image file not found"}), flush=True)
        return 1

    langs = os.environ.get("OMARCHY_OCR_LANGS", "")
    if not langs:
        try:
            sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
            from config import load_config as load_sl_config

            cfg_langs = load_sl_config().get("ocrLanguages") or ["eng"]
            langs = "+".join(cfg_langs)
        except Exception:
            langs = "eng"
    langs = langs or "eng"

    try:
        crop_specs = [c for c in (args.crop or []) if str(c or "").strip()]
        crop_tuples = [parse_crop(c) for c in crop_specs]
        crop_tuple = crop_tuples[0] if crop_tuples else None

        if args.text_only:
            if len(crop_tuples) > 1:
                parts: list[str] = []
                for idx, ct in enumerate(crop_tuples[:6]):
                    chunk = extract_text_with_fallbacks(args.image, ct, langs)
                    if chunk:
                        parts.append(f"#{idx + 1}\n{chunk}")
                text = "\n\n".join(parts)[:MAX_TEXT_CHARS]
            else:
                text = extract_text_with_fallbacks(args.image, crop_tuple, langs)
            if args.copy and text:
                try:
                    # Detach stdio so wl-copy's forked Wayland clipboard daemon
                    # never holds stdout open or fails JSON extraction output.
                    subprocess.run(
                        ["wl-copy"],
                        input=text.encode("utf-8"),
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                        timeout=5,
                        check=False,
                    )
                except Exception:
                    pass
            print(json.dumps({"ok": True, "text": text}), flush=True)
            return 0

        scale_x = 1.0
        scale_y = 1.0
        if crop_tuple:
            input_bytes = cropped_png_bytes(args.image, crop_tuple, enhance=False)
            tess_input = "stdin"
        else:
            orig_w, orig_h = _read_png_dimensions(args.image)
            dark = is_dark_region(args.image, None)
            needs_resize = orig_w > MAX_FULLSCREEN_OCR_DIM or orig_h > MAX_FULLSCREEN_OCR_DIM
            if dark or needs_resize:
                prep_cmd = ["magick", args.image]
                if dark:
                    prep_cmd.extend(["-colorspace", "Gray", "-negate"])
                if needs_resize:
                    prep_cmd.extend(["-resize", f"{MAX_FULLSCREEN_OCR_DIM}x{MAX_FULLSCREEN_OCR_DIM}>"])
                prep_cmd.append("png:-")
                res_proc = subprocess.run(prep_cmd, capture_output=True, timeout=12)
                if res_proc.returncode == 0 and res_proc.stdout:
                    scaled_w, scaled_h = _read_png_dimensions(res_proc.stdout)
                    if scaled_w > 0 and scaled_h > 0 and orig_w > 0 and orig_h > 0:
                        scale_x = orig_w / float(scaled_w)
                        scale_y = orig_h / float(scaled_h)
                        input_bytes = res_proc.stdout
                        tess_input = "stdin"
                    else:
                        input_bytes = None
                        tess_input = args.image
                else:
                    input_bytes = None
                    tess_input = args.image
            else:
                input_bytes = None
                tess_input = args.image

        cmd = [
            "tesseract",
            tess_input,
            "stdout",
            "--oem",
            "1",
            "--psm",
            "3",
            "-l",
            langs,
            "--dpi",
            "300",
            "tsv",
        ]
        proc = subprocess.run(cmd, input=input_bytes, capture_output=True, env=_tesseract_env(), timeout=30)
        if proc.returncode != 0:
            err = proc.stderr.decode("utf-8", "replace").strip() or "tesseract failed"
            print(json.dumps({"ok": False, "error": err}), flush=True)
            return 1
        tsv = proc.stdout.decode("utf-8", "replace")
        words = parse_tsv(tsv)
        if scale_x != 1.0 or scale_y != 1.0:
            for w in words:
                w["x"] = int(round(w["x"] * scale_x))
                w["y"] = int(round(w["y"] * scale_y))
                w["w"] = max(1, int(round(w["w"] * scale_x)))
                w["h"] = max(1, int(round(w["h"] * scale_y)))
        codes = scan_barcodes(args.image) if not crop_tuple else []
        print(json.dumps({"ok": True, "words": words, "codes": codes}), flush=True)
        return 0
    except Exception as exc:
        print(json.dumps({"ok": False, "error": str(exc)}), flush=True)
        return 1


if __name__ == "__main__":
    sys.exit(main())
