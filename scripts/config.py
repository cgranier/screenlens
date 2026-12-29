#!/usr/bin/env python3
"""Secure configuration backend (0600 screenlens.json) and managed Hyprland keybind updater."""

import argparse
import copy
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.parse

CONFIG_PATH = os.path.expanduser("~/.config/omarchy/screenlens.json")
BINDINGS_PATH = os.path.expanduser("~/.config/hypr/bindings.lua")
HYPRLAND_PATH = os.path.expanduser("~/.config/hypr/hyprland.lua")
LAYER_NAMESPACE = "screenlens"


def _load_plugin_id() -> str:
    manifest_path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "manifest.json")
    try:
        with open(manifest_path, "r", encoding="utf-8") as f:
            data = json.load(f)
        pid = str(data.get("id") or "").strip()
        if pid:
            return pid
    except (OSError, json.JSONDecodeError):
        pass
    return "io.github.cgranier.screenlens"


PLUGIN_ID = _load_plugin_id()

BLOCK_BEGIN = "-- ScreenLens: begin. Managed by ScreenLens settings; delete block to remove."
BLOCK_END = "-- ScreenLens: end."
LEGACY_MARKER_RE = re.compile(
    r"(?m)^-- ScreenLens:[^\n]*\n(?:o\.(?:re)?bind\([^\n]*(?:carlos\.screenlens|io\.github\.cgranier\.screenlens)[^\n]*\)\n?)"
)

LAYER_BLOCK_BEGIN = "-- ScreenLens layer rule: begin. Managed by ScreenLens; delete block to remove."
LAYER_BLOCK_END = "-- ScreenLens layer rule: end."
LEGACY_LAYER_RE = re.compile(
    r"(?m)^-- ScreenLens:[^\n]*\n(?:hl\.layer_rule\([^\n]*(?:carlos-screenlens|screenlens)[^\n]*\)\n?)"
)

ALLOWED_MODS = {"SUPER", "CTRL", "ALT", "SHIFT"}
MODMASK_BITS = {"SHIFT": 1, "CTRL": 4, "ALT": 8, "SUPER": 64}
MODMASK_RELEVANT = 1 | 4 | 8 | 64
KEY_TOKEN_RE = re.compile(r"^(?:[A-Za-z0-9_]+|code:[0-9]+)$")
CAPTURE_SUBMAP = "screenlens-capture"

PROVIDER_CATALOG = {
    "gemini": {
        "name": "Google Gemini",
        "requiresKey": True,
        "keyUrl": "https://aistudio.google.com/apikey",
        "envVars": ["GEMINI_API_KEY", "GOOGLE_API_KEY"],
        "models": [
            "gemini-2.5-flash",
            "gemini-2.5-flash-lite",
            "gemini-2.5-pro",
        ],
        "defaultModel": "gemini-2.5-flash",
    },
    "anthropic": {
        "name": "Anthropic Claude",
        "requiresKey": True,
        "keyUrl": "https://console.anthropic.com/settings/keys",
        "envVars": ["ANTHROPIC_API_KEY"],
        "models": [
            "claude-haiku-4-5-20251001",
            "claude-sonnet-4-5-20250929",
        ],
        "defaultModel": "claude-haiku-4-5-20251001",
    },
    "openai": {
        "name": "OpenAI",
        "requiresKey": True,
        "keyUrl": "https://platform.openai.com/api-keys",
        "envVars": ["OPENAI_API_KEY"],
        "models": [
            "gpt-4.1-mini",
            "gpt-4.1",
            "gpt-4o-mini",
        ],
        "defaultModel": "gpt-4.1-mini",
    },
    "ollama": {
        "name": "Ollama (Local)",
        "requiresKey": False,
        "keyUrl": "https://ollama.com/library",
        "envVars": ["OLLAMA_HOST"],
        "models": [
            "llama3.2-vision",
            "qwen2.5vl",
            "llava",
        ],
        "defaultModel": "llama3.2-vision",
    },
    "agent": {
        "name": "Omarchy CLI Agent",
        "requiresKey": False,
        "keyUrl": "",
        "envVars": [],
        "models": ["default"],
        "modelsByCli": {
            "claude": ["default", "haiku", "sonnet", "opus"],
            "agy": ["default"],
            "codex": ["default", "gpt-5", "gpt-4.1"],
            "opencode": ["default"],
            "grok": ["default"],
            "gemini": ["default", "gemini-2.5-flash", "gemini-2.5-pro"],
        },
        "defaultModel": "default",
        "clis": ["default", "claude", "codex", "agy", "opencode", "grok", "gemini"],
    },
}

DEFAULT_QUICK_CHIPS = [
    {
        "id": "explain",
        "label": "Explain",
        "icon": "󰋗",
        "action": "prompt",
        "task": "auto",
        "prompt": "Explain what is shown here clearly and concisely.",
    },
    {
        "id": "summarize",
        "label": "Summarize",
        "icon": "󰦨",
        "action": "prompt",
        "task": "auto",
        "prompt": "Summarize the key points shown here in concise bullets.",
    },
    {
        "id": "translate",
        "label": "Translate",
        "icon": "󰗊",
        "action": "prompt",
        "task": "translate",
        "prompt": "Translate any visible text here into {{language}}. If it is already in {{language}}, briefly clarify any jargon or idioms.",
    },
    {
        "id": "extract",
        "label": "Extract Text",
        "icon": "󰗧",
        "action": "extract_text",
        "task": "text",
        "prompt": "",
    },
]

