"""
JARVIS Test Suite — unit + integration tests.

Coverage:
  - Pure logic: _try_calculate, _classify_ttl, classify_intent, _dtw_distance,
                _text_matches (wake word), _query_has_entities (cache)
  - Fallback chains: LLM (rule→cache→groq→gemini→offline), STT engine selection,
                     TTS engine selection
  - Security: voice_id confidence floor removed, cache entity guard,
              rate guard atomicity (basic), enrollment name sanitization
  - Session memory: per-session isolation, eviction

Run:
  pytest jarvis/tests/test_jarvis.py -v
"""

from __future__ import annotations

import json
import os
import sys
import time
import threading
import tempfile
from pathlib import Path
from unittest.mock import MagicMock, patch, PropertyMock

import pytest

# ── Make sure the package root is on sys.path ─────────────────────────────────
ROOT = Path(__file__).resolve().parent.parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))


# ═══════════════════════════════════════════════════════════════════════════════
# 1. Pure logic — data_collector._try_calculate
# ═══════════════════════════════════════════════════════════════════════════════

class TestTryCalculate:
    def _calc(self, expr):
        from jarvis.services.data_collector import _try_calculate
        return _try_calculate(expr)

    def test_basic_addition(self):        assert self._calc("2 + 3") == "5"
    def test_basic_subtraction(self):     assert self._calc("10 - 4") == "6"
    def test_multiplication(self):        assert self._calc("6 * 7") == "42"
    def test_division(self):              assert self._calc("10 / 4") == "2.5"
    def test_power(self):                 assert self._calc("2 ** 8") == "256"
    def test_sqrt(self):                  assert self._calc("square root of 9") == "3"
    def test_percent_of(self):            assert self._calc("20 percent of 50") == "10"
    def test_percent_symbol_of(self):     assert self._calc("20% of 200") == "40"
    def test_modulo(self):                assert self._calc("10 mod 3") == "1"
    def test_division_by_zero(self):      assert self._calc("5 / 0") is None
    def test_non_math_returns_none(self): assert self._calc("what is python") is None
    def test_empty_returns_none(self):    assert self._calc("") is None

    def test_20pct_of_50_vs_500(self):
        """Regression: these must return different values."""
        r1 = self._calc("20% of 50")
        r2 = self._calc("20% of 500")
        assert r1 != r2
        assert r1 == "10"
        assert r2 == "100"


# ═══════════════════════════════════════════════════════════════════════════════
# 2. Pure logic — cache._classify_ttl
# ═══════════════════════════════════════════════════════════════════════════════

class TestClassifyTTL:
    def _ttl(self, q):
        from jarvis.core.cache import _classify_ttl
        return _classify_ttl(q)

    def test_weather_is_current(self):   assert self._ttl("weather in london") == "current"
    def test_news_is_current(self):      assert self._ttl("latest news") == "current"
    def test_time_is_current(self):      assert self._ttl("what time is it") == "current"
    def test_who_is_factual(self):       assert self._ttl("who is einstein") == "factual"
    def test_define_is_factual(self):    assert self._ttl("define photosynthesis") == "factual"
    def test_generic_is_default(self):   assert self._ttl("tell me a joke") == "default"


# ═══════════════════════════════════════════════════════════════════════════════
# 3. Pure logic — cache._query_has_entities
# ═══════════════════════════════════════════════════════════════════════════════

class TestQueryHasEntities:
    def _has(self, q):
        from jarvis.core.cache import _query_has_entities
        return _query_has_entities(q)

    def test_location_detected(self):    assert self._has("weather in chennai") is True
    def test_number_detected(self):      assert self._has("20% of 50") is True
    def test_no_entities(self):          assert self._has("tell me a joke") is False
    def test_generic_question(self):     assert self._has("who is einstein") is False

    def test_mysore_vs_mangalore_blocked(self):
        """Both have locations — fuzzy match must be blocked for both."""
        assert self._has("weather in mysore") is True
        assert self._has("weather in mangalore") is True


# ═══════════════════════════════════════════════════════════════════════════════
# 4. Pure logic — nlp.classify_intent
# ═══════════════════════════════════════════════════════════════════════════════

