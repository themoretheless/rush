// For a compiler that has compiled itself (tools/make.rush self): it has no server for agents (mcpmain.r) and no sandbox of the system
fn mcp_help(mut b: Bytes) {}
fn mcp_started() -> int { return 0 - 1 }
fn rush_os_sandbox(rights_text: Bytes) -> bool { return false }
