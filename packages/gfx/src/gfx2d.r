//! 2D RGBA8 software canvas rasterizer and lossless uncompressed PNG encoder.

// Straight-alpha RGBA8, pixels in row-major order. Integer coordinates
// are pixel centers. Origin is top left. All drawing clips to the canvas.

/// # 2D RGBA8 Canvas (`Canvas`)
///
/// Straight-alpha RGBA8 pixel buffer in row-major order (top-left origin).
///
/// ## Fields
/// - `width: int` — width in pixels (`1..8192`)
/// - `height: int` — height in pixels (`1..8192`)
/// - `pixels: u8_buf` — packed RGBA8 byte buffer of length `4 * width * height`
readonly struct Canvas {pub width: int, pub height: int, pub pixels: u8_buf}

/// Allocates a blank RGBA8 `Canvas` of dimensions `width x height`.
///
/// ## Params
/// - `width: int` — width in pixels (`1..8192`)
/// - `height: int` — height in pixels (`1..8192`)
///
/// ## Returns
/// - `Canvas` — initialized zero-filled RGBA8 canvas
///
/// ## Errors
/// - `Canvas { width: 0, height: 0, ... }` — invalid dimensions or allocation failure
pub fn canvas(width: int, height: int) -> Canvas {
  if width>0 && height>0 && width<=8192 && height<=8192 {
    mut data=u8_buf(4*width*height)
    if len(data)==4*width*height {return Canvas{width:width,height:height,pixels:data}}
  }
  return Canvas{width:0,height:0,pixels:u8_buf(0)}
}

/// Checks whether `c` has valid dimensions and `len(c.pixels) == 4 * width * height`.
///
/// ## Params
/// - `c: Canvas` — target canvas
///
/// ## Returns
/// - `int` — `1` if valid, `0` otherwise
pub fn canvas_valid(c: Canvas) -> int {
  return c.width>0 && c.height>0 && c.width<=8192 && c.height<=8192 && len(c.pixels)==4*c.width*c.height
}

/// Clamps an integer color channel value `x` to `[0, 255]`.
///
/// ## Params
/// - `x: int` — channel intensity
///
/// ## Returns
/// - `int` — clamped byte in `0..255`
pub fn color_byte(x: int) -> int {
  if x<0 {return 0}
  if x>255 {return 255}
  return x
}

/// Packs clamped `(r, g, b, a)` channels into a little-endian RGBA8 `int`.
///
/// ## Params
/// - `r: int` — red channel (`0..255`)
/// - `g: int` — green channel (`0..255`)
/// - `b: int` — blue channel (`0..255`)
/// - `a: int` — alpha channel (`0..255`)
///
/// ## Returns
/// - `int` — packed 32-bit RGBA8 value
pub fn rgba(r: int, g: int, b: int, a: int) -> int {
  return color_byte(r)+(color_byte(g)<<8)+(color_byte(b)<<16)+(color_byte(a)<<24)
}

/// Packs clamped opaque `(r, g, b)` channels with alpha `255`.
///
/// ## Params
/// - `r: int` — red channel (`0..255`)
/// - `g: int` — green channel (`0..255`)
/// - `b: int` — blue channel (`0..255`)
///
/// ## Returns
/// - `int` — packed opaque RGBA8 color
pub fn rgb(r: int, g: int, b: int) -> int {return rgba(r,g,b,255)}

/// Fills the entire canvas `c` with `color` using exponential doubling copies.
///
/// ## Params
/// - `c: Canvas` — mutable target canvas
/// - `color: int` — packed RGBA8 fill color
///
/// ## Returns
/// - `int` — `1` on success
///
/// ## Errors
/// - `0` — invalid canvas or copy failure
pub fn clear(mut c: Canvas, color: int) -> int {
  if !canvas_valid(c) {return 0}
  u8_put_le(c.pixels,0,4,color)
  mut used=4
  let n=len(c.pixels)
  while used<n {
    let count=if used<n-used {used} else {n-used}
    if buf_copy(c.pixels,used,c.pixels,0,count)!=count {return 0}
    used+=count
  }
  return 1
}