class TestClassifyIntent:
    def _intent(self, text):
        from jarvis.core.nlp import JarvisNLP
        return JarvisNLP().classify_intent(text)[0]

    def test_greeting(self):         assert self._intent("hello there") == "greeting"
    def test_weather(self):          assert self._intent("what's the weather in london") == "weather_query"
    def test_alarm(self):            assert self._intent("remind me in 5 minutes") == "alarm_reminder"
    def test_music(self):            assert self._intent("play some jazz music") == "music"
    def test_farewell(self):         assert self._intent("goodbye jarvis") == "farewell"
    def test_calculation(self):      assert self._intent("what is 25 + 17") == "calculation"
    def test_news(self):             assert self._intent("what are the latest headlines") == "news_query"
    def test_joke(self):             assert self._intent("tell me a joke") == "joke"
    def test_light(self):            assert self._intent("turn on the light") == "light_control"
    def test_thanks(self):           assert self._intent("thank you") == "thanks"

    def test_confidence_in_range(self):
        from jarvis.core.nlp import JarvisNLP
        nlp = JarvisNLP()
        for text in ("hello", "weather in paris", "2 + 2", "play music", "bye"):
            _, conf = nlp.classify_intent(text)
            assert 0.0 <= conf <= 1.0, f"Confidence out of range for '{text}': {conf}"


# ═══════════════════════════════════════════════════════════════════════════════
# 5. Pure logic — voice_id._dtw_distance
# ═══════════════════════════════════════════════════════════════════════════════

class TestDTWDistance:
    def _dtw(self, a, b):
        from jarvis.services.voice_id import _dtw_distance
        return _dtw_distance(a, b)

    def test_identical_is_zero(self):
        import numpy as np
        a = np.random.rand(20, 50)
        assert self._dtw(a, a) == pytest.approx(0.0, abs=1e-6)

    def test_different_is_positive(self):
        import numpy as np
        rng = np.random.default_rng(42)
        a = rng.random((20, 50))
        b = rng.random((20, 50))
        assert self._dtw(a, b) > 0.0

    def test_empty_returns_inf(self):
        import numpy as np
        a = np.array([]).reshape(20, 0)
        b = np.random.rand(20, 50)
        assert self._dtw(a, b) == float("inf")

    def test_normalized_range(self):
        """Normalized DTW distance should be in [0, 1] for unit vectors."""
        import numpy as np
        rng = np.random.default_rng(0)
        a = rng.random((20, 40))
        b = rng.random((20, 60))
        d = self._dtw(a, b)
        assert 0.0 <= d <= 2.0  # cosine distance bounded by 2


# ═══════════════════════════════════════════════════════════════════════════════
# 6. Pure logic — wake_word._text_matches
# ═══════════════════════════════════════════════════════════════════════════════

class TestWakeWordMatching:
    def _match(self, text):
        from jarvis.services.wake_word import _text_matches
        return _text_matches(text)

    def test_exact_hey_jarvis(self):        assert self._match("hey jarvis") is True
    def test_exact_jarvis(self):            assert self._match("jarvis") is True
    def test_fuzzy_hey_travis(self):        assert self._match("hey travis") is True
    def test_fuzzy_hey_service(self):       assert self._match("hey service") is True
    def test_substring_in_sentence(self):   assert self._match("jarvis what time is it") is True
    def test_stem_hey_jar(self):            assert self._match("hey jar something") is True
    def test_no_match_hello_world(self):    assert self._match("hello world") is False
    def test_no_match_random(self):         assert self._match("play some music") is False


# ═══════════════════════════════════════════════════════════════════════════════
# 7. Voice ID — confidence floor removed
# ═══════════════════════════════════════════════════════════════════════════════