QUICK_CHIP_PRESETS = DEFAULT_QUICK_CHIPS + [
    {
        "id": "factcheck",
        "label": "Fact-Check",
        "icon": "󰄬",
        "action": "prompt",
        "task": "general",
        "prompt": "Fact-check the claims shown here concisely. Flag anything misleading, outdated, or missing key context.",
    },
    {
        "id": "reply",
        "label": "Draft Reply",
        "icon": "󰑚",
        "action": "prompt",
        "task": "text",
        "prompt": "Draft a clear, natural, concise reply to the message or thread shown here.",
    },
    {
        "id": "review",
        "label": "Review Code",
        "icon": "󰅴",
        "action": "prompt",
        "task": "vision",
        "prompt": "Review the code shown here for bugs, edge cases, and simpler ways to write it. Keep suggestions concrete.",
    },
    {
        "id": "eli5",
        "label": "ELI5",
        "icon": "󰌵",
        "action": "prompt",
        "task": "general",
        "prompt": "Explain what is shown here in plain, jargon-free language anyone can understand quickly.",
    },
    {
        "id": "json",
        "label": "Extract JSON",
        "icon": "󰘦",
        "action": "prompt",
        "task": "vision",
        "prompt": "Extract the structured information shown here as clean, valid JSON inside a fenced ```json code block.",
    },
    {
        "id": "ai-ocr",
        "label": "AI OCR",
        "icon": "󰱽",
        "action": "prompt",
        "task": "vision",
        "prompt": "Transcribe all visible text in this image verbatim with exact spelling, punctuation, code syntax, and line breaks. Output only the transcribed text.",
    },
]

VALID_CHIP_ACTIONS = {"prompt", "extract_text"}
VALID_CHIP_TASKS = {"auto", "general", "vision", "text", "translate"}


def normalize_quick_chips(raw_chips: object) -> list[dict]:
    """Normalize custom quick chips to exactly 4 valid Alt+1..4 slots."""
    items = raw_chips if isinstance(raw_chips, list) else []
    out: list[dict] = []
    for idx in range(4):
        default_chip = copy.deepcopy(DEFAULT_QUICK_CHIPS[idx])
        raw = items[idx] if idx < len(items) and isinstance(items[idx], dict) else None
        if not raw:
            out.append(default_chip)
            continue
        cid = re.sub(r"[^A-Za-z0-9_-]", "", str(raw.get("id") or ""))[:32] or f"chip-{idx + 1}"
        label = " ".join(str(raw.get("label") or "").split())[:28] or default_chip["label"]
        icon = str(raw.get("icon") or "").strip()[:4] or default_chip["icon"]
        action = str(raw.get("action") or "prompt").strip().lower()
        if action not in VALID_CHIP_ACTIONS:
            action = "prompt"
        task = str(raw.get("task") or "auto").strip().lower()
        if task not in VALID_CHIP_TASKS:
            task = "auto"
        prompt = str(raw.get("prompt") or "").strip()[:1200]
        if action == "prompt" and not prompt:
            prompt = default_chip["prompt"] or "Explain what is shown here clearly and concisely."
        elif action == "extract_text":
            prompt = ""
            task = "text"
        out.append(
            {
                "id": cid,
                "label": label,
                "icon": icon,
                "action": action,
                "task": task,
                "prompt": prompt,
            }
        )
    return out


DEFAULT_CONFIG = {
    "schemaVersion": 2,
    "keybind": "SUPER + ALT + A",
    "voiceKeybind": "SUPER + ALT + V",
    "voiceAutoSubmit": True,
    "theme": "system",
    "frostedBlur": False,
    "defaultMode": "lasso",
    "maxImageDim": 1920,
    "autoCheckUpdates": True,
    "smartActionsEnabled": True,
    "quickChips": copy.deepcopy(DEFAULT_QUICK_CHIPS),
    "translateLanguage": "English",
    "ocrLanguages": ["eng"],
    "defaultProvider": "auto",
    "providers": {
        "gemini": {"apiKey": "", "model": "gemini-2.5-flash"},
        "anthropic": {"apiKey": "", "model": "claude-haiku-4-5-20251001"},
        "openai": {"apiKey": "", "model": "gpt-4.1-mini"},
        "ollama": {"host": "http://127.0.0.1:11434", "model": "llama3.2-vision"},
        "agent": {"cli": "default", "model": "default"},
    },
    "taskRouting": {
        "enabled": False,
        "general": {"provider": "", "model": ""},
        "vision": {"provider": "", "model": ""},
        "text": {"provider": "", "model": ""},
        "translate": {"provider": "", "model": ""},
        "handoffAgent": "default",
    },
}


def deep_merge(base: dict, override: dict) -> dict:
    out = copy.deepcopy(base)
    if not isinstance(override, dict):
        return out
    for key, val in override.items():
        if key in out and isinstance(out[key], dict) and isinstance(val, dict):
            out[key] = deep_merge(out[key], val)
        else:
            out[key] = copy.deepcopy(val)
    return out


