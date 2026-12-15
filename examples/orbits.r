use gfx2d

fn orbit(t:float) -> Vec2 {
  let outer = rotate2(vec2(150, 0), t)
  let inner = rotate2(vec2(82, 0), -4.0*t)
  return vec2(380, 260) + (outer + inner)
}

mut c = canvas(760, 520)
clear(c, rgb(14, 20, 39))
for i in irange(0, 120) {
  let a = float(i)*pi()/60.0
  let p = vec2(380, 260) + rotate2(vec2(245, 0), a)
  let r = if i%6 {1} else {2}
  fill_circle(c, p, r, rgb(69, 94, 124))
}
for j in irange(0, 360) {
  let t = radians(j)
  let p = orbit(t)
  let q = orbit(t+1.3)
  let ink = rgba(75+int(68.0*cos(t)), 177+int(60.0*sin(t)), 247, 126)
  line(c, p, q, ink)
  fill_circle(c, p, 1.6, rgb(189, 247, 248))
}
fill_circle(c, vec2(380, 260), 7, rgb(255, 177, 98))
save_png(c, io_arg(0))
