# python3 glb.py check FILE   reads a GLB file by the text of the glTF 2.0 specification and complains about everything that it forbids
# python3 glb.py make DIR     writes files as other programs write them, with what a reader has to find in DIR/expected.txt, and damaged ones
import base64, json, math, random, struct, sys, zlib
SIZE = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}; FORM = {5120: 'b', 5121: 'B', 5122: 'h', 5123: 'H', 5125: 'I', 5126: 'f'}
PARTS = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4, 'MAT4': 16}

def need(c, t):
    if not c: sys.exit('GLB: ' + t)

def check(name):
    d = open(name, 'rb').read(); magic, version, length = struct.unpack('<4sII', d[:12])
    need(magic == b'glTF' and version == 2 and length == len(d) and length % 4 == 0, 'head')
    n, kind = struct.unpack('<I4s', d[12:20]); need(kind == b'JSON' and n % 4 == 0, 'first part')
    def pairs(p): need(len({k for k, _ in p}) == len(p), 'a name twice'); return dict(p)
    def none(x): sys.exit('GLB: ' + x)
    j = json.loads(d[20:20 + n].decode('utf-8'), object_pairs_hook=pairs, parse_constant=none); data = b''
    if 20 + n < length:
        m, kind = struct.unpack('<I4s', d[20 + n:28 + n]); need(kind == b'BIN\0' and m % 4 == 0 and 28 + n + m == length, 'second part'); data = d[28 + n:]
    need(j['asset']['version'] == '2.0', 'version')
    for k in ('nodes', 'meshes', 'materials', 'accessors', 'bufferViews', 'images', 'textures', 'cameras', 'buffers', 'scenes'): need(k not in j or len(j[k]) > 0, 'an empty list ' + k)
    get = lambda k: j.get(k, [])
    for b in get('buffers'): need(0 < b['byteLength'] <= len(data) <= b['byteLength'] + 3 and 'uri' not in b, 'buffer')
    for v in get('bufferViews'): need(v['byteLength'] >= 1 and v.get('byteOffset', 0) + v['byteLength'] <= j['buffers'][v['buffer']]['byteLength'], 'piece')
    def read(i, form, kinds, target):
        a = j['accessors'][i]; v = j['bufferViews'][a['bufferView']]; k = PARTS[a['type']]; o = v.get('byteOffset', 0) + a.get('byteOffset', 0); c = a['componentType']
        need(a['type'] == form and c in kinds and a['count'] >= 1 and o % SIZE[c] == 0 and v.get('target', target) == target, 'accessor'); need(a['count'] * k * SIZE[c] <= v['byteLength'], 'accessor too long')
        x = struct.unpack('<%d%s' % (a['count'] * k, FORM[c]), data[o:o + a['count'] * k * SIZE[c]]); return a, [x[q:q + k] for q in range(0, len(x), k)]
    triangles = 0
    for m in get('meshes'):
        need(len(m['primitives']) >= 1, 'mesh')
        for p in m['primitives']:
            at = p['attributes']; a, pos = read(at['POSITION'], 'VEC3', (5126,), 34962)
            need(all(math.isfinite(x) for q in pos for x in q), 'positions'); f = lambda v: struct.unpack('f', struct.pack('f', v))[0]
            need([f(x) for x in a['min']] == [min(q[i] for q in pos) for i in range(3)] and [f(x) for x in a['max']] == [max(q[i] for q in pos) for i in range(3)], 'min and max')
            if 'NORMAL' in at: _, x = read(at['NORMAL'], 'VEC3', (5126,), 34962); need(len(x) == len(pos) and all(abs(math.hypot(*q) - 1) < 1e-4 for q in x), 'normals')
            if 'TEXCOORD_0' in at: need(len(read(at['TEXCOORD_0'], 'VEC2', (5126, 5121, 5123), 34962)[1]) == len(pos), 'uvs')
            _, x = read(p['indices'], 'SCALAR', (5121, 5123, 5125), 34963); need(len(x) % 3 == 0 and max(x)[0] < len(pos), 'indices'); triangles += len(x) // 3
            if 'material' in p: need(p['material'] < len(get('materials')), 'material')
    unit = lambda v: all(0 <= x <= 1 for x in v)
    for m in get('materials'):
        p = m['pbrMetallicRoughness']; need(unit(p['baseColorFactor']) and len(p['baseColorFactor']) == 4 and unit([p['metallicFactor'], p['roughnessFactor']]) and unit(m.get('emissiveFactor', [0, 0, 0])) and m.get('alphaMode', 'OPAQUE') in ('OPAQUE', 'MASK', 'BLEND'), 'material')
        if 'baseColorTexture' in p: need(j['textures'][p['baseColorTexture']['index']]['source'] < len(j['images']), 'texture')
    for i in get('images'):
        v = j['bufferViews'][i['bufferView']]; o = v['byteOffset']; need('target' not in v and data[o:o + 8] == b'\x89PNG\r\n\x1a\n' and i['mimeType'] == 'image/png', 'picture')
    ns = get('nodes'); parents = [0] * len(ns)
    for n in ns:
        for c in n.get('children', []): parents[c] += 1
        need('children' not in n or n['children'], 'no children'); q = n.get('rotation', [0, 0, 0, 1]); need(abs(math.hypot(*q) - 1) < 1e-5 and len(q) == 4, 'rotation'); need('mesh' not in n or n['mesh'] < len(get('meshes')), 'mesh of a node')
    roots = [r for s in get('scenes') for r in s.get('nodes', [])]
    for r in roots: parents[r] += 1
    need(all(p == 1 for p in parents), 'every node once'); seen = set(); todo = list(roots)
    while todo: n = todo.pop(); need(n not in seen, 'a circle'); seen.add(n); todo += ns[n].get('children', [])
    need(len(seen) == len(ns), 'nodes without a scene')
    used = set(j.get('extensionsUsed', [])); found = set()
    def walk(x):
        if isinstance(x, dict): found.update(x.get('extensions', {})); [walk(v) for v in x.values()]
        if isinstance(x, list): [walk(v) for v in x]
    walk(j); need(used == found, f'extensions {used} {found}')
    for l in j.get('extensions', {}).get('KHR_lights_punctual', {}).get('lights', []): need(unit(l['color']) and l['intensity'] >= 0 and l['type'] in ('directional', 'point'), 'light')
    for c in get('cameras'): need(0 < c['perspective']['yfov'] < math.pi and c['perspective']['znear'] > 0, 'camera')
    print(f'{len(ns)} nodes, {triangles} triangles')

