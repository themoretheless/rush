use gfx

// One shared box mesh. The camera, light and depth buffer are reused by
// every instance. A 2x raster and box filter smooth the opaque silhouettes.
fn resolve_opaque(src:Canvas) -> Canvas {
  mut out=canvas(src.width/2,src.height/2)
  let stride=src.width*4
  for row in irange(0,out.height) {
    for col in irange(0,out.width) {
      let j=(row*out.width+col)*4
      let i=(row*stride+col*4)*2
      for k in irange(0,3) {
        let p=i+k
        let x=src.pixels[p]+src.pixels[p+4]
        let y=src.pixels[p+stride]+src.pixels[p+stride+4]
        out.pixels[j+k]=(x+y+2)/4
      }
      out.pixels[j+3]=255
    }
  }
  return out
}
fn palette(t:float) -> int {
  if t<0.6 {
    let k=t/0.6
    return rgb(37+int(27*k),85+int(174*k),158+int(78*k))
  }
  let f=(t-0.6)/0.4
  return rgb(64+int(191*f),255-int(77*f*f),236-int(142*f))
}

mut image=canvas(1920,1280)
mut frame=frame3(image)
let camera=look_at(vec3(11,12,15),vec3(0,-0.45,0),vec3(0,1,0),radians(39),0.25,60)
let sun=light3(vec3(-0.35,1,0.56),0.34)
let box=box3(vec3(1,1,1))
mut scratch=f64_buf(len(box.positions))
mut clip=clip_scratch3()
let rotation=quat(0,0,0,1)
for y in irange(0,image.height) {
  let t=float(y)/float(image.height)
  let sky=rgb(9+int(11*t),14+int(27*t),34+int(31*t))
  fill_rect(image,vec2(0,y),vec2(image.width,1),sky)
}
for i in irange(0,17) {
  let x=0.71*float(i-8)
  for j in irange(0,17) {
    let z=0.71*float(j-8)
    let r=hypot(x+0.65,z+0.3)
    let wave=0.5+0.5*cos(1.39*r-0.3)
    let level=wave*exp(-0.035*r*r)+0.22*exp(-0.12*r*r)
    let h=0.42+3.7*level
    let t=transform3(vec3(x,h*0.5, z),rotation,vec3(0.65,h,0.65))
    draw_mesh3_with_clip(frame,camera,box,t,palette(clamp(level,0,1)),sun,scratch,clip)
  }
}
save_png(resolve_opaque(image),io_arg(0))
