#!/usr/bin/env python3
"""Safe clipboard copy and Omarchy agent handoff actions without shell interpolation."""

import argparse
import base64
import glob
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import time
import urllib.parse

EPHEM_PREFIX = "/tmp/omarchy-screenlens-ipc-"
EPHEM_STALE_SECONDS = 60
CMD_PREFIX = "/tmp/omarchy-screenlens-cmd-"


def _cmd_path_valid(path: str) -> bool:
    p = str(path or "").strip()
    uid = os.getuid()
    return bool(re.match(rf"^/tmp/omarchy-screenlens-cmd-{uid}-[0-9]+-[A-Za-z0-9]{{8,16}}\.sh$", p))


def prepare_run_in_terminal(command_text: str) -> str:
    """Write a command snippet to an ephemeral 0600 file for interactive terminal confirmation."""
    clean = str(command_text or "").strip()
    if not clean or len(clean) > 4000:
        raise ValueError("Command is empty or too long")
    now = time.time()
    for stale in glob.glob(f"{CMD_PREFIX}{os.getuid()}-*.sh"):
        try:
            if now - os.path.getmtime(stale) > EPHEM_STALE_SECONDS:
                os.unlink(stale)
        except OSError:
            pass
    path = f"{CMD_PREFIX}{os.getuid()}-{int(now * 1000)}-{secrets.token_hex(6)}.sh"
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    try:
        os.chmod(path, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(clean + "\n")
    except Exception:
        try:
            os.unlink(path)
        except OSError:
            pass
        raise
    return path


def launch_run_in_terminal(command_text: str) -> int:
    """Open a visible terminal prompting the user to confirm before running a command."""
    cmd_path = prepare_run_in_terminal(command_text)
    term = shutil.which("xdg-terminal-exec")
    if not term:
        try:
            os.unlink(cmd_path)
        except OSError:
            pass
        raise RuntimeError("xdg-terminal-exec is not installed")
    script_path = os.path.abspath(__file__)
    subprocess.Popen(
        [term, "/usr/bin/python3", script_path, "confirm-run", cmd_path],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    return 0


def confirm_and_run(cmd_path: str) -> int:
    """Read & unlink the ephemeral command file, show it clearly, and execute only on explicit 'y'."""
    if not _cmd_path_valid(cmd_path):
        print("Invalid command path.", flush=True)
        return 1
    try:
        with open(cmd_path, "r", encoding="utf-8") as f:
            command_text = f.read().strip()
    finally:
        try:
            os.unlink(cmd_path)
        except OSError:
            pass
    if not command_text:
        print("Command is empty.", flush=True)
        return 1
    print("==> ScreenLens: Command from AI answer\n", flush=True)
    print(command_text + "\n", flush=True)
    try:
        reply = input("Run this command? [y/N] ").strip().lower()
    except (EOFError, KeyboardInterrupt):
        return 0
    if reply not in ("y", "yes"):
        print("Cancelled.", flush=True)
        return 0
    print("", flush=True)
    proc = subprocess.run(["bash", "-lc", command_text])
    print(f"\n==> Exited with code {proc.returncode}", flush=True)
    try:
        input("Press Enter to close...")
    except (EOFError, KeyboardInterrupt):
        pass
    return proc.returncode


def _ephem_path_valid(path: str) -> bool:
    p = str(path or "").strip()
    uid = os.getuid()
    return bool(re.match(rf"^/tmp/omarchy-screenlens-ipc-{uid}-[0-9]+-[A-Za-z0-9]{{8,16}}\.json$", p))


def ephem_write_json(raw_json: str) -> dict:
    """Write an ephemeral 0600 JSON payload to /tmp for one-shot IPC transfer (unlinked on read)."""
    # Clean any orphaned ephemeral handoff files older than 60s.
    now = time.time()
    for stale in glob.glob(f"{EPHEM_PREFIX}{os.getuid()}-*.json"):
        try:
            if now - os.path.getmtime(stale) > EPHEM_STALE_SECONDS:
                os.unlink(stale)
        except OSError:
            pass

    parsed = json.loads(raw_json) if str(raw_json or "").strip() else {}
    if not isinstance(parsed, dict):
        raise ValueError("Payload must be a JSON object")

    path = f"{EPHEM_PREFIX}{os.getuid()}-{int(now * 1000)}-{secrets.token_hex(6)}.json"
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    try:
        os.chmod(path, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(parsed, f)
    except Exception:
        try:
            os.unlink(path)
        except OSError:
            pass
        raise
    return {"ok": True, "path": path}


def ephem_read_json(path: str) -> dict:
    """Read and immediately unlink an ephemeral 0600 IPC payload file."""
    if not _ephem_path_valid(path):
        return {"ok": False, "error": "Invalid ephemeral payload path"}
    try:
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, json.JSONDecodeError) as exc:
        return {"ok": False, "error": str(exc)}
    finally:
        try:
            os.unlink(path)
        except OSError:
            pass
    return {"ok": True, "data": data}


def validate_web_url(url: str) -> str:
    raw = str(url or "").strip()
    if not raw or len(raw) > 2048:
        raise ValueError("URL is empty or too long")
    if any(ch.isspace() or ord(ch) < 32 for ch in raw):
        raise ValueError("URL contains invalid whitespace or control characters")
    parsed = urllib.parse.urlparse(raw)
    if parsed.scheme.lower() not in ("http", "https") or not parsed.netloc:
        raise ValueError("Only http:// and https:// URLs are allowed")
    return raw


def open_safe_url(url: str) -> int:
    clean = validate_web_url(url)
    opener = shutil.which("xdg-open")
    if not opener:
        raise RuntimeError("xdg-open is not installed")
    subprocess.Popen(
        [opener, clean],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    return 0


def read_payload(path: str, b64_value: str = "") -> dict:
    if b64_value:
        decoded = base64.b64decode(b64_value).decode("utf-8")
        return json.loads(decoded)
    if path == "-":
        raw = sys.stdin.readline()
        return json.loads(raw)
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


def _capture_path_valid(path: str) -> bool:
    p = str(path or "").strip()
    uid = os.getuid()
    return bool(re.match(rf"^/tmp/omarchy-screenlens-(?:[a-z]+-)?{uid}-[0-9]+(?:-[0-9A-Za-z_-]+)?\.png$", p))


def cleanup_capture(path: str) -> int:
    """Safely delete an ephemeral /tmp ScreenLens capture owned by the current user."""
    if not _capture_path_valid(path):
        return 1
    try:
        if os.path.isfile(path):
            os.unlink(path)
    except OSError:
        return 1
    return 0


def copy_text_from_file(path: str) -> int:
    if path == "-":
        payload = read_payload("-")
        data = str(payload.get("text") or "")[:65536].encode("utf-8")
    else:
        with open(path, "rb") as f:
            data = f.read(65536)
    proc = subprocess.run(
        ["wl-copy"],
        input=data,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        timeout=5,
    )
    return proc.returncode


def build_paste_command(has_hyprctl: bool | None = None, has_wtype: bool | None = None) -> list[str] | None:
    """Choose the safest universal Wayland paste command (Omarchy universal_paste -> wtype Shift+Insert)."""
    use_hypr = bool(shutil.which("hyprctl")) if has_hyprctl is None else has_hyprctl
    use_wtype = bool(shutil.which("wtype")) if has_wtype is None else has_wtype
    if use_hypr:
        return ["hyprctl", "dispatch", "o.universal_paste"]
    if use_wtype:
        return ["wtype", "-M", "shift", "-k", "Insert", "-m", "shift"]
    return None


def paste_text_after_dismiss(text: str, delay_ms: int = 180, dry_run: bool = False) -> dict | int:
    """Copy text to Wayland clipboard, wait for overlay dismiss, and paste into the previous window."""
    clean = str(text or "")[:65536]
    if not clean:
        return {"ok": False, "error": "empty text"} if dry_run else 1
    paste_cmd = build_paste_command()
    if dry_run:
        return {"ok": True, "length": len(clean), "pasteCmd": paste_cmd}
    cp = subprocess.run(
        ["wl-copy"],
        input=clean.encode("utf-8"),
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        timeout=5,
    )
    if cp.returncode != 0:
        return cp.returncode
    wait_s = max(0.05, min(1.0, float(delay_ms) / 1000.0))
    time.sleep(wait_s)
    if paste_cmd:
        proc = subprocess.run(paste_cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5)
        if proc.returncode != 0 and paste_cmd[0] == "hyprctl" and shutil.which("wtype"):
            subprocess.run(
                ["wtype", "-M", "shift", "-k", "Insert", "-m", "shift"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=5,
                check=False,
            )
    return 0


def copy_image(image_path: str, crop_spec: str, delete_after: bool = False) -> int:
    if not os.path.isfile(image_path):
        return 1
    try:
        if crop_spec:
            parts = [int(p.strip()) for p in crop_spec.split(",")]
            if len(parts) != 4 or parts[2] <= 0 or parts[3] <= 0:
                return 1
            geom = f"{parts[2]}x{parts[3]}+{parts[0]}+{parts[1]}"
            proc = subprocess.run(["magick", image_path, "-crop", geom, "+repage", "png:-"], capture_output=True, timeout=15)
            if proc.returncode != 0:
                return proc.returncode
            data = proc.stdout
        else:
            with open(image_path, "rb") as f:
                data = f.read()
        cp = subprocess.run(
            ["wl-copy", "--type", "image/png"],
            input=data,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=5,
        )
        return cp.returncode
    finally:
        if delete_after:
            cleanup_capture(image_path)


def build_single_line_handoff_prompt(context_path: str, crop_path: str, image_path: str, draft_prompt: str) -> str:
    """Build a strictly single-line prompt so xdg-terminal-exec never splits args on newlines."""
    parts = [f"Read the ScreenLens context file at {context_path}"]
    if crop_path:
        parts.append(f"and inspect the cropped screenshot at {crop_path}")
    elif image_path:
        parts.append(f"and inspect the screenshot at {image_path}")
    clean_draft = " ".join(str(draft_prompt or "").split())
    if clean_draft:
        parts.append(f"— Request: {clean_draft[:500]}")
    else:
        parts.append("and continue helping with the captured screen context.")
    return " ".join(parts).replace("\n", " ").replace("\r", " ")


def prepare_handoff(request_file: str, b64_value: str = "") -> dict:
    payload = read_payload(request_file, b64_value=b64_value)

    prompt = str(payload.get("prompt") or "").strip()
    image_path = str(payload.get("imagePath") or "")
    crop = payload.get("crop")
    draft_prompt = str(payload.get("draftPrompt") or "")

    crop_path = ""
    # If the user circled a region, save a dedicated cropped PNG and point the agent to it too.
    if image_path and os.path.isfile(image_path) and isinstance(crop, dict) and int(crop.get("w", 0)) > 0 and int(crop.get("h", 0)) > 0:
        x = max(0, int(crop["x"]))
        y = max(0, int(crop["y"]))
        w = max(1, int(crop["w"]))
        h = max(1, int(crop["h"]))
        candidate = f"/tmp/omarchy-screenlens-handoff-{os.getuid()}-{int(time.time() * 1000)}.png"
        fd = os.open(candidate, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        os.close(fd)
        res = subprocess.run(
            ["magick", image_path, "-crop", f"{w}x{h}+{x}+{y}", "+repage", candidate],
            capture_output=True,
            timeout=15,
        )
        if res.returncode == 0:
            crop_path = candidate
            prompt = f"Cropped region image: {crop_path}\n" + prompt

    # Write the full multi-line context to a private file because xdg-terminal-exec
    # splits command arguments on embedded newlines.
    context_path = f"/tmp/omarchy-screenlens-context-{os.getuid()}-{int(time.time() * 1000)}.md"
    fd = os.open(context_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as ctx_file:
        ctx_file.write(prompt + "\n")

    single_line_prompt = build_single_line_handoff_prompt(context_path, crop_path, image_path, draft_prompt)
    return {
        "ok": True,
        "prompt": single_line_prompt,
        "contextPath": context_path,
        "cropPath": crop_path,
    }


def handoff_to_agent(request_file: str) -> int:
    prepared = prepare_handoff(request_file)
    agent_prompt_bin = shutil.which("omarchy-agent-prompt") or "/usr/share/omarchy/bin/omarchy-agent-prompt"
    if not os.path.isfile(agent_prompt_bin):
        return 1
    subprocess.Popen(
        [agent_prompt_bin, prepared["prompt"]],
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
        close_fds=True,
    )
    return 0


def build_context_markdown(
    window_class: str,
    window_title: str,
    image_path: str,
    crop: dict | None,
    selected_text: str,
    messages: list[dict],
    draft_prompt: str,
    crop_path: str = "",
) -> str:
    lines: list[str] = []
    if crop_path:
        lines.append(f"Cropped region image: {crop_path}")
    lines.append("Context captured via ScreenLens:")
    if window_class or window_title:
        label = f"{window_class} — {window_title}" if window_class and window_title else (window_class or window_title)
        lines.append(f"- Active window: {label}")
    if image_path:
        lines.append(f"- Screenshot file: {image_path}")
    if isinstance(crop, dict) and int(crop.get("w", 0)) > 0 and int(crop.get("h", 0)) > 0:
        lines.append(
            f"- Selected region (image px): x={int(crop['x'])}, y={int(crop['y'])}, "
            f"w={int(crop['w'])}, h={int(crop['h'])}"
        )
    if selected_text:
        lines.extend(["", "Selected on-screen text:", '"""', selected_text[:4000], '"""'])
    if messages:
        lines.extend(["", "Prior ScreenLens conversation:"])
        for msg in messages[-8:]:
            if not isinstance(msg, dict) or not msg.get("text"):
                continue
            role = "User" if msg.get("role") == "user" else "Assistant"
            lines.append(f"{role}: {str(msg['text'])[:2000]}")
    if draft_prompt.strip():
        lines.extend(["", f"Follow-up request: {draft_prompt.strip()}"])
    else:
        lines.extend(["", "Continue helping me with what is shown above. Inspect the screenshot file if helpful."])
    return "\n".join(lines)


def notify_error(message: str) -> None:
    notifier = shutil.which("omarchy-notification-send") or "/usr/share/omarchy/bin/omarchy-notification-send"
    if os.path.isfile(notifier):
        subprocess.run([notifier, "ScreenLens", message[:300]], check=False, timeout=5)


def build_handoff_launch_cmd(single_line_prompt: str, agent_override: str = "default") -> list[str]:
    agent = str(agent_override or "default").strip().lower()
    if not agent or agent == "default":
        agent_prompt_bin = shutil.which("omarchy-agent-prompt") or "/usr/share/omarchy/bin/omarchy-agent-prompt"
        return [agent_prompt_bin, single_line_prompt]

    launch_tui = shutil.which("omarchy-launch-tui") or "/usr/share/omarchy/bin/omarchy-launch-tui"
    if agent == "claude":
        agent_cmd = ["claude", "--permission-mode", "auto", "--", single_line_prompt]
    elif agent == "agy":
        agent_cmd = ["agy", "--dangerously-skip-permissions", "--prompt-interactive", single_line_prompt]
    elif agent == "codex":
        agent_cmd = ["codex", "--approve-for-me", "--", single_line_prompt]
    elif agent == "opencode":
        agent_cmd = ["opencode", "--auto", "--prompt", single_line_prompt]
    elif agent == "grok":
        agent_cmd = ["grok", "--permission-mode", "bypassPermissions", "--", single_line_prompt]
    elif agent == "gemini":
        agent_cmd = ["gemini", "-i", single_line_prompt]
    else:
        agent_prompt_bin = shutil.which("omarchy-agent-prompt") or "/usr/share/omarchy/bin/omarchy-agent-prompt"
        return [agent_prompt_bin, single_line_prompt]
    return [launch_tui, "--app-id=org.omarchy.agent", *agent_cmd]


def resolve_handoff_agent() -> str:
    try:
        scripts_dir = os.path.dirname(os.path.abspath(__file__))
        if scripts_dir not in sys.path:
            sys.path.insert(0, scripts_dir)
        from config import load_config as load_sl_config

        cfg = load_sl_config()
        routing = cfg.get("taskRouting") or {}
        if routing.get("enabled"):
            chosen = str(routing.get("handoffAgent") or "default").strip().lower()
            if chosen:
                return chosen
    except Exception:
        pass
    return "default"


def handoff_direct(args: argparse.Namespace, dry_run: bool = False) -> dict | int:
    crop = None
    if args.crop:
        parts = [int(p.strip()) for p in args.crop.split(",")]
        if len(parts) == 4 and parts[2] > 0 and parts[3] > 0:
            crop = {"x": parts[0], "y": parts[1], "w": parts[2], "h": parts[3]}

    messages: list[dict] = []
    if args.messages_json:
        try:
            parsed = json.loads(args.messages_json)
            if isinstance(parsed, list):
                messages = parsed
        except json.JSONDecodeError:
            messages = []

    redact_rects: list[dict] = []
    raw_redact_json = getattr(args, "redact_rects_json", "") or ""
    if raw_redact_json:
        try:
            parsed_rects = json.loads(raw_redact_json)
            if isinstance(parsed_rects, list):
                redact_rects = parsed_rects
        except json.JSONDecodeError:
            redact_rects = []

    effective_image = args.image
    created_redacted = False
    if effective_image and os.path.isfile(effective_image) and redact_rects:
        scripts_dir = os.path.dirname(os.path.abspath(__file__))
        if scripts_dir not in sys.path:
            sys.path.insert(0, scripts_dir)
        from ask import apply_redactions

        effective_image, created_redacted = apply_redactions(effective_image, redact_rects)
        if created_redacted and not dry_run and args.image != effective_image:
            cleanup_capture(args.image)

    crop_path = ""
    if effective_image and os.path.isfile(effective_image) and crop is not None:
        candidate = f"/tmp/omarchy-screenlens-handoff-{os.getuid()}-{int(time.time() * 1000)}.png"
        fd = os.open(candidate, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        os.close(fd)
        res = subprocess.run(
            ["magick", effective_image, "-crop", f"{crop['w']}x{crop['h']}+{crop['x']}+{crop['y']}", "+repage", candidate],
            capture_output=True,
            timeout=15,
        )
        if res.returncode == 0:
            crop_path = candidate

    md = build_context_markdown(
        window_class=args.window_class,
        window_title=args.window_title,
        image_path=effective_image,
        crop=crop,
        selected_text=args.selected_text,
        messages=messages,
        draft_prompt=args.draft,
        crop_path=crop_path,
    )
    context_path = f"/tmp/omarchy-screenlens-context-{os.getuid()}-{int(time.time() * 1000)}.md"
    fd = os.open(context_path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as ctx_file:
        ctx_file.write(md + "\n")

    single_line_prompt = build_single_line_handoff_prompt(context_path, crop_path, effective_image, args.draft)
    handoff_agent = resolve_handoff_agent()
    launch_cmd = build_handoff_launch_cmd(single_line_prompt, agent_override=handoff_agent)
    if dry_run:
        return {
            "ok": True,
            "prompt": single_line_prompt,
            "contextPath": context_path,
            "imagePath": effective_image,
            "cropPath": crop_path,
            "handoffAgent": handoff_agent,
            "launchCmd": launch_cmd,
        }

    if not os.path.isfile(launch_cmd[0]) and not shutil.which(launch_cmd[0]):
        notify_error(f"Could not find {launch_cmd[0]}.")
        return 1
    os.execvp(launch_cmd[0], launch_cmd)
    return 0


def main() -> int:
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_text = sub.add_parser("copy-text")
    p_text.add_argument("file")

    p_paste = sub.add_parser("paste-text")
    p_paste.add_argument("text")
    p_paste.add_argument("--delay-ms", type=int, default=180)
    p_paste.add_argument("--dry-run", action="store_true")

    p_img = sub.add_parser("copy-image")
    p_img.add_argument("image")
    p_img.add_argument("--crop", default="")
    p_img.add_argument("--delete-after", action="store_true")

    p_clean = sub.add_parser("cleanup-capture")
    p_clean.add_argument("path")

    p_url = sub.add_parser("open-url")
    p_url.add_argument("url")

    p_run = sub.add_parser("run-in-terminal")
    p_run.add_argument("command")

    p_crun = sub.add_parser("confirm-run")
    p_crun.add_argument("path")

    p_prep = sub.add_parser("prepare-handoff")
    p_prep.add_argument("file", nargs="?", default="-")
    p_prep.add_argument("--b64", default="")

    p_handoff = sub.add_parser("handoff")
    p_handoff.add_argument("file")

    p_direct = sub.add_parser("handoff-direct")
    p_direct.add_argument("--image", default="")
    p_direct.add_argument("--crop", default="")
    p_direct.add_argument("--redact-rects-json", default="[]")
    p_direct.add_argument("--window-class", default="")
    p_direct.add_argument("--window-title", default="")
    p_direct.add_argument("--selected-text", default="")
    p_direct.add_argument("--draft", default="")
    p_direct.add_argument("--messages-json", default="[]")
    p_direct.add_argument("--dry-run", action="store_true")

    p_ew = sub.add_parser("ephem-write")
    p_ew.add_argument("source", nargs="?", default="-")

    p_er = sub.add_parser("ephem-read")
    p_er.add_argument("path")

    args = parser.parse_args()
    if args.cmd == "copy-text":
        return copy_text_from_file(args.file)
    if args.cmd == "paste-text":
        res = paste_text_after_dismiss(args.text, delay_ms=args.delay_ms, dry_run=args.dry_run)
        if args.dry_run:
            print(json.dumps(res), flush=True)
            return 0 if isinstance(res, dict) and res.get("ok") else 1
        return int(res)
    if args.cmd == "copy-image":
        return copy_image(args.image, args.crop, delete_after=args.delete_after)
    if args.cmd == "cleanup-capture":
        return cleanup_capture(args.path)
    if args.cmd == "open-url":
        try:
            return open_safe_url(args.url)
        except Exception as exc:
            notify_error(f"Could not open URL: {exc}")
            return 1
    if args.cmd == "run-in-terminal":
        try:
            return launch_run_in_terminal(args.command)
        except Exception as exc:
            notify_error(f"Could not open terminal: {exc}")
            return 1
    if args.cmd == "confirm-run":
        return confirm_and_run(args.path)
    if args.cmd == "prepare-handoff":
        print(json.dumps(prepare_handoff(args.file, b64_value=args.b64)), flush=True)
        return 0
    if args.cmd == "handoff":
        return handoff_to_agent(args.file)
    if args.cmd == "ephem-write":
        try:
            raw = sys.stdin.readline() if args.source == "-" else open(args.source, "r", encoding="utf-8").read()
            print(json.dumps(ephem_write_json(raw)), flush=True)
            return 0
        except Exception as exc:
            print(json.dumps({"ok": False, "error": str(exc)}), flush=True)
            return 1
    if args.cmd == "ephem-read":
        res = ephem_read_json(args.path)
        print(json.dumps(res), flush=True)
        return 0 if res.get("ok") else 1
    if args.cmd == "handoff-direct":
        try:
            result = handoff_direct(args, dry_run=args.dry_run)
            if args.dry_run:
                print(json.dumps(result), flush=True)
                return 0
            return int(result)
        except Exception as exc:
            notify_error(f"Agent handoff failed: {exc}")
            return 1
    return 1


if __name__ == "__main__":
    sys.exit(main())
