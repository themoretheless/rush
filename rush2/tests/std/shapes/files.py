# files.py FOLDER write      writes meshes in every form of STL, OBJ and PLY that python can make with struct and print
# files.py FOLDER read       reads what the library wrote (out.stl out.obj out.ply), without the library, and compares
# The expected numbers of files.rush (positions, triangles, volume) follow from the pyramid below: base 2 x 2, height 3, volume 4.
import struct, sys, os
f, what = sys.argv[1], sys.argv[2]
P = [(-1, 0, 1), (1, 0, 1), (1, 0, -1), (-1, 0, -1), (0, 3, 0)]
Q = [(3, 2, 1, 0)]
T = [(0, 1, 4), (1, 2, 4), (2, 3, 4), (3, 0, 4)]
tri = [(q[0], q[1], q[2]) for q in Q] + [(q[0], q[2], q[3]) for q in Q] + T
def volume(p, t): return sum(p[a][0]*(p[b][1]*p[c][2]-p[b][2]*p[c][1]) - p[a][1]*(p[b][0]*p[c][2]-p[b][2]*p[c][0]) + p[a][2]*(p[b][0]*p[c][1]-p[b][1]*p[c][0]) for a, b, c in t) / 6
def w(name, b): open(os.path.join(f, name), 'wb').write(b)
if what == 'write':
    up = lambda p: (p[0]*1000, -p[2]*1000, p[1]*1000)            # millimetres, +Z up
    w('b.stl', b'solid but binary'.ljust(80) + struct.pack('<I', len(tri)) + b''.join(struct.pack('<12f', 0, 0, 0, *up(P[a]), *up(P[b]), *up(P[c])) + b'\7\0' for a, b, c in tri))
    w('a.stl', ('solid x\n' + ''.join('facet normal 0 0 0\n outer loop\n' + ''.join('  vertex %.6e %.6e %.6e\n' % up(P[v]) for v in t) + ' endloop\nendfacet\n' for t in tri) + 'endsolid x\n').encode())
    w('a.obj', ('mtllib a.mtl\no x\n' + ''.join('v %r %r %r\n' % p for p in P) + ''.join('f ' + ' '.join(str(v + 1) for v in q) + '\n' for q in Q + T)).encode())
    w('n.obj', (''.join('v %f %f %f\n' % p for p in P) + 'vt 0 0\nvt 1 0.25\nvn 0 1 0\n' + ''.join('f ' + ' '.join('%d/%d/-1' % (v - 5, v % 2 + 1) for v in q) + '\n' for q in Q + T)).encode())
    head = lambda fmt: ('ply\nformat %s 1.0\ncomment made by files.py\nelement vertex 5\nproperty float x\nproperty short flag\nproperty double y\nproperty float z\nproperty float s\nproperty float t\nelement face 5\nproperty list uchar int vertex_index\nproperty uchar red\nend_header\n' % fmt)
    w('a.ply', (head('ascii') + ''.join('%r -7 %r %r 0.5 0.25\n' % p for p in P) + ''.join('%d %s 200\n' % (len(q), ' '.join(map(str, q))) for q in Q + T)).encode())
    for name, fmt, e in (('l.ply', 'binary_little_endian', '<'), ('b.ply', 'binary_big_endian', '>')):
        w(name, head(fmt).encode() + b''.join(struct.pack(e + 'fhdfff', p[0], -7, p[1], p[2], .5, .25) for p in P) + b''.join(struct.pack(e + 'B%diB' % len(q), len(q), *q, 200) for q in Q + T))
else:
    d = open(os.path.join(f, 'out.stl'), 'rb').read(); n = struct.unpack('<I', d[80:84])[0]
    assert len(d) == 84 + 50*n
    c = [struct.unpack('<12f', d[84+50*i:132+50*i]) for i in range(n)]
    p = [x[3+3*k:6+3*k] for x in c for k in range(3)]
    v = volume(p, [(3*i, 3*i+1, 3*i+2) for i in range(n)]) / 1e9
    for x in c:                                                    # the normal of the file is that of the corners
        a, b, e = x[3:6], x[6:9], x[9:12]; u = [b[i]-a[i] for i in range(3)]; t = [e[i]-a[i] for i in range(3)]
        m = (u[1]*t[2]-u[2]*t[1], u[2]*t[0]-u[0]*t[2], u[0]*t[1]-u[1]*t[0]); l = sum(i*i for i in m) ** .5
        assert sum(m[i]/l*x[i] for i in range(3)) > .9999
    assert max(q[2] for q in p) == 3000, 'z up'
    L = [l.split() for l in open(os.path.join(f, 'out.obj'))]
    op = [tuple(map(float, l[1:])) for l in L if l[0] == 'v']; of = [[int(x.split('/')[0]) - 1 for x in l[1:]] for l in L if l[0] == 'f']
    d = open(os.path.join(f, 'out.ply'), 'rb').read(); h, b = d.split(b'end_header\n', 1)
    nv, nf = [int(l.split()[2]) for l in h.decode().split('\n') if l.startswith('element')]; k = h.count(b'property float')
    pp = [struct.unpack_from('<3f', b, i*4*k) for i in range(nv)]; pf = [struct.unpack_from('<3I', b, nv*4*k + 13*i + 1) for i in range(nf)]
    assert len(b) == nv*4*k + 13*nf
    for x in (v, volume(op, of), volume(pp, pf)): assert abs(x - 4) < 1e-5, x
    assert [tuple(struct.unpack('<3f', struct.pack('<3f', *x))) for x in op] == pp
    print('python reads the same')
