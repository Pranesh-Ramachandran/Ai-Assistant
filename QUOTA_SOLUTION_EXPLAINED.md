# Quota exhaustion prevention

The active Neural Grid runtime previously counted only successful API
responses. A single chat request could therefore create several uncounted
network attempts through retries and tool-response synthesis.

The prevention path now:

1. Handles rules and local tools without an API call when possible.
2. Checks the provider's rolling hourly, per-minute, and daily limits.
3. Atomically records an attempt before network I/O.
4. Never retries HTTP 429, quota, resource-exhausted, or local guard errors.
5. Falls back from Groq to Gemini and then to offline handling.

Default rolling budgets are 3 Groq attempts/hour and 1 Gemini attempt/hour.
They can be changed with `JARVIS_GROQ_HOURLY_LIMIT` and
`JARVIS_GEMINI_HOURLY_LIMIT` in `AI_Assistant/jarvis.env`.

The usage database is integrity-checked on startup. If it is corrupt, JARVIS
archives it with a `.corrupt-<timestamp>` suffix and safely creates a new one.
