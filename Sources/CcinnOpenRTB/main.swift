// CcinnOpenRTB — a native OpenRTB ad rendering and tracking simulator for macOS.
import CcinnOpenRTBKit

// For a coding agent: an MCP server on stdio, before anything of AppKit starts.
if MCPProxy.isRequested() { MCPProxy.run() }
AgentBridge.servesAgents = true
CcinnOpenRTBApp.main()
