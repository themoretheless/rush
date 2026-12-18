// Pure Rush Loopback HTTP/1.1 Server & Embedded Aspire-style Web Dashboard for Hub.
// Note: Rush 0.1.0 string literals preserve '\' literally, so all newlines/CRLF/quotes
// are emitted as explicit bytes or single quotes inside HTML/JS lines.

struct HubServer {
    srv_fd: int,
    port: int,
    store: HubStore,
    stack: HubStack,
    rbuf: u8_buf,
    wbuf: u8_buf,
    jw: JsonWriter,
}

pub fn hub_server_bind(port: int, mut store: HubStore, mut stack: HubStack) -> HubServer {
    let fd = io_listen("127.0.0.1", port, 32)
    mut bound = port
    if fd >= 0 {
        bound = io_socket(fd, 1)
        hub_stack_set_port(stack, bound)
    }
    return HubServer {
        srv_fd: fd,
        port: bound,
        store: store,
        stack: stack,
        rbuf: u8_buf(65536),
        wbuf: u8_buf(65536),
        jw: jw_new(131072, 32),
    }
}

pub fn hub_server_fd(srv: HubServer) -> int { return srv.srv_fd }
pub fn hub_server_port(srv: HubServer) -> int { return srv.port }

pub fn hub_server_close(mut srv: HubServer) -> int {
    if srv.srv_fd >= 0 {
        io_close(srv.srv_fd)
        srv.srv_fd = -1
    }
    return 0
}

fn hub_find_crlf(buf: u8_buf, start: int, end: int) -> int {
    mut i = start
    while i + 1 < end {
        if buf[i] == 13 && buf[i + 1] == 10 { return i }
        i += 1
    }
    return -1
}

fn hub_find_hdr_end(buf: u8_buf, start: int, end: int) -> int {
    mut i = start
    while i + 3 < end {
        if buf[i] == 13 && buf[i + 1] == 10 && buf[i + 2] == 13 && buf[i + 3] == 10 {
            return i
        }
        i += 1
    }
    return -1
}

fn hub_ascii_eq_ci(buf: u8_buf, off: int, n: int, lower_lit: str) -> int {
    let ll = len(lower_lit)
    if n != ll { return 0 }
    mut lb = u8_buf(ll + 2)
    u8_write_str(lb, 0, lower_lit)
    mut i = 0
    while i < ll {
        mut ch = buf[off + i]
        if ch >= 65 && ch <= 90 { ch += 32 }
        if ch != lb[i] { return 0 }
        i += 1
    }
    return 1
}

fn hub_send_all(fd: int, buf: u8_buf, off: int, n: int) -> int {
    mut sent = 0
    while sent < n {
        let wn = io_net_write(fd, buf, off + sent, n - sent, 3000)
        if wn <= 0 { return -1 }
        sent += wn
    }
    return sent
}

fn hub_send_http(fd: int, status: str, ctype: str, body: u8_buf, body_len: int) -> int {
    mut hdr = u8_buf(512)
    mut p = u8_write_str(hdr, 0, "HTTP/1.1 ")
    p += u8_write_str(hdr, p, status)
    hdr[p] = 13; hdr[p + 1] = 10; p += 2
    p += u8_write_str(hdr, p, "Content-Type: ")
    p += u8_write_str(hdr, p, ctype)
    hdr[p] = 13; hdr[p + 1] = 10; p += 2
    p += u8_write_str(hdr, p, "Content-Length: ")
    p += u8_write_int(hdr, p, body_len)
    hdr[p] = 13; hdr[p + 1] = 10; p += 2
    p += u8_write_str(hdr, p, "Connection: close")
    hdr[p] = 13; hdr[p + 1] = 10; p += 2
    hdr[p] = 13; hdr[p + 1] = 10; p += 2

    if hub_send_all(fd, hdr, 0, p) < 0 { return -1 }
    if body_len > 0 {
        if hub_send_all(fd, body, 0, body_len) < 0 { return -1 }
    }
    return 0
}

fn hub_send_json_ok(fd: int, mut w: JsonWriter) -> int {
    return hub_send_http(fd, "200 OK", "application/json", w.buf, jw_len(w))
}

