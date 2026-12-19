//! Zero-copy GGUF v2/v3 parser backed by `u8_buf` (`io_mmap` or in-memory buffers).

/// # Parsed GGUF File Index
///
/// Metadata and tensor directory indexed by byte offsets into the mapped GGUF buffer.
readonly struct GgufFile { pub valid: int, pub version: int, pub tensor_count: int, pub kv_count: int, pub alignment: int, pub data_offset: int, pub buf: readonly u8_buf, pub kv_name_off: i64_buf, pub kv_name_len: i64_buf, pub kv_type: i64_buf, pub kv_val_off: i64_buf, pub t_name_off: i64_buf, pub t_name_len: i64_buf, pub t_ndims: i64_buf, pub t_dims: i64_buf, pub t_type: i64_buf, pub t_off: i64_buf }

/// # Parsed GGUF Model Hyperparameters
///
/// Standard transformer architecture configuration extracted from GGUF metadata.
readonly struct GgufConfig { pub valid: int, pub block_count: int, pub embedding_length: int, pub head_count: int, pub head_count_kv: int, pub feed_forward_length: int, pub context_length: int, pub vocab_size: int, pub rope_freq_base: float, pub rms_eps: float }

fn _gguf_scalar_size(vtype: int) -> int {
  if vtype==0 || vtype==1 || vtype==7 {return 1}
  if vtype==2 || vtype==3 {return 2}
  if vtype==4 || vtype==5 || vtype==6 {return 4}
  if vtype==10 || vtype==11 || vtype==12 {return 8}
  return 0
}

fn _gguf_skip_str(buf: readonly u8_buf, off: int) -> int {
  if off<0 || len(buf)-off<8 {return -1}
  let slen=u8_le(buf,off,8)
  if slen<0 || slen>len(buf)-(off+8) {return -1}
  return off+8+slen
}

fn _gguf_skip_val(buf: readonly u8_buf, off: int, vtype: int, depth: int) -> int {
  if off<0 || off>len(buf) || depth>8 {return -1}
  let sz=_gguf_scalar_size(vtype)
  if sz>0 {
    if off+sz>len(buf) {return -1}
    return off+sz
  }
  if vtype==8 {return _gguf_skip_str(buf,off)}
  if vtype!=9 {return -1}
  if off+12>len(buf) {return -1}
  let etype=u8_le(buf,off,4)
  let cnt=u8_le(buf,off+4,8)
  if cnt<0 {return -1}
  let esz=_gguf_scalar_size(etype)
  if esz>0 {
    if cnt>(len(buf)-(off+12))/esz {return -1}
    return off+12+cnt*esz
  }
  mut cur=off+12
  for i in 0..cnt {
    cur=_gguf_skip_val(buf,cur,etype,depth+1)
    if cur<0 {return -1}
  }
  return cur
}

fn _gguf_read_int(buf: readonly u8_buf, off: int, vtype: int, fallback: int) -> int {
  if off<0 || off>=len(buf) {return fallback}
  if vtype==0 || vtype==7 {return buf[off]}
  if vtype==1 {
    let v=buf[off]
    return if v>=128 {v-256} else {v}
  }
  if vtype==2 {
    let v=u8_le(buf,off,2)
    return if v<0 {fallback} else {v}
  }
  if vtype==3 {
    let v=u8_le(buf,off,2)
    if v<0 {return fallback}
    return if v>=32768 {v-65536} else {v}
  }
  if vtype==4 {
    let v=u8_le(buf,off,4)
    return if v<0 {fallback} else {v}
  }
  if vtype==5 {
    let v=u8_le(buf,off,4)
    if v<0 {return fallback}
    return if v>=2147483648 {v-4294967296} else {v}
  }
  if vtype==10 || vtype==11 {
    if off+8>len(buf) {return fallback}
    return u8_le(buf,off,8)
  }
  return fallback
}