/// Reads the packed RGBA8 pixel at `(x, y)`.
///
/// ## Params
/// - `c: Canvas` — source canvas
/// - `x: int` — pixel X coordinate
/// - `y: int` — pixel Y coordinate
///
/// ## Returns
/// - `int` — packed RGBA8 pixel value
///
/// ## Errors
/// - `0` — coordinate outside canvas bounds
pub fn pixel(c: Canvas, x: int, y: int) -> int {
  if !canvas_valid(c) || x<0 || x>=c.width || y<0 || y>=c.height {return 0}
  return u8_le(c.pixels,(y*c.width+x)*4,4)
}

/// Alpha-blends `color` onto canvas `c` at `(x, y)` with bounds clipping.
///
/// ## Params
/// - `c: Canvas` — mutable target canvas
/// - `x: int` — pixel X coordinate
/// - `y: int` — pixel Y coordinate
/// - `color: int` — packed straight-alpha RGBA8 color
///
/// ## Returns
/// - `int` — `1` if in bounds (including alpha `0` no-op)
///
/// ## Errors
/// - `0` — coordinate outside canvas bounds
pub fn put_pixel(mut c: Canvas, x: int, y: int, color: int) -> int {
  if !canvas_valid(c) || x<0 || x>=c.width || y<0 || y>=c.height {return 0}
  mut data=c.pixels
  let offset=(y*c.width+x)*4
  let alpha=(color>>24)&255
  if alpha==255 || !data[offset+3] {return u8_put_le(data,offset,4,color)==offset+4}
  if !alpha {return 1}
  let src=alpha*255
  let dst=data[offset+3]*(255-alpha)
  let total=src+dst
  let r=(((color&255)*src)+data[offset]*dst+total/2)/total
  let g=((((color>>8)&255)*src)+data[offset+1]*dst+total/2)/total
  let b=((((color>>16)&255)*src)+data[offset+2]*dst+total/2)/total
  data[offset]=r
  data[offset+1]=g
  data[offset+2]=b
  data[offset+3]=(total+127)/255
  return 1
}

// Clip the parametric segment before rasterizing. Even an off-screen
// segment spanning millions of pixels takes at most max(width,height) steps.

/// Clips and rasterizes a 2D line segment from `a` to `b` onto canvas `c`.
///
/// ## Params
/// - `c: Canvas` — mutable target canvas
/// - `a: Vec2` — start endpoint in pixel coordinates
/// - `b: Vec2` — end endpoint in pixel coordinates
/// - `color: int` — packed RGBA8 color
///
/// ## Returns
/// - `int` — `1` if segment intersects viewport and was drawn
///
/// ## Errors
/// - `0` — invalid canvas, huge coordinates, or segment fully outside viewport
pub fn line(mut c: Canvas, a: Vec2, b: Vec2, color: int) -> int {
  if !canvas_valid(c) {return 0}
  mut lo=0.0
  mut hi=1.0
  for axis in irange(0,2) {
    let start=if axis {a.y} else {a.x}
    let end=if axis {b.y} else {b.x}
    let bound=float(if axis {c.height-1} else {c.width-1})
    if !(abs(start)<=1000000000000.0 && abs(end)<=1000000000000.0) {return 0}
    let delta=end-start
    if delta==0.0 {
      if start<0.0 || start>bound {return 0}
    } else {
      let u= -start/delta
      let v=(bound-start)/delta
      let first=if delta>0.0 {u} else {v}
      let last=if delta>0.0 {v} else {u}
      if first>lo {lo=first}
      if last<hi {hi=last}
      if lo>hi {return 0}
    }
  }
  mut x=int(round(lerp(a.x,b.x,lo)))
  mut y=int(round(lerp(a.y,b.y,lo)))
  let ex=int(round(lerp(a.x,b.x,hi)))
  let ey=int(round(lerp(a.y,b.y,hi)))
  let dx=abs(ex-x)
  let dy= -abs(ey-y)
  let sx=if x<ex {1} else {-1}
  let sy=if y<ey {1} else {-1}
  mut err=dx+dy
  while 1 {
    put_pixel(c,x,y,color)
    if x==ex && y==ey {break}
    let e=err*2
    if e>=dy {err+=dy;x+=sx}
    if e<=dx {err+=dx;y+=sy}
  }
  return 1
}