fn hub_send_json_msg(fd: int, status: str, ok_flag: int, msg: str, mut w: JsonWriter) -> int {
    jw_reset(w)
    jw_begin_obj(w)
    jw_key_raw(w, "ok"); jw_bool(w, ok_flag)
    if ok_flag != 0 {
        jw_key_raw(w, "message"); jw_str(w, msg)
    } else {
        jw_key_raw(w, "error"); jw_str(w, msg)
    }
    jw_end_obj(w)
    return hub_send_http(fd, status, "application/json", w.buf, jw_len(w))
}

fn hub_read_req(fd: int, mut buf: u8_buf, cap: int, mut meta: i64_buf) -> int {
    mut tot = 0
    mut hdr_end = -1
    while hdr_end < 0 {
        if tot >= cap { return -1 }
        let nr = io_net_read(fd, buf, tot, cap - tot, 2000)
        if nr <= 0 { return -1 }
        mut sf = tot - 3
        if sf < 0 { sf = 0 }
        tot += nr
        hdr_end = hub_find_hdr_end(buf, sf, tot)
    }

    // Parse method & request-target on line 0 (1=GET, 2=POST, 0=unsupported)
    mut sp1 = u8_find_byte(buf, 0, hdr_end, 32)
    if sp1 <= 0 { return -1 }
    mut method = 0
    if sp1 == 3 && u8_eq(buf, 0, 3, "GET") != 0 { method = 1 }
    else if sp1 == 4 && u8_eq(buf, 0, 4, "POST") != 0 { method = 2 }

    let tgt_start = sp1 + 1
    let sp2 = u8_find_byte(buf, tgt_start, hdr_end, 32)
    if sp2 <= tgt_start { return -1 }

    let qm = u8_find_byte(buf, tgt_start, sp2, 63) // '?'
    mut path_end = sp2
    mut q_off = 0
    mut q_len = 0
    if qm >= tgt_start && qm < sp2 {
        path_end = qm
        q_off = qm + 1
        q_len = sp2 - q_off
    }

    // Parse Content-Length
    mut cl = 0
    let nl0 = hub_find_crlf(buf, 0, hdr_end)
    mut p = nl0 + 2
    while nl0 >= 0 && p < hdr_end {
        mut nl = hub_find_crlf(buf, p, hdr_end)
        if nl < 0 { nl = hdr_end }
        let col = u8_find_byte(buf, p, nl, 58)
        if col > p {
            if hub_ascii_eq_ci(buf, p, col - p, "content-length") != 0 {
                mut v0 = col + 1
                while v0 < nl && buf[v0] == 32 { v0 += 1 }
                cl = hub_parse_i64(buf, v0, nl - v0)
                if cl < 0 { cl = 0 }
            }
        }
        p = nl + 2
    }

    let bstart = hdr_end + 4
    if bstart + cl > cap { return -1 }
    while tot < bstart + cl {
        let nr = io_net_read(fd, buf, tot, bstart + cl - tot, 2000)
        if nr <= 0 { return -1 }
        tot += nr
    }

    meta[0] = bstart
    meta[1] = cl
    meta[2] = tgt_start
    meta[3] = path_end - tgt_start
    meta[4] = q_off
    meta[5] = q_len
    meta[6] = method
    return tot
}

// Extracts query param `name=<val>` from buf[q_off..q_off+q_len] into `out_span[0..2]`
fn hub_query_name(buf: u8_buf, q_off: int, q_len: int, mut out_span: i64_buf) -> int {
    out_span[0] = 0
    out_span[1] = 0
    mut p = q_off
    let end = q_off + q_len
    while p < end {
        let amp = u8_find_byte(buf, p, end, 38)
        mut seg_end = amp
        if amp < 0 || amp >= end { seg_end = end }
        if seg_end - p > 5 && u8_eq(buf, p, 5, "name=") != 0 {
            out_span[0] = p + 5
            out_span[1] = seg_end - (p + 5)
            return 1
        }
        p = seg_end + 1
    }
    return 0
}

fn _hs(mut b: u8_buf, p: int, line: str) -> int {
    let n = len(line)
    if n > 0 { u8_write_str(b, p, line) }
    b[p + n] = 10
    return p + n + 1
}