fn _gguf_empty() -> GgufFile {
  return GgufFile{valid:0,version:0,tensor_count:0,kv_count:0,alignment:32,data_offset:0,buf:u8_buf(0),kv_name_off:i64_buf(0),kv_name_len:i64_buf(0),kv_type:i64_buf(0),kv_val_off:i64_buf(0),t_name_off:i64_buf(0),t_name_len:i64_buf(0),t_ndims:i64_buf(0),t_dims:i64_buf(0),t_type:i64_buf(0),t_off:i64_buf(0)}
}

fn _gguf_parse_kvs(buf: readonly u8_buf, start_pos: int, kv_cnt: int, mut kno: i64_buf, mut knl: i64_buf, mut kt: i64_buf, mut kvo: i64_buf, mut align_out: i64_buf) -> int {
  mut pos=start_pos
  for i in 0..kv_cnt {
    if pos<0 || len(buf)-pos<8 {return -1}
    let klen=u8_le(buf,pos,8)
    let koff=pos+8
    if klen<0 || len(buf)-koff<4 || klen>len(buf)-koff-4 {return -1}
    pos=koff+klen
    let vtype=u8_le(buf,pos,4)
    pos+=4
    kno[i]=koff
    knl[i]=klen
    kt[i]=vtype
    kvo[i]=pos
    if u8_eq(buf,koff,klen,"general.alignment") {
      let al=_gguf_read_int(buf,pos,vtype,32)
      if al>=1 && al<=65536 && (al&(al-1))==0 {align_out[0]=al}
    }
    pos=_gguf_skip_val(buf,pos,vtype,0)
    if pos<0 {return -1}
  }
  return pos
}

fn _gguf_parse_tensors(buf: readonly u8_buf, start_pos: int, t_cnt: int, mut tmeta: i64_buf, mut td: i64_buf) -> int {
  mut pos=start_pos
  for i in 0..t_cnt {
    if pos<0 || len(buf)-pos<8 {return -1}
    let nlen=u8_le(buf,pos,8)
    let noff=pos+8
    if nlen<0 || len(buf)-noff<4 || nlen>len(buf)-noff-4 {return -1}
    pos=noff+nlen
    let ndims=u8_le(buf,pos,4)
    pos+=4
    if ndims<1 || ndims>4 || len(buf)-pos<ndims*8+12 {return -1}
    let b=i*5
    tmeta[b]=noff
    tmeta[b+1]=nlen
    tmeta[b+2]=ndims
    for d in 0..ndims {
      td[i*4+d]=u8_le(buf,pos,8)
      pos+=8
    }
    tmeta[b+3]=u8_le(buf,pos,4)
    tmeta[b+4]=u8_le(buf,pos+4,8)
    if tmeta[b+4]<0 {return -1}
    pos+=12
  }
  return pos
}

/// Parses a GGUF v2/v3 header, metadata index, and tensor directory without copying weights.
pub fn gguf_parse(buf: readonly u8_buf) -> GgufFile {
  if len(buf)<24 {return _gguf_empty()}
  if u8_le(buf,0,4)!=0x46554747 {return _gguf_empty()}
  let ver=u8_le(buf,4,4)
  if ver!=2 && ver!=3 {return _gguf_empty()}
  let t_cnt=u8_le(buf,8,8)
  let kv_cnt=u8_le(buf,16,8)
  if t_cnt<0 || kv_cnt<0 || t_cnt>1048576 || kv_cnt>1048576 {return _gguf_empty()}
  if kv_cnt>(len(buf)-24)/12 || t_cnt>(len(buf)-24)/28 {return _gguf_empty()}
  mut kno=i64_buf(kv_cnt)
  mut knl=i64_buf(kv_cnt)
  mut kt=i64_buf(kv_cnt)
  mut kvo=i64_buf(kv_cnt)
  mut align_box=i64_buf(1)
  align_box[0]=32
  let t_pos=_gguf_parse_kvs(buf,24,kv_cnt,kno,knl,kt,kvo,align_box)
  if t_pos<0 {return _gguf_empty()}
  mut tmeta=i64_buf(t_cnt*5)
  mut td=i64_buf(t_cnt*4)
  let end_pos=_gguf_parse_tensors(buf,t_pos,t_cnt,tmeta,td)
  if end_pos<0 {return _gguf_empty()}
  mut tno=i64_buf(t_cnt)
  mut tnl=i64_buf(t_cnt)
  mut tnd=i64_buf(t_cnt)
  mut tt=i64_buf(t_cnt)
  mut toff=i64_buf(t_cnt)
  for i in 0..t_cnt {
    let b=i*5
    tno[i]=tmeta[b]
    tnl[i]=tmeta[b+1]
    tnd[i]=tmeta[b+2]
    tt[i]=tmeta[b+3]
    toff[i]=tmeta[b+4]
  }
  let align=align_box[0]
  let data_off=((end_pos+align-1)/align)*align
  return GgufFile{valid:1,version:ver,tensor_count:t_cnt,kv_count:kv_cnt,alignment:align,data_offset:data_off,buf:buf,kv_name_off:kno,kv_name_len:knl,kv_type:kt,kv_val_off:kvo,t_name_off:tno,t_name_len:tnl,t_ndims:tnd,t_dims:td,t_type:tt,t_off:toff}
}