/// Fills an axis-aligned rectangle `(origin, size)` onto canvas `c`, clipped to bounds.
///
/// ## Params
/// - `c: Canvas` — mutable target canvas
/// - `origin: Vec2` — top-left corner
/// - `size: Vec2` — positive width and height
/// - `color: int` — packed RGBA8 color
///
/// ## Returns
/// - `int` — `1` if at least one pixel was drawn, `0` if invalid/empty/offscreen
pub fn fill_rect(mut c: Canvas, origin: Vec2, size: Vec2, color: int) -> int {
  if !canvas_valid(c) || !(size.x>0.0 && size.y>0.0) {return 0}
  let x0=int(clamp(ceil(origin.x),0,c.width))
  let y0=int(clamp(ceil(origin.y),0,c.height))
  let x1=int(clamp(ceil(origin.x+size.x),0,c.width))
  let y1=int(clamp(ceil(origin.y+size.y),0,c.height))
  if x1<=x0 || y1<=y0 {return 0}
  let alpha=(color>>24)&255
  if alpha==255 {
    mut data=c.pixels
    let row_bytes=(x1-x0)*4
    let stride=c.width*4
    let first_off=(y0*c.width+x0)*4
    for x in irange(x0,x1) {u8_put_le(data,first_off+(x-x0)*4,4,color)}
    for y in irange(y0+1,y1) {
      buf_copy(data,y*stride+x0*4,data,first_off,row_bytes)
    }
    return 1
  }
  if !alpha {return 1}
  for y in irange(y0,y1) {
    for x in irange(x0,x1) {put_pixel(c,x,y,color)}
  }
  return 1
}

/// Fills a rasterized circle centered at `center` with `radius` onto canvas `c`.
///
/// ## Params
/// - `c: Canvas` — mutable target canvas
/// - `center: Vec2` — circle center in pixel coordinates
/// - `radius: float` — non-negative finite radius
/// - `color: int` — packed RGBA8 color
///
/// ## Returns
/// - `int` — `1` if at least one pixel was drawn, `0` otherwise
pub fn fill_circle(mut c: Canvas, center: Vec2, radius: float, color: int) -> int {
  if !canvas_valid(c) || !(radius>=0.0 && radius<=1000000000000.0) {return 0}
  let low=int(clamp(ceil(center.y-radius),0,c.height))
  let high=int(clamp(floor(center.y+radius)+1.0,0,c.height))
  let r2=radius*radius
  mut drawn=0
  let alpha=(color>>24)&255
  if alpha==255 {
    mut data=c.pixels
    let stride=c.width*4
    mut src_off= -1
    mut src_len=0
    for y in irange(low,high) {
      let d=float(y)-center.y
      let sq=r2-d*d
      if sq>=0.0 {
        let half=sqrt(sq)
        let x0=int(clamp(ceil(center.x-half),0,c.width))
        let x1=int(clamp(floor(center.x+half)+1.0,0,c.width))
        let span=x1-x0
        if span>0 {
          let row_off=y*stride+x0*4
          if src_len>=span {
            buf_copy(data,row_off,data,src_off,span*4)
          } else {
            if src_len>0 {buf_copy(data,row_off,data,src_off,src_len*4)}
            for x in irange(src_len,span) {u8_put_le(data,row_off+x*4,4,color)}
            src_off=row_off
            src_len=span
          }
          drawn=1
        }
      }
    }
    return drawn
  }
  for y in irange(low,high) {
    let d=float(y)-center.y
    let sq=r2-d*d
    if sq>=0.0 {
      let half=sqrt(sq)
      let x0=int(clamp(ceil(center.x-half),0,c.width))
      let x1=int(clamp(floor(center.x+half)+1.0,0,c.width))
      for x in irange(x0,x1) {drawn=put_pixel(c,x,y,color)}
    }
  }
  return drawn
}

// Lossless PNG with uncompressed DEFLATE blocks. Works without --io.
// A row (filter byte and RGBA) always fits in one 65535-byte block.

/// Writes 32-bit unsigned integer `x` in big-endian byte order at `data[p..p+4]`.
///
/// ## Params
/// - `data: u8_buf` — destination byte buffer
/// - `p: int` — byte offset
/// - `x: int` — 32-bit integer value
///
/// ## Returns
/// - `int` — next byte offset `p + 4`
pub fn png_be32(mut data: u8_buf, p: int, x: int) -> int {
  if p<0 || len(data)<4 || p>len(data)-4 {return -1}
  data[p]=(x>>24)&255
  data[p+1]=(x>>16)&255
  data[p+2]=(x>>8)&255
  data[p+3]=x&255
  return p+4
}