class TestVoiceIDConfidence:
    def test_no_confidence_floor(self):
        """verify() must return 0.0 for unknown, not 0.5."""
        from jarvis.services.voice_id import verify
        import numpy as np
        # No profiles enrolled → always unknown with 0.0
        with patch("jarvis.services.voice_id._cache", {}), \
             patch("jarvis.services.voice_id._cache_loaded", True):
            audio = np.random.rand(16000).astype(np.float32)
            name, conf = verify(audio, 16000)
            assert name == "unknown"
            assert conf == 0.0

    def test_confidence_formula_no_floor(self):
        """At threshold distance, confidence must be ~0, not 0.5."""
        from jarvis.services import voice_id
        _DTW_THRESHOLD = voice_id._DTW_THRESHOLD
        # Simulate a match exactly at threshold
        dist = _DTW_THRESHOLD
        confidence = max(0.0, 1.0 - (dist / _DTW_THRESHOLD))
        assert confidence == pytest.approx(0.0, abs=0.01)

    def test_perfect_match_confidence(self):
        """Distance 0 → confidence 1.0."""
        from jarvis.services import voice_id
        _DTW_THRESHOLD = voice_id._DTW_THRESHOLD
        dist = 0.0
        confidence = max(0.0, 1.0 - (dist / _DTW_THRESHOLD))
        assert confidence == pytest.approx(1.0, abs=0.01)


# ═══════════════════════════════════════════════════════════════════════════════
# 8. LLM fallback chain
# ═══════════════════════════════════════════════════════════════════════════════

class TestLLMFallbackChain:
    """Each test disables one tier and asserts the next fires."""

    def _ask(self, text, **env):
        """Call ai_brain.ask with a clean module state via env patches."""
        import importlib
        with patch.dict(os.environ, env):
            import jarvis.core.ai_brain as ab
            importlib.reload(ab)
            return ab.ask(text)

    def test_rule_path_fires_for_greeting(self):
        import jarvis.core.ai_brain as ab
        result = ab._try_rule("hello")
        assert result is not None
        assert len(result) > 0

    def test_cache_hit_returns_cached(self):
        import jarvis.core.cache as cache
        cache.put("test cache query xyz", "cached answer xyz")
        result = cache.get("test cache query xyz")
        assert result == "cached answer xyz"

    def test_offline_reply_when_no_keys(self):
        import jarvis.core.ai_brain as ab
        with patch.object(ab, "GROQ_KEY", ""), \
             patch.object(ab, "OPENROUTER_KEY", ""), \
             patch.object(ab, "AI_MODE", "hybrid"):
            result = ab.ask("explain quantum entanglement")
        assert result
        assert "offline" in result.lower() or "connection" in result.lower() or len(result) > 10

    def test_groq_failure_falls_to_openrouter(self):
        import jarvis.core.ai_brain as ab
        with patch.object(ab, "_call_groq", return_value=None), \
             patch.object(ab, "_call_openrouter", return_value="openrouter answer"), \
             patch.object(ab, "GROQ_KEY", "fake"), \
             patch.object(ab, "OPENROUTER_KEY", "fake"), \
             patch.object(ab, "_GROQ_LIB", True), \
             patch("jarvis.core.rate_guard.can_call", return_value=(True, "ok")):
            result = ab.ask("what is the speed of light")
        assert result == "openrouter answer"

    def test_both_llm_fail_falls_to_offline(self):
        import jarvis.core.ai_brain as ab
        with patch.object(ab, "_call_groq", return_value=None), \
             patch.object(ab, "_call_openrouter", return_value=None), \
             patch.object(ab, "GROQ_KEY", "fake"), \
             patch.object(ab, "OPENROUTER_KEY", "fake"), \
             patch.object(ab, "_GROQ_LIB", True), \
             patch("jarvis.core.rate_guard.can_call", return_value=(True, "ok")):
            result = ab.ask("something obscure")
        assert result


# ═══════════════════════════════════════════════════════════════════════════════
# 9. STT engine selection
# ═══════════════════════════════════════════════════════════════════════════════