/// Finds the index of metadata key `key` in `g`, or `-1` if absent.
pub fn gguf_find_kv(g: GgufFile, key: str) -> int {
  if !g.valid {return -1}
  for i in 0..g.kv_count {
    if u8_eq(g.buf,g.kv_name_off[i],g.kv_name_len[i],key) {return i}
  }
  return -1
}

/// Reads an integer GGUF metadata value by key, returning `fallback` if missing.
pub fn gguf_meta_u64(g: GgufFile, key: str, fallback: int) -> int {
  let idx=gguf_find_kv(g,key)
  if idx<0 {return fallback}
  return _gguf_read_int(g.buf,g.kv_val_off[idx],g.kv_type[idx],fallback)
}

/// Reads an IEEE-754 float32 (or float64/integer) GGUF metadata value by key.
pub fn gguf_meta_f32(g: GgufFile, key: str, fallback: float) -> float {
  let idx=gguf_find_kv(g,key)
  if idx<0 {return fallback}
  let vt=g.kv_type[idx]
  let off=g.kv_val_off[idx]
  if vt==6 {
    let v=u8_as_f32(g.buf,off,1)
    if len(v)==1 {return v[0]}
    return fallback
  }
  if vt==12 {
    let v=u8_as_f64(g.buf,off,1)
    if len(v)==1 {return v[0]}
    return fallback
  }
  return float(_gguf_read_int(g.buf,off,vt,int(fallback)))
}

/// Reads a string GGUF metadata value by key, returning `""` if missing.
pub fn gguf_meta_str(g: GgufFile, key: str) -> str {
  let idx=gguf_find_kv(g,key)
  if idx<0 || g.kv_type[idx]!=8 {return ""}
  let off=g.kv_val_off[idx]
  if off<0 || len(g.buf)-off<8 {return ""}
  let slen=u8_le(g.buf,off,8)
  if slen<0 || slen>len(g.buf)-(off+8) {return ""}
  return str_from_u8(g.buf,off+8,slen)
}

/// Extracts standard LLM transformer hyperparameters from a parsed GGUF file.
pub fn gguf_config(g: GgufFile) -> GgufConfig {
  if !g.valid {return GgufConfig{valid:0,block_count:0,embedding_length:0,head_count:0,head_count_kv:0,feed_forward_length:0,context_length:0,vocab_size:0,rope_freq_base:10000.0,rms_eps:0.00001}}
  let raw_arch=gguf_meta_str(g,"general.architecture")
  let arch=if len(raw_arch)>0 {raw_arch} else {"llama"}
  let n_layers=gguf_meta_u64(g,arch+".block_count",0)
  let dim=gguf_meta_u64(g,arch+".embedding_length",0)
  let heads=gguf_meta_u64(g,arch+".attention.head_count",0)
  let kv_heads=gguf_meta_u64(g,arch+".attention.head_count_kv",heads)
  let ffn=gguf_meta_u64(g,arch+".feed_forward_length",0)
  let ctx=gguf_meta_u64(g,arch+".context_length",2048)
  let rope=gguf_meta_f32(g,arch+".rope.freq_base",10000.0)
  let eps=gguf_meta_f32(g,arch+".attention.layer_norm_rms_epsilon",0.00001)
  mut vocab=gguf_meta_u64(g,arch+".vocab_size",0)
  if vocab<=0 {
    let emb_idx=gguf_find_tensor(g,"token_embd.weight")
    if emb_idx>=0 && g.t_ndims[emb_idx]>=2 {vocab=g.t_dims[emb_idx*4+1]}
  }
  return GgufConfig{valid:1,block_count:n_layers,embedding_length:dim,head_count:heads,head_count_kv:kv_heads,feed_forward_length:ffn,context_length:ctx,vocab_size:vocab,rope_freq_base:rope,rms_eps:eps}
}

