use llm

// End-to-end mini decoder-only Transformer (vocab=8, dim=4, GQA 2Q/1KV, hidden=6)
// Runs 2 prompt tokens + 3 autoregressive decode steps with sampling.
fn fill_mat(rows: int, cols: int, scale: float, bias: int) -> Matrix {
  mut d = f64_buf(rows * cols)
  for i in irange(0, rows * cols) {
    d[i] = float(((i * 7 + bias) % 11) - 5) * scale
  }
  return matrix(rows, cols, d)
}

fn run_transformer() -> int {
  let vocab = 8
  let dim = 4
  let n_heads = 2
  let n_kv_heads = 1
  let head_dim = 2
  let hidden = 6

  let emb = fill_mat(vocab, dim, 0.15, 1)
  let lm_head = fill_mat(vocab, dim, 0.2, 3)
  mut n1 = f64_buf(dim); buf_fill(n1, 1.0)
  mut n2 = f64_buf(dim); buf_fill(n2, 1.0)
  mut nf = f64_buf(dim); buf_fill(nf, 1.0)

  let w = TransformerWeights {
    norm_attn: n1,
    wq: fill_mat(n_heads * head_dim, dim, 0.12, 2),
    wk: fill_mat(n_kv_heads * head_dim, dim, 0.11, 4),
    wv: fill_mat(n_kv_heads * head_dim, dim, 0.13, 5),
    wo: fill_mat(dim, n_heads * head_dim, 0.14, 6),
    norm_ffn: n2,
    w_gate: fill_mat(hidden, dim, 0.1, 7),
    w_up: fill_mat(hidden, dim, 0.1, 8),
    w_down: fill_mat(dim, hidden, 0.12, 9),
  }

  mut kv = kv_cache(16, n_kv_heads, head_dim, head_dim)
  mut sc = transformer_scratch(dim, n_heads, n_kv_heads, head_dim, hidden)
  mut x = f64_buf(dim)
  mut norm_x = f64_buf(dim)
  mut logits = f64_buf(vocab)
  mut rng = llm_rng(42)

  mut tokens = i64_buf(5)
  tokens[0] = 1
  tokens[1] = 4

  mut pos = 0
  while pos < 2 {
    if !embedding_lookup_into(emb, tokens[pos], x) { return -1 }
    if !transformer_layer_into(x, w, kv, sc, pos, 10000.0, 0.00001) { return -2 }
    pos += 1
  }

  mut out_hash = 0
  mut step = 0
  while step < 3 {
    if !rms_norm_into(x, nf, 0.00001, norm_x) { return -3 }
    if !matvec_into(lm_head, norm_x, logits) { return -4 }
    mut history = i64_buf(pos)
    for h in irange(0, pos) { history[h] = tokens[h] }
    if !apply_repetition_penalty_into(logits, history, 1.15) { return -5 }
    let next_tok = sample_token(logits, 0.8, 4, 0.9, 0.05, rng)
    if next_tok < 0 { return -6 }
    tokens[pos] = next_tok
    out_hash = out_hash * 10 + next_tok
    if !embedding_lookup_into(emb, next_tok, x) { return -7 }
    if !transformer_layer_into(x, w, kv, sc, pos, 10000.0, 0.00001) { return -8 }
    pos += 1
    step += 1
  }
  return out_hash
}

run_transformer()
