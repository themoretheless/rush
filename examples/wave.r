use gfx3d

fn surface(x:float,z:float) -> Vec3 {
  let r = hypot(x, z)
  let h = 1.4*cos(3.1*r)*exp(-0.20*r*r)
  return vec3(x, h, z)
}

let c = canvas(900, 600)
clear(c, rgb(10, 20, 34))
let camera = look_at(vec3(5, 4.8, 7), vec3(0, 0, 0), vec3(0, 1, 0), radians(42), 0.1, 50)

for i in irange(0, 61) {
  let x = float(i)/10.0-3.0
  for j in irange(0, 60) {
    let z = float(j)/10.0-3.0
    let a = surface(x, z)
    let b = surface(x, z+0.1)
    let heat = clamp((a.y+0.5)/1.9, 0, 1)
    let color = rgb(36+int(218*heat), 174+int(56*heat), 220-int(119*heat))
    line3(c, camera, a, b, color)
    line3(c, camera, surface(z, x), surface(z+0.1, x), color)
  }
}
save_png(c, io_arg(0))