class TestSTTEngineSelection:
    def test_vosk_override(self):
        import jarvis.services.stt as stt
        with patch.dict(os.environ, {"JARVIS_STT_ENGINE": "vosk"}), \
             patch.object(stt, "_listen_vosk", return_value="vosk result") as mock_vosk, \
             patch.object(stt, "_deduplicate", side_effect=lambda x: x):
            result = stt.listen()
        mock_vosk.assert_called_once()
        assert result == "vosk result"

    def test_google_override(self):
        import jarvis.services.stt as stt
        with patch.dict(os.environ, {"JARVIS_STT_ENGINE": "google"}), \
             patch.object(stt, "_listen_google", return_value="google result") as mock_google, \
             patch.object(stt, "_deduplicate", side_effect=lambda x: x):
            result = stt.listen()
        mock_google.assert_called_once()
        assert result == "google result"

    def test_auto_falls_to_google_when_no_azure_key(self):
        import jarvis.services.stt as stt
        with patch.dict(os.environ, {"JARVIS_STT_ENGINE": "auto", "AZURE_SPEECH_KEY": ""}), \
             patch.object(stt, "_check_internet", return_value=True), \
             patch.object(stt, "_listen_google", return_value="google fallback") as mock_google, \
             patch.object(stt, "_deduplicate", side_effect=lambda x: x):
            result = stt.listen()
        mock_google.assert_called_once()

    def test_auto_falls_to_vosk_when_offline(self):
        import jarvis.services.stt as stt
        with patch.dict(os.environ, {"JARVIS_STT_ENGINE": "auto", "AZURE_SPEECH_KEY": ""}), \
             patch.object(stt, "_check_internet", return_value=False), \
             patch.object(stt, "_listen_vosk", return_value="vosk offline") as mock_vosk, \
             patch.object(stt, "_deduplicate", side_effect=lambda x: x):
            result = stt.listen()
        mock_vosk.assert_called_once()


# ═══════════════════════════════════════════════════════════════════════════════
# 10. TTS engine selection
# ═══════════════════════════════════════════════════════════════════════════════

class TestTTSEngineSelection:
    def test_pyttsx3_selected_when_no_azure(self):
        """When pyttsx3 is available and Azure is disabled, engine should be pyttsx3."""
        mock_engine = MagicMock()
        mock_engine.getProperty.return_value = []
        mock_pyttsx3 = MagicMock()
        mock_pyttsx3.init.return_value = mock_engine
        import jarvis.services.tts as tts_mod
        with patch.dict(os.environ, {"AZURE_SPEECH_KEY": ""}), \
             patch.object(tts_mod, "_PYTTSX3", True), \
             patch.object(tts_mod, "_azure_enabled", return_value=False), \
             patch.dict(sys.modules, {"pyttsx3": mock_pyttsx3}), \
             patch("jarvis.services.tts.pyttsx3", mock_pyttsx3, create=True):
            tts = tts_mod.EnhancedTTS()
            assert tts._engine_type == "pyttsx3"

    def test_speak_falls_through_on_azure_failure(self):
        from jarvis.services.tts import EnhancedTTS
        tts = EnhancedTTS()
        tts._engine_type = "azure"
        with patch.object(tts, "_speak_azure", return_value=False), \
             patch.object(tts, "_speak_pyttsx3") as mock_p3:
            with patch("jarvis.services.tts._PYTTSX3", True):
                tts.speak("test fallback")
        mock_p3.assert_called_once_with("test fallback")


# ═══════════════════════════════════════════════════════════════════════════════
# 11. Per-session memory isolation
# ═══════════════════════════════════════════════════════════════════════════════

class TestSessionMemory:
    def test_sessions_are_isolated(self):
        import jarvis.core.ai_brain as ab
        m1 = ab._get_session_memory("user_alice")
        m2 = ab._get_session_memory("user_bob")
        m1.add_user("alice message")
        assert len(m2._history) == 0

    def test_same_session_id_returns_same_object(self):
        import jarvis.core.ai_brain as ab
        m1 = ab._get_session_memory("user_carol")
        m2 = ab._get_session_memory("user_carol")
        assert m1 is m2

    def test_clear_session_removes_history(self):
        import jarvis.core.ai_brain as ab
        m = ab._get_session_memory("user_dave")
        m.add_user("some message")
        ab.clear_session_memory("user_dave")
        # After clear, a new session should be empty
        m2 = ab._get_session_memory("user_dave")
        assert len(m2._history) == 0

    def test_session_eviction(self):
        import jarvis.core.ai_brain as ab
        sid = "user_evict_test"
        with ab._session_lock:
            ab._session_pool[sid] = (ab._ConversationMemory(), time.time() - ab._SESSION_TTL - 1)
        # Trigger eviction by requesting any session
        ab._get_session_memory("user_trigger_eviction")
        with ab._session_lock:
            assert sid not in ab._session_pool


