"""
OpenJarvis Memory Engine — openjarvis_memory.py
Zero-dependency persistent memory backend using SQLite3 + FTS5 with BM25 ranking.
Inspired by the OpenJarvis (open-jarvis/OpenJarvis) local-first personal AI architecture.

Features:
  • Zero external libraries (uses Python's standard sqlite3 module)
  • FTS5 full-text indexing with Porter stemming & BM25 ranking
  • Categorized memory storage: 'fact', 'preference', 'conversation', 'task'
  • Context injection formatting for LLM prompt enhancement
  • Automatic migration from legacy .jarvis_memory.json / .jarvis_extended_memory.json
  • Thread-safe operations with SQLite WAL (Write-Ahead Logging) mode
"""

from __future__ import annotations

import json
import logging
import os
import re
import sqlite3
import threading
import time
from pathlib import Path
from typing import Any, Dict, List, Optional

LOGGER = logging.getLogger("JARVIS.OpenMemory")

DB_PATH = Path(__file__).resolve().parent / ".jarvis_open_memory.db"
_LOCK = threading.RLock()


class OpenJarvisMemory:
    """Thread-safe SQLite + FTS5 Long-Term Memory Engine."""

    def __init__(self, db_path: Path = DB_PATH):
        self.db_path = db_path
        self._local = threading.local()
        self._init_db()
        self._migrate_legacy_json()

    def _get_connection(self) -> sqlite3.Connection:
        """Get or create a thread-local SQLite connection."""
        if not hasattr(self._local, "conn") or self._local.conn is None:
            conn = sqlite3.connect(str(self.db_path), timeout=15.0)
            conn.row_factory = sqlite3.Row
            # Enable WAL mode for high-concurrency read/write
            conn.execute("PRAGMA journal_mode=WAL;")
            conn.execute("PRAGMA synchronous=NORMAL;")
            self._local.conn = conn
        return self._local.conn

    def _init_db(self) -> None:
        """Create tables and FTS5 virtual index."""
        with _LOCK:
            conn = sqlite3.connect(str(self.db_path), timeout=15.0)
            try:
                with conn:
                    # Relational store for structured metadata & preferences
                    conn.execute("""
                        CREATE TABLE IF NOT EXISTS kv_store (
                            key TEXT PRIMARY KEY,
                            value TEXT,
                            category TEXT DEFAULT 'general',
                            updated_at REAL
                        );
                    """)

                    # FTS5 virtual table for full-text BM25 search
                    conn.execute("""
                        CREATE VIRTUAL TABLE IF NOT EXISTS memory_fts USING fts5(
                            content,
                            category,
                            metadata,
                            created_at UNINDEXED,
                            tokenize='porter unicode61'
                        );
                    """)
                LOGGER.info("OpenJarvis SQLite+FTS5 memory tables initialized at %s", self.db_path)
            finally:
                conn.close()

    def store(
        self,
        content: str,
        category: str = "fact",
        metadata: Optional[Dict[str, Any]] = None,
    ) -> int:
        """Store a memory item with full-text indexing."""
        content = content.strip()
        if not content:
            return -1

        # Never persist offline error responses or generic fallbacks
        low = content.lower()
        if "i need internet" in low or "offline right now" in low or "better answer with internet" in low:
            return -1

        meta_str = json.dumps(metadata or {}, ensure_ascii=False)
        created_at = time.time()

        with _LOCK:
            conn = self._get_connection()
            with conn:
                # Check for near-identical duplicate
                cur = conn.execute(
                    "SELECT rowid FROM memory_fts WHERE memory_fts MATCH ? AND category = ? LIMIT 1",
                    (self._clean_query(content), category),
                )
                existing = cur.fetchone()
                if existing:
                    # Update metadata and timestamp
                    rowid = existing["rowid"]
                    conn.execute(
                        "UPDATE memory_fts SET content = ?, metadata = ?, created_at = ? WHERE rowid = ?",
                        (content, meta_str, created_at, rowid),
                    )
                    return rowid

                cur = conn.execute(
                    "INSERT INTO memory_fts (content, category, metadata, created_at) VALUES (?, ?, ?, ?)",
                    (content, category, meta_str, created_at),
                )
                return cur.lastrowid

    def retrieve(
        self,
        query: str,
        limit: int = 5,
        category: Optional[str] = None,
    ) -> List[Dict[str, Any]]:
        """
        Search memory using SQLite FTS5 BM25 relevance ranking.
        Falls back to prefix/OR matching if strict search yields no results.
        """
        clean_q = self._clean_query(query)
        if not clean_q:
            return []

        with _LOCK:
            conn = self._get_connection()
            results: List[Dict[str, Any]] = []

            # Try exact / full phrase match first
            results = self._execute_fts(conn, clean_q, limit, category)

            # If empty, try prefix OR search across individual tokens
            if not results:
                tokens = [t for t in re.findall(r"\w+", query) if len(t) > 2]
                if tokens:
                    or_query = " OR ".join(f"{t}*" for t in tokens)
                    results = self._execute_fts(conn, or_query, limit, category)

            return results

    def _execute_fts(
        self,
        conn: sqlite3.Connection,
        fts_match: str,
        limit: int,
        category: Optional[str],
    ) -> List[Dict[str, Any]]:
        """Run FTS5 query with BM25 score calculation."""
        try:
            if category:
                sql = """
                    SELECT rowid, content, category, metadata, created_at, bm25(memory_fts) as score
                    FROM memory_fts
                    WHERE memory_fts MATCH ? AND category = ?
                    ORDER BY CASE WHEN category IN ('device', 'fact', 'preference') THEN 0 ELSE 1 END, score ASC
                    LIMIT ?
                """
                params = (fts_match, category, limit)
            else:
                sql = """
                    SELECT rowid, content, category, metadata, created_at, bm25(memory_fts) as score
                    FROM memory_fts
                    WHERE memory_fts MATCH ?
                    ORDER BY CASE WHEN category IN ('device', 'fact', 'preference') THEN 0 ELSE 1 END, score ASC
                    LIMIT ?
                """
                params = (fts_match, limit)

            cur = conn.execute(sql, params)
            items = []
            for row in cur.fetchall():
                try:
                    meta = json.loads(row["metadata"])
                except Exception:
                    meta = {}
                items.append({
                    "id": row["rowid"],
                    "content": row["content"],
                    "category": row["category"],
                    "metadata": meta,
                    "created_at": row["created_at"],
                    "score": row["score"],
                })
            return items
        except sqlite3.OperationalError as e:
            LOGGER.debug("FTS query syntax fallback for '%s': %s", fts_match, e)
            return []

    def get_relevant_context(self, user_query: str, limit: int = 4) -> str:
        """
        Retrieve relevant memories and format as a context prompt block
        for LLM injection. Returns empty string if no relevant memories exist.
        """
        memories = self.retrieve(user_query, limit=limit)
        if not memories:
            return ""

        lines = ["[RECALLED USER CONTEXT (from OpenJarvis Memory)]:"]
        for m in memories:
            lines.append(f"• {m['content']}")
        return "\n".join(lines)

    def set_preference(self, key: str, value: Any, category: str = "preference") -> None:
        """Set a structured key-value preference and mirror it to FTS."""
        val_str = json.dumps(value, ensure_ascii=False) if not isinstance(value, str) else value
        now = time.time()
        with _LOCK:
            conn = self._get_connection()
            with conn:
                conn.execute(
                    "INSERT OR REPLACE INTO kv_store (key, value, category, updated_at) VALUES (?, ?, ?, ?)",
                    (key, val_str, category, now),
                )
        # Mirror into FTS for natural language recall
        self.store(f"User preference for {key}: {val_str}", category="preference", metadata={"key": key})

    def get_preference(self, key: str, default: Any = None) -> Any:
        """Get a structured key-value preference."""
        with _LOCK:
            conn = self._get_connection()
            cur = conn.execute("SELECT value FROM kv_store WHERE key = ?", (key,))
            row = cur.fetchone()
            if not row:
                return default
            val = row["value"]
            try:
                return json.loads(val)
            except Exception:
                return val

    def auto_extract(self, user_text: str) -> Optional[str]:
        """
        Detect if the user is explicitly telling JARVIS to remember something.
        Examples:
          "Remember that my favorite team is Real Madrid"
          "Note down: my car number is TN 01 AB 1234"
        """
        patterns = [
            r"^(?:please\s+)?remember\s+(?:that\s+)?(.+)",
            r"^(?:please\s+)?note\s+down(?:\s+that)?:\s*(.+)",
            r"^don't\s+forget\s+(?:that\s+)?(.+)",
            r"^keep\s+in\s+mind\s+(?:that\s+)?(.+)",
        ]
        lower = user_text.strip().lower()
        for p in patterns:
            m = re.match(p, lower, re.IGNORECASE)
            if m:
                fact = m.group(1).strip()
                # Clean leading punctuation
                fact = re.sub(r"^[:\-,\s]+", "", fact)
                if len(fact) > 3:
                    self.store(fact, category="fact", metadata={"source": "auto_extract"})
                    LOGGER.info("Auto-extracted memory: '%s'", fact)
                    return fact
        return None

    def _clean_query(self, query: str) -> str:
        """Sanitize query string for safe FTS5 execution."""
        cleaned = re.sub(r'[^\w\s]', ' ', query)
        words = [w for w in cleaned.split() if len(w) > 1]
        return " ".join(words)

    def _migrate_legacy_json(self) -> None:
        """One-time auto-migration from legacy .jarvis_memory.json."""
        legacy_path = Path(__file__).resolve().parent / ".jarvis_memory.json"
        if not legacy_path.exists():
            return

        try:
            with open(legacy_path, "r", encoding="utf-8") as f:
                data = json.load(f)

            count = 0
            # Migrate preferences
            prefs = data.get("preferences", {})
            for k, v in prefs.items():
                self.set_preference(k, v)
                count += 1

            # Migrate places
            places = data.get("places", {})
            for name, coords in places.items():
                self.store(f"Saved place '{name}': {coords}", category="fact", metadata={"type": "place", "name": name})
                count += 1

            # Migrate contacts
            contacts = data.get("contacts", {})
            for name, detail in contacts.items():
                self.store(f"Contact '{name}': {detail}", category="fact", metadata={"type": "contact", "name": name})
                count += 1

            if count > 0:
                LOGGER.info("Successfully migrated %d items from legacy .jarvis_memory.json to SQLite FTS5", count)
        except Exception as e:
            LOGGER.warning("Could not auto-migrate legacy JSON: %s", e)

    def count(self) -> int:
        """Return total stored memories."""
        with _LOCK:
            conn = self._get_connection()
            cur = conn.execute("SELECT count(*) as c FROM memory_fts")
            row = cur.fetchone()
            return row["c"] if row else 0


# Global singleton instance
OPENJARVIS_MEMORY = OpenJarvisMemory()