pub fn hub_emit_dashboard_html(mut b: u8_buf) -> int {
    mut p = 0
    p = _hs(b, p, "<!DOCTYPE html><html lang='en'><head><meta charset='utf-8'>")
    p = _hs(b, p, "<meta name='viewport' content='width=device-width,initial-scale=1'>")
    p = _hs(b, p, "<title>Rush Hub — Aspire &amp; Telemetry</title><style>")
    p = _hs(b, p, ":root{--bg:#0d1117;--card:#161b22;--bd:#30363d;--fg:#e6edf3;--mut:#8b949e;--acc:#58a6ff;--ok:#3fb950;--bad:#f85149;--warn:#d29922}")
    p = _hs(b, p, "*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:14px/1.5 ui-sans-serif,system-ui,sans-serif}")
    p = _hs(b, p, "header{display:flex;align-items:center;justify-content:space-between;padding:12px 20px;border-bottom:1px solid var(--bd);background:var(--card)}")
    p = _hs(b, p, "nav{display:flex;gap:8px;padding:10px 20px;border-bottom:1px solid var(--bd);flex-wrap:wrap}")
    p = _hs(b, p, "button.tab{background:transparent;color:var(--mut);border:1px solid var(--bd);padding:6px 12px;border-radius:6px;cursor:pointer;font-size:13px}")
    p = _hs(b, p, "button.tab.on{background:var(--acc);color:#0d1117;border-color:var(--acc);font-weight:600}")
    p = _hs(b, p, "button.act{background:var(--card);color:var(--fg);border:1px solid var(--bd);padding:4px 9px;border-radius:5px;cursor:pointer;font-size:12px;margin-right:4px}")
    p = _hs(b, p, "main{padding:16px 20px;max-width:1280px;margin:0 auto}")
    p = _hs(b, p, ".cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(160px,1fr));gap:12px;margin-bottom:16px}")
    p = _hs(b, p, ".card{background:var(--card);border:1px solid var(--bd);border-radius:8px;padding:12px}")
    p = _hs(b, p, ".card .k{color:var(--mut);font-size:12px}.card .v{font-size:22px;font-weight:700;margin-top:2px}")
    p = _hs(b, p, "table{width:100%;border-collapse:collapse;background:var(--card);border:1px solid var(--bd);border-radius:8px;overflow:hidden}")
    p = _hs(b, p, "th,td{text-align:left;padding:9px 12px;border-bottom:1px solid var(--bd);font-size:13px}th{color:var(--mut);font-weight:600}")
    p = _hs(b, p, ".pill{display:inline-block;padding:2px 8px;border-radius:99px;font-size:12px;font-weight:600}")
    p = _hs(b, p, ".ok{background:rgba(63,185,80,.15);color:var(--ok)}.bad{background:rgba(248,81,73,.15);color:var(--bad)}.warn{background:rgba(210,153,34,.15);color:var(--warn)}")
    p = _hs(b, p, "pre{background:#090c10;border:1px solid var(--bd);border-radius:8px;padding:12px;overflow:auto;max-height:360px;font:12px/1.5 ui-monospace,monospace}")
    p = _hs(b, p, "svg{width:100%;height:190px;background:var(--card);border:1px solid var(--bd);border-radius:8px;margin-bottom:14px}")
    p = _hs(b, p, ".bar{height:8px;background:var(--acc);border-radius:4px;min-width:4px}")
    p = _hs(b, p, "</style></head><body>")
    p = _hs(b, p, "<header><div><strong>Rush Hub</strong> <span style='color:var(--mut)'>Pure Rush Aspire + OTEL + TestOps</span></div><div id='st' style='color:var(--mut);font-size:12px'>loading...</div></header>")
    p = _hs(b, p, "<nav><button class='tab on' data-tab='resources' onclick='go(this.dataset.tab,this)'>Resources &amp; Graph</button><button class='tab' data-tab='traces' onclick='go(this.dataset.tab,this)'>Traces</button><button class='tab' data-tab='logs' onclick='go(this.dataset.tab,this)'>Logs</button><button class='tab' data-tab='metrics' onclick='go(this.dataset.tab,this)'>Metrics</button><button class='tab' data-tab='tests' onclick='go(this.dataset.tab,this)'>Tests</button><button class='tab' data-tab='benches' onclick='go(this.dataset.tab,this)'>Benchmarks</button></nav>")
    p = _hs(b, p, "<main><div class='cards' id='summary'></div><div id='view'></div></main><script>")
    p = _hs(b, p, "let cur='resources',selRes=null;")
    p = _hs(b, p, "const esc=s=>String(s??'').replace(/[&<>'\x22]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','\x22':'&quot;','\x27':'&#39;'}[c]));")
    p = _hs(b, p, "const pil=(v,t)=>{const cls=v==='running'||v==='healthy'||v==='pass'||v===1?'ok':(v==='failed'||v==='unhealthy'||v==='fail'||v===2?'bad':'warn');return `<span class='pill ${cls}'>${esc(t||v)}</span>`};")
    p = _hs(b, p, "function go(t,b){cur=t;document.querySelectorAll('.tab').forEach(x=>x.classList.remove('on'));if(b)b.classList.add('on');render();}")
    p = _hs(b, p, "async function act(name,op){await fetch('/api/v1/resources/'+op+'?name='+encodeURIComponent(name),{method:'POST'});render();}")
    p = _hs(b, p, "async function inspectRes(name){selRes=name;render();}")
    p = _hs(b, p, "function drawGraph(list){if(!list.length)return '';const n=list.length,pos={};let out='<svg viewBox=\x220 0 880 180\x22>';list.forEach((r,i)=>{const x=80+i*(720/Math.max(n-1,1)),y=85+(i%2?26:-26);pos[r.name]={x,y};});list.forEach(r=>(r.depends_on||[]).forEach(d=>{if(pos[d]&&pos[r.name]){const a=pos[d],b=pos[r.name];out+=`<line x1='${a.x}' y1='${a.y}' x2='${b.x}' y2='${b.y}' stroke='#58a6ff' stroke-width='2' stroke-opacity='.55'/>`;}}));list.forEach(r=>{const p=pos[r.name],c=r.health==='healthy'?'#3fb950':(r.state==='running'?'#d29922':'#8b949e');out+=`<circle cx='${p.x}' cy='${p.y}' r='14' fill='#161b22' stroke='${c}' stroke-width='2.5'/><text x='${p.x}' y='${p.y+28}' text-anchor='middle' fill='#e6edf3' font-size='12'>${esc(r.name)}</text>`;});return out+'</svg>';}")
    p = _hs(b, p, "async function render(){const st=await (await fetch('/api/v1/status')).json();document.getElementById('st').textContent='port '+st.port+' | uptime '+Math.floor((st.uptime_ms||0)/1000)+'s';")
    p = _hs(b, p, "document.getElementById('summary').innerHTML=[['Resources',st.resources_running+'/'+st.resources_total],['Spans',st.spans],['Logs',st.logs],['Metrics',st.metrics],['Tests',st.tests_passed+' pass / '+st.tests_failed+' fail'],['Benches',st.benches]].map(x=>`<div class='card'><div class='k'>${x[0]}</div><div class='v'>${esc(x[1])}</div></div>`).join('');")
    p = _hs(b, p, "const v=document.getElementById('view');")
    p = _hs(b, p, "if(cur==='resources'){const d=await (await fetch('/api/v1/resources')).json();const ls=d.resources||[];let h=drawGraph(ls)+'<table><thead><tr><th>Name</th><th>State</th><th>Health</th><th>Endpoint</th><th>PID</th><th>Actions</th></tr></thead><tbody>';ls.forEach(r=>{h+=`<tr><td><strong>${esc(r.name)}</strong></td><td>${pil(r.state)}</td><td>${pil(r.health)}</td><td>${esc(r.endpoint||'-')}</td><td>${r.pid||'-'}</td><td><button class='act' data-n='${esc(r.name)}' onclick=\x22act(this.dataset.n,'start')\x22>Start</button><button class='act' data-n='${esc(r.name)}' onclick=\x22act(this.dataset.n,'stop')\x22>Stop</button><button class='act' data-n='${esc(r.name)}' onclick=\x22act(this.dataset.n,'restart')\x22>Restart</button><button class='act' data-n='${esc(r.name)}' onclick=\x22inspectRes(this.dataset.n)\x22>Console &amp; Env</button></td></tr>`;});h+='</tbody></table>';if(selRes){const lg=await (await fetch('/api/v1/resources/logs?name='+encodeURIComponent(selRes))).json();const rr=ls.find(x=>x.name===selRes);h+=`<h3 style='margin-top:16px'>Console: ${esc(selRes)}</h3><pre>${esc(lg.output||'(empty)')}</pre>`;if(rr)h+='<h3>Masked Env</h3><pre>'+esc(JSON.stringify(rr.masked_env,null,2))+'</pre>';}v.innerHTML=h;}")
    p = _hs(b, p, "else if(cur==='traces'){const d=await (await fetch('/api/v1/traces')).json();const sp=d.spans||[];const mx=Math.max(1,...sp.map(x=>x.duration_ns||1));let h='<table><thead><tr><th>Operation</th><th>Trace</th><th>Span</th><th>Parent</th><th>Duration</th><th>Status</th></tr></thead><tbody>';sp.forEach(s=>{const w=Math.max(4,Math.round(((s.duration_ns||1)/mx)*140));h+=`<tr><td>${esc(s.name)}</td><td><code>${esc(s.trace_id)}</code></td><td><code>${esc(s.span_id)}</code></td><td><code>${esc(s.parent_span_id||'-')}</code></td><td><div class='bar' style='width:${w}px'></div> ${Math.round((s.duration_ns||0)/1000)} us</td><td>${pil(s.status,s.status===1?'OK':'ERR')}</td></tr>`;});v.innerHTML=h+'</tbody></table>';}")
    p = _hs(b, p, "else if(cur==='logs'){const d=await (await fetch('/api/v1/logs')).json();let h='<table><thead><tr><th>Suite</th><th>Test</th><th>Level</th><th>Message</th></tr></thead><tbody>';(d.logs||[]).forEach(l=>{h+='<tr><td>'+esc(l.suite)+'</td><td>'+esc(l.test)+'</td><td>'+pil(l.level==='ERROR'?'fail':'pass',l.level)+'</td><td>'+esc(l.message)+'</td></tr>';});v.innerHTML=h+'</tbody></table>';}")
    p = _hs(b, p, "else if(cur==='metrics'){const d=await (await fetch('/api/v1/metrics')).json();let h='<table><thead><tr><th>Suite</th><th>Metric</th><th>Value</th><th>Unit</th></tr></thead><tbody>';(d.metrics||[]).forEach(m=>{h+='<tr><td>'+esc(m.suite)+'</td><td>'+esc(m.name)+'</td><td>'+esc(m.value)+'</td><td>'+esc(m.unit)+'</td></tr>';});v.innerHTML=h+'</tbody></table>';}")
    p = _hs(b, p, "else if(cur==='tests'){const d=await (await fetch('/api/v1/tests')).json();let h='<table><thead><tr><th>Suite</th><th>Test</th><th>Status</th><th>Duration</th><th>Message</th></tr></thead><tbody>';(d.tests||[]).forEach(t=>{h+='<tr><td>'+esc(t.suite)+'</td><td>'+esc(t.name)+'</td><td>'+pil(t.status)+'</td><td>'+t.duration_us+' us</td><td>'+esc(t.message||'-')+'</td></tr>';});v.innerHTML=h+'</tbody></table>';}")
    p = _hs(b, p, "else if(cur==='benches'){const d=await (await fetch('/api/v1/benches')).json();let h='<table><thead><tr><th>Suite</th><th>Benchmark</th><th>Median ns</th><th>Ops/s</th><th>Alloc B</th></tr></thead><tbody>';(d.benches||[]).forEach(x=>{h+='<tr><td>'+esc(x.suite)+'</td><td>'+esc(x.name)+'</td><td>'+esc(x.median_ns)+'</td><td>'+esc(x.ops_per_sec)+'</td><td>'+esc(x.alloc_bytes)+'</td></tr>';});v.innerHTML=h+'</tbody></table>';}}")
    p = _hs(b, p, "render();setInterval(render,2500);</script></body></html>")
    return p
}