/// Finds the tensor index matching `name`, or `-1` if not found.
pub fn gguf_find_tensor(g: GgufFile, name: str) -> int {
  if !g.valid {return -1}
  for i in 0..g.tensor_count {
    if u8_eq(g.buf,g.t_name_off[i],g.t_name_len[i],name) {return i}
  }
  return -1
}

/// Computes total element count of tensor `idx`.
pub fn gguf_tensor_nelems(g: GgufFile, idx: int) -> int {
  if !g.valid || idx<0 || idx>=g.tensor_count {return 0}
  mut n=1
  let nd=g.t_ndims[idx]
  for d in 0..nd {
    let dim=g.t_dims[idx*4+d]
    if dim<=0 || dim>9223372036854775807/n {return 0}
    n*=dim
  }
  return n
}

/// Computes exact byte length of tensor `idx` for supported GGML tensor types.
pub fn gguf_tensor_nbytes(g: GgufFile, idx: int) -> int {
  let n=gguf_tensor_nelems(g,idx)
  if n<=0 {return 0}
  let tt=g.t_type[idx]
  if tt==0 {
    if n>9223372036854775807/4 {return 0}
    return n*4
  }
  if tt==1 || tt==30 {
    if n>9223372036854775807/2 {return 0}
    return n*2
  }
  if n%32!=0 {return 0}
  let nb=n/32
  if tt==2 {
    if nb>9223372036854775807/18 {return 0}
    return nb*18
  }
  if tt==3 {
    if nb>9223372036854775807/20 {return 0}
    return nb*20
  }
  if tt==6 {
    if nb>9223372036854775807/22 {return 0}
    return nb*22
  }
  if tt==7 {
    if nb>9223372036854775807/24 {return 0}
    return nb*24
  }
  if tt==8 {
    if nb>9223372036854775807/34 {return 0}
    return nb*34
  }
  if tt==9 {
    if nb>9223372036854775807/36 {return 0}
    return nb*36
  }
  return 0
}

/// Returns a zero-copy `readonly u8_buf` slice over tensor `idx`'s raw payload bytes.
pub fn gguf_tensor_bytes(g: GgufFile, idx: int) -> readonly u8_buf {
  let nb=gguf_tensor_nbytes(g,idx)
  if nb<=0 {return g.buf[0..0]}
  if g.data_offset<0 || g.t_off[idx]<0 || g.t_off[idx]>len(g.buf)-g.data_offset {return g.buf[0..0]}
  let start=g.data_offset+g.t_off[idx]
  if nb>len(g.buf)-start {return g.buf[0..0]}
  return g.buf[start..start+nb]
}

/// Returns a zero-copy `readonly f32_buf` view over an `F32` (`t_type == 0`) tensor.
pub fn gguf_tensor_f32(g: GgufFile, idx: int) -> readonly f32_buf {
  if !g.valid || idx<0 || idx>=g.tensor_count || g.t_type[idx]!=0 {return u8_as_f32(g.buf,0,0)}
  let n=gguf_tensor_nelems(g,idx)
  if n<=0 || n>len(g.buf)/4 {return u8_as_f32(g.buf,0,0)}
  if g.data_offset<0 || g.t_off[idx]<0 || g.t_off[idx]>len(g.buf)-g.data_offset {return u8_as_f32(g.buf,0,0)}
  let start=g.data_offset+g.t_off[idx]
  if n*4>len(g.buf)-start {return u8_as_f32(g.buf,0,0)}
  return u8_as_f32(g.buf,start,n)
}
