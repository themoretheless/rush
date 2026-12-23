// The algorithm of v1/nbody.r line by line: one list for each quantity.
// args: seed steps
fn arg(i: usize) -> i64 { std::env::args().nth(i).expect("missing argument").parse().expect("integer argument") }
fn energy(x: &[f64], y: &[f64], z: &[f64], vx: &[f64], vy: &[f64], vz: &[f64], m: &[f64]) -> f64 {
    let mut e = 0.0;
    for i in 0..5 {
        e = e + 0.5f64 * m[i] * (vx[i] * vx[i] + vy[i] * vy[i] + vz[i] * vz[i]);
        for j in i + 1..5 {
            let dx = x[i] - x[j];
            let dy = y[i] - y[j];
            let dz = z[i] - z[j];
            e = e - m[i] * m[j] / (dx * dx + dy * dy + dz * dz).sqrt();
        }
    }
    e
}
fn run(x: &mut [f64], y: &mut [f64], z: &mut [f64], vx: &mut [f64], vy: &mut [f64], vz: &mut [f64], m: &[f64], steps: i64) {
    let dt = 0.01;
    for _ in 0..steps {
        for i in 0..5 {
            let xi = x[i];
            let yi = y[i];
            let zi = z[i];
            let mi = m[i];
            let mut ax = vx[i];
            let mut ay = vy[i];
            let mut az = vz[i];
            for j in i + 1..5 {
                let dx = xi - x[j];
                let dy = yi - y[j];
                let dz = zi - z[j];
                let d2 = dx * dx + dy * dy + dz * dz;
                let mag = dt / (d2 * d2.sqrt());
                let mj = m[j] * mag;
                let mk = mi * mag;
                ax = ax - dx * mj;
                ay = ay - dy * mj;
                az = az - dz * mj;
                vx[j] = vx[j] + dx * mk;
                vy[j] = vy[j] + dy * mk;
                vz[j] = vz[j] + dz * mk;
            }
            vx[i] = ax;
            vy[i] = ay;
            vz[i] = az;
        }
        for i in 0..5 {
            x[i] = x[i] + dt * vx[i];
            y[i] = y[i] + dt * vy[i];
            z[i] = z[i] + dt * vz[i];
        }
    }
}
fn main() {
    let (seed, steps) = (arg(1), arg(2));
    let pi = std::f64::consts::PI;
    let solar = 4.0 * pi * pi;
    let days = 365.24;
    let mut x = vec![0.0, 4.84143144246472090e+00, 8.34336671824457987e+00, 1.28943695621391310e+01, 1.53796971148509165e+01];
    let mut y = vec![0.0, -1.16032004402742839e+00, 4.12479856412430479e+00, -1.51111514016986312e+01, -2.59193146099879641e+01];
    let mut z = vec![0.0, -1.03622044471123109e-01, -4.03523417114321381e-01, -2.23307578892655734e-01, 1.79258772950371181e-01];
    let mut vx = vec![0.0, 1.66007664274403694e-03, -2.76742510726241309e-03, 2.96460137564761618e-03, 2.68067772490389322e-03];
    let mut vy = vec![0.0, 7.69901118419740425e-03, 4.99852801234917238e-03, 2.37847173959480950e-03, 1.62824170038242295e-03];
    let mut vz = vec![0.0, -6.90460016972063023e-05, 2.30417297573763929e-05, -2.96589568540237556e-05, -9.51592254519715870e-05];
    let mut m = vec![1.0, 9.54791938424326609e-04, 2.85885980666130812e-04, 4.36624404335156298e-05, 5.15138902046611451e-05];
    let mut px = 0.0;
    let mut py = 0.0;
    let mut pz = 0.0;
    x[1] = x[1] + (seed % 100) as f64 * 0.000001;
    for i in 0..5 {
        m[i] = m[i] * solar;
        vx[i] = vx[i] * days;
        vy[i] = vy[i] * days;
        vz[i] = vz[i] * days;
        px = px + vx[i] * m[i];
        py = py + vy[i] * m[i];
        pz = pz + vz[i] * m[i];
    }
    vx[0] = -px / solar;
    vy[0] = -py / solar;
    vz[0] = -pz / solar;
    run(&mut x, &mut y, &mut z, &mut vx, &mut vy, &mut vz, &m, steps);
    println!("{}", (energy(&x, &y, &z, &vx, &vy, &vz, &m) * 1000000000000.0) as i64);
}
