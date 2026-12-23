// Edges of the control flow graph of a RIR function for the memory trace: called at the end of the first walk, before mt_end
fn mt_edges(mut t: Mt, m: Ir, f: int) {
    if t.pass == 2 { return }
    mut b = m.fun.first[f]
    while b >= 0 {
        let n = n_succ(m, b)
        for i in irange(0, n) { mt_edge(t, b, succ_at(m, b, i)) }
        b = m.blk.nx[b]
    }
}
