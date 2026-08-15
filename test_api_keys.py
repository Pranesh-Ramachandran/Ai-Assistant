"""
Quick API key diagnostic — run with: python test_api_keys.py
"""
import os
from dotenv import load_dotenv

load_dotenv(os.path.join(os.path.dirname(__file__), ".env"))

GROQ_KEY   = os.getenv("GROQ_API_KEY", "")
GEMINI_KEY = os.getenv("GEMINI_API_KEY", "") or os.getenv("GOOGLE_API_KEY", "")

print("=" * 50)
print("JARVIS API Key Diagnostic")
print("=" * 50)

# ── Groq ──────────────────────────────────────────────────────────────────────
print("\n[1] GROQ")
if not GROQ_KEY or GROQ_KEY == "your_groq_api_key_here":
    print("  ✗ GROQ_API_KEY not set in .env")
else:
    print(f"  Key found: {GROQ_KEY[:8]}...")
    try:
        from groq import Groq
        client = Groq(api_key=GROQ_KEY)
        resp = client.chat.completions.create(
            model="llama-3.3-70b-versatile",
            messages=[{"role": "user", "content": "say ok"}],
            max_tokens=5,
        )
        print(f"  ✓ Groq working — response: {resp.choices[0].message.content!r}")
    except Exception as e:
        print(f"  ✗ Groq error: {e}")

# ── Gemini ────────────────────────────────────────────────────────────────────
print("\n[2] GEMINI")
if not GEMINI_KEY or GEMINI_KEY in ("your_google_api_key_here", ""):
    print("  ✗ GEMINI_API_KEY (or GOOGLE_API_KEY) not set in .env")
else:
    print(f"  Key found: {GEMINI_KEY[:8]}...")
    try:
        import google.genai as genai
        client = genai.Client(api_key=GEMINI_KEY)
        resp = client.models.generate_content(model="gemini-1.5-flash", contents="say ok")
        print(f"  ✓ Gemini working — response: {resp.text!r}")
    except Exception as e1:
        # Try legacy SDK
        try:
            import warnings
            with warnings.catch_warnings():
                warnings.simplefilter("ignore", category=FutureWarning)
                import google.generativeai as genai_legacy
            genai_legacy.configure(api_key=GEMINI_KEY)
            model = genai_legacy.GenerativeModel("gemini-1.5-flash-latest")
            resp = model.generate_content("say ok")
            print(f"  ✓ Gemini (legacy SDK) working — response: {resp.text!r}")
        except Exception as e2:
            print(f"  ✗ Gemini error: {e2}")
            if "API_KEY_INVALID" in str(e2) or "invalid" in str(e2).lower():
                print("  → Your API key is invalid or revoked. Get a new one at:")
                print("    https://aistudio.google.com/app/apikey")
            elif "quota" in str(e2).lower() or "429" in str(e2):
                print("  → Quota exceeded. Check usage at:")
                print("    https://console.cloud.google.com/apis/api/generativelanguage.googleapis.com")
            elif "GEMINI_API_KEY" not in os.environ and "GOOGLE_API_KEY" not in os.environ:
                print("  → Key not loaded from .env — check variable name is GEMINI_API_KEY")

print("\n" + "=" * 50)
print("Fix: edit .env and set GEMINI_API_KEY=<your-key>")
print("Get a free key: https://aistudio.google.com/app/apikey")
print("=" * 50)