/// Finalizes a PNG chunk starting at offset `p` with payload length `n` and CRC32.
///
/// ## Params
/// - `data: u8_buf` — destination byte buffer containing chunk type + payload
/// - `p: int` — chunk header byte offset
/// - `n: int` — payload byte length
///
/// ## Returns
/// - `int` — byte offset immediately following the chunk CRC32
pub fn png_chunk(mut data: u8_buf, p: int, n: int) -> int {
  if p<0 || n<0 || len(data)<12 || p>len(data)-12 || n>len(data)-p-12 {return -1}
  png_be32(data,p,n)
  return png_be32(data,p+n+8,u8_crc32(data,p+4,n+4,0))
}

/// Encodes valid canvas `c` into an uncompressed lossless RGBA PNG byte buffer.
///
/// ## Params
/// - `c: Canvas` — valid source canvas
///
/// ## Returns
/// - `u8_buf` — complete PNG byte stream
///
/// ## Errors
/// - `u8_buf(0)` — invalid canvas or allocation failure
pub fn png_bytes(c: Canvas) -> u8_buf {
  if !canvas_valid(c) {return u8_buf(0)}
  let row=c.width*4+1
  let step=65535/row
  let blocks=(c.height+step-1)/step
  let idat=2+5*blocks+row*c.height+4
  mut out=u8_buf(57+idat)
  if len(out)!=57+idat {return u8_buf(0)}
  out[0]=137
  u8_write_str(out,1,"PNG")
  out[4]=13;out[5]=10;out[6]=26;out[7]=10
  u8_write_str(out,12,"IHDR")
  png_be32(out,16,c.width);png_be32(out,20,c.height)
  out[24]=8;out[25]=6
  out[26]=0;out[27]=0;out[28]=0
  png_chunk(out,8,13)
  u8_write_str(out,37,"IDAT")
  out[41]=120;out[42]=1
  mut p=43
  mut a=1
  mut b=0
  mut y=0
  while y<c.height {
    let n=if y+step<c.height {step} else {c.height-y}
    let bytes=n*row
    out[p]=y+n==c.height
    u8_put_le(out,p+1,2,bytes)
    u8_put_le(out,p+3,2,65535-bytes)
    p+=5
    let start=p
    for j in irange(0,n) {
      out[p]=0
      buf_copy(out,p+1,c.pixels,y*(row-1),row-1)
      p+=row;y+=1
    }
    for i in irange(start,p) {a+=out[i];b+=a}
    a%=65521;b%=65521
  }
  png_be32(out,p,(b<<16)+a)
  let last=png_chunk(out,33,idat)
  u8_write_str(out,last+4,"IEND")
  png_chunk(out,last,0)
  return out
}

// Create a new file only. Existing output stays untouched on collision.

/// Encodes canvas `c` and writes a new PNG file at `path` (requires `--io`).
///
/// ## Params
/// - `c: Canvas` — valid source canvas
/// - `path: str` — destination file path (must not already exist)
///
/// ## Returns
/// - `int` — `1` on complete write and close
///
/// ## Errors
/// - `0` — invalid canvas, existing file collision, or I/O failure
pub fn save_png(c: Canvas, path: str) -> int {
  let data=png_bytes(c)
  if !len(data) {return 0}
  let fd=io_open(path,2)
  if fd<0 {return 0}
  mut written=0
  while written<len(data) {
    let n=io_write(fd,data,written,len(data)-written)
    if n<=0 {break}
    written+=n
  }
  let closed=io_close(fd)
  return written==len(data) && !closed
}

// --- Pure-Rush RFC 1950/1951 Fixed-Huffman LZ77 Deflate for compressed PNG ---

fn png_bit_rev(code: int, nbits: int) -> int {
  mut c = code
  mut r = 0
  mut i = 0
  while i < nbits {
    r = (r << 1) + (c & 1)
    c = c >> 1
    i += 1
  }
  return r
}

fn png_bw_put(mut dst: u8_buf, mut bw: i64_buf, val: int, nbits: int) -> int {
  if nbits <= 0 { return 1 }
  mut bits = bw[1] + (val << bw[2])
  mut nb = bw[2] + nbits
  mut p = bw[0]
  let cap = len(dst)
  while nb >= 8 {
    if p >= cap { return 0 }
    dst[p] = bits & 255
    p += 1
    bits = bits >> 8
    nb -= 8
  }
  bw[0] = p
  bw[1] = bits
  bw[2] = nb
  return 1
}

