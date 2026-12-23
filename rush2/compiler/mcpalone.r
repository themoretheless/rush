// The program `rush-mcp`: the server alone, for its tests. In `rush` the driver begins it (rush.r)
fn main() -> int {
    let status = mcp_started()
    return if status >= 0 { status } else { mcp_main() }
}