def glb(j, data=b'', cut=None):
    if data: j = dict(j, buffers=[{'byteLength': len(data)}])
    t = json.dumps(j).encode(); t += b' ' * (-len(t) % 4); data += b'\0' * (-len(data) % 4)
    out = struct.pack('<I4s', len(t), b'JSON') + t + (struct.pack('<I4s', len(data), b'BIN\0') + data if data else b'')
    return struct.pack('<4sII', b'glTF', 2, 12 + len(out)) + out

# 16 x 16 pixels, blue on the left (20 60 180) and orange on the right, written by macOS; readers may differ by one or two, so files.rush looks at tens
JPEG = base64.b64decode(
    '/9j/4AAQSkZJRgABAQAASABIAAD/4QBMRXhpZgAATU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAA6ABAAMAAAABAAEAAKACAAQAAAABAAAAEKADAAQAAAABAAAAEAAAAAD/7QA4UGhv'
    'dG9zaG9wIDMuMAA4QklNBAQAAAAAAAA4QklNBCUAAAAAABDUHYzZjwCyBOmACZjs+EJ+/8AAEQgAEAAQAwEiAAIRAQMRAf/EAB8AAAEFAQEBAQEBAAAAAAAAAAABAgMEBQYHCAkKC//E'
    'ALUQAAIBAwMCBAMFBQQEAAABfQECAwAEEQUSITFBBhNRYQcicRQygZGhCCNCscEVUtHwJDNicoIJChYXGBkaJSYnKCkqNDU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3'
    'eHl6g4SFhoeIiYqSk5SVlpeYmZqio6Slpqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2drh4uPk5ebn6Onq8fLz9PX29/j5+v/EAB8BAAMBAQEBAQEBAQEAAAAAAAABAgMEBQYH'
    'CAkKC//EALURAAIBAgQEAwQHBQQEAAECdwABAgMRBAUhMQYSQVEHYXETIjKBCBRCkaGxwQkjM1LwFWJy0QoWJDThJfEXGBkaJicoKSo1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdo'
    'aWpzdHV2d3h5eoKDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uLj5OXm5+jp6vLz9PX29/j5+v/bAEMAAQEBAQEBAgEBAgMCAgIDBAMD'
    'AwMEBQQEBAQEBQYFBQUFBQUGBgYGBgYGBgcHBwcHBwgICAgICQkJCQkJCQkJCf/bAEMBAQEBAgICBAICBAkGBQYJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJ'
    'CQkJCQkJCQkJCf/dAAQAAf/aAAwDAQACEQMRAD8A/nvr98K/A+v3wr9k/bF/805/3Nf+6x+wfszv+Z3/ANy//uc//9k=')