fn png_emit_lit(mut dst: u8_buf, mut bw: i64_buf, sym: int) -> int {
  if sym <= 143 {
    return png_bw_put(dst, bw, png_bit_rev(48 + sym, 8), 8)
  } else if sym <= 255 {
    return png_bw_put(dst, bw, png_bit_rev(400 + (sym - 144), 9), 9)
  } else if sym <= 279 {
    return png_bw_put(dst, bw, png_bit_rev(sym - 256, 7), 7)
  }
  return png_bw_put(dst, bw, png_bit_rev(192 + (sym - 280), 8), 8)
}

fn png_emit_match(mut dst: u8_buf, mut bw: i64_buf, mlen: int, mdist: int, lb: i64_buf, le: i64_buf, db: i64_buf, de: i64_buf) -> int {
  mut li = 0
  if mlen == 258 {
    li = 28
  } else {
    while li < 27 && mlen >= lb[li + 1] { li += 1 }
  }
  if !png_emit_lit(dst, bw, 257 + li) { return 0 }
  if le[li] > 0 {
    if !png_bw_put(dst, bw, mlen - lb[li], le[li]) { return 0 }
  }
  mut di = 0
  while di < 29 && mdist >= db[di + 1] { di += 1 }
  if !png_bw_put(dst, bw, png_bit_rev(di, 5), 5) { return 0 }
  if de[di] > 0 {
    if !png_bw_put(dst, bw, mdist - db[di], de[di]) { return 0 }
  }
  return 1
}

