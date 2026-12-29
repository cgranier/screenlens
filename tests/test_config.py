#!/usr/bin/env python3
import importlib.util
import json
import os
import stat
import subprocess
import tempfile
import unittest
from unittest import mock

ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_file_location("config", os.path.join(ROOT_DIR, "scripts/config.py"))
config_mod = importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(config_mod)


class ConfigBackendTests(unittest.TestCase):
    def test_v1_flat_migration_and_redaction(self):
        v1 = {
            "provider": "gemini",
            "model": "gemini-2.5-pro",
            "apiKey": "AIzaSySecretKey1234",
            "maxImageDim": 99999,
        }
        migrated = config_mod.normalize_config(v1)
        self.assertEqual(migrated["schemaVersion"], 2)
        self.assertEqual(migrated["defaultProvider"], "gemini")
        self.assertEqual(migrated["providers"]["gemini"]["apiKey"], "AIzaSySecretKey1234")
        self.assertEqual(migrated["providers"]["gemini"]["model"], "gemini-2.5-pro")
        self.assertEqual(migrated["maxImageDim"], 3840)
        self.assertEqual(config_mod.normalize_config({"defaultMode": "box"})["defaultMode"], "box")
        self.assertEqual(config_mod.normalize_config({"defaultMode": "invalid"})["defaultMode"], "lasso")

        redacted = config_mod.redact_config(migrated)
        self.assertEqual(redacted["providers"]["gemini"]["apiKey"], "")
        self.assertTrue(redacted["providers"]["gemini"]["hasKey"])
        self.assertEqual(redacted["providers"]["gemini"]["maskedKey"], "••••1234")

    def test_save_enforces_0600_permissions(self):
        with tempfile.TemporaryDirectory() as tmp:
            cfg_path = os.path.join(tmp, "screenlens.json")
            config_mod.save_config(
                {"providers": {"openai": {"apiKey": "sk-test-9876"}}},
                path=cfg_path,
            )
            mode = stat.S_IMODE(os.stat(cfg_path).st_mode)
            self.assertEqual(mode, 0o600)
            loaded = config_mod.load_config(cfg_path)
            self.assertEqual(loaded["providers"]["openai"]["apiKey"], "sk-test-9876")

    def test_keybind_validation_and_managed_block_rewrite(self):
        self.assertEqual(config_mod.normalize_keybind("super + alt + a"), "SUPER + ALT + A")
        self.assertEqual(config_mod.normalize_keybind("super+shift+code:65"), "SUPER + SHIFT + code:65")

        for bad in ["", "SUPER + A\nexec bad", 'SUPER + "A"', "FOO + A", "SUPER + ;rm"]:
            with self.assertRaises(ValueError):
                config_mod.normalize_keybind(bad)

        legacy = (
            '-- User stuff\no.bind("SUPER + R", "Reel", "reel toggle")\n\n'
            '-- ScreenLens: Circle-to-Search style AI screen overlay.\n'
            'o.bind("SUPER + ALT + A", "ScreenLens (AI screen overlay)", { panel = "carlos.screenlens" })\n'
        )
        updated = config_mod.apply_bindings_text(legacy, "SUPER + SHIFT + S", rebind=True)
        self.assertIn(config_mod.BLOCK_BEGIN, updated)
        self.assertIn(config_mod.BLOCK_END, updated)
        self.assertIn('o.rebind("SUPER + SHIFT + S"', updated)
        self.assertEqual(updated.count(config_mod.PLUGIN_ID), 1)
        self.assertNotIn("carlos.screenlens", updated)
        self.assertIn('o.bind("SUPER + R"', updated)

        # Updating again replaces only the managed block in place.
        updated2 = config_mod.apply_bindings_text(updated, "SUPER + ALT + A", rebind=False)
        self.assertEqual(updated2.count(config_mod.BLOCK_BEGIN), 1)
        self.assertEqual(updated2.count(config_mod.PLUGIN_ID), 1)
        self.assertIn('o.bind("SUPER + ALT + A"', updated2)

        # Secondary Voice-to-ScreenLens binding lives cleanly inside the same fenced block.
        updated_voice = config_mod.apply_bindings_text(
            updated2,
            "SUPER + ALT + A",
            rebind=False,
            voice_chord="SUPER + ALT + V",
            voice_rebind=True,
        )
        self.assertEqual(updated_voice.count(config_mod.BLOCK_BEGIN), 1)
        self.assertIn('o.rebind("SUPER + ALT + V"', updated_voice)
        self.assertIn("omarchy-shell shell summon", updated_voice)
        self.assertIn('{\\"voice\\":true}', updated_voice)
        with tempfile.TemporaryDirectory() as tmp:
            bpath = os.path.join(tmp, "bindings.lua")
            with open(bpath, "w", encoding="utf-8") as f:
                f.write(updated_voice)
            self.assertEqual(config_mod.read_keybind_from_bindings(bpath), "SUPER + ALT + A")
            self.assertEqual(config_mod.read_voice_keybind_from_bindings(bpath), "SUPER + ALT + V")

    def test_layer_rule_block_migration_and_idempotence(self):
        legacy = (
            'require("default.hypr.omarchy")\n\n'
            '-- ScreenLens: disable compositor layer fade to match stock Omarchy overlays.\n'
            'hl.layer_rule({ match = { namespace = "carlos-screenlens" }, no_anim = true, animation = "none" })\n'
        )
        updated = config_mod.apply_layer_rule_text(legacy)
        self.assertIn(config_mod.LAYER_BLOCK_BEGIN, updated)
        self.assertIn(config_mod.LAYER_BLOCK_END, updated)
        self.assertIn('namespace = "screenlens"', updated)
        self.assertNotIn("blur = true", updated)
        self.assertNotIn("carlos-screenlens", updated)
        self.assertEqual(config_mod.apply_layer_rule_text(updated), updated)

        # Opt-in frosted-glass blur enables Omarchy's glass preset and adds blur + ignore_alpha
        # (overlay uses ignore_alpha=0.65 so the dim selection scrim stays crisp for Shift+drag)
        blurred = config_mod.apply_layer_rule_text(updated, blur=True)
        self.assertIn('require("default.hypr.glass")()', blurred)
        self.assertIn('namespace = "^screenlens$"', blurred)
        self.assertIn("blur = true, ignore_alpha = 0.65", blurred)
        self.assertIn('namespace = "^screenlens-pin$"', blurred)
        self.assertIn("blur = true, ignore_alpha = 0.3", blurred)
        self.assertEqual(config_mod.apply_layer_rule_text(blurred, blur=True), blurred)
        # Turning blur back off restores the clean no_anim rule in place
        unblurred = config_mod.apply_layer_rule_text(blurred, blur=False)
        self.assertEqual(unblurred, updated)

    def test_set_frosted_blur_cli_and_keybind_preserves_blur(self):
        with tempfile.TemporaryDirectory() as tmp:
            bindings = os.path.join(tmp, "bindings.lua")
            hyprland = os.path.join(tmp, "hyprland.lua")
            cfg = os.path.join(tmp, "screenlens.json")
            with open(hyprland, "w", encoding="utf-8") as f:
                f.write('require("default.hypr.omarchy")\n')

            proc_on = subprocess.run(
                [
                    "python3",
                    os.path.join(ROOT_DIR, "scripts/config.py"),
                    "--config",
                    cfg,
                    "--hyprland",
                    hyprland,
                    "set-frosted-blur",
                    "on",
                    "--no-reload",
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            res_on = json.loads(proc_on.stdout)
            self.assertTrue(res_on["ok"])
            self.assertTrue(res_on["frostedBlur"])
            self.assertTrue(config_mod.load_config(cfg)["frostedBlur"])
            with open(hyprland, "r", encoding="utf-8") as f:
                hl_on = f.read()
            self.assertIn('require("default.hypr.glass")()', hl_on)
            self.assertIn("blur = true, ignore_alpha = 0.65", hl_on)
            self.assertIn('namespace = "^screenlens-pin$"', hl_on)
            self.assertIn("blur = true, ignore_alpha = 0.3", hl_on)

            # Updating a keybind with --ensure-layer-rule preserves frostedBlur=True
            subprocess.run(
                [
                    "python3",
                    os.path.join(ROOT_DIR, "scripts/config.py"),
                    "--config",
                    cfg,
                    "--bindings",
                    bindings,
                    "--hyprland",
                    hyprland,
                    "set-keybind",
                    "super + alt + k",
                    "--ensure-layer-rule",
                    "--no-reload",
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            with open(hyprland, "r", encoding="utf-8") as f:
                self.assertIn("blur = true, ignore_alpha = 0.65", f.read())

            proc_off = subprocess.run(
                [
                    "python3",
                    os.path.join(ROOT_DIR, "scripts/config.py"),
                    "--config",
                    cfg,
                    "--hyprland",
                    hyprland,
                    "set-frosted-blur",
                    "off",
                    "--no-reload",
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            res_off = json.loads(proc_off.stdout)
            self.assertTrue(res_off["ok"])
            self.assertFalse(res_off["frostedBlur"])
            self.assertFalse(config_mod.load_config(cfg)["frostedBlur"])
            with open(hyprland, "r", encoding="utf-8") as f:
                self.assertNotIn("blur = true", f.read())

    def test_set_keybind_cli_no_reload(self):
        with tempfile.TemporaryDirectory() as tmp:
            bindings = os.path.join(tmp, "bindings.lua")
            hyprland = os.path.join(tmp, "hyprland.lua")
            cfg = os.path.join(tmp, "screenlens.json")
            with open(bindings, "w", encoding="utf-8") as f:
                f.write('-- keep me\no.bind("SUPER + X", "X", "x")\n')
            with open(hyprland, "w", encoding="utf-8") as f:
                f.write('require("default.hypr.omarchy")\n')

            proc = subprocess.run(
                [
                    "python3",
                    os.path.join(ROOT_DIR, "scripts/config.py"),
                    "--config",
                    cfg,
                    "--bindings",
                    bindings,
                    "--hyprland",
                    hyprland,
                    "set-keybind",
                    "super + alt + l",
                    "--ensure-layer-rule",
                    "--no-reload",
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            res = json.loads(proc.stdout)
            self.assertTrue(res["ok"])
            self.assertEqual(res["keybind"], "SUPER + ALT + L")
            self.assertTrue(os.path.isfile(res["backup"]))
            self.assertEqual(config_mod.read_keybind_from_bindings(bindings), "SUPER + ALT + L")
            self.assertEqual(config_mod.load_config(cfg)["keybind"], "SUPER + ALT + L")
            with open(hyprland, "r", encoding="utf-8") as f:
                hl_text = f.read()
            self.assertIn(config_mod.LAYER_BLOCK_BEGIN, hl_text)
            self.assertIn('namespace = "screenlens"', hl_text)

    def test_quick_chips_normalization_and_defaults(self):
        # Empty / missing quickChips yields the 4 built-in defaults
        cfg = config_mod.normalize_config({})
        self.assertEqual(len(cfg["quickChips"]), 4)
        self.assertEqual([c["id"] for c in cfg["quickChips"]], ["explain", "summarize", "translate", "extract"])
        self.assertIn("{{language}}", cfg["quickChips"][2]["prompt"])
        self.assertEqual(cfg["quickChips"][3]["action"], "extract_text")
        self.assertTrue(cfg["smartActionsEnabled"])

        # Partial custom list pads remaining slots with defaults and sanitizes invalid action/task
        custom = config_mod.normalize_config({
            "smartActionsEnabled": False,
            "quickChips": [
                {
                    "id": "fact!",
                    "label": "  Fact-Check  ",
                    "icon": "󰄬",
                    "action": "invalid_kind",
                    "task": "bogus",
                    "prompt": "Verify claims.",
                },
                {
                    "id": "ocr",
                    "label": "Grab Text",
                    "icon": "󰗧",
                    "action": "extract_text",
                    "task": "vision",
                    "prompt": "should be cleared",
                },
            ],
        })
        self.assertFalse(custom["smartActionsEnabled"])
        self.assertEqual(len(custom["quickChips"]), 4)
        self.assertEqual(custom["quickChips"][0]["id"], "fact")
        self.assertEqual(custom["quickChips"][0]["label"], "Fact-Check")
        self.assertEqual(custom["quickChips"][0]["action"], "prompt")
        self.assertEqual(custom["quickChips"][0]["task"], "auto")
        self.assertEqual(custom["quickChips"][1]["action"], "extract_text")
        self.assertEqual(custom["quickChips"][1]["task"], "text")
        self.assertEqual(custom["quickChips"][1]["prompt"], "")
        self.assertEqual(custom["quickChips"][2]["id"], "translate")
        self.assertEqual(custom["quickChips"][3]["id"], "extract")

    def test_malformed_config_refuses_overwrite_and_backs_up(self):
        with tempfile.TemporaryDirectory() as tmp:
            cfg_path = os.path.join(tmp, "screenlens.json")
            with open(cfg_path, "w", encoding="utf-8") as f:
                f.write('{"providers": {"gemini": {"apiKey": "keep-me"}} BROKEN')
            os.chmod(cfg_path, 0o600)

            proc = subprocess.run(
                [
                    "python3",
                    os.path.join(ROOT_DIR, "scripts/config.py"),
                    "--config",
                    cfg_path,
                    "patch",
                    '{"theme":"dark"}',
                ],
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(proc.returncode, 0)
            res = json.loads(proc.stdout)
            self.assertFalse(res["ok"])
            self.assertIn("Malformed config", res["error"])
            # Original malformed file must not be overwritten with defaults.
            with open(cfg_path, "r", encoding="utf-8") as f:
                self.assertIn("keep-me", f.read())
            backups = [fn for fn in os.listdir(tmp) if ".corrupt." in fn]
            self.assertEqual(len(backups), 1)
            self.assertEqual(stat.S_IMODE(os.stat(os.path.join(tmp, backups[0])).st_mode), 0o600)

    def test_voice_keybind_preserves_main_rebind_and_unbound_get(self):
        with tempfile.TemporaryDirectory() as tmp:
            bindings = os.path.join(tmp, "bindings.lua")
            cfg = os.path.join(tmp, "screenlens.json")

            # Bind main with --rebind first (no voice binding).
            subprocess.run(
                [
                    "python3",
                    os.path.join(ROOT_DIR, "scripts/config.py"),
                    "--config",
                    cfg,
                    "--bindings",
                    bindings,
                    "set-keybind",
                    "SUPER + ALT + A",
                    "--rebind",
                    "--no-reload",
                ],
                check=True,
                capture_output=True,
            )
            # `get` must report empty voiceKeybind when managed block has no voice bind.
            get_proc = subprocess.run(
                [
                    "python3",
                    os.path.join(ROOT_DIR, "scripts/config.py"),
                    "--config",
                    cfg,
                    "--bindings",
                    bindings,
                    "get",
                ],
                check=True,
                capture_output=True,
                text=True,
            )
            self.assertEqual(json.loads(get_proc.stdout)["config"]["voiceKeybind"], "")

            # Adding voice keybind without --rebind must preserve main's o.rebind.
            subprocess.run(
                [
                    "python3",
                    os.path.join(ROOT_DIR, "scripts/config.py"),
                    "--config",
                    cfg,
                    "--bindings",
                    bindings,
                    "set-voice-keybind",
                    "SUPER + ALT + V",
                    "--no-reload",
                ],
                check=True,
                capture_output=True,
            )
            with open(bindings, "r", encoding="utf-8") as f:
                text = f.read()
            self.assertIn('o.rebind("SUPER + ALT + A"', text)
            self.assertIn('o.bind("SUPER + ALT + V"', text)

    def test_secret_reference_redaction_and_resolution(self):
        cfg = config_mod.normalize_config({
            "providers": {
                "gemini": {"apiKey": "op://Private/Gemini/credential"},
                "anthropic": {"apiKey": "pass://ai/anthropic"},
                "openai": {"apiKey": "secret-tool://service=screenlens&provider=openai"},
            }
        })
        red = config_mod.redact_config(cfg, env={})
        self.assertEqual(red["providers"]["gemini"]["secretRefScheme"], "op")
        self.assertEqual(red["providers"]["gemini"]["secretRefLabel"], "1Password (op://…)")
        self.assertEqual(red["providers"]["gemini"]["maskedKey"], "1Password (op://…)")
        self.assertEqual(red["providers"]["gemini"]["apiKey"], "")
        self.assertTrue(red["providers"]["gemini"]["hasKey"])
        self.assertEqual(red["providers"]["anthropic"]["secretRefLabel"], "pass (pass://…)")
        self.assertEqual(red["providers"]["openai"]["secretRefLabel"], "Secret Service")

        # Plaintext passthrough remains unchanged
        self.assertEqual(config_mod.resolve_secret_value("sk-plain-1234"), "sk-plain-1234")

        # op:// resolution uses strict argv (never shell)
        fake_ok = mock.Mock(returncode=0, stdout="sk-from-1password\n", stderr="")
        with mock.patch("shutil.which", return_value="/usr/bin/op"), mock.patch("subprocess.run", return_value=fake_ok) as m_run:
            self.assertEqual(config_mod.resolve_secret_value("op://Private/Gemini/credential"), "sk-from-1password")
            m_run.assert_called_once()
            self.assertEqual(m_run.call_args[0][0], ["/usr/bin/op", "read", "--no-newline", "op://Private/Gemini/credential"])

        # pass:// resolution returns first non-empty line and blocks traversal
        fake_pass = mock.Mock(returncode=0, stdout="sk-from-pass\nuser: carlos\n", stderr="")
        with mock.patch("shutil.which", return_value="/usr/bin/pass"), mock.patch("subprocess.run", return_value=fake_pass) as m_run:
            self.assertEqual(config_mod.resolve_secret_value("pass://ai/anthropic"), "sk-from-pass")
            self.assertEqual(m_run.call_args[0][0], ["/usr/bin/pass", "show", "--", "ai/anthropic"])
        with self.assertRaises(ValueError):
            config_mod.resolve_secret_value("pass://../etc/passwd")
        with self.assertRaises(ValueError):
            config_mod.resolve_secret_value("op://bad ref with spaces")

        # secret-tool:// resolution passes flat k/v argv pairs
        fake_st = mock.Mock(returncode=0, stdout="sk-from-keyring\n", stderr="")
        with mock.patch("shutil.which", return_value="/usr/bin/secret-tool"), mock.patch("subprocess.run", return_value=fake_st) as m_run:
            self.assertEqual(
                config_mod.resolve_secret_value("secret-tool://service=screenlens&provider=openai"),
                "sk-from-keyring",
            )
            self.assertEqual(
                m_run.call_args[0][0],
                ["/usr/bin/secret-tool", "lookup", "service", "screenlens", "provider", "openai"],
            )

    def test_hyprland_keybind_conflict_matcher(self):
        self.assertEqual(config_mod.parse_chord_parts("SUPER + ALT + A"), (64 | 8, "A", 0))
        self.assertEqual(config_mod.parse_chord_parts("SUPER + SHIFT + code:192"), (64 | 1, "", 192))

        sample_binds = [
            {"modmask": 64 | 8, "submap": "", "mouse": False, "key": "A", "keycode": 0, "description": "ScreenLens (AI screen overlay)", "arg": "io.github.cgranier.screenlens"},
            {"modmask": 64, "submap": "", "mouse": False, "key": "W", "keycode": 0, "description": "Close active window", "dispatcher": "killactive", "arg": ""},
            {"modmask": 0, "submap": "", "mouse": False, "key": "", "keycode": 192, "description": "Pixelbook Assistant", "dispatcher": "exec", "arg": "foo"},
            {"modmask": 64, "submap": "resize", "mouse": False, "key": "Q", "keycode": 0, "description": "Submap bind", "dispatcher": "exec", "arg": "bar"},
        ]
        # Own ScreenLens binding should be ignored as non-conflicting
        self.assertIsNone(config_mod.find_keybind_conflict("SUPER + ALT + A", sample_binds))
        # Submap-only bind should not conflict with global binds
        self.assertIsNone(config_mod.find_keybind_conflict("SUPER + Q", sample_binds))
        # Regular global conflict reports description
        c_win = config_mod.find_keybind_conflict("super + w", sample_binds)
        self.assertIsNotNone(c_win)
        self.assertEqual(c_win["description"], "Close active window")
        # Hardware keycode conflict (code:192) reports description
        c_code = config_mod.find_keybind_conflict("code:192", sample_binds)
        self.assertIsNotNone(c_code)
        self.assertEqual(c_code["description"], "Pixelbook Assistant")


if __name__ == "__main__":
    unittest.main()