def normalize_config(raw: dict | None) -> dict:
    """Merge defaults and transparently migrate v1 flat fields to v2 schema."""
    cfg = copy.deepcopy(DEFAULT_CONFIG)
    if not isinstance(raw, dict):
        return cfg

    # Migrate v1 flat keys if present before merging nested v2 sections.
    legacy_provider = str(raw.get("provider") or "").strip().lower()
    legacy_model = str(raw.get("model") or "").strip()
    legacy_key = str(raw.get("apiKey") or "").strip()
    if legacy_provider and "defaultProvider" not in raw:
        cfg["defaultProvider"] = legacy_provider
    if legacy_provider in cfg["providers"]:
        if legacy_model:
            cfg["providers"][legacy_provider]["model"] = legacy_model
        if legacy_key and "apiKey" in cfg["providers"][legacy_provider]:
            cfg["providers"][legacy_provider]["apiKey"] = legacy_key

    if raw.get("geminiApiKey"):
        cfg["providers"]["gemini"]["apiKey"] = str(raw["geminiApiKey"]).strip()
    if raw.get("anthropicApiKey"):
        cfg["providers"]["anthropic"]["apiKey"] = str(raw["anthropicApiKey"]).strip()
    if raw.get("openaiApiKey"):
        cfg["providers"]["openai"]["apiKey"] = str(raw["openaiApiKey"]).strip()
    if raw.get("ollamaHost"):
        cfg["providers"]["ollama"]["host"] = str(raw["ollamaHost"]).strip()
    if raw.get("ollamaModel"):
        cfg["providers"]["ollama"]["model"] = str(raw["ollamaModel"]).strip()

    # Overlay structured v2 fields.
    known_top = set(DEFAULT_CONFIG.keys())
    structured = {k: v for k, v in raw.items() if k in known_top}
    cfg = deep_merge(cfg, structured)
    cfg["schemaVersion"] = 2

    # Clamp & validate enum/numeric fields.
    if cfg["theme"] not in ("system", "dark", "light"):
        cfg["theme"] = "system"
    if cfg["defaultMode"] not in ("lasso", "box", "text"):
        cfg["defaultMode"] = "lasso"
    try:
        dim = int(cfg.get("maxImageDim") or 1920)
    except (TypeError, ValueError):
        dim = 1920
    cfg["maxImageDim"] = max(512, min(3840, dim))
    cfg["frostedBlur"] = bool(cfg.get("frostedBlur", False))
    cfg["autoCheckUpdates"] = bool(cfg.get("autoCheckUpdates", True))
    cfg["smartActionsEnabled"] = bool(cfg.get("smartActionsEnabled", True))
    cfg["quickChips"] = normalize_quick_chips(cfg.get("quickChips"))
    cfg["voiceAutoSubmit"] = bool(cfg.get("voiceAutoSubmit", True))
    cfg["voiceKeybind"] = str(cfg.get("voiceKeybind") or "").strip()

    langs = cfg.get("ocrLanguages")
    if not isinstance(langs, list) or not langs:
        cfg["ocrLanguages"] = ["eng"]
    else:
        cleaned = [re.sub(r"[^A-Za-z0-9_-]", "", str(x)) for x in langs]
        cfg["ocrLanguages"] = [x for x in cleaned if x] or ["eng"]

    if not str(cfg.get("translateLanguage") or "").strip():
        cfg["translateLanguage"] = "English"

    return cfg


def load_config(path: str = CONFIG_PATH, strict: bool = False) -> dict:
    if not os.path.exists(path):
        return normalize_config(None)
    try:
        with open(path, "r", encoding="utf-8") as f:
            raw = json.load(f)
        if not isinstance(raw, dict):
            raise json.JSONDecodeError("Config root must be a JSON object", "", 0)
    except json.JSONDecodeError as exc:
        if strict:
            backup = f"{path}.corrupt.{int(time.time())}"
            try:
                shutil.copy2(path, backup)
                os.chmod(backup, 0o600)
            except OSError:
                backup = ""
            hint = f" (backed up to {backup})" if backup else ""
            raise RuntimeError(f"Malformed config file {path}{hint}: {exc}") from exc
        raw = None
    except OSError as exc:
        if strict:
            raise RuntimeError(f"Could not read config file {path}: {exc}") from exc
        raw = None
    return normalize_config(raw)