// Encodes canvas `c` using PNG Sub row filter + RFC 1951 Fixed-Huffman LZ77 deflate.
// Falls back to uncompressed stored PNG (`png_bytes`) if compressed output is not smaller.
pub fn png_bytes_compressed(c: Canvas) -> u8_buf {
  if !canvas_valid(c) { return u8_buf(0) }
  let row_bytes = c.width * 4
  let stride = row_bytes + 1
  let raw_len = stride * c.height
  mut raw = u8_buf(raw_len)
  if len(raw) != raw_len { return png_bytes(c) }

  // PNG Sub filter (type 1): decorrelates flat/gradient RGBA runs
  mut a = 1
  mut b = 0
  for y in irange(0, c.height) {
    let ro = y * stride
    let so = y * row_bytes
    raw[ro] = 1
    for x in irange(0, row_bytes) {
      let cur = c.pixels[so + x] & 255
      let left = if x >= 4 { c.pixels[so + x - 4] & 255 } else { 0 }
      raw[ro + 1 + x] = (cur - left) & 255
    }
    for i in irange(ro, ro + stride) { a += raw[i]; b += a }
    a %= 65521; b %= 65521
  }

  // RFC 1951 base & extra-bit tables
  mut lb = i64_buf(29)
  lb[0]=3; lb[1]=4; lb[2]=5; lb[3]=6; lb[4]=7; lb[5]=8; lb[6]=9; lb[7]=10
  lb[8]=11; lb[9]=13; lb[10]=15; lb[11]=17; lb[12]=19; lb[13]=23; lb[14]=27; lb[15]=31
  lb[16]=35; lb[17]=43; lb[18]=51; lb[19]=59; lb[20]=67; lb[21]=83; lb[22]=99; lb[23]=115
  lb[24]=131; lb[25]=163; lb[26]=195; lb[27]=227; lb[28]=258
  mut le = i64_buf(29)
  le[8]=1; le[9]=1; le[10]=1; le[11]=1; le[12]=2; le[13]=2; le[14]=2; le[15]=2
  le[16]=3; le[17]=3; le[18]=3; le[19]=3; le[20]=4; le[21]=4; le[22]=4; le[23]=4
  le[24]=5; le[25]=5; le[26]=5; le[27]=5

  mut db = i64_buf(30)
  db[0]=1; db[1]=2; db[2]=3; db[3]=4; db[4]=5; db[5]=7; db[6]=9; db[7]=13
  db[8]=17; db[9]=25; db[10]=33; db[11]=49; db[12]=65; db[13]=97; db[14]=129; db[15]=193
  db[16]=257; db[17]=385; db[18]=513; db[19]=769; db[20]=1025; db[21]=1537; db[22]=2049; db[23]=3073
  db[24]=4097; db[25]=6145; db[26]=8193; db[27]=12289; db[28]=16385; db[29]=24577
  mut de = i64_buf(30)
  de[4]=1; de[5]=1; de[6]=2; de[7]=2; de[8]=3; de[9]=3; de[10]=4; de[11]=4
  de[12]=5; de[13]=5; de[14]=6; de[15]=6; de[16]=7; de[17]=7; de[18]=8; de[19]=8
  de[20]=9; de[21]=9; de[22]=10; de[23]=10; de[24]=11; de[25]=11; de[26]=12; de[27]=12
  de[28]=13; de[29]=13

  let max_z = raw_len + 64
  mut zbuf = u8_buf(max_z)
  if len(zbuf) != max_z { return png_bytes(c) }
  zbuf[0] = 120 // 0x78
  zbuf[1] = 156 // 0x9C

  mut bw = i64_buf(3) // [0]=byte_pos, [1]=bit_acc, [2]=bit_count
  bw[0] = 2
  // BFINAL=1, BTYPE=01 (Fixed Huffman) => LSB-first value 3 (0b011)
  if !png_bw_put(zbuf, bw, 3, 3) { return png_bytes(c) }

  mut ht = i64_buf(4096)
  buf_fill(ht, -1)

  mut pos = 0
  while pos < raw_len {
    mut best_len = 0
    mut best_dist = 0
    if pos + 3 <= raw_len {
      let h = (((raw[pos] & 255) << 10) ^ ((raw[pos + 1] & 255) << 5) ^ (raw[pos + 2] & 255)) & 4095
      let cand = ht[h]
      ht[h] = pos
      if cand >= 0 && pos - cand <= 32768 {
        mut max_m = raw_len - pos
        if max_m > 258 { max_m = 258 }
        mut m = 0
        while m < max_m && raw[cand + m] == raw[pos + m] { m += 1 }
        if m >= 3 {
          best_len = m
          best_dist = pos - cand
        }
      }
    }
    if best_len >= 3 {
      if !png_emit_match(zbuf, bw, best_len, best_dist, lb, le, db, de) { return png_bytes(c) }
      mut step = 1
      mut upd_lim = best_len
      if upd_lim > 4 { upd_lim = 4 }
      while step < upd_lim && pos + step + 3 <= raw_len {
        let p2 = pos + step
        let h2 = (((raw[p2] & 255) << 10) ^ ((raw[p2 + 1] & 255) << 5) ^ (raw[p2 + 2] & 255)) & 4095
        ht[h2] = p2
        step += 1
      }
      pos += best_len
    } else {
      if !png_emit_lit(zbuf, bw, raw[pos] & 255) { return png_bytes(c) }
      pos += 1
    }
  }
  // End-of-block symbol 256
  if !png_emit_lit(zbuf, bw, 256) { return png_bytes(c) }
  if bw[2] > 0 {
    if bw[0] >= max_z { return png_bytes(c) }
    zbuf[bw[0]] = bw[1] & 255
    bw[0] += 1
  }
  let idat_len = bw[0] + 4
  if idat_len >= raw_len + 2 + 4 { return png_bytes(c) }
  if bw[0] + 4 > max_z { return png_bytes(c) }
  png_be32(zbuf, bw[0], (b << 16) + a)

  mut out = u8_buf(57 + idat_len)
  if len(out) != 57 + idat_len { return png_bytes(c) }
  out[0] = 137
  u8_write_str(out, 1, "PNG")
  out[4] = 13; out[5] = 10; out[6] = 26; out[7] = 10
  u8_write_str(out, 12, "IHDR")
  png_be32(out, 16, c.width); png_be32(out, 20, c.height)
  out[24] = 8; out[25] = 6; out[26] = 0; out[27] = 0; out[28] = 0
  png_chunk(out, 8, 13)
  u8_write_str(out, 37, "IDAT")
  buf_copy(out, 41, zbuf, 0, idat_len)
  let last = png_chunk(out, 33, idat_len)
  u8_write_str(out, last + 4, "IEND")
  png_chunk(out, last, 0)
  return out
}

/// Encodes canvas `c` with zlib deflate + PNG Sub filter and writes a new PNG file at `path`.
pub fn save_png_compressed(c: Canvas, path: str) -> int {
  let data = png_bytes_compressed(c)
  if !len(data) { return 0 }
  let fd = io_open(path, 2)
  if fd < 0 { return 0 }
  mut written = 0
  while written < len(data) {
    let n = io_write(fd, data, written, len(data) - written)
    if n <= 0 { break }
    written += n
  }
  let closed = io_close(fd)
  return written == len(data) && !closed
}
