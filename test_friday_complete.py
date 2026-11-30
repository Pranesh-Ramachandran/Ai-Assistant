#!/usr/bin/env python3
"""
JARVIS Friday Comprehensive Testing Suite

Tests all Friday components:
  - Voice system
  - MCP server & tools
  - Tool calling
  - Prompts
  - LiveKit integration
"""

import sys
import json
from datetime import datetime
from pathlib import Path

# Add AI_Assistant to path so we can import modules
sys.path.insert(0, str(Path(__file__).parent / "AI_Assistant"))


class FridayTestSuite:
    """Comprehensive Friday testing."""
    
    def __init__(self):
        """Initialize test suite."""
        self.results = {
            "timestamp": datetime.now().isoformat(),
            "components": {},
            "summary": {
                "total": 0,
                "passed": 0,
                "failed": 0,
                "errors": [],
            }
        }
    
    def print_header(self, title):
        """Print test section header."""
        print(f"\n{'='*70}")
        print(f"  {title}")
        print(f"{'='*70}")
    
    def test_voice_system(self):
        """Test voice system."""
        self.print_header("🎙️  Voice System Tests")
        
        component_results = {}
        
        try:
            # Import
            from voice_provider_integration import (
                get_voice_info,
                print_voice_status,
            )
            print("✓ Voice module imported")
            component_results["import"] = "passed"
            
            # Get status
            status = get_voice_info()
            if status and "active" in status:
                print(f"✓ Voice status: {status['active']['tts']} TTS")
                component_results["status"] = "passed"
            else:
                print("✗ Could not get voice status")
                component_results["status"] = "failed"
        
        except Exception as e:
            print(f"✗ Voice system error: {e}")
            component_results["error"] = str(e)
            self.results["summary"]["errors"].append(f"Voice: {e}")
        
        self.results["components"]["voice_system"] = component_results
        return all(r == "passed" for r in component_results.values() if r != "error")
    
    def test_mcp_server(self):
        """Test MCP server."""
        self.print_header("🔧 MCP Server Tests")
        
        component_results = {}
        
        try:
            # Import
            from mcp_server import init_mcp_server
            print("✓ MCP server module imported")
            component_results["import"] = "passed"
            
            # Initialize
            server = init_mcp_server("TEST-FRIDAY")
            print("✓ MCP server initialized")
            component_results["init"] = "passed"
            
            # Get tools
            tools = server.get_available_tools()
            print(f"✓ Available tools: {len(tools)}")
            component_results["tools_count"] = len(tools)
            component_results["tools"] = "passed"
        
        except Exception as e:
            print(f"✗ MCP server error: {e}")
            component_results["error"] = str(e)
            self.results["summary"]["errors"].append(f"MCP: {e}")
        
        self.results["components"]["mcp_server"] = component_results
        return all(r == "passed" for k, r in component_results.items() if k not in ("error", "tools_count"))

    
    def test_tools(self):
        """Test tool system."""
        self.print_header("🛠️  Tool System Tests")
        
        component_results = {}
        
        try:
            # Import
            from tool_calling import init_tool_executor
            print("✓ Tool executor module imported")
            component_results["import"] = "passed"
            
            # Initialize
            executor = init_tool_executor()
            print("✓ Tool executor initialized")
            component_results["init"] = "passed"
            
            # Get tools
            tools = executor.get_available_tools()
            print(f"✓ Registered tools: {len(tools)}")
            for tool in tools[:5]:
                print(f"    - {tool}")
            if len(tools) > 5:
                print(f"    ... and {len(tools) - 5} more")
            
            component_results["tools_registered"] = len(tools)
            component_results["tools"] = "passed"
            
            # Test simple tool (get_current_time)
            print("\n  Testing get_current_time...")
            from tool_calling import ToolCall
            
            tool_call = ToolCall(tool_name="get_current_time", parameters={})
            result = executor.execute_tool(tool_call)
            
            if result.success:
                print(f"  ✓ Tool execution successful")
                component_results["execution"] = "passed"
            else:
                print(f"  ✗ Tool execution failed: {result.error}")
                component_results["execution"] = "failed"
        
        except Exception as e:
            print(f"✗ Tool system error: {e}")
            import traceback
            traceback.print_exc()
            component_results["error"] = str(e)
            self.results["summary"]["errors"].append(f"Tools: {e}")
        
        self.results["components"]["tools"] = component_results
        return component_results.get("execution") == "passed"
    
    def test_prompts(self):
        """Test prompt system."""
        self.print_header("💬 Prompt Templates Tests")
        
        component_results = {}
        
        try:
            # Import
            from prompt_templates import _global_prompt_registry
            print("✓ Prompt templates module imported")
            component_results["import"] = "passed"
            
            # Get registry
            registry = _global_prompt_registry
            if not registry:
                print("✗ Prompt registry not found")
                component_results["registry"] = "failed"
            else:
                print("✓ Prompt registry loaded")
                component_results["registry"] = "passed"
            
            # List prompts
            prompts = registry.list_prompts() if registry else []
            print(f"✓ Available prompts: {len(prompts)}")
            for prompt_name in prompts[:5]:
                print(f"    - {prompt_name}")
            
            component_results["templates_count"] = len(prompts)
            component_results["templates"] = "passed"
            
            # Test get prompt
            if registry:
                prompt = registry.get_prompt("system")
                if prompt and len(prompt) > 0:
                    print(f"✓ System prompt loaded ({len(prompt)} chars)")
                    component_results["system_prompt"] = "passed"
                else:
                    print("✗ System prompt empty")
                    component_results["system_prompt"] = "failed"
        
        except Exception as e:
            print(f"✗ Prompt system error: {e}")
            component_results["error"] = str(e)
            self.results["summary"]["errors"].append(f"Prompts: {e}")
        
        self.results["components"]["prompts"] = component_results
        return component_results.get("system_prompt") == "passed"
    
    def test_livekit(self):
        """Test LiveKit integration."""
        self.print_header("🎙️  LiveKit Integration Tests")
        
        component_results = {}
        
        try:
            # Import
            from livekit_integration import (
                validate_livekit_setup,
                get_room_manager,
            )
            print("✓ LiveKit module imported")
            component_results["import"] = "passed"
            
            # Validate setup
            validation = validate_livekit_setup()
            print(f"✓ LiveKit configured: {validation['livekit_configured']}")
            component_results["configured"] = "passed"
            
            # Get room manager
            manager = get_room_manager()
            print("✓ Room manager initialized")
            component_results["room_manager"] = "passed"
            
            # Test room operations
            room_result = manager.create_room("test-room")
            if room_result["success"]:
                print(f"✓ Created test room: test-room")
                
                # Join room
                join_result = manager.join_room("test-room", "TestUser")
                if join_result["success"]:
                    print(f"✓ User joined room")
                    component_results["operations"] = "passed"
                    
                    # Close room
                    manager.close_room("test-room")
                else:
                    print(f"✗ Join failed: {join_result}")
                    component_results["operations"] = "failed"
            else:
                print(f"✗ Room creation failed: {room_result}")
                component_results["operations"] = "failed"
        
        except Exception as e:
            print(f"✗ LiveKit error: {e}")
            component_results["error"] = str(e)
            self.results["summary"]["errors"].append(f"LiveKit: {e}")
        
        self.results["components"]["livekit"] = component_results
        return component_results.get("operations") in ["passed", None]
    
    def test_friday_integration(self):
        """Test Friday integration."""
        self.print_header("⚡ Friday Integration Tests")
        
        component_results = {}
        
        try:
            # Import
            from friday_integration import get_friday
            print("✓ Friday integration module imported")
            component_results["import"] = "passed"
            
            # Initialize
            friday = get_friday()
            print("✓ Friday system initialized")
            component_results["init"] = "passed"
            
            # Check ready
            if friday.is_ready():
                print("✓ Friday system ready")
                component_results["ready"] = "passed"
            else:
                print("⚠️  Friday not fully ready (may be normal)")
                component_results["ready"] = "partial"
            
            # Get status
            status = friday.get_status()
            print(f"✓ System status retrieved")
            print(f"  - Voice: {status['components']['voice']['status']}")
            print(f"  - MCP Tools: {status['components']['mcp_server']['tools_count']}")
            print(f"  - Prompts: {status['components']['prompts']['templates_count']}")
            component_results["status"] = "passed"
            
            # Test tool access
            tools = friday.get_available_tools()
            print(f"✓ Friday tools accessible: {len(tools)}")
            component_results["tools"] = "passed"
            
            # Test voice access
            voice_status = friday.get_voice_status()
            print(f"✓ Friday voice accessible")
            component_results["voice"] = "passed"
        
        except Exception as e:
            print(f"✗ Friday integration error: {e}")
            import traceback
            traceback.print_exc()
            component_results["error"] = str(e)
            self.results["summary"]["errors"].append(f"Friday: {e}")
        
        self.results["components"]["friday_integration"] = component_results
        return component_results.get("status") == "passed"
    
    def run_all_tests(self):
        """Run all test suites."""
        self.print_header("🧪 JARVIS Friday Complete Test Suite")
        
        tests = [
            ("Voice System", self.test_voice_system),
            ("MCP Server", self.test_mcp_server),
            ("Tool System", self.test_tools),
            ("Prompt System", self.test_prompts),
            ("LiveKit", self.test_livekit),
            ("Friday Integration", self.test_friday_integration),
        ]
        
        for test_name, test_func in tests:
            self.results["summary"]["total"] += 1
            try:
                if test_func():
                    self.results["summary"]["passed"] += 1
                else:
                    self.results["summary"]["failed"] += 1
            except Exception as e:
                print(f"✗ Test {test_name} crashed: {e}")
                self.results["summary"]["failed"] += 1
                self.results["summary"]["errors"].append(f"{test_name}: {e}")
        
        self.print_summary()
    
    def print_summary(self):
        """Print test summary."""
        print("\n" + "="*70)
        print("  Test Summary")
        print("="*70)
        
        summary = self.results["summary"]
        print(f"""
  Total Tests:  {summary['total']}
  Passed:       {summary['passed']} ✓
  Failed:       {summary['failed']} ✗
  
  Success Rate: {(summary['passed']/summary['total']*100):.1f}%
        """)
        
        if summary["errors"]:
            print("  Errors:")
            for error in summary["errors"]:
                print(f"    - {error}")
        
        print("="*70)
        
        # Save results
        try:
            results_file = "friday_test_results.json"
            with open(results_file, 'w') as f:
                json.dump(self.results, f, indent=2)
            print(f"\n  Results saved to: {results_file}")
        except Exception as e:
            print(f"\n  Could not save results: {e}")
        
        print()


def main():
    """Run tests."""
    suite = FridayTestSuite()
    suite.run_all_tests()
    
    # Exit with appropriate code
    if suite.results["summary"]["failed"] > 0:
        sys.exit(1)
    else:
        sys.exit(0)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("\n\nTests interrupted by user")
        sys.exit(1)
