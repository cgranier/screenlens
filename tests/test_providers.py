#!/usr/bin/env python3
import importlib.util
import json
import os
import unittest
from unittest import mock

ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
spec = importlib.util.spec_from_file_location("providers", os.path.join(ROOT_DIR, "scripts/providers.py"))
providers_mod = importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(providers_mod)


class ProviderToolsTests(unittest.TestCase):
    def test_key_url_allowlist(self):
        self.assertTrue(providers_mod.get_key_url("gemini").startswith("https://aistudio.google.com/"))
        self.assertTrue(providers_mod.get_key_url("anthropic").startswith("https://console.anthropic.com/"))
        self.assertTrue(providers_mod.get_key_url("openai").startswith("https://platform.openai.com/"))
        self.assertTrue(providers_mod.get_key_url("ollama").startswith("https://ollama.com/"))
        with self.assertRaises(ValueError):
            providers_mod.get_key_url("agent")
        with self.assertRaises(ValueError):
            providers_mod.get_key_url("unknown")

    def test_curated_and_live_model_discovery(self):
        cfg = {"providers": {"gemini": {"apiKey": "", "model": "gemini-2.5-flash"}}}
        res = providers_mod.discover_models("gemini", cfg, live=True, env={})
        self.assertTrue(res["ok"])
        self.assertEqual(res["source"], "curated")
        self.assertIn("gemini-2.5-flash", res["models"])

        with mock.patch.object(
            providers_mod,
            "fetch_json",
            return_value={
                "models": [
                    {"name": "models/gemini-2.5-flash", "supportedGenerationMethods": ["generateContent"]},
                    {"name": "models/gemini-3.0-preview", "supportedGenerationMethods": ["generateContent"]},
                    {"name": "models/embedding-001", "supportedGenerationMethods": ["embedContent"]},
                ]
            },
        ):
            live_res = providers_mod.discover_models("gemini", cfg, live=True, env={"GEMINI_API_KEY": "test-key"})
            self.assertEqual(live_res["source"], "live")
            self.assertIn("gemini-3.0-preview", live_res["models"])
            self.assertNotIn("embedding-001", live_res["models"])

    def test_ollama_discovery_and_host_guard(self):
        with mock.patch.object(
            providers_mod,
            "fetch_json",
            return_value={"models": [{"name": "qwen2.5vl:7b"}, {"name": "llava:latest"}]},
        ):
            res = providers_mod.discover_models(
                "ollama",
                {"providers": {"ollama": {"host": "http://127.0.0.1:11434"}}},
                live=True,
            )
            self.assertTrue(res["ok"])
            self.assertEqual(res["source"], "live")
            self.assertEqual(res["models"][0], "qwen2.5vl:7b")

        bad_test = providers_mod.test_provider(
            "ollama",
            {"providers": {"ollama": {"host": "http://evil.example.com:11434"}}},
            env={},
        )
        self.assertFalse(bad_test["ok"])
        self.assertIn("localhost", bad_test["error"])

        # OLLAMA_HOST env var (including bare host:port form) must be honored
        with mock.patch.object(
            providers_mod,
            "fetch_json",
            return_value={"models": [{"name": "llama3.2-vision"}]},
        ) as m_fetch:
            env_res = providers_mod.test_provider("ollama", {}, env={"OLLAMA_HOST": "127.0.0.1:11435"})
            self.assertTrue(env_res["ok"])
            m_fetch.assert_called_with("http://127.0.0.1:11435/api/tags")

    def test_provider_connection_test(self):
        missing = providers_mod.test_provider("openai", {"providers": {"openai": {"apiKey": ""}}}, env={})
        self.assertFalse(missing["ok"])
        self.assertIn("Missing API key", missing["error"])

        with mock.patch.object(providers_mod, "fetch_json", return_value={"id": "gpt-4.1-mini"}):
            ok_res = providers_mod.test_provider(
                "openai",
                {"providers": {"openai": {"apiKey": "sk-test", "model": "gpt-4.1-mini"}}},
                env={},
            )
            self.assertTrue(ok_res["ok"])
            self.assertEqual(ok_res["detail"], "Connected")
            self.assertIsInstance(ok_res["latencyMs"], int)

    def test_agent_models_are_scoped_per_cli(self):
        agy_sample = "Fetching available models...\ngemini-4-neon-high\tGemini 4 Neon (High)\nclaude-sonnet-5-5-medium\tClaude Sonnet 5.5\n"
        self.assertEqual(
            providers_mod.parse_agy_models_output(agy_sample),
            ["gemini-4-neon-high", "claude-sonnet-5-5-medium"],
        )

        # Offline agy should NOT show Claude's haiku/sonnet/opus aliases.
        agy_offline = providers_mod.discover_models("agent", {}, live=False, cli_override="agy")
        self.assertEqual(agy_offline["effectiveCli"], "agy")
        self.assertEqual(agy_offline["models"], ["default"])
        self.assertNotIn("haiku", agy_offline["models"])

        claude_offline = providers_mod.discover_models("agent", {}, live=False, cli_override="claude")
        self.assertIn("haiku", claude_offline["models"])

    def test_provider_resolves_secret_reference_at_request_time(self):
        cfg = {"providers": {"openai": {"apiKey": "op://Private/OpenAI/key", "model": "gpt-4.1-mini"}}}
        with mock.patch.object(providers_mod, "resolve_secret_value", return_value="sk-resolved-live") as m_res, \
             mock.patch.object(providers_mod, "fetch_json", return_value={"id": "gpt-4.1-mini"}) as m_fetch:
            res = providers_mod.test_provider("openai", cfg, env={})
            self.assertTrue(res["ok"])
            m_res.assert_called_once_with("op://Private/OpenAI/key")
            self.assertEqual(m_fetch.call_args[1]["headers"]["Authorization"], "Bearer sk-resolved-live")


if __name__ == "__main__":
    unittest.main()