def png(w, h, px):
    ch = lambda k, d: struct.pack('>I', len(d)) + k + d + struct.pack('>I', zlib.crc32(k + d))
    return b'\x89PNG\r\n\x1a\n' + ch(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + ch(b'IDAT', zlib.compress(b''.join(b'\0' + px[y * w * 3:(y + 1) * w * 3] for y in range(h)))) + ch(b'IEND', b'')

def make(out):
    random.seed(4); want = []
    A = {'version': '2.0'}
    def put(name, b, line): open(f'{out}/{name}.glb', 'wb').write(b); want.append(f'{name}: {line}')
    square = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0), (0, 2, 0), (1, 2, 0)]
    # one file for each way to write triangles and numbers; found are the number of triangles, the area and the box
    say = lambda n, area, low, high: f'{n} triangles, area {area:.3f}, {low} to {high}'
    pos = struct.pack('<18f', *[v for p in square for v in p])
    base = lambda prim, views, acc, **more: dict({'asset': A, 'scene': 0, 'scenes': [{'nodes': [0]}], 'nodes': [{'mesh': 0}], 'meshes': [{'primitives': [prim]}], 'bufferViews': views, 'accessors': acc}, **more)
    p0 = {'bufferView': 0, 'componentType': 5126, 'count': 6, 'type': 'VEC3'}
    def indexed(name, kind, mode, order, line):
        i = struct.pack('<%d%s' % (len(order), FORM[kind]), *order)
        put(name, glb(base({'attributes': {'POSITION': 0}, 'indices': 1, 'mode': mode}, [{'buffer': 0, 'byteLength': 72}, {'buffer': 0, 'byteOffset': 72, 'byteLength': len(i)}], [p0, {'bufferView': 1, 'componentType': kind, 'count': len(order), 'type': 'SCALAR'}]), pos + i), line)
    flat = say(2, 1, '(0, 0, 0)', '(1, 2, 0)')
    indexed('list8', 5121, 4, [0, 1, 2, 0, 2, 3], flat); indexed('list16', 5123, 4, [0, 1, 2, 0, 2, 3], flat); indexed('list32', 5125, 4, [0, 1, 2, 0, 2, 3], flat)
    indexed('strip', 5123, 5, [0, 1, 3, 2, 4, 5], say(4, 2, '(0, 0, 0)', '(1, 2, 0)')); indexed('fan', 5123, 6, [0, 1, 2, 3], flat)
    put('bare', glb(base({'attributes': {'POSITION': 0}}, [{'buffer': 0, 'byteLength': 72}], [p0]), pos), say(2, .5 + .5, '(0, 0, 0)', '(1, 2, 0)'))
    put('points', glb(base({'attributes': {'POSITION': 0}, 'mode': 0}, [{'buffer': 0, 'byteLength': 72}], [p0]), pos), 'no triangles')
    put('noscene', glb({'asset': A}), 'no triangles')
    # positions and normals side by side, 28 bytes for each corner
    both = b''.join(struct.pack('<3f3fI', *p, 0, 0, 2, 7) for p in square)
    put('stride', glb(base({'attributes': {'POSITION': 0, 'NORMAL': 1}}, [{'buffer': 0, 'byteLength': len(both), 'byteStride': 28}], [dict(p0), dict(p0, byteOffset=12)]), both), say(2, 1, '(0, 0, 0)', '(1, 2, 0)'))
    # small numbers with a scale: -1..1 in 8 and 16 bits, and a node that turns by a matrix (x to y, y to -x) and moves
    small = b''.join(struct.pack('<4b', *[127 * v for v in p], 0) for p in [(-1, -1, 0), (1, -1, 0), (1, 1, 0)])
    put('small', glb(base({'attributes': {'POSITION': 0}}, [{'buffer': 0, 'byteLength': 12, 'byteStride': 4}], [{'bufferView': 0, 'componentType': 5120, 'normalized': True, 'count': 3, 'type': 'VEC3'}], extensionsRequired=['KHR_mesh_quantization'], nodes=[{'mesh': 0, 'matrix': [0, 2, 0, 0, -2, 0, 0, 0, 0, 0, 2, 0, 5, 6, 7, 1]}]), small), say(1, 8, '(3, 4, 7)', '(7, 8, 7)'))
    # sparse: all 0 but three corners; and one that replaces a corner of existing data
    few = struct.pack('<3H', 1, 2, 3) + b'\0\0' + struct.pack('<9f', 1, 0, 0, 1, 1, 0, 0, 1, 0)
    put('sparse', glb(base({'attributes': {'POSITION': 0}, 'mode': 6}, [{'buffer': 0, 'byteLength': 6}, {'buffer': 0, 'byteOffset': 8, 'byteLength': 36}], [{'componentType': 5126, 'count': 4, 'type': 'VEC3', 'sparse': {'count': 3, 'indices': {'bufferView': 0, 'componentType': 5123}, 'values': {'bufferView': 1}}}]), few), say(2, 1, '(0, 0, 0)', '(1, 1, 0)'))
    # a glTF text with its data inside, two pieces in one mesh, below a node that is scaled
    uri = 'data:application/octet-stream;base64,' + base64.b64encode(pos).decode()
    j = base({'attributes': {'POSITION': 0}}, [{'buffer': 0, 'byteLength': 72}], [p0], buffers=[{'byteLength': 72, 'uri': uri}], nodes=[{'scale': [3, 3, 3], 'children': [1]}, {'mesh': 0, 'translation': [1, 0, 0]}]); j['meshes'][0]['primitives'] *= 2
    put('text', json.dumps(j).encode(), say(4, 18, '(3, 0, 0)', '(6, 6, 0)'))
    # a picture
    px = png(2, 1, bytes([10, 20, 30, 200, 100, 50])); tex = dict(images=[{'bufferView': 1, 'mimeType': 'image/png'}], textures=[{'source': 0}], materials=[{'pbrMetallicRoughness': {'baseColorTexture': {'index': 0}}}])
    good = glb(base({'attributes': {'POSITION': 0}, 'material': 0}, [{'buffer': 0, 'byteLength': 72}, {'buffer': 0, 'byteOffset': 72, 'byteLength': len(px)}], [p0], **tex), pos + px)
    put('picture', good, say(2, 1, '(0, 0, 0)', '(1, 2, 0)') + ', picture 2 x 1 200 100 50')

    # the same with a JPEG, in the data and as an address in a text
    tex = dict(tex, images=[{'bufferView': 1, 'mimeType': 'image/jpeg'}]); views = [{'buffer': 0, 'byteLength': 72}, {'buffer': 0, 'byteOffset': 72, 'byteLength': len(JPEG)}]; there = ', picture 16 x 16 20 60 180'
    put('jpeg', glb(base({'attributes': {'POSITION': 0}, 'material': 0}, views, [p0], **tex), pos + JPEG), say(2, 1, '(0, 0, 0)', '(1, 2, 0)') + there)
    j = base({'attributes': {'POSITION': 0}, 'material': 0}, views[:1], [p0], **dict(tex, images=[{'uri': 'data:image/jpeg;base64,' + base64.b64encode(JPEG).decode()}])); j['buffers'] = [{'byteLength': 72, 'uri': uri}]
    put('jpegtext', json.dumps(j).encode(), say(2, 1, '(0, 0, 0)', '(1, 2, 0)') + there)
    tex['images'][0]['mimeType'] = 'image/png'

    # what has to be refused, each with a word of the message
    b1 = lambda prim={'attributes': {'POSITION': 0}}, v={}, a={}, **m: glb(base(prim, [dict({'buffer': 0, 'byteLength': 72}, **v)], [dict(p0, **a)], **m), pos)
    ring = [{'children': [1]}, {'children': [0]}]
    for name, b, word in [
        ('circle', b1(nodes=ring), 'own parents'), ('itself', b1(nodes=[{'children': [0]}]), 'own parents'), ('twoparents', b1(nodes=[{'children': [1, 2]}, {'children': [2]}, {}]), 'two places'),
        ('nonode', b1(nodes=[{'children': [7]}]), 'does not exist'), ('nomesh', b1(nodes=[{'mesh': 3}]), 'does not exist'), ('negative', b1(nodes=[{'mesh': -1}]), 'does not exist'), ('half', b1(nodes=[{'mesh': 0.5}]), 'does not exist'),
        ('toolong', b1(a={'count': 7}), 'beyond'), ('huge', b1(a={'count': 10 ** 14}), 'larger than allowed'), ('hugezero', b1(a={'count': 10 ** 9, 'bufferView': None}), 'larger than allowed'), ('offset', b1(a={'byteOffset': 4}), 'beyond'), ('bigoffset', b1(a={'byteOffset': 2 ** 62}), 'beyond'),
        ('viewlong', b1(v={'byteLength': 100}), 'beyond'), ('viewoff', b1(v={'byteOffset': 1 << 50}), 'beyond'), ('stride1', b1(v={'byteStride': 1}), 'on top'), ('stridebig', b1(v={'byteStride': 2 ** 61}), 'on top'), ('kind', b1(a={'componentType': 5124}), 'do not exist'), ('form', b1(a={'type': 'VEC2'}), 'VEC3'),
        ('nan', glb(base({'attributes': {'POSITION': 0}}, [{'buffer': 0, 'byteLength': 72}], [p0]), struct.pack('<f', float('nan')) + pos[4:]), 'infinite'), ('index', glb(base({'attributes': {'POSITION': 0}, 'indices': 1}, [{'buffer': 0, 'byteLength': 72}, {'buffer': 0, 'byteOffset': 72, 'byteLength': 3}], [p0, {'bufferView': 1, 'componentType': 5121, 'count': 3, 'type': 'SCALAR'}]), pos + bytes([0, 1, 6])), 'position 6 of 6'),
        ('files', glb({'asset': A, 'buffers': [{'uri': 'a.bin', 'byteLength': 9}], 'images': [{'uri': '../b.png'}]}), 'a.bin, ../b.png'), ('draco', b1(extensionsRequired=['KHR_draco_mesh_compression']), 'KHR_draco'), ('old', glb({'asset': {'version': '1.0'}}), 'version 2'), ('empty', b'', 'empty'), ('stl', b'solid x\nendsolid', 'description'), ('place', b1(nodes=[{'translation': [1e300, 0, 0]}]), 'too large'), ('word', b1(nodes=[{'translation': ['x', 0, 0]}]), 'number is needed'), ('scene', b1(scene=4), 'scene does not exist'),
        ('jpegcut', glb(base({'attributes': {'POSITION': 0}, 'material': 0}, views[:1] + [dict(views[1], byteLength=300)], [p0], **tex), pos + JPEG), 'picture'),
        ('pixels', glb(base({'attributes': {'POSITION': 0}, 'material': 0}, [{'buffer': 0, 'byteLength': 72}, {'buffer': 0, 'byteOffset': 72, 'byteLength': len(px)}], [p0], **tex), pos + px[:60] + b'x' + px[61:]), 'picture')]:
        put('bad-' + name, b, 'Err ' + word)
    # one list that two hundred meshes use: a small file with a large result
    many = base({'attributes': {'POSITION': 0}}, [{'buffer': 0, 'byteLength': 12}], [{'bufferView': 0, 'componentType': 5120, 'count': 1000000, 'type': 'VEC3'}]); many['meshes'] *= 200
    many['bufferViews'][0]['byteLength'] = 3000000; put('bad-bomb', glb(many, b'\0' * 3000000), 'Err larger than allowed')
    open(f'{out}/expected.txt', 'w').write('\n'.join(want) + '\n')

{'check': check, 'make': make}[sys.argv[1]](sys.argv[2])
