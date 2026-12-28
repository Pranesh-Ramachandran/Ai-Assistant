"""Pluggable Tool / Skill Registry for ASTRA.

Decouples IoT, Data Collector, Vision, Documents, and Screen Reader
skills from `jarvis_ai_brain.py`. New skills register a handler +
JSON schema here and risky categories automatically pass through
`ActionGate` before execution.
"""
from __future__ import annotations

import json
from dataclasses import dataclass, field
from typing import Any, Callable, Dict, List, Optional

from action_gate import ACTION_GATE
from config_manager import get_logger

logger = get_logger("ASTRA.ToolRegistry")


@dataclass
class ToolSpec:
    name: str
    description: str
    parameters: Dict[str, Any]
    handler: Callable[..., Any]
    category: str = "general"
    risky: bool = False
    metadata: Dict[str, Any] = field(default_factory=dict)

    def to_openai_schema(self) -> Dict[str, Any]:
        return {
            "type": "function",
            "function": {
                "name": self.name,
                "description": self.description,
                "parameters": self.parameters,
            },
        }


class ToolRegistry:
    """Central registry for ASTRA tools and plugin skills."""

    def __init__(self) -> None:
        self._tools: Dict[str, ToolSpec] = {}

    def register(
        self,
        name: str,
        description: str,
        parameters: Dict[str, Any],
        handler: Callable[..., Any],
        *,
        category: str = "general",
        risky: bool = False,
    ) -> None:
        self._tools[name] = ToolSpec(
            name=name,
            description=description,
            parameters=parameters,
            handler=handler,
            category=category,
            risky=risky,
        )

    def unregister(self, name: str) -> None:
        self._tools.pop(name, None)

    def has(self, name: str) -> bool:
        return name in self._tools

    def list_tools(self) -> List[Dict[str, Any]]:
        return [
            {
                "name": t.name,
                "category": t.category,
                "risky": t.risky,
                "description": t.description,
            }
            for t in self._tools.values()
        ]

    def to_openai_schemas(self) -> List[Dict[str, Any]]:
        return [t.to_openai_schema() for t in self._tools.values()]

    def execute(
        self,
        name: str,
        args: Optional[Dict[str, Any]] = None,
        *,
        is_owner_voice: Optional[bool] = None,
        speaker: str = "Owner",
        confirm_token: Optional[str] = None,
    ) -> str:
        spec = self._tools.get(name)
        if not spec:
            return json.dumps({"ok": False, "error": f"Unknown tool: {name}"})

        call_args = args or {}
        if spec.risky:
            decision = ACTION_GATE.authorize(
                name,
                spec.category,
                call_args,
                is_owner_voice=is_owner_voice,
                speaker=speaker,
                confirm_token=confirm_token,
            )
            if not decision.allowed:
                return json.dumps({
                    "ok": False,
                    "blocked": True,
                    "needs_confirm": decision.needs_confirm,
                    "confirm_token": decision.confirm_token,
                    "reason": decision.reason,
                })

        try:
            result = spec.handler(**call_args)
            return result if isinstance(result, str) else json.dumps(result, ensure_ascii=False)
        except Exception as e:
            logger.warning("Tool '%s' failed: %s", name, e)
            return json.dumps({"ok": False, "error": str(e)})


def _register_builtin_skills(registry: ToolRegistry) -> None:
    """Wire built-in skill adapters lazily so optional modules don't fail startup."""

    def _iot_handler(command: str = "", device: str = "") -> str:
        query = f"{command} {device}".strip()
        try:
            from smart_home import execute_smart_home_command
            return str(execute_smart_home_command(query))
        except Exception:
            try:
                from iot_assistant import handle_iot_command
                return str(handle_iot_command(query))
            except Exception as e:
                return f"IoT unavailable: {e}"

    def _data_collector_handler(action: str = "summary", topic: str = "") -> str:
        try:
            import data_collector
            if hasattr(data_collector, "collect_user_data"):
                return str(data_collector.collect_user_data(topic or action))
            return f"Data collector active for '{topic or action}'."
        except Exception as e:
            return f"Data collector unavailable: {e}"

    def _vision_handler(question: str = "What is on screen?") -> str:
        try:
            from screen_vision import analyze_screen
            return str(analyze_screen(question))
        except Exception:
            try:
                from vision_module import describe_camera_scene
                return str(describe_camera_scene(question))
            except Exception as e:
                return f"Vision unavailable: {e}"

    def _document_handler(file_path: str = "", query: str = "") -> str:
        try:
            from placement_form_filler import read_document_text
            return str(read_document_text(file_path, query))
        except Exception as e:
            return f"Document handler unavailable: {e}"

    def _screen_reader_handler(action: str = "read", target: str = "") -> str:
        try:
            import screen_controller
            if hasattr(screen_controller, "perform_screen_action"):
                return str(screen_controller.perform_screen_action(action, target))
            return f"Screen reader action '{action}' queued for '{target}'."
        except Exception as e:
            return f"Screen reader unavailable: {e}"

    registry.register(
        "iot_control",
        "Control smart-home / IoT devices (lights, plugs, switches).",
        {
            "type": "object",
            "properties": {
                "command": {"type": "string"},
                "device": {"type": "string"},
            },
            "required": ["command"],
        },
        _iot_handler,
        category="iot",
        risky=True,
    )
    registry.register(
        "data_collector",
        "Query or record structured personal data and telemetry.",
        {
            "type": "object",
            "properties": {
                "action": {"type": "string"},
                "topic": {"type": "string"},
            },
        },
        _data_collector_handler,
        category="data",
        risky=False,
    )
    registry.register(
        "vision_inspect",
        "Inspect camera frame or desktop screen content.",
        {
            "type": "object",
            "properties": {"question": {"type": "string"}},
        },
        _vision_handler,
        category="vision",
        risky=False,
    )
    registry.register(
        "document_read",
        "Read or extract fields from documents and forms.",
        {
            "type": "object",
            "properties": {
                "file_path": {"type": "string"},
                "query": {"type": "string"},
            },
        },
        _document_handler,
        category="documents",
        risky=False,
    )
    registry.register(
        "screen_reader_action",
        "Read or interact with UI elements via the screen reader / accessibility controller.",
        {
            "type": "object",
            "properties": {
                "action": {"type": "string"},
                "target": {"type": "string"},
            },
            "required": ["action"],
        },
        _screen_reader_handler,
        category="screen_reader",
        risky=True,
    )


TOOL_REGISTRY = ToolRegistry()
_register_builtin_skills(TOOL_REGISTRY)