fn hub_handle_otlp_post(c: int, mut srv: HubServer, path_off: int, path_len: int, body_off: int, body_len: int) -> int {
    mut rc = -2
    if path_len == 10 && u8_eq(srv.rbuf, path_off, path_len, "/v1/traces") != 0 {
        rc = hub_ingest_otlp_traces(srv.store, srv.rbuf, body_off, body_len)
    } else if path_len == 8 && u8_eq(srv.rbuf, path_off, path_len, "/v1/logs") != 0 {
        rc = hub_ingest_otlp_logs(srv.store, srv.rbuf, body_off, body_len)
    } else if path_len == 11 && u8_eq(srv.rbuf, path_off, path_len, "/v1/metrics") != 0 {
        rc = hub_ingest_otlp_metrics(srv.store, srv.rbuf, body_off, body_len)
    } else {
        return 0
    }
    if rc < 0 {
        hub_send_json_msg(c, "400 Bad Request", 0, "invalid OTLP JSON payload", srv.jw)
    } else {
        jw_reset(srv.jw)
        jw_begin_obj(srv.jw)
        jw_end_obj(srv.jw)
        hub_send_json_ok(c, srv.jw)
    }
    return 1
}

pub fn hub_server_handle_one(mut srv: HubServer, accept_timeout_ms: int) -> int {
    if srv.srv_fd < 0 { return -1 }
    let c = io_net_accept(srv.srv_fd, accept_timeout_ms)
    if c < 0 { return 0 }

    mut res = 1
    region {
        mut meta = i64_buf(8)
        let tot = hub_read_req(c, srv.rbuf, 65536, meta)
        if tot <= 0 {
            res = -1
        } else {
            let body_off = meta[0]
            let body_len = meta[1]
            let path_off = meta[2]
            let path_len = meta[3]
            let q_off = meta[4]
            let q_len = meta[5]
            let method = meta[6]

            if method == 0 {
                hub_send_json_msg(c, "405 Method Not Allowed", 0, "method not allowed", srv.jw)
            } else {
                hub_stack_poll_all(srv.stack, srv.store)

                if method == 1 && path_len == 1 && srv.rbuf[path_off] == 47 {
                    let hlen = hub_emit_dashboard_html(srv.wbuf)
                    hub_send_http(c, "200 OK", "text/html; charset=utf-8", srv.wbuf, hlen)
                } else if method == 1 && u8_eq(srv.rbuf, path_off, path_len, "/api/v1/status") != 0 && path_len == 14 {
                    let total = hub_stack_count(srv.stack)
                    let running = hub_stack_running_count(srv.stack)
                    hub_write_status_json(srv.store, srv.port, total, running, srv.jw)
                    hub_send_json_ok(c, srv.jw)
                } else if method == 1 && u8_eq(srv.rbuf, path_off, path_len, "/api/v1/resources") != 0 && path_len == 17 {
                    hub_write_resources_json(srv.stack, srv.jw)
                    hub_send_json_ok(c, srv.jw)
                } else if method == 1 && u8_eq(srv.rbuf, path_off, path_len, "/api/v1/resources/logs") != 0 && path_len == 22 {
                    mut qspan = i64_buf(4)
                    if hub_query_name(srv.rbuf, q_off, q_len, qspan) != 0 {
                        let r_idx = hub_stack_find(srv.stack, srv.rbuf, qspan[0], qspan[1])
                        hub_write_resource_logs_json(srv.stack, r_idx, srv.jw)
                        if r_idx >= 0 {
                            hub_send_json_ok(c, srv.jw)
                        } else {
                            hub_send_http(c, "404 Not Found", "application/json", srv.jw.buf, jw_len(srv.jw))
                        }
                    } else {
                        hub_send_json_msg(c, "400 Bad Request", 0, "missing ?name=", srv.jw)
                    }
                } else if method == 2 && u8_eq(srv.rbuf, path_off, path_len, "/api/v1/resources/start") != 0 && path_len == 23 {
                    mut qspan = i64_buf(4)
                    if hub_query_name(srv.rbuf, q_off, q_len, qspan) != 0 {
                        let r_idx = hub_stack_find(srv.stack, srv.rbuf, qspan[0], qspan[1])
                        if r_idx >= 0 && hub_resource_start(srv.stack, r_idx) == 0 {
                            hub_send_json_msg(c, "200 OK", 1, "started", srv.jw)
                        } else {
                            hub_send_json_msg(c, "404 Not Found", 0, "resource not found", srv.jw)
                        }
                    } else {
                        hub_send_json_msg(c, "400 Bad Request", 0, "missing ?name=", srv.jw)
                    }
                } else if method == 2 && u8_eq(srv.rbuf, path_off, path_len, "/api/v1/resources/stop") != 0 && path_len == 22 {
                    mut qspan = i64_buf(4)
                    if hub_query_name(srv.rbuf, q_off, q_len, qspan) != 0 {
                        let r_idx = hub_stack_find(srv.stack, srv.rbuf, qspan[0], qspan[1])
                        if r_idx >= 0 && hub_resource_stop(srv.stack, r_idx) == 0 {
                            hub_send_json_msg(c, "200 OK", 1, "stopped", srv.jw)
                        } else {
                            hub_send_json_msg(c, "404 Not Found", 0, "resource not found", srv.jw)
                        }
                    } else {
                        hub_send_json_msg(c, "400 Bad Request", 0, "missing ?name=", srv.jw)
                    }
                } else if method == 2 && u8_eq(srv.rbuf, path_off, path_len, "/api/v1/resources/restart") != 0 && path_len == 25 {
                    mut qspan = i64_buf(4)
                    if hub_query_name(srv.rbuf, q_off, q_len, qspan) != 0 {
                        let r_idx = hub_stack_find(srv.stack, srv.rbuf, qspan[0], qspan[1])
                        if r_idx >= 0 && hub_resource_restart(srv.stack, r_idx) == 0 {
                            hub_send_json_msg(c, "200 OK", 1, "restarted", srv.jw)
                        } else {
                            hub_send_json_msg(c, "404 Not Found", 0, "resource not found", srv.jw)
                        }
                    } else {
                        hub_send_json_msg(c, "400 Bad Request", 0, "missing ?name=", srv.jw)
                    }
                } else if method == 1 && u8_eq(srv.rbuf, path_off, path_len, "/api/v1/traces") != 0 && path_len == 14 {
                    hub_write_traces_json(srv.store, srv.jw)
                    hub_send_json_ok(c, srv.jw)
                } else if method == 1 && u8_eq(srv.rbuf, path_off, path_len, "/api/v1/logs") != 0 && path_len == 12 {
                    hub_write_logs_json(srv.store, srv.jw)
                    hub_send_json_ok(c, srv.jw)
                } else if method == 1 && u8_eq(srv.rbuf, path_off, path_len, "/api/v1/metrics") != 0 && path_len == 15 {
                    hub_write_metrics_json(srv.store, srv.jw)
                    hub_send_json_ok(c, srv.jw)
                } else if method == 1 && u8_eq(srv.rbuf, path_off, path_len, "/api/v1/tests") != 0 && path_len == 13 {
                    hub_write_tests_json(srv.store, srv.jw)
                    hub_send_json_ok(c, srv.jw)
                } else if method == 1 && u8_eq(srv.rbuf, path_off, path_len, "/api/v1/benches") != 0 && path_len == 15 {
                    hub_write_benches_json(srv.store, srv.jw)
                    hub_send_json_ok(c, srv.jw)
                } else if method == 2 && u8_eq(srv.rbuf, path_off, path_len, "/api/v1/ingest/airbug") != 0 && path_len == 21 {
                    let n_in = hub_ingest_bytes(srv.store, srv.rbuf, body_off, body_len)
                    jw_reset(srv.jw)
                    jw_begin_obj(srv.jw)
                    jw_key_raw(srv.jw, "ok"); jw_bool(srv.jw, 1)
                    jw_key_raw(srv.jw, "ingested"); jw_i64(srv.jw, n_in)
                    jw_end_obj(srv.jw)
                    hub_send_json_ok(c, srv.jw)
                } else if method == 2 && hub_handle_otlp_post(c, srv, path_off, path_len, body_off, body_len) != 0 {
                    // handled OTLP/HTTP JSON endpoint
                } else {
                    hub_send_json_msg(c, "404 Not Found", 0, "not found", srv.jw)
                }
            }
        }
    }

    io_close(c)
    return res
}

pub fn hub_server_serve_n(mut srv: HubServer, max_reqs: int, timeout_ms: int) -> int {
    mut handled = 0
    while handled < max_reqs {
        let rc = hub_server_handle_one(srv, timeout_ms)
        if rc <= 0 { break }
        handled += 1
    }
    return handled
}

pub fn hub_server_serve_forever(mut srv: HubServer) -> int {
    while srv.srv_fd >= 0 {
        let rc = hub_server_handle_one(srv, 500)
        if rc == 0 {
            region {
                hub_stack_poll_all(srv.stack, srv.store)
            }
        }
    }
    return 0
}
