# Groq and quota protection status

The Neural Grid server loads its provider settings from
`AI_Assistant/jarvis.env` and imports `AI_Assistant/jarvis_ai_brain.py`.

## Verified state

- Groq key: configured (the key itself is never printed)
- AI mode: `hybrid`
- Model: `llama-3.1-8b-instant`
- Live Groq probe: successful on 20 June 2026
- Groq rolling budget: 3 network attempts/hour
- Gemini rolling budget: 1 network attempt/hour
- When a budget is exhausted: use the next provider, then the offline reply

Every network attempt is reserved before it is sent. This includes retries,
tool follow-ups, and synthesis requests, so failed calls cannot bypass usage
accounting. HTTP 429 and quota errors are not retried.

## Configuration

Optional overrides in `AI_Assistant/jarvis.env`:

```dotenv
JARVIS_GROQ_HOURLY_LIMIT=3
JARVIS_GEMINI_HOURLY_LIMIT=1
```

Restart the Neural Grid server after changing these values.

## Checks

```powershell
python -m unittest test_quota_protection.py -v
python -c "import sys; sys.path.insert(0, 'AI_Assistant'); from jarvis_rate_guard import status_report; print(status_report())"
```