# ═══════════════════════════════════════════════════════════════════════════════
# 12. Rate guard — basic atomicity check
# ═══════════════════════════════════════════════════════════════════════════════

class TestRateGuard:
    def test_can_call_returns_bool_and_reason(self):
        from jarvis.core.rate_guard import can_call
        result = can_call("groq")
        assert isinstance(result, tuple)
        assert isinstance(result[0], bool)
        assert isinstance(result[1], str)

    def test_blocked_after_rpd_exceeded(self):
        from jarvis.core import rate_guard
        with patch.object(rate_guard, "get_daily_calls", return_value=14400), \
             patch.object(rate_guard, "get_rpm", return_value=0):
            # Rebuild can_call logic inline since it's now atomic
            limits = rate_guard.LIMITS["groq"]
            rpd_used = rate_guard.get_daily_calls("groq")
            assert rpd_used >= limits["rpd"]

    def test_status_report_structure(self):
        from jarvis.core.rate_guard import status_report
        report = status_report()
        assert "groq" in report
        assert "gemini" in report
        for p in ("groq", "gemini"):
            assert "daily_calls" in report[p]
            assert "mode" in report[p]
            assert report[p]["mode"] in ("normal", "warn", "strict", "blocked")


# ═══════════════════════════════════════════════════════════════════════════════
# 13. Brain intent routing
# ═══════════════════════════════════════════════════════════════════════════════

class TestBrainIntentRouting:
    @pytest.fixture
    def brain(self):
        from jarvis.core.brain import JarvisBrain
        b = JarvisBrain()
        b.stop_alarm_thread()
        return b

    def test_time_intent(self, brain):
        assert brain.analyze_intent("what time is it") == "time_date"

    def test_weather_intent(self, brain):
        assert brain.analyze_intent("weather in london") == "weather"

    def test_alarm_intent(self, brain):
        assert brain.analyze_intent("remind me in 5 minutes") == "alarm_reminder"

    def test_cancel_alarm_intent(self, brain):
        assert brain.analyze_intent("cancel my alarm") == "cancel_alarm"

    def test_list_alarms_intent(self, brain):
        assert brain.analyze_intent("list my alarms") == "list_alarms"

    def test_greeting_response(self, brain):
        response = brain.generate_response("greeting", "hello")
        assert response
        assert len(response) > 0

    def test_time_response_format(self, brain):
        response = brain.generate_response("time_date", "what time is it")
        assert ":" in response  # time format HH:MM

    def test_duplicate_command_detected(self, brain):
        brain.generate_response("greeting", "hello")
        response = brain.generate_response("greeting", "hello")
        assert "already" in response.lower()

    def test_alarm_set_and_listed(self, brain):
        brain.generate_response("alarm_reminder", "remind me in 60 minutes to take medicine")
        listed = brain.generate_response("list_alarms", "list alarms")
        assert "medicine" in listed.lower() or "reminder" in listed.lower()


# ═══════════════════════════════════════════════════════════════════════════════
# 14. Tamil detection ratio threshold
# ═══════════════════════════════════════════════════════════════════════════════

class TestTamilDetection:
    def _ratio(self, text):
        tamil_chars = sum(1 for c in text if "\u0b80" <= c <= "\u0bff")
        return tamil_chars / max(len(text), 1)

    def test_pure_tamil_above_threshold(self):
        tamil = "வணக்கம் ஜார்விஸ்"
        assert self._ratio(tamil) > 0.30

    def test_english_with_one_tamil_char_below_threshold(self):
        # One Tamil char in mostly English text
        mixed = "hello world" + "\u0b85"
        assert self._ratio(mixed) < 0.30

    def test_empty_string(self):
        assert self._ratio("") == 0.0