def save_config(cfg: dict, path: str = CONFIG_PATH) -> dict:
    normalized = normalize_config(cfg)
    parent = os.path.dirname(os.path.abspath(path))
    os.makedirs(parent, mode=0o700, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(prefix=".screenlens.", suffix=".tmp", dir=parent)
    try:
        os.chmod(tmp_path, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(normalized, f, indent=2)
            f.write("\n")
        os.replace(tmp_path, path)
        os.chmod(path, 0o600)
    except Exception:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise
    return normalized


def describe_secret_ref(value: str) -> dict:
    """Inspect whether a configured apiKey value is a secret-manager reference."""
    raw = str(value or "").strip()
    if raw.startswith("op://"):
        return {"isRef": True, "scheme": "op", "label": "1Password (op://…)"}
    if raw.startswith("pass://"):
        return {"isRef": True, "scheme": "pass", "label": "pass (pass://…)"}
    if raw.startswith("secret-tool://"):
        return {"isRef": True, "scheme": "secret-tool", "label": "Secret Service"}
    return {"isRef": False, "scheme": "", "label": ""}


def resolve_secret_value(value: str, timeout: float = 10.0) -> str:
    """Resolve plaintext API keys or op://, pass://, secret-tool:// references in memory only."""
    raw = str(value or "").strip()
    if not raw:
        return ""
    if any(ord(ch) < 32 for ch in raw):
        raise ValueError("API key / secret reference contains invalid control characters")

    if raw.startswith("op://"):
        if any(ch.isspace() for ch in raw):
            raise ValueError("1Password op:// reference must not contain whitespace")
        body = raw[5:]
        if not body or body.startswith("-") or "/" not in body:
            raise ValueError("Invalid 1Password reference (expected op://Vault/Item/field)")
        op_bin = shutil.which("op")
        if not op_bin:
            raise RuntimeError("1Password CLI ('op') is not installed on PATH")
        try:
            proc = subprocess.run(
                [op_bin, "read", "--no-newline", raw],
                capture_output=True,
                text=True,
                timeout=timeout,
            )
        except subprocess.TimeoutExpired as exc:
            raise RuntimeError("1Password CLI timed out reading secret reference") from exc
        if proc.returncode != 0:
            err = (proc.stderr or "").strip().splitlines()
            detail = err[-1][:140] if err else f"exit {proc.returncode}"
            raise RuntimeError(f"1Password CLI failed: {detail}")
        resolved = (proc.stdout or "").strip()
        if not resolved:
            raise RuntimeError("1Password reference returned an empty secret")
        return resolved

    if raw.startswith("pass://"):
        entry = raw[7:].strip()
        if not entry or entry.startswith(("/", "-")) or ".." in entry.split("/") or any(ch.isspace() for ch in entry):
            raise ValueError("Invalid pass:// reference (expected pass://path/to/key)")
        pass_bin = shutil.which("pass")
        if not pass_bin:
            raise RuntimeError("Password store CLI ('pass') is not installed on PATH")
        try:
            proc = subprocess.run(
                [pass_bin, "show", "--", entry],
                capture_output=True,
                text=True,
                timeout=timeout,
            )
        except subprocess.TimeoutExpired as exc:
            raise RuntimeError("pass CLI timed out reading secret reference") from exc
        if proc.returncode != 0:
            err = (proc.stderr or "").strip().splitlines()
            detail = err[-1][:140] if err else f"exit {proc.returncode}"
            raise RuntimeError(f"pass CLI failed: {detail}")
        lines = [ln.strip() for ln in (proc.stdout or "").splitlines() if ln.strip()]
        if not lines:
            raise RuntimeError("pass entry is empty")
        return lines[0]

    if raw.startswith("secret-tool://"):
        query = raw[len("secret-tool://"):].strip()
        pairs = urllib.parse.parse_qsl(query, keep_blank_values=False)
        if not pairs:
            raise ValueError("Invalid secret-tool:// reference (expected secret-tool://key=value&...)")
        argv_pairs: list[str] = []
        for k, v in pairs:
            if not k or k.startswith("-") or not v:
                raise ValueError("Invalid key/value pair in secret-tool:// reference")
            argv_pairs.extend([k, v])
        st_bin = shutil.which("secret-tool")
        if not st_bin:
            raise RuntimeError("Secret Service CLI ('secret-tool') is not installed on PATH")
        try:
            proc = subprocess.run(
                [st_bin, "lookup", *argv_pairs],
                capture_output=True,
                text=True,
                timeout=timeout,
            )
        except subprocess.TimeoutExpired as exc:
            raise RuntimeError("secret-tool timed out looking up secret") from exc
        if proc.returncode != 0:
            raise RuntimeError("secret-tool found no matching secret")
        resolved = (proc.stdout or "").strip()
        if not resolved:
            raise RuntimeError("secret-tool returned an empty secret")
        return resolved

    return raw


def mask_secret(value: str) -> str:
    s = str(value or "").strip()
    if not s:
        return ""
    ref = describe_secret_ref(s)
    if ref["isRef"]:
        return ref["label"]
    if len(s) <= 6:
        return "••••"
    return f"••••{s[-4:]}"


def redact_config(cfg: dict, env: dict | None = None) -> dict:
    env_map = os.environ if env is None else env
    out = copy.deepcopy(cfg)
    for prov_id, prov in out.get("providers", {}).items():
        if isinstance(prov, dict) and "apiKey" in prov:
            raw = str(prov.get("apiKey") or "").strip()
            env_vars = PROVIDER_CATALOG.get(prov_id, {}).get("envVars", [])
            env_key = next((str(env_map.get(v) or "").strip() for v in env_vars if str(env_map.get(v) or "").strip()), "")
            effective_raw = raw or env_key
            ref_info = describe_secret_ref(effective_raw)
            prov["hasKey"] = bool(raw)
            prov["hasEnvKey"] = bool(env_key)
            prov["secretRefScheme"] = ref_info["scheme"]
            prov["secretRefLabel"] = ref_info["label"]
            prov["maskedKey"] = mask_secret(effective_raw)
            prov["apiKey"] = ""
    return out


def normalize_keybind(chord: str) -> str:
    raw = str(chord or "").strip()
    if not raw or "\n" in raw or "\r" in raw:
        raise ValueError("Keybind must be a single non-empty line")
    parts = [p.strip() for p in raw.split("+") if p.strip()]
    if not parts:
        raise ValueError("Keybind is empty")

    mods = []
    key = parts[-1]
    for mod in parts[:-1]:
        up = mod.upper()
        if up not in ALLOWED_MODS:
            raise ValueError(f"Unsupported modifier '{mod}'. Allowed: SUPER, CTRL, ALT, SHIFT")
        if up not in mods:
            mods.append(up)

    if not KEY_TOKEN_RE.match(key):
        raise ValueError(f"Invalid key token '{key}'")
    if len(key) == 1:
        key = key.upper()

    return " + ".join([*mods, key])


def parse_chord_parts(chord: str) -> tuple[int, str, int]:
    """Return (modmask, uppercase_key_token, keycode) for a normalized Hyprland chord."""
    normalized = normalize_keybind(chord)
    parts = [p.strip() for p in normalized.split("+")]
    mask = 0
    for mod in parts[:-1]:
        mask |= MODMASK_BITS.get(mod.upper(), 0)
    key = parts[-1]
    if key.lower().startswith("code:"):
        return mask, "", int(key.split(":", 1)[1])
    return mask, key.upper(), 0


def find_keybind_conflict(chord: str, binds: list[dict], ignore_self: bool = True) -> dict | None:
    """Return the first conflicting global Hyprland bind for chord, or None."""
    normalized = normalize_keybind(chord)
    target_mask, target_key, target_code = parse_chord_parts(normalized)
    for entry in binds or []:
        if not isinstance(entry, dict):
            continue
        if entry.get("mouse") or str(entry.get("submap") or ""):
            continue
        entry_mask = int(entry.get("modmask") or 0) & MODMASK_RELEVANT
        if entry_mask != target_mask:
            continue
        entry_code = int(entry.get("keycode") or 0)
        entry_key = str(entry.get("key") or "").strip().upper()
        matched = (target_code > 0 and entry_code == target_code) or (bool(target_key) and entry_key == target_key)
        if not matched:
            continue
        desc = str(entry.get("description") or "").strip()
        arg = str(entry.get("arg") or "").strip()
        dispatcher = str(entry.get("dispatcher") or "").strip()
        if ignore_self and (
            "screenlens" in desc.lower()
            or PLUGIN_ID in arg
            or "carlos.screenlens" in arg
        ):
            continue
        return {
            "chord": normalized,
            "description": desc or f"{dispatcher} {arg}".strip() or "existing Hyprland binding",
            "dispatcher": dispatcher,
            "arg": arg,
        }
    return None


def check_keybind_conflict(chord: str) -> dict:
    normalized = normalize_keybind(chord)
    binds: list[dict] = []
    if shutil.which("hyprctl"):
        try:
            proc = subprocess.run(["hyprctl", "-j", "binds"], capture_output=True, text=True, timeout=5)
            if proc.returncode == 0 and proc.stdout.strip():
                parsed = json.loads(proc.stdout)
                if isinstance(parsed, list):
                    binds = parsed
        except (OSError, subprocess.TimeoutExpired, json.JSONDecodeError):
            pass
    conflict = find_keybind_conflict(normalized, binds, ignore_self=True)
    return {"ok": True, "chord": normalized, "conflict": conflict}


def set_capture_submap(action: str) -> dict:
    target = CAPTURE_SUBMAP if action == "enter" else "reset"
    if not shutil.which("hyprctl"):
        return {"ok": False, "error": "hyprctl not found"}
    proc = subprocess.run(
        ["hyprctl", "dispatch", "submap", target],
        capture_output=True,
        text=True,
        timeout=5,
    )
    return {"ok": proc.returncode == 0, "submap": target}


def render_bindings_block(
    chord: str,
    rebind: bool = False,
    voice_chord: str = "",
    voice_rebind: bool = False,
) -> str:
    fn = "o.rebind" if rebind else "o.bind"
    lines = [
        BLOCK_BEGIN,
        f'{fn}("{chord}", "ScreenLens (AI screen overlay)", {{ panel = "{PLUGIN_ID}" }})',
    ]
    clean_voice = str(voice_chord or "").strip()
    if clean_voice:
        vfn = "o.rebind" if voice_rebind else "o.bind"
        lines.append(
            f'{vfn}("{clean_voice}", "ScreenLens Voice (ask by voice)", "omarchy-shell shell summon {PLUGIN_ID} \'{{\\"voice\\":true}}\'")'
        )
    lines.append(BLOCK_END)
    return "\n".join(lines)


def apply_bindings_text(
    existing: str,
    chord: str,
    rebind: bool = False,
    voice_chord: str = "",
    voice_rebind: bool = False,
) -> str:
    block = render_bindings_block(chord, rebind=rebind, voice_chord=voice_chord, voice_rebind=voice_rebind)
    begin_idx = existing.find(BLOCK_BEGIN)
    end_idx = existing.find(BLOCK_END)
    if begin_idx != -1 and end_idx != -1 and end_idx > begin_idx:
        after_end = end_idx + len(BLOCK_END)
        return existing[:begin_idx] + block + existing[after_end:]

    cleaned = LEGACY_MARKER_RE.sub("", existing).rstrip()
    if not cleaned:
        return block + "\n"
    return cleaned + "\n\n" + block + "\n"


def read_keybind_info_from_bindings(bindings_path: str = BINDINGS_PATH) -> tuple[str, bool]:
    try:
        with open(bindings_path, "r", encoding="utf-8") as f:
            text = f.read()
    except OSError:
        return "", False
    escaped_id = re.escape(PLUGIN_ID)
    match = re.search(
        rf'o\.(re)?bind\(\s*"([^"]+)"\s*,\s*"[^"]*"\s*,\s*\{{\s*panel\s*=\s*"(?:{escaped_id}|carlos\.screenlens)"\s*\}}\s*\)',
        text,
    )
    return (match.group(2), bool(match.group(1))) if match else ("", False)


def read_keybind_from_bindings(bindings_path: str = BINDINGS_PATH) -> str:
    return read_keybind_info_from_bindings(bindings_path)[0]


def read_voice_keybind_info_from_bindings(bindings_path: str = BINDINGS_PATH) -> tuple[str, bool]:
    try:
        with open(bindings_path, "r", encoding="utf-8") as f:
            text = f.read()
    except OSError:
        return "", False
    escaped_id = re.escape(PLUGIN_ID)
    match = re.search(
        rf'o\.(re)?bind\(\s*"([^"]+)"\s*,\s*"[^"]*"\s*,\s*"omarchy-shell\s+shell\s+summon\s+(?:{escaped_id}|carlos\.screenlens)[^\n]*voice[^\n]*"\s*\)',
        text,
    )
    return (match.group(2), bool(match.group(1))) if match else ("", False)


def read_voice_keybind_from_bindings(bindings_path: str = BINDINGS_PATH) -> str:
    return read_voice_keybind_info_from_bindings(bindings_path)[0]


def render_layer_rule_block(namespace: str = LAYER_NAMESPACE, blur: bool = False) -> str:
    if blur:
        rules = [
            'pcall(function() require("default.hypr.glass")() end)',
            f'hl.layer_rule({{ match = {{ namespace = "^{namespace}$" }}, no_anim = true, animation = "none", blur = true, ignore_alpha = 0.65 }})',
            f'hl.layer_rule({{ match = {{ namespace = "^{namespace}-pin$" }}, blur = true, ignore_alpha = 0.3 }})',
        ]
    else:
        rules = [
            f'hl.layer_rule({{ match = {{ namespace = "{namespace}" }}, no_anim = true, animation = "none" }})',
        ]
    return "\n".join([LAYER_BLOCK_BEGIN, *rules, LAYER_BLOCK_END])


def apply_layer_rule_text(existing: str, namespace: str = LAYER_NAMESPACE, blur: bool = False) -> str:
    block = render_layer_rule_block(namespace, blur=blur)
    begin_idx = existing.find(LAYER_BLOCK_BEGIN)
    end_idx = existing.find(LAYER_BLOCK_END)
    if begin_idx != -1 and end_idx != -1 and end_idx > begin_idx:
        after_end = end_idx + len(LAYER_BLOCK_END)
        return existing[:begin_idx] + block + existing[after_end:]

    cleaned = LEGACY_LAYER_RE.sub("", existing).rstrip()
    if not cleaned:
        return block + "\n"
    return cleaned + "\n\n" + block + "\n"


def ensure_layer_rule(
    hyprland_path: str = HYPRLAND_PATH,
    namespace: str = LAYER_NAMESPACE,
    reload_hyprland: bool = True,
    blur: bool = False,
) -> dict:
    existing = ""
    had_file = os.path.isfile(hyprland_path)
    if had_file:
        with open(hyprland_path, "r", encoding="utf-8") as f:
            existing = f.read()

    updated = apply_layer_rule_text(existing, namespace=namespace, blur=blur)
    if updated == existing:
        return {"ok": True, "changed": False, "namespace": namespace, "blur": bool(blur), "backup": ""}

    backup_path = ""
    if had_file:
        backup_path = f"{hyprland_path}.bak.{int(time.time())}"
        shutil.copy2(hyprland_path, backup_path)

    parent = os.path.dirname(os.path.abspath(hyprland_path))
    os.makedirs(parent, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(prefix=".hyprland.", suffix=".tmp", dir=parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(updated)
        os.replace(tmp_path, hyprland_path)
    except Exception:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise

    if reload_hyprland:
        ok, err_msg = validate_hyprland()
        if not ok:
            if had_file and backup_path and os.path.isfile(backup_path):
                shutil.copy2(backup_path, hyprland_path)
                subprocess.run(["hyprctl", "reload"], capture_output=True, timeout=10)
            raise RuntimeError(f"Hyprland rejected layer rule (rolled back): {err_msg}")

    return {"ok": True, "changed": True, "namespace": namespace, "blur": bool(blur), "backup": backup_path}


def set_frosted_blur(
    enabled: bool,
    hyprland_path: str = HYPRLAND_PATH,
    config_path: str = CONFIG_PATH,
    namespace: str = LAYER_NAMESPACE,
    reload_hyprland: bool = True,
) -> dict:
    flag = bool(enabled)
    layer_res = ensure_layer_rule(
        hyprland_path=hyprland_path,
        namespace=namespace,
        reload_hyprland=reload_hyprland,
        blur=flag,
    )
    cfg = load_config(config_path, strict=True)
    cfg["frostedBlur"] = flag
    saved = save_config(cfg, config_path)
    return {
        "ok": True,
        "frostedBlur": flag,
        "changed": bool(layer_res.get("changed")),
        "backup": layer_res.get("backup", ""),
        "config": redact_config(saved),
    }


def validate_hyprland() -> tuple[bool, str]:
    rel = subprocess.run(["hyprctl", "reload"], capture_output=True, text=True, timeout=10)
    if rel.returncode != 0:
        return False, (rel.stderr or rel.stdout or "hyprctl reload failed").strip()
    err_proc = subprocess.run(["hyprctl", "configerrors"], capture_output=True, text=True, timeout=10)
    errors = (err_proc.stdout or "").strip()
    if err_proc.returncode != 0:
        return False, (err_proc.stderr or errors or "hyprctl configerrors failed").strip()
    if errors:
        return False, errors
    return True, ""


def set_keybind(
    chord: str,
    rebind: bool = False,
    bindings_path: str = BINDINGS_PATH,
    config_path: str = CONFIG_PATH,
    reload_hyprland: bool = True,
    voice_chord: str | None = None,
    voice_rebind: bool | None = None,
) -> dict:
    normalized = normalize_keybind(chord)
    existing_voice, existing_voice_rebind = read_voice_keybind_info_from_bindings(bindings_path)
    if voice_chord is None:
        normalized_voice = existing_voice
    else:
        raw_voice = str(voice_chord or "").strip()
        normalized_voice = normalize_keybind(raw_voice) if raw_voice else ""
    if normalized_voice and normalized_voice == normalized:
        raise ValueError("Voice keybind must be different from the main ScreenLens keybind")
    eff_voice_rebind = existing_voice_rebind if voice_rebind is None else bool(voice_rebind)

    existing = ""
    had_file = os.path.isfile(bindings_path)
    if had_file:
        with open(bindings_path, "r", encoding="utf-8") as f:
            existing = f.read()

    backup_path = ""
    if had_file:
        backup_path = f"{bindings_path}.bak.{int(time.time())}"
        shutil.copy2(bindings_path, backup_path)

    updated = apply_bindings_text(
        existing,
        normalized,
        rebind=rebind,
        voice_chord=normalized_voice,
        voice_rebind=eff_voice_rebind,
    )
    parent = os.path.dirname(os.path.abspath(bindings_path))
    os.makedirs(parent, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(prefix=".bindings.", suffix=".tmp", dir=parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(updated)
        os.replace(tmp_path, bindings_path)
    except Exception:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise

    if reload_hyprland:
        ok, err_msg = validate_hyprland()
        if not ok:
            if had_file and backup_path and os.path.isfile(backup_path):
                shutil.copy2(backup_path, bindings_path)
                subprocess.run(["hyprctl", "reload"], capture_output=True, timeout=10)
            raise RuntimeError(f"Hyprland rejected keybind (rolled back): {err_msg}")

    cfg = load_config(config_path, strict=True)
    cfg["keybind"] = normalized
    if voice_chord is not None:
        cfg["voiceKeybind"] = normalized_voice
    save_config(cfg, config_path)
    return {"ok": True, "keybind": normalized, "voiceKeybind": normalized_voice, "backup": backup_path}


def main() -> int:
    parser = argparse.ArgumentParser(description="Manage ScreenLens config and Hyprland keybind.")
    parser.add_argument("--config", default=CONFIG_PATH)
    parser.add_argument("--bindings", default=BINDINGS_PATH)
    parser.add_argument("--hyprland", default=HYPRLAND_PATH)
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_get = sub.add_parser("get")
    p_get.add_argument("--redact", action="store_true")

    sub.add_parser("catalog")

    p_patch = sub.add_parser("patch")
    p_patch.add_argument("json_patch", nargs="?", default="")

    p_kb = sub.add_parser("set-keybind")
    p_kb.add_argument("chord")
    p_kb.add_argument("--rebind", action="store_true")
    p_kb.add_argument("--no-reload", action="store_true")
    p_kb.add_argument("--ensure-layer-rule", action="store_true")

    p_vkb = sub.add_parser("set-voice-keybind")
    p_vkb.add_argument("chord", nargs="?", default="")
    p_vkb.add_argument("--clear", action="store_true")
    p_vkb.add_argument("--rebind", action="store_true")
    p_vkb.add_argument("--no-reload", action="store_true")
    p_vkb.add_argument("--ensure-layer-rule", action="store_true")

    p_layer = sub.add_parser("ensure-layer-rule")
    p_layer.add_argument("--no-reload", action="store_true")
    p_layer.add_argument("--blur", dest="blur", action="store_true", default=None)
    p_layer.add_argument("--no-blur", dest="blur", action="store_false")

    p_blur = sub.add_parser("set-frosted-blur")
    p_blur.add_argument("state", choices=["on", "off", "true", "false", "1", "0"])
    p_blur.add_argument("--no-reload", action="store_true")

    p_conf = sub.add_parser("check-conflict")
    p_conf.add_argument("chord")

    p_submap = sub.add_parser("capture-submap")
    p_submap.add_argument("action", choices=["enter", "reset"])

    sub.add_parser("get-keybind")

    args = parser.parse_args()

    try:
        if args.cmd == "get":
            cfg = load_config(args.config)
            live_kb = read_keybind_from_bindings(args.bindings)
            if live_kb:
                cfg["keybind"] = live_kb
            live_voice_kb = read_voice_keybind_from_bindings(args.bindings)
            if live_voice_kb:
                cfg["voiceKeybind"] = live_voice_kb
            elif os.path.isfile(args.bindings):
                try:
                    with open(args.bindings, "r", encoding="utf-8") as bf:
                        if BLOCK_BEGIN in bf.read():
                            cfg["voiceKeybind"] = ""
                except OSError:
                    pass
            out = redact_config(cfg) if args.redact else cfg
            print(json.dumps({"ok": True, "config": out}), flush=True)
            return 0

        if args.cmd == "catalog":
            default_agent = ""
            default_bin = shutil.which("omarchy-default-agent")
            if default_bin:
                proc = subprocess.run([default_bin], capture_output=True, text=True, timeout=5)
                if proc.returncode == 0:
                    default_agent = proc.stdout.strip()
            print(
                json.dumps(
                    {
                        "ok": True,
                        "providers": PROVIDER_CATALOG,
                        "defaultAgent": default_agent,
                        "defaultQuickChips": DEFAULT_QUICK_CHIPS,
                        "quickChipPresets": QUICK_CHIP_PRESETS,
                    }
                ),
                flush=True,
            )
            return 0

        if args.cmd == "patch":
            raw = args.json_patch if args.json_patch else sys.stdin.readline()
            patch_obj = json.loads(raw)
            if not isinstance(patch_obj, dict):
                raise ValueError("patch must be a JSON object")
            current = load_config(args.config, strict=True)
            merged = deep_merge(current, patch_obj)
            saved = save_config(merged, args.config)
            print(json.dumps({"ok": True, "config": redact_config(saved)}), flush=True)
            return 0

        if args.cmd == "set-keybind":
            if args.ensure_layer_rule:
                cur_blur = bool(load_config(args.config).get("frostedBlur", False))
                ensure_layer_rule(
                    hyprland_path=args.hyprland,
                    reload_hyprland=False,
                    blur=cur_blur,
                )
            res = set_keybind(
                args.chord,
                rebind=args.rebind,
                bindings_path=args.bindings,
                config_path=args.config,
                reload_hyprland=not args.no_reload,
            )
            print(json.dumps(res), flush=True)
            return 0

        if args.cmd == "set-voice-keybind":
            if args.ensure_layer_rule:
                cur_blur = bool(load_config(args.config).get("frostedBlur", False))
                ensure_layer_rule(
                    hyprland_path=args.hyprland,
                    reload_hyprland=False,
                    blur=cur_blur,
                )
            live_main, live_main_rebind = read_keybind_info_from_bindings(args.bindings)
            current_main = live_main or load_config(args.config).get("keybind") or DEFAULT_CONFIG["keybind"]
            target_voice = "" if args.clear else args.chord
            res = set_keybind(
                current_main,
                rebind=live_main_rebind,
                bindings_path=args.bindings,
                config_path=args.config,
                reload_hyprland=not args.no_reload,
                voice_chord=target_voice,
                voice_rebind=args.rebind,
            )
            print(json.dumps(res), flush=True)
            return 0

        if args.cmd == "ensure-layer-rule":
            use_blur = bool(load_config(args.config).get("frostedBlur", False)) if args.blur is None else bool(args.blur)
            res = ensure_layer_rule(
                hyprland_path=args.hyprland,
                reload_hyprland=not args.no_reload,
                blur=use_blur,
            )
            print(json.dumps(res), flush=True)
            return 0

        if args.cmd == "set-frosted-blur":
            enabled = args.state in ("on", "true", "1")
            res = set_frosted_blur(
                enabled=enabled,
                hyprland_path=args.hyprland,
                config_path=args.config,
                reload_hyprland=not args.no_reload,
            )
            print(json.dumps(res), flush=True)
            return 0

        if args.cmd == "check-conflict":
            print(json.dumps(check_keybind_conflict(args.chord)), flush=True)
            return 0

        if args.cmd == "capture-submap":
            print(json.dumps(set_capture_submap(args.action)), flush=True)
            return 0

        if args.cmd == "get-keybind":
            live_kb = read_keybind_from_bindings(args.bindings)
            cfg_kb = load_config(args.config).get("keybind", DEFAULT_CONFIG["keybind"])
            print(json.dumps({"ok": True, "keybind": live_kb or cfg_kb}), flush=True)
            return 0
    except Exception as exc:
        print(json.dumps({"ok": False, "error": str(exc)}), flush=True)
        return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())
