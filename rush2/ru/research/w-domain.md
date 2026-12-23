# Complete libraries for 3D graphics and for language models, late 2026

Research input for the designer of a new systems language and its standard library. Date of this report: 2026-12-22.

How to read the evidence marks:

- **[M]** measured by me today on the development machine (Apple M4 Max, 12 P + 4 E cores, 40-core GPU, 128 GB, macOS 27.3). The machine was shared and busy (load average 26 to 330), so CPU figures are best-of-many short windows and are lower bounds. Code and commands are in section 9.
- **[P]** published by the source named next to it, with date. I read the source.
- **[S]** seen only in a search summary or in a secondary source.
- **[D]** design opinion of this report.

Code samples show shape, not final syntax.

---

## 1. The picture in one page

**What late 2026 looks like**

1. In 3D the interchange core is still glTF 2.0. glTF 2.1 is technically complete but not ratified (review draft on 1 Dec 2026). Gaussian splats became a glTF point primitive extension. meshoptimizer went stable (1.0 in Dec 2025, 1.3 in Sep 2026). Khronos deprecated MoltenVK in favour of the conformant KosmicKrisp driver.
2. On an M4 Max the GPU traces rays so fast that ray-traced shadows and one-bounce light should be the *first* GPU lighting path, not a later addition: 8.5 to 8.8 G rays/s for coherent rays that all hit, 1.5 G rays/s averaged over a closed five-ray path, on a 1.05 M triangle mesh **[M]**.
3. A simple CPU rasteriser finishes a 1080p picture of 1 M triangles in 4.3 ms on 8 threads (14 ms on one) **[M]**. Creating the Metal device alone costs 40 to 57 ms **[M]**. So the default "render a still to PNG" path must be the CPU, with Metal created lazily.
4. In language models plain attention is no longer the default. A runtime with only grouped attention, sliding windows, rotary positions, SwiGLU, mixture of experts and multi-token heads runs 34% of the 32 models up to 130 B parameters released since 1 Jul 2026. Adding recurrent and linear layers (gated DeltaNet, Mamba, Kimi Delta, short convolution) brings 69%. The rest need latent or sparse attention **[P, my count]**. Recurrent state is therefore part of the core design, not a plugin.
5. The Rust engine uzu leads on this exact machine: Qwen4 35B-A3B at 178 tok/s with speculative decoding against 86 for llama.cpp 1.1.1 (vendor chart, 6 Dec 2026) **[P]**. "Faster than Rust" in this domain means faster than uzu, not faster than candle.
6. Agents fail at 3D mostly for two reasons: calling an API that does not exist (about 90% of first-run failures) and geometry that looks right but is not connected **[P]**. A small stable API with errors that carry the fix, plus geometric assertions next to pictures, addresses both.

**Decisions**

| Topic | Decision | Why |
|---|---|---|
| First 3D deliverable | CPU path: procedural mesh, light, PNG, measure, assert | testable without files, GPU or window; 8 ms for generating and drawing 1 M triangles **[M]** |
| First GPU renderer | visibility buffer + ray-traced shadows and one bounce | RT is fast on Apple9; removes cascaded shadow maps from the first version **[D]** |
| Shape vocabulary | box, sphere, capsule, cylinder, plane, convex, mesh; one type for bounds, physics, gizmos, SDF | same set as glTF 2.1 core shapes |
| Material model | glTF metallic-roughness plus its ratified layers in one struct | portable, ratified; OpenPBR as an importer mapping later |
| Hierarchy | flat arrays, parent before child, dirty bitset | 3.6 ns per node, 0 allocations **[M]** |
| ECS | tables (struct of arrays) in the core, full ECS as a later package | raw iteration is within 20% among the leading libraries **[P]** |
| Model description | list of blocks, each with an explicit state kind | 23 of 63 models since July are hybrids |
| Session memory | `mark / rewind / fork`, never "truncate" alone | recurrent state cannot be cut back |
| Model file loading | plan first, then map, then run; budget refusal before allocation | GGUF and safetensors are attacker-controlled input |
| CPU matrix kernels | 2 SME workers + 10 NEON workers on one tile queue | 11.9 TOPS int8 together, additive **[M]** |
| GPU decode loop | few fused kernels, sampling on GPU, two command buffers in flight | about 1.7 us per small serial dispatch and 90 to 100 us per round trip **[M]** |
| KV cache type | f16 by default, quantised only on request | quantised KV slows long-context decode by a third on a unified-memory box **[P]** |
| Output structure | one schema from a language type: hosted tool, local grammar, typed parser | removes three hand-written copies |
| Hosted and local models | the same event stream type | one agent loop, one test double |

---

## 2. Ground rules shared by both libraries

These rules make "zero allocations in the steady state" a property that the compiler can check, not a promise. **[D]**, supported by the evidence cited in later sections.

**Memory contract.** Every operation is one of three kinds, visible in the signature:

```
fn meshlets_bound(index_count: usize) -> usize          // 1. pure size query
fn build_meshlets(m: MeshView, out: &mut [Meshlet], scratch: &mut [u8]) -> Result<[]Meshlet, Need>   // 2. work in caller memory
fn step(s: &mut Session) noalloc -> Event               // 3. steady state, compiler proves no allocator is reachable
```

- `*_bound` + caller buffers is the pattern of meshoptimizer and of every fast codec.
- `Need{bytes}` is returned, not trapped, when a buffer is too small. An agent reads the number and retries.
- `noalloc` is an effect on functions. A frame function and a decode step must carry it.
- Arenas are explicit parameters. Two are enough in both domains: `load` (lives as long as the model or level) and `frame` (reset each frame or each token).

**Plan before commit.** Both domains start by computing a plan that can be printed and refused:

```
let p = lm.plan("m.gguf", .{ ctx: 32_768, seqs: 4 })?
// illustrative values:
// Plan{ weights_resident: 19.1 GiB, weights_lazy: 11.5 GiB, kv: 0.64 GiB, state: 41 MiB, scratch: 380 MiB, fits: true, margin: 86 GiB }
```

On this machine `recommendedMaxWorkingSetSize` is 107.5 GiB and `maxBufferLength` 80.6 GiB **[M]**. A plan over the first number must fail at plan time with the figure.

**Handles.** `Handle<Mesh>` = 32 bit (22 index + 10 generation) for assets, 64 bit (32 + 32) for entities. Typed by pool, so a mesh handle cannot index materials. A stale handle is an error value, not undefined behaviour.

**Untrusted bytes.** Everything from a file or the network has type `Untrusted<[u8]>`. Only parser functions with contracts turn it into views. Reason: MLX 0.32.2 (25 Aug 2026) had to fix unbounded reads of GGUF metadata (https://github.com/ml-explore/mlx/releases) **[P]**.

**Unified memory.** `Shared<T>` is a page-aligned buffer (16 KB pages) that the CPU and the GPU both address. Submitting it moves ownership to a `Fence`; `fence.wait()` gives it back. That is the data-race rule of the language applied to the GPU. No copies exist in the API on Apple silicon; on a discrete CUDA device the same type performs explicit transfers and reports the bytes moved.

**Determinism mode.** CPU rasteriser, physics, sampler and CPU inference kernels run in strict floating point: explicit fused multiply-add, no reassociation, one tie-break rule. Then a test can compare hashes. Box3D documents cross-platform determinism and record and replay as features (https://github.com/erincatto/box3d, v0.1.0 published 30 Jun 2026) **[P]**.

**One kernel source, two targets.** A `kernel fn` in a restricted subset compiles to ARM64 and to Metal shading language text. The CPU build is the reference in tests. This matters because the machine has only the Command Line Tools: `xcrun -f metal` fails, so there is no offline shader compiler and MSL text must be compiled at run time **[M]**. Cost on M4 Max **[M]**: 49 ms for a small library the first time, 0.5 ms after the system cache has it; compute pipeline 27 ms then 0.6 ms; render pipeline 10 ms then 0.2 ms.

**System access without linked frameworks.** A program that links only `libSystem` can `dlopen` everything needed. Verified today **[M]**:

| Library | Load time | Used for |
|---|---|---|
| `libobjc` + Metal | 1.6 to 1.8 ms | GPU |
| `MTLCreateSystemDefaultDevice` | 40 to 57 ms | GPU device, so do it lazily |
| AppKit + QuartzCore | 2.1 ms, then `NSApplication` 59 ms, hidden window with `CAMetalLayer` 23 to 30 ms | window |
| `libnetwork` (`nw_connection_create`) | 1.7 ms | HTTPS with the system trust store, no own TLS |
| MetalFX, MetalPerformancePrimitives, IOSurface, CoreText, GameController, Accelerate, libcompression | under 0.3 ms each | upscaling, tensor ops, sharing, font fallback, pads, checks |

Language needs from this: a built-in Objective-C message send with cached selectors, correct struct passing (three-word sizes by reference, four doubles in registers), and block literals for callbacks.

---

## 3. 3D graphics

### 3.1 Conventions and types

Fix these once, print them in the module header, and never make them options **[D]**:

| Item | Choice | Reason |
|---|---|---|
| Handedness | right-handed, +Y up, objects face +Z, cameras look down -Z | glTF |
| Units | metres, radians, seconds, kilograms, lux and candela | glTF, physics |
| Vectors | column vectors, `m * v`, column-major storage | glTF, Metal |
| Quaternion | x, y, z, w; unit length is a contract | glTF order |
| Front face | counter-clockwise | glTF |
| Clip space | y up, z in 0..1, reversed, infinite far, 32-bit float depth | Metal, WebGPU, D3D; Vulkan through negative viewport height |
| Texture origin | top left | glTF, Metal |
| Colour | scene-linear Rec. 709 primaries, half floats in images, 32-bit in arithmetic | sRGB and Display P3 only at the edges, through distinct types |

Types:

```
Vec2 Vec3 Vec4 (f32) ; DVec3 (f64, large worlds) ; IVec*, UVec* ; Half2 Half3 Half4
Quat ; Trs{t: Vec3, r: Quat, s: Vec3}              // 40 bytes, the glTF node
Affine3<From, To>                                   // 48 bytes, 4 columns of packed float3
Mat4                                                // projection only
Aabb Sphere Obb Plane Frustum Ray{o, tmin, d, tmax} Cone
Oct16 (2 x i8 normal) Oct32 (2 x i16) Unorm16x3 Snorm16x4 Rgb9e5 Rg11b10 Srgb8 LinearRgb
Vec3xN                                              // structure-of-arrays batch, N = 4 on NEON
```

- **One `Vec3`, 12 bytes in memory, one register in flight.** The Rust crate glam (0.34.4, 21 Dec 2026) exposes `Vec3` and `Vec3A`; that split leaks a hardware detail into every signature. A compiler that owns the ABI can load 8 + 4 bytes and pass a register. The fourth lane is never observable.
- **`Affine3` has the layout of `MTLPackedFloat4x3`**, so a world matrix is copied unchanged into the 64-byte GPU instance record (matrix first, then options, mask, function offset, structure index), and shaders read the world array directly. No conversion pass.
- **Space tags only on transforms and points**: `Affine3<Local, World> * Point<Local> -> Point<World>`. Tags on every vector would add friction; tags on transforms catch the usual mistake. Plain `Vec3` stays untagged.
- Rust baselines: glam 0.34.4; test `mat * vec` batches, quaternion slerp, inverse, frustum tests.

### 3.2 Scene and hierarchy

```
table Nodes {                       // structure of arrays, parents before children
    parent: i32, local: Trs, world: Affine3<Local, World>, prev: Affine3<Local, World>,
    bounds: Sphere, mesh: Handle<Mesh>, material: Handle<Material>, flags: u32, name: Str32,
}
scene.commit() noalloc              // restores order after reparenting (counting sort by depth into reserved scratch)
scene.update() noalloc              // walks the dirty bitset
```

Numbers:

- Bevy on M4 Max, Caldera Hotel scene, 127,515 objects: transform propagation 1.1 ms in 0.15, 0.1 ms in 0.16 with work sharing across threads and skipping of static trees (https://bevy.org/news/bevy-0-16/, 24 Apr 2025) **[P]**.
- Flat arrays, same node count, synthetic six-way tree, one thread, no allocation: full update 461 us (3.6 ns per node); one changed subtree of 1,555 nodes 7.4 us with a bitset scan **[M]**. The tree shape differs from the Bevy scene, so this supports the layout and is not a ranking.

ECS comparison (README of SkyECS, GitHub Actions run 30705936563, crate 0.3.0 of 2 Aug 2026; shared x86 runner, author's own benchmark, https://github.com/jz315/SkyECS) **[P]**:

| Test | Sky | hecs | Bevy | Flecs C |
|---|---:|---:|---:|---:|
| iterate 1 M | 825 us | 850 us | 954 us | 797 us |
| bulk build 10 k | 43 us | 64 us | 505 us | 84 us |
| add/remove component 1 k | 88 us | 109 us | 162 us | 120 us |
| random access 100 k | 303 us | 294 us | 858 us | 670 us |

Reading: iteration differs by 20% at most, structural change and lookup by up to 12x. A language-level `table` gives the iteration speed without a framework. An ECS package later must win on structural changes. Bevy 0.20 (8 Oct 2026, https://bevy.org/news/bevy-0-20/) reports 132x in mesh extraction from per-column change ticks, so change tracking belongs in `table` from the start **[P]**.

### 3.3 Meshes

Module `geo`. Everything takes a `MeshView` (borrowed slices) and writes to caller memory.

- **Generators** (all with a closed-form area and volume for tests): box, rounded box, plane, disc, uv sphere, icosphere, capsule, cylinder, cone, torus, helix; `extrude(polygon with holes)`, `lathe(profile)`, `sweep(curve, section)`, `loft`, `text(font, string)`, `heightfield`, `from_sdf`.
- **Editing**: weld, transform, append, split by component, normals with crease angle, tangents, uv projection (box, cylinder, planar), simplify, remesh, convex hull, slice by plane, boolean.
- **GPU preparation**: vertex cache order, overdraw order, fetch order, meshlets, meshlet bounds and cones, quantise, encode and decode, LOD chain, LOD graph.

Facts:

- meshoptimizer releases (https://github.com/zeux/meshoptimizer/releases): 1.0 on 8 Dec 2025 (stable API, `clusterlod.h`), 1.1 on 2 Apr 2026 (meshlet codec decodes at 7 to 10 GB/s on a CPU), 1.2 on 30 Jun 2026 (tangents 6 to 10x faster than mikktspace.c), 1.3 on 25 Sep 2026 (voxel remesher with closed output, normals with crease angle) **[P]**. Rust baseline: `meshopt` 0.7.0 (17 Oct 2026), a binding of that C++ code, so the comparison is with C++ quality.
- Metal limits (feature set tables of 23 Oct 2026, https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf): mesh grid of 1,048,575 threadgroups and indirect mesh draws from Apple9 (M3, M4); 1,024 threadgroups on Apple7 and 8; payload 16 KB; threadgroup memory 32 KB **[P]**.
- Choice **[D]**: meshlets of 64 vertices and 126 triangles; positions `unorm16` in the mesh bounds; normals `Oct16` or `Oct32`; both are compatible with KHR_mesh_quantization, so exported files need no conversion.

Order of work: generators, weld, normals, tangents, meshlets, simplify; then codec and LOD graph. Exact mesh booleans last: until then booleans go through SDF and remeshing, which cannot fail topologically.

### 3.4 Import and export

Priority table **[D]**, built from the registry (https://github.com/KhronosGroup/glTF/blob/main/extensions/README.md, read 2026-12-22):

| Step | Formats | Notes |
|---|---|---|
| 0 | PNG write; STL, OBJ, PLY read and write | tiny; round trips test the mesh types |
| 1 | GLB 2.0 core read and write; PNG read; KHR_mesh_quantization, texture_transform, unlit, lights_punctual, emissive_strength, node_visibility; EXT_mesh_gpu_instancing | first real assets |
| 2 | material layers (ior, specular, clearcoat, sheen, transmission, volume, iridescence, anisotropy, dispersion, retroreflection); EXT_meshopt_compression decode; JPEG and WebP decode; KTX2 container with BC and ASTC | WebP is promoted into the 2.1 core |
| 3 | KHR_gaussian_splatting, PLY splats, SPZ; KHR_texture_basisu; animation_pointer; Draco decode | |
| 4 | OpenUSD read; interactivity; physics extensions | USD core spec 1.0 (Dec 2025) has no materials, animation or physics yet **[S]** |

Make the internal model ready for glTF 2.1 now: unique ids, a shape array, per-node bounding volume, external files, 64-bit accessor types and GLB v3 lengths (blog of 11 Jun 2026, https://www.khronos.org/blog/introducing-gltf-2.1-with-complex-scenes ; status deck of 1 Dec 2026, https://www.khronos.org/developers/linkto/gltf-bof-sigg-asia-2026) **[P]**.

Splat sizes (Khronos deck at SIGGRAPH 2026, https://www.khronos.org/developers/linkto/from-splats-to-worlds-slides-sigg26): 236 bytes per splat at degree 3; meshopt 4 to 8x smaller, SPZ about 10x, SOG 15 to 20x **[P]**. Write PLY first (trivial), read SPZ second.

Parser rules: 32-bit and 64-bit offsets are checked against the file size once, in the table of views; after that, slices carry the proof. JSON strings stay in place; no DOM is built. Rust baselines: `gltf` 1.4.1 (last release 10 May 2024, so easy to beat and behind the spec), `tobj` 4.0.5.

### 3.5 Images and textures

- PNG writer: one-pass filter and Huffman with hardware CRC. fpng reports 93 to 115 megapixels/s encode (one pass) and 128 to 162 decode on a 3 GHz Xeon E5 (https://github.com/richgel999/fpng) **[P]**. A naive writer with stored blocks and scalar checksums took 38 ms for 1080p here **[M]**, about nine times as long as drawing the picture. Target: 8 ms single-threaded for 1920x1080.
- Rust baselines: `png` 0.18.1 (14 Feb 2026), `zune-jpeg` 0.5.17 (16 Dec 2026).
- KTX2 is a simple container with a Vulkan format number and optional zstd per level (https://github.com/KhronosGroup/KTX-Specification) **[P]**; it needs a zstd decoder. Basis Universal 2.5 has eight codecs **[P]**, too much for early versions: only transcoding, step 3.
- Encoders for run-time textures: BC7 mode 6, BC5, BC4. Apple9 samples BC formats **[P]**.
- Image type: `Image<Fmt>{w, h, stride, px}`; formats are types, so writing linear values into an sRGB image does not compile.

### 3.6 Materials and light

```
struct Material {
    base: LinearRgb, alpha: f32, metallic: f32, roughness: f32, emissive: LinearRgb, emissive_nits: f32,
    ior: f32 = 1.5, normal_scale: f32 = 1, occlusion: f32 = 1,
    layers: Flags{clearcoat, sheen, transmission, volume, iridescence, anisotropy, dispersion, specular},
    ext: Index<MaterialLayers>,          // cold data only when a flag is set
    maps: [6]Handle<Texture>,
}
```

- Hot part 64 bytes, layers in a side table. The default material must look right with only `base` and `roughness` set, because an agent will set nothing else.
- OpenPBR 1.1 is the current reference for layered materials in film and design tools (arXiv 2512.23696) **[P]**; I found no 1.2 release. Offer `Material.from_openpbr()` later.
- Lights: sun (lux), point and spot (candela), area rectangle, sky (constant, gradient, procedural, HDR image). Image-based light: diffuse as nine spherical harmonic coefficients, specular as a prefiltered cube with the split-sum table and multi-scatter compensation. This is standard practice; I did not re-verify it against 2026 sources. A procedural sky means light works without files.
- Exposure and tone mapping are explicit in the still-image call, with an automatic exposure default from the log-average luminance.

### 3.7 Rendering paths

**Path A, CPU, first.** Vertex transform once, bin triangles into tiles once, tiles handed out dynamically, visibility buffer of depth and triangle id, shading per pixel afterwards. Probe on M4 Max at 1920x1080, half a million covered pixels, scalar inner loop, simple shading **[M]**:

| Triangles | Mesh generation | 1 thread | 8 threads |
|---:|---:|---:|---:|
| 16,384 | 0.1 ms | 5.0 ms | 0.9 ms |
| 65,536 | 0.3 ms | 6.6 ms | 1.2 ms |
| 262,144 | 1.1 ms | 9.1 ms | 2.0 ms |
| 1,048,576 | 4.0 ms | 13.9 ms | 4.3 ms |

A public CPU renderer draws 390,961 triangles in 38 to 55 ms on a Ryzen 9950X with 9 threads, and its own profile names the reasons: horizontal bands of unequal cost, and every band transforms the whole scene again (https://contra.com/p/LAENWmqq-fox-cpu-rasterizer, 3 Dec 2026) **[P]**. It does more shading work, so the lesson is the binning, not the ratio.

Use fixed-point edge functions with a top-left rule. Then the picture is bit-identical everywhere and golden hashes work.

**Path B, CPU ray caster.** Uses the library's own BVH. It checks path A (same triangle id per pixel) and gives reference light.

**Path C, Metal, lazy.** Two-pass occlusion culling, mesh shaders, visibility buffer, compute shading, ray queries for shadows and one bounce, MetalFX for upscaling and denoising (denoised upscaler from Apple9 **[P]**). Measured today through run-time compiled shaders **[M]**:

| Work on M4 Max GPU | Result |
|---|---|
| BVH build, 1,048,576 triangles | 8.1 ms best, 129 M triangles/s, 95 bytes per triangle |
| 1080p, camera inside a closed mesh, every ray hits | 8.5 to 8.8 G rays/s |
| same, one extra random bounce | 3.8 to 4.1 G rays/s |
| same, five rays per path | 1.5 to 1.56 G rays/s, 6.7 ms per frame |
| raster of the same 1 M triangles | 0.21 ms GPU |
| submit to completion, trivial work | 92 to 102 us |

GPU timestamps and wall clock agree within 5%. The mesh is one closed shape with trivial shading; textured scenes with instances will be slower. For comparison Bevy's path tracer runs on Metal without a denoiser on macOS (0.20 notes) **[P]**.

Consequence **[D]**: the first GPU renderer needs no cascaded shadow maps, no screen-space reflections and no baked probes on Apple9 and later. Shadow maps remain for Apple7 and 8 and arrive with them.

**Path D, Vulkan 1.4.** For Linux and Windows. On a Mac it can be checked through KosmicKrisp, which passed the Vulkan 1.4 tests in September 2026 and is now the recommended layer, while MoltenVK is deprecated (https://www.khronos.org/blog/from-portability-to-conformance-a-new-chapter-for-layered-vulkan-on-apple, 25 Nov 2026) **[P]**.

**Small triangles in software on the GPU.** CuRast (EGSR 2026) renders 1 G unique triangles at 60 fps on an RTX 5090 with a three-stage compute rasteriser (https://www.cg.tuwien.ac.at/research/publications/2026/SCHUETZ-2026-CURAST/SCHUETZ-2026-CURAST-paper.pdf) **[P]**. It needs 64-bit atomic minimum, which Apple9 has in full **[P]**. Good later project for both Metal and CUDA from one kernel source.

**Temporal antialiasing.** Offer MetalFX temporal scaling first; an own TAA (history clamp in YCoCg, motion vectors from `prev` matrices) is needed on other systems. The still-image path uses supersampling and needs none of this.

### 3.8 BVH and queries

```
let bvh = Bvh.build(tris, scratch, .fast | .balanced | .best)   // Need{bytes} when scratch is small
bvh.closest(ray) -> ?Hit ; bvh.any(ray) -> bool ; bvh.closest_n(rays: Rays8) ; bvh.nearest(point, max) ; bvh.overlap(aabb, out)
bvh.refit(tris) noalloc
```

Targets, from tinybvh 1.9.2 (https://github.com/jbikker/tinybvh; chart marked preliminary, CPU not stated) **[P]**: Sponza, 263 k triangles, build 6.7 ms against 17.5 for Embree; closest hit 16 M rays/s per core against 6.2; any hit 36 against 23.5. Its default builder runs binned SAH on small trees in parallel; a 4-wide node is its fastest CPU layout.

Plan: binned SAH with 8 bins and NEON, 4-wide nodes, then LBVH or PLOC for per-frame rebuilds, and refit. Rust baselines: `obvhs` 0.4.0 (5 Oct 2026), `parry3d` 0.31.1.

### 3.9 Physics basics

- Step 1 is queries: distance and witness points (GJK), ray and shape casts, overlap, contact manifolds. The same `Shape` type as everywhere.
- For hull contacts use the separating axis test, not GJK with expanding polytopes: no collision margin, and no brittle fallback. The author of Box3D gives this reasoning and shows that four-wide SIMD cuts a pile of 5,120 hulls with 32 points each from 40.7 s to 17.3 s for 500 steps on one thread (https://box2d.org/posts/2026/07/simd-for-collision/, 18 Jul 2026) **[P]**.
- Step 2 is rigid bodies: dynamic tree broad phase, graph-coloured soft constraint solver, islands, sleeping, continuous collision. Fixed capacities, no allocation in `step`.
- Current ranking inside Godot (https://godot.rapier.rs/blog/v0-35-0, 8 Aug 2026; hardware not stated; published by the Rapier side): pyramid Box3D 13.5 ms, Rapier 0.35 14.6 ms, Jolt 5.5 26.9 ms; Rapier leads on queries and joints **[P]**. Rust baseline: `rapier3d` 0.36.1 (10 Oct 2026).

### 3.10 Signed distance modelling

This is the most agent-friendly way to make solid shapes: booleans, blends, shells and offsets always give a closed surface.

```
fn cup<T: Num>(p: Vec3<T>) -> T {                         // T = f32xN, Interval or Dual
    let body = sdf.capped_cone(p, h: 0.05, r1: 0.032, r2: 0.040)
    let hollow = sdf.capped_cone(p - vec3(0, 0.006, 0), h: 0.05, r1: 0.028, r2: 0.037)
    let handle = sdf.torus(p - vec3(0.045, 0, 0), 0.022, 0.005)
    sdf.smooth_union(max(body, -hollow), max(handle, -body), 0.004)
}
let m = geo.from_sdf(a, cup, bounds, cell: 1.mm)?         // manifold by construction
```

- One generic function gives the value (SIMD), the interval bound (to skip empty space) and the gradient (normals). Rust's Fidget 0.6.0 (19 Dec 2026) needs a run-time JIT for this: 1024 cubed height map in 23.6 ms on an M1 Max (https://github.com/mkeeter/fidget) **[P]**. A compiler that starts in milliseconds and specialises generics gets the same machine code ahead of time.
- Interval pruning with specialised short programs is the big win: the fastest CPU entry of the Prospero challenge draws a shape of 7,866 expressions at 1024 squared in 0.29 ms on an M1 with NEON, bytecode generation not included (https://www.mattkeeter.com/projects/prospero/, Jun 2025) **[P]**.
- Meshing: surface nets first (short, good triangles, about 20 M triangles/s on one old core in `fast-surface-nets` 0.2.1 **[S]**), manifold dual contouring for sharp edges second, marching cubes only as a test reference.

### 3.11 Animation, text, gizmos, window

- **Animation**: samplers (step, linear, cubic), blend tree with fixed node pool, joint matrices as `Affine3`, linear blend skinning on NEON and in a compute kernel from the same source, morph targets, two-bone IK. Baseline `ozz-animation-rs` 0.11.0.
- **Text**: TrueType outlines parsed by the library, layout for Latin, Cyrillic and Greek, CoreText through `dlopen` for the rest. GPU rendering straight from outlines with Slug: the patent was dedicated to the public domain on 17 Mar 2026 and reference shaders are MIT (https://terathon.com/blog/decade-slug.html) **[P]**. A distance-field atlas is then unnecessary. On the CPU, exact area coverage. Baselines: `fontations` 0.3, `glifo` 0.6.0 (7 Dec 2026).
- **Gizmos**: lines, boxes, axes, arrows, labels with dimensions, written into a fixed frame arena and drawn by both paths. They are the annotation layer of the agent pictures.
- **Window and input**: `window.open`, `window.events() -> []Event`, `window.next_frame()`. RGFW shows that one C header is enough for windows and input on macOS, X11, Wayland and Windows (https://github.com/ColleagueRiley/RGFW) **[P]**. All of it runs on the main thread, and nothing else in the library may need a window.

### 3.12 What an agent needs

Evidence:

- 3DCodeBench (arXiv 2606.01057, 31 May 2026): error feedback raised runnable programs from 0.702 to 0.974; about 90% of first-run failures were API mismatches; the remaining defects were disconnected or floating parts; more than one or two reference views gave no consistent gain **[P]**.
- CADSmith (arXiv 2603.26512, 27 Mar 2026), 100 parts: zero-shot median IoU 0.81 and mean Chamfer distance 28.4; with exact kernel measurements but no pictures 0.96 and 18.2; with measurements and three views 0.96 and 0.74. One part with small gaps between arms and hub passed both the measurements and the visual judge **[P]**.
- CAD with simulation feedback (arXiv 2605.17448, 27 May 2026): a text blueprint plus 21 views (12 axis and isometric, 6 close-ups, 3 x-ray) raised box IoU from 0.444 to 0.592 **[P]**.
- VIGA (arXiv 2601.11109, 16 Jan 2026) settled on these tools: plan, run code, scene info, canonical viewpoints from the bounding box, set camera, look closer, set visibility, keyframes, end **[P]**.
- My own probe today: the first version of the CPU rasteriser had the triangle winding reversed. It produced a plausible striped ball. Only the comparison with the Metal picture showed that it drew the *inside* **[M]**. A picture alone is not a test.

So the module `inspect` returns pictures, numbers and verdicts together:

```
let sheet = inspect.sheet(a, scene, .{ views: .auto, passes: .[shaded, facing, section], max_px: 1536 })?
let facts = inspect.measure(a, scene.node("cup"))          // illustrative values below
// { bbox_mm: [80, 100, 64], volume_cm3: 61.2, area_cm2: 410, components: 1, watertight: true, genus: 1,
//   min_wall_mm: 2.9, centre_of_mass: [...], triangles: 48_120, uv: missing }
let r = inspect.check(a, scene, .{
    components("cup", 1), watertight("cup"), outward("cup"), touches("cup", "saucer", within: 0.1.mm),
    clearance("lid", "cup", min: 0.2.mm), extent_y("cup", 95.mm .. 105.mm), stable_on_ground("cup"),
    no_self_intersection("cup"), no_degenerate("cup"),
})
```

- `facing` paints back faces red. `section` cuts through the largest dimension. `ids` gives each node a flat colour with a legend, so a model can name what it sees. `xray` and `depth` are optional.
- A failed check returns the place, the number and the edit, for example `floating_part: "handle" is 1.8 mm from "body" at (0.041, 0.012, 0); move by (-0.0018, 0, 0) or use smooth_union`.
- `scene.describe()` prints the tree as short text; `scene.to_data()` and `scene.from_data()` round-trip it as data. Scene files are plain literals of the language, so there is no second format to learn.
- All of it runs on the CPU, so it works in a sandbox without GPU access.
- Security: tools that expose "run any code" over an open local port are a known hole; the popular community Blender server has no authentication on its socket (article of 30 Nov 2026, https://mcpplaygroundonline.com/blog/blender-mcp-server) **[S]**. Keep the 3D tools inside the same sandboxed code mode as everything else.

### 3.13 Modules

| Module | Main types and functions |
|---|---|
| `math` | types of 3.1; `look_at`, `perspective_reversed`, `slerp`, `decompose`, `Aabb.of`, `Frustum.of`, `intersects` |
| `color` | `Srgb8 <-> LinearRgb`, `luminance`, `tone_map(.agx, .neutral, .linear)`, `kelvin` |
| `scene` | `Nodes`, `add`, `parent`, `commit`, `update`, `bounds`, `describe`, `to_data`, `from_data` |
| `geo` | generators, `weld`, `normals`, `tangents`, `meshlets`, `simplify`, `quantize`, `hull`, `slice`, `from_sdf`, `boolean` |
| `sdf` | primitives, `union`, `smooth_union`, `shell`, `round`, `repeat`, `twist`; generic over the number type |
| `bvh` | section 3.8 |
| `shape`, `phys` | `Shape`, `distance`, `cast`, `overlap`, `manifold`; `World.step noalloc`, `record`, `replay` |
| `image` | `Image<F>`, `png.write`, `png.read`, `jpeg.read`, `webp.read`, `ktx2.view`, `resize`, `diff(a, b) -> {max, mean, psnr, box}` |
| `mesh_io` | `stl`, `obj`, `ply`, `glb` read and write; `spz.read` |
| `draw` | `still(scene, opts) -> Image` (CPU), `Raster`, `Tracer` |
| `gpu` | `Device.get()` lazy, `Kernel`, `Shared<T>`, `Fence`, `Pass`, `Accel` |
| `render` | `Renderer.new(plan)`, `frame(scene, camera) noalloc` |
| `anim`, `text`, `gizmo`, `window` | section 3.11 |
| `inspect` | `sheet`, `measure`, `check`, `compare(scene_a, scene_b)` |

A complete program at the first milestone:

```
fn main(a: &Arena) -> !void {
    let s = scene.new(a, .{ nodes: 64, meshes: 16 })?
    let cup = s.add(geo.from_sdf(a, cup, .around(0, 60.mm), 0.8.mm)?, .{ name: "cup", material: .ceramic(#d9482b) })
    s.add(geo.disc(a, 70.mm, 64)?, .{ name: "saucer", at: vec3(0, -51.mm, 0), material: .ceramic(#f2efe6) })
    s.light(.sun(dir: vec3(-0.4, -1, -0.5), lux: 60_000)); s.light(.sky(.clear))
    png.write("cup.png", draw.still(a, s, .{ size: (960, 540), camera: .fit(az: 35.deg, el: 20.deg) })?)?
    print(inspect.check(a, s, .{ watertight("cup"), components("cup", 1), touches("cup", "saucer", within: 0.5.mm) }))
}
```

### 3.14 Build order, each step testable without external files

1. `math`, `color`: identities, inverse round trips, comparison with f64.
2. `geo` generators, `weld`, `normals`: closed-form volume and area; Euler characteristic; signed volume above zero.
3. `image.png` write and read: round trip of random and flat images; checksum; the system `sips` opens it.
4. `draw.still` on the CPU: golden hashes; coverage of a disc against pi r squared.
5. `inspect`: deliberately broken meshes (hole, flipped face, moved part, thin wall) must give exactly one finding each. **Milestone A: generate, light, render, inspect.**
6. `bvh`: every query equals brute force on random triangles; ray-cast ids equal raster ids.
7. `sdf` and `from_sdf`: closed for every random expression tree; volume converges with cell size.
8. `mesh_io`: write, read, compare for STL, OBJ, PLY, GLB; fuzz each reader with mutated output of the writer.
9. `gpu`: the same kernels on CPU and Metal give equal results within a stated bound; the still from Metal equals the still from the CPU within one grey level except at edges.
10. `render`, `window`, `gizmo`, `text`. **Milestone B: an interactive viewer with ray-traced light.**
11. `phys` queries, then bodies: analytic distances; energy never grows; replay hash.
12. `anim`, material layers, compressed textures, splats, LOD graph, Vulkan, CUDA rasteriser.

---

## 4. Language models

### 4.1 What the models are made of

Census of the architecture gallery of S. Raschka (147 models, updated 19 Dec 2026, https://sebastianraschka.com/llm-architecture-gallery/), counted by me over 63 models dated 1 Jul 2026 or later **[P, my count]**:

RMSNorm 62, mixture of experts 48, grouped attention 42, rotary positions 42, SwiGLU or SiLU 37, gated attention 32, QK normalisation 30, sliding window 26, hybrid recurrent or linear layers 23, no positions in some layers 23, multi-token heads 21, latent attention 16, short convolution 15, DeepSeek sparse attention 12, latent mixture of experts 11, hyper-connections 6, shared sparse index 6, looped layers 4, KV sharing 3, per-layer embeddings 2.

Coverage by implementation phase (same data, script in section 9):

| Set of models | Phase 1: attention, windows, RoPE, experts, SwiGLU, QK norm, gates, multi-token | + phase 2: DeltaNet, Mamba, Kimi Delta, short convolution, KV sharing, per-layer embeddings | + phase 3: latent and sparse attention, latent experts, hyper-connections, loops |
|---|---:|---:|---:|
| since 1 Jul 2026, up to 130 B total (32) | 34% | 69% | 100% |
| since 1 Jan 2026, up to 130 B total (56) | 46% | 75% | 100% |
| since 1 Jul 2026, all sizes (63) | 27% | 49% | 100% |

Models that matter on a 128 GB machine: Qwen4 35B-A3B (3 Dec 2026, 30 gated DeltaNet + 10 sparse attention layers, 20 B n-gram embedding table), Qwen3.8 27B (48 DeltaNet + 16 attention), Muse Glimmer 1.5 30B (39 windowed + 13 global), Nemotron Cascade 3 30B-A3B (23 Mamba-2 + 6 attention), Mistral 5 Nano 95B-A7B, LFM3 1.7B (13 short convolutions), OpenEuroLLM Prelude 9B (plain attention, the simplest modern test case) **[P]**.

### 4.2 A model is data

```
enum Mixer {
    Attn{ heads, kv_heads, head_dim, rope: Rope, qk_norm: Norm?, gate: bool, window: u32?, bias: bool },
    Latent{ q_rank, kv_rank, .. }, Sparse{ base: Attn, index: IndexSpec, select: u32 },
    Delta{ kind: .gated_delta | .kimi | .product, .. }, Mamba2{ state, conv, expand }, ShortConv{ kernel },
}
enum Rope { None, Plain{base}, Partial{base, share}, Yarn{..}, Long{..}, Multi{sections} }
enum Ffn { Dense{act, gate: bool}, Moe{ experts, active, shared, latent: u32?, router: Router } , Skip }
struct Block { mixer: Mixer, ffn: Ffn, norms: NormPlan, residual: ResidualPlan }
enum State { Grow{ bytes_per_token }, Ring{ tokens }, Fixed{ bytes }, None }
fn state_of(m: Mixer) -> State                                    // total: the compiler checks that every mixer is covered
```

BaseRT uses the same idea ("architecture support as data") with one engine that never branches on the model name (https://huggingface.co/blog/basecompute/basert-release, 1 Jul 2026) **[P]**. llama.cpp keeps graph code per architecture and listed 193 architecture constants when I read it today **[P]**. A new family should be a new table entry plus, rarely, a new mixer kernel.

### 4.3 Compute kernels

**CPU, int8, measured on this M4 Max [M]:**

| Workers | GOPS (int8 multiply and add counted separately) |
|---|---:|
| NEON SDOT, 1 P core | 459 |
| NEON SMMLA, 1 P core | 459 |
| NEON, 12 threads | at least 5,087 on a busy machine |
| SME SMOPA, 1 thread | 3,899 |
| SME SMOPA, 2 threads | 7,832 |
| SME SMOPA, 12 threads | 8,356 |
| 2 SMOPA + 10 SMMLA threads | at least 11,877 (7,777 + 4,100) |

What follows:

- One SME unit equals 8.5 P cores of NEON. There are two useful units, one per P cluster; more SME threads add nothing. The same picture was published for the M4 Pro (4,010 GOPS per thread, 8,375 peak; MpGEMM, arXiv 2512.21473, 25 Dec 2025) **[P]**.
- **SMMLA gives no gain over SDOT on this chip.** One NEON kernel family is enough. Skip the I8MM packing format for M4.
- SME and NEON add up almost fully. SMEPilot (arXiv 2606.16332, 15 Jun 2026) builds on this and reaches 0.72 to 0.96 of GPU speed on an M4 Pro for Llama 3.2 3B **[P]**. The scheduler should hand out tiles by measured rate, about 8.5 to 1.
- Keep softmax, exp and normalisation on NEON: SME is 4.1x slower for them (same paper) **[P]**.
- Kernel rules from MpGEMM **[P]**: use all four ZA tiles, load four vectors at a time (900 GB/s against 230), pack both inputs, keep the working set of one unit under 8 MB. On an M4 the start and stop of streaming mode costs 78% of peak with 8 outer products per block and 6% with 64 (https://scalable.uni-jena.de/opt/sme/micro.html) **[P]**.
- Efficiency cores must not take part in barriers: adding them dropped Gemma 4 E4B on an M4 Pro from 490 to 163 tok/s prefill (Arm learning path, autumn 2026, https://learn.arm.com/learning-paths/laptops-and-desktops/macos-hermes-gemma4-llamacpp/3_benchmark_gemma4/) **[P]**.
- Compiler feature needed: a `streaming` function colour, so that calling a NEON function inside a streaming region is a compile error.

**GPU.** The M4 has no matrix units in the GPU cores; M5 and later do, through Metal tensor operations. Llama 7B on this 40-core chip (https://github.com/ggml-org/llama.cpp/discussions/4167) **[P]** against the 546 GB/s memory limit:

| Format | File | Bound = bandwidth / size | Measured decode | Share |
|---|---:|---:|---:|---:|
| F16 | 12.55 GiB | 40.5 tok/s | 31.6 | 78% |
| Q8_0 | 6.67 GiB | 76 | 54.1 | 71% |
| Q4_0 | 3.56 GiB | 143 | 83.1 | 58% |

The smaller the model, the more the engine loses outside memory. Metal submission cost here **[M]**: 92 to 102 us from commit to observed completion, about 85 ns of CPU time to encode one dispatch, about 1.7 us of GPU time per small dependent dispatch. A 40-layer model with 12 dispatches per layer spends 0.8 ms per token on dispatch alone, which is 6% at 75 tok/s and 37% at 460 tok/s. BaseRT's gain fits this: 1.56x over llama.cpp on Qwen3 0.6B and 1.04x on Qwen3 30B-A3B (M4 Pro) **[P]**.

Rules for the GPU decode loop **[D]**:

1. At most four dispatches per layer: fuse norm, projections and rotary positions into the matrix kernels.
2. Sample on the GPU and feed the token to the next command buffer, so the CPU is always one or two tokens behind and never waits.
3. Buffers, argument tables and pipelines exist before the first token; the loop is `noalloc`.
4. Separate kernels for one token (matrix-vector) and for prompts (matrix-matrix, tiled by the sequence length).
5. Experts: gather by expert id in the kernel, one dispatch for all experts. Prefill of expert models shows the largest engine differences (up to 1.81x in BaseRT, 1,157 to 1,860 tok/s in the chart below).

**Quantised formats.** The macOS 27 SDK defines `MTLTensor` types with 4-bit and 2-bit integers, 8-bit and 4-bit floats and an auxiliary scale plane (type UE8M0, block of 32 on the innermost dimension) **[M, headers]**. That is the OCP microscaling layout, the same as MXFP4 used by gpt-oss. So the library tensor type is `Quant{ data: Plane, scale: Plane, zero: Plane? }` with block 32, not an interleaved block struct.

- Read directly: F16, BF16, Q8_0, Q4_0, Q4_K, Q6_K, MXFP4, MLX 4 and 8 bit. Convert other GGUF types while loading.
- Own format for best speed: 4-bit integers with zero points and bf16 scales, or 8-bit symmetric. Mirai reached the same choice, skips 3, 5 and 6 bits, and adds a Hadamard transform of block 32 (the SIMD width) inside the norm and matrix kernels; it reports 30 to 50% faster decode than llama.cpp files of equal quality (https://trymirai.com/blog/quantization, 3 Jun 2026) **[P, vendor]**.

### 4.4 Model files

- **GGUF v3**: little-endian header, typed key-value metadata, tensor table, data aligned to `general.alignment` (default 32) (https://github.com/ggml-org/ggml/blob/master/docs/gguf.md) **[P]**.
- **safetensors**: 8-byte header length, JSON header (limit 100 MB in the reference library), tensors contiguous without holes, no duplicate keys (https://github.com/safetensors/safetensors) **[P]**.

Contract for both parsers: every count is checked against the bytes that remain before any loop; every tensor range is proven inside the file and, for safetensors, non-overlapping; product of dimensions with overflow check; string lengths bounded; nesting of arrays bounded; metadata is never executed. These functions are the best first customers for machine-checked proofs: small, pure, exposed to attackers.

Loading: `mmap` read-only, page-aligned tensors are wrapped as GPU buffers without copying. Large tables can stay on disk: Qwen4 35B-A3B has a 35.2 GB file but 23.7 GB resident in llama.cpp because the 11.5 GB n-gram table is read row by row (https://dev.to/aiexplore369zoho/qwen4-35b-a3b-on-a-mac-a-35-gb-local-llm-that-keeps-24-gb-in-ram-and-runs-at-65-to-72-tokens-a-40j6, 5 Dec 2026) **[P]**. The plan must show `resident` and `lazy` separately.

### 4.5 Tokenizers

```
let n = tok.encode(text, out: &mut ids, .{ special: .none })?        // noalloc, Need{n} when out is small
var dec = tok.decoder() ; dec.push(id) -> []u8                       // holds back incomplete UTF-8
tok.count(text) ; tok.special("<|im_end|>") -> ?Id
```

- Models: byte-level BPE; unigram with byte fallback (Viterbi); WordPiece for older embedding models. Split patterns are hand-written scanners per family, chosen by the pattern string in the file. No regex engine is needed at run time.
- Speeds on an M4 Max with 16 cores (https://github.com/marcelroed/gigatoken): GPT-2 8.79 GB/s, Llama 3 7.60, Qwen 3.5 6.31, Gemma 4 1.82; one thread about 1.04 GB/s; tiktoken 63 to 87 MB/s; Hugging Face tokenizers 6 to 20 MB/s **[P, author's numbers, against the version before 1.0]**.
- How (https://blog.doubleword.ai/inside-gigatoken, 30 Jul 2026): SIMD class masks over 64 bytes, a cache from word to ids with 32-byte entries and 99.4% hits, prefetch in groups of 256, a 16 MB table for frequent pairs **[P]**. Its cache grows without limit. Here it must be a fixed set-associative table (2 to 8 MB) sized in the plan.
- Rust baseline: `tokenizers` 1.0.0 (crates.io, 15 Dec 2026), a rewrite with a frozen compiled tokenizer. Its speed was not measured in any source I found, so measure it first.
- Tests without files: train a small BPE on generated text, then `decode(encode(x)) == x` for random bytes, and equality with a slow reference merge loop.

### 4.6 Chat templates and tool-call formats

- Models ship Jinja templates. llama.cpp wrote its own engine whose strings carry an **origin mark**: text from the template or text from the user. Special tokens are recognised only in template text, which stops a user from typing a fake system turn (https://github.com/ggml-org/llama.cpp/blob/master/common/jinja/README.md) **[P]**. Adopt this as a type: the renderer yields `[]Piece{ bytes, origin }`, and `encode` accepts special tokens only from `origin == .template`.
- Ship two routes: hand-written renderers for the main families (compiled, no interpreter), and a Jinja subset with fuel and output limits for the rest. Rust baseline: `minijinja` 3.1.0.
- Tool calls come in several textual dialects (Hermes and Qwen XML, Llama JSON, Harmony channels, Mistral). Parse all of them into the event type of 4.12 with one incremental matcher.

### 4.7 Session memory

```
s.append(ids)                    // KV pages + recurrent state advance
let m = s.mark()                 // O(1) for Grow; copies Fixed state (planned size)
s.rewind(m)                      // always works
let t = s.fork()                 // pages shared, copied on write; Fixed state copied
s.save(file) ; Session.load(file)
```

- Recurrent state cannot be rolled back. llama.cpp keeps up to 32 checkpoints per slot, at least 8,192 tokens apart, and its new disk cache stores the ones nearest to the first and last user message (server README, read 2026-12-22, https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md) **[P]**. vllm-metal saves the state at block boundaries together with KV pages (https://vllm.ai/blog/2026-09-22-vllm-metal-v0-28-0, 22 Sep 2026) **[P]**. Rule here: automatic marks at message boundaries plus explicit marks; `truncate(n)` exists only as "rewind to the nearest mark and replay".
- Pages, not one array: with eight requests of mixed length, packed paged attention took 3.64 s against 5.33 for llama.cpp and 10.99 for padded mlx_lm on Qwen3.6 35B-A3B (same vLLM post, M5 Pro) **[P]**.
- Prefix reuse is a tree of pages keyed by a hash of token ids, model id, adapter ids and cache type. Saved prompts are readable text for whoever can read the file, as llama.cpp warns, so the disk tier is off by default and files are created with owner-only access.
- Default type f16. On a DGX Spark with 110 k tokens of context decode fell from 38.0 tok/s (f16) to 25.0 (q8_0) and 24.0 (q4_0), while saving 360 to 552 MB of 23 GB (corrected post of 1 Apr 2026 in https://github.com/ggml-org/llama.cpp/discussions/20969) **[P]**. In the same thread a tester scored caches from 0 to 100: going from 8-bit to 3-bit values moved the KL score only from 99.6 to 98.9, while the agreement of the generated path fell from 84 to 58, and to 10 for a 32 B model (5 May 2026) **[P, single author]**. Quantised KV is opt-in and must pass the trajectory test of 4.11.

### 4.8 Batching

Continuous batching over a fixed number of slots: each step packs one or more decode tokens per active sequence and a prompt chunk into one ragged batch. The caller sees `engine.poll() -> Event` with a sequence id. Admission is by pages: a request that does not fit waits. For one user this reduces to the plain loop, so there is only one code path. Test: logits of a sequence are bit-equal alone and in any batch on the CPU backend.

### 4.9 Speculative decoding

- Multi-token heads are in 21 of 63 recent models. Depth 1 gave 1.26x on code and 1.10x on fiction on an M4 Max; depth 3 gave 0.82x on fiction (dev.to post above) **[P]**. So depth is a run-time decision from the measured acceptance rate, starting at 1 and falling to 0.
- Order: n-gram lookup first (no model, testable without files, strong on code edits), multi-token heads second, separate draft model third, block-diffusion drafts later.
- llama.cpp lists 12 methods; its `ngram-mod` variant works in about 16 MB of constant memory (docs/speculative.md) **[P]**.
- Property test: with greedy sampling, output with speculation equals output without it, token for token.
- Hybrid models need `mark` before each draft, which is one more reason for cheap marks.

### 4.10 Structured output and sampling

Structure:

- A schema comes from a language type: `schema!(Plan)`. The compiler emits (a) JSON Schema in the subset that hosted APIs accept, (b) a grammar for local decoding, (c) an incremental parser that fills the struct in place.
- Write schemas in the shared subset: objects closed, all fields required, optional values as "type or null", enums, arrays, no recursion, no numeric limits (checked afterwards in code). This follows the published rules of the Claude API (https://platform.claude.com/docs/en/build-with-claude/structured-outputs/schema-rules) **[P]** and maps onto the features that llama.cpp's converter supports **[P]**.
- Tool use is "free text until a trigger, then a grammar, then free text" (TagDispatch in XGrammar-2, arXiv 2601.04426v2, 26 Mar 2026: about 10 ms to compile where older engines need over 1,000 ms) **[P]**. Build masks lazily and cache them by grammar state.
- Latency figures: SQL grammar p50 and p99, GRID 3.6 us and 5.3 ms, llguidance 6.6 us and 352 us, XGrammar 72 us and 25.6 ms (arXiv 2607.11951v2, 20 Dec 2026) **[P]**. Rust baseline: `llguidance` 1.11.0 (17 Dec 2026); its flat tail is the thing to match.
- Bounding the tail **[D]**: sample first, test only that token against the grammar, and compute the full mask only after a rejection. Most tokens then cost one short automaton walk.

Sampling: a pure function `(logits, scratch, params, rng) -> Id`, `noalloc`, order given by a list. Set: greedy, temperature, top-k, top-p, min-p, typical, top-n-sigma, repetition and DRY penalties, XTC, logit bias, grammar. Counter-based random numbers keyed by sequence and position, so a replay is exact and independent of batching.

### 4.11 Embeddings, reranking, decisions, evaluation

- Same runtime, other outputs: `embed(ids, .{ pool: .last | .mean | .cls, dim: 512, normalize: true })`, `score(query, doc)`, and `decide(state, options) -> { choice, probabilities }`, which reads the logits of fixed labels and generates nothing. uzu's server exposes the last one as choice, yes or no, and score questions with zero output tokens (README, 0.7.16) **[P]**. For an agent this is the cheapest useful call.
- Common local choices per 2026 lists: Qwen3-Embedding 0.6B to 8B, BGE-M3, EmbeddingGemma 300M, small ModernBERT rerankers **[S]**. They need WordPiece or unigram tokenizers and bidirectional attention.
- Evaluation functions: `perplexity`, `kl(reference, candidate)`, `trajectory(reference, candidate)` (share of greedy steps that follow the reference), `golden_logits`. The KV thread above shows why KL alone is not enough. Mirai measured a noise floor of about 8e-4 mean KL between two correct engines **[P]**, so do not claim differences below it.

### 4.12 Talking to hosted models

One event type for local and hosted:

```
enum Event {
    Start{ id, model }, Text([]u8), Thinking([]u8), Opaque{ kind, bytes },      // signatures are passed back unchanged
    ToolStart{ id, name }, ToolArgs([]u8), ToolEnd, Usage(Usage), Stop(Stop), Error(ApiError), Ping,
}
enum Stop { end, length, stop_sequence, tools, pause, refusal, context_full, schema_failed, other([]u8) }
```

Slices are valid until the next `next()`; the borrow checker enforces that.

Public shapes to map:

| | Anthropic Messages | OpenAI chat completions | Open Responses |
|---|---|---|---|
| Request | `model`, `max_tokens`, `system`, `messages[]`, `tools[]{name, description, input_schema, strict}`, `tool_choice`, `stream` | `model`, `messages[]`, `tools[]{type: function, function{...}}`, `response_format`, `stream` | `model`, `input[]` items, `tools[]`, `previous_response_id` |
| Stream | named events: `message_start`, `content_block_start / delta / stop`, `message_delta`, `message_stop`, `ping`, `error` | unnamed chunks with `choices[].delta`, ends with `[DONE]` | typed events with `sequence_number`: `response.output_item.added`, `output_text.delta`, `function_call_arguments.delta`, `response.completed` |
| Tool arguments | `input_json_delta.partial_json` pieces | `tool_calls[i].function.arguments` pieces | `function_call_arguments.delta` |
| End | `stop_reason` in `message_delta` | `finish_reason` | `status`, `incomplete_details` |

Sources: https://platform.claude.com/docs/en/build-with-claude/streaming (read 2026-12-22, version header `2026-10-21` in the examples), https://openresponses.org/specification (version 2026-04-24) **[P]**. The OpenAI chat format is described from general knowledge and from the llama.cpp server documentation; I did not fetch OpenAI's own page.

Traps that belong in the parser and its tests, from the Claude documentation **[P]**:

- Run a tool only when the stop reason is `tool_use`. A tool block can stay open without a stop event, and after an early stop its arguments can be incomplete.
- `partial_json` pieces can be empty and are not valid JSON one by one; strict arguments can arrive all at once at the end.
- Usage in `message_delta` is cumulative. Unknown event types must be ignored. Errors can arrive inside a stream that began with HTTP 200.
- Pings can be 30 seconds apart, so the idle timeout must be longer.
- Properties can come in any order in strict tool input, so the generated parser reads by key.

Client rules **[D]**: `Budget{ tokens, wall, bytes }` on every call; cancellation closes the connection or stops the local loop at the next token; retry only before the first event, on 429, 500, 502, 503 and 529, honouring `retry-after`; the key is a `Secret` that cannot be printed; the base URL is a parameter; no telemetry. A recorded byte stream is the test double, so every parser test runs offline.

### 4.13 Training and fine-tuning basics

- Reverse-mode differentiation as a compiler transform of tensor functions, with a planned tape in an arena; checkpointing chosen from the memory budget. MLX 0.33.0 (18 Dec 2026) added op fusion in training and automatic checkpointing **[P]**.
- Layers: LoRA, QLoRA, DoRA; AdamW; loss masks; gradient accumulation. mlx_lm offers `lora`, `dora` and `full` and trains on quantised bases (https://github.com/ml-explore/mlx-lm/blob/main/mlx_lm/LORA.md) **[P]**.
- No trustworthy M4 Max training speed was found. Measure mlx_lm on the machine before setting a target. Rust baseline: `burn` 0.22.1 (21 Dec 2026), `candle-core` 0.11.1.

### 4.14 Speeds on M4 Max to beat

| Model and test | Engine | Decode tok/s | Prefill tok/s | Resident | Source |
|---|---|---:|---:|---:|---|
| Qwen4 35B-A3B 4-bit, 1,355-token prompt, speculative | uzu 0.7.11 (Rust) | 178 | 1,502 | 19.45 GB | chart in the uzu README, 6 Dec 2026, https://github.com/trymirai/uzu |
| same | Splash 1.7.6 | 148 | 1,817 | 21.60 | same |
| same | oMLX 0.8.5 | 145 | 1,716 | 34.22 | same |
| same | Kapitsa 0.2.43 | 113 | 1,860 | 21.51 | same |
| same | llama.cpp 1.1.1 | 86 | 1,157 | 30.94 | same |
| same model, no speculation | llama.cpp 1.1.1 | 71.8 cool, 65.4 sustained | 1,111 at 3.9 k | 23.7 | dev.to, 5 Dec 2026 |
| Qwen3.5 35B-A3B 4-bit | mlx-lm / llama.cpp / Ollama | 130 / 72 / 43 to 48 | | | https://antekapetanovic.com/blog/qwen3.5-apple-silicon-benchmark/, 18 Mar 2026 |
| Llama 7B Q4_0 | llama.cpp | 83.1 | 885.7 | | discussion 4167 |
| gpt-oss 20B, 32-core GPU | llama.cpp | 92.4 | 1,277 at 2 k | | discussion 15396, Aug 2025 |

The uzu chart is the vendor's own, with its own quantised file, and still shows itself behind on prefill, which makes it more believable. Llama.cpp memory differs between the two sources because of the lazy table.

Targets **[D]**: decode above 178 tok/s and prefill above 1,860 on Qwen4 35B-A3B on this machine, resident memory below 19.5 GB. Until then publish the gap with its reason (dispatch count, kernel share, memory bound), as the owner asked.

### 4.15 Modules

| Module | Main types and functions |
|---|---|
| `tensor` | `Tensor<T, rank>`, `Quant`, `Shared`, views, `matmul`, `softmax`, `rms_norm` |
| `model_file` | `gguf.open`, `safetensors.open`, `write`, `Entry{name, type, shape, range}` |
| `tok` | `Tokenizer.from_gguf`, `from_json`, `train_bpe`, `encode`, `decoder`, `count` |
| `chat` | `Message`, `render -> []Piece`, `ToolDialect`, `parse -> Event` |
| `lm` | `plan`, `Engine.open`, `Session.{append, mark, rewind, fork, save}`, `reply`, `embed`, `score`, `decide` |
| `sample` | `Params`, `pick`, `Grammar.from(schema)`, `Grammar.from_gbnf`, `accept`, `mask` |
| `remote` | `Client{ base, dialect: .messages / .chat / .responses, key: Secret }`, `reply` |
| `agent` | `Budget`, `tools!(f, g)`, `run(loop)` |
| `eval` | `perplexity`, `kl`, `trajectory`, `golden` |
| `train` | `grad!(loss)`, `Lora`, `AdamW`, `fit`, `merge`, `export` |

The user-facing loop is the same for a file and for a hosted model:

```
let e = lm.Engine.open(a, "qwen4-35b-a3b.gguf", .{ ctx: 32_768, seqs: 2, memory: 26.GiB })?     // last allocation
// let e = remote.Client.messages(key: env.secret("API_KEY")?, model: "...")
var s = e.session()
s.system("Answer with a plan."); s.user(task)
loop: for ev in s.reply(.{ budget: .{ tokens: 2_000, wall: 30.s }, tools: tools!(read_file, run_test), out: schema!(Plan) }) {
    match ev {
        Text(t) => out.write(t),
        Tool(c) => s.result(c.id, c.call()?),              // arguments already typed; runs only after a tool stop
        Done(plan) => break :loop plan,                    // Plan, filled in place
        Stop(.length) => return error.Truncated,
    }
}
```

### 4.16 Build order, each step testable without external files

1. `tensor` CPU kernels: naive reference against NEON and SME for random shapes; quantisation error bounds.
2. `model_file`: write synthetic files from a seed, read back, mutate bytes, never crash.
3. `tok`: train on generated text, round trip random bytes.
4. `lm` with a synthetic two-layer model for every mixer: step-by-step logits equal whole-prompt logits; `rewind` then `append` equals a fresh run; fork isolation; batch equals single.
5. `train`: gradient check by finite differences for every operation; then **train a tiny byte-level model on generated arithmetic in a few seconds, export it, quantise it, load it, and decode with a grammar. Milestone C: the whole chain with a real model and no download.**
6. `sample` and grammars: every generated text parses; distribution test for the samplers.
7. GPU backend: logits within a stated bound of the CPU; then fused kernels, sampling on GPU, two buffers in flight.
8. `chat`, `remote`: recorded streams for all three dialects, cut at every byte position.
9. Speculation by n-gram, then multi-token heads; equality with plain greedy.
10. Real model files: Prelude 9B or Qwen3 0.6B (plain attention) first, then Qwen3.8 27B (hybrid), then Qwen4 35B-A3B (hybrid, sparse, experts, lazy table).
11. Continuous batching, prefix tree, disk tier; embeddings and decisions; LoRA on real models; CUDA kernels.

---

## 5. What these libraries need from the language

| Need | Used by |
|---|---|
| `table` types (structure of arrays) with typed generational handles and change bits | scene, physics, sessions |
| Effects checked by the compiler: `noalloc`, `streaming`, `strict_float`, `main_thread` | frame loop, decode loop, SME kernels, golden tests, AppKit |
| Generic numeric functions specialised over f32, f16, SIMD, `Interval`, `Dual` | SDF, robust geometry, autodiff |
| `kernel fn` compiled to ARM64 and to Metal text (later CUDA) from one source | raster, culling, skinning, matrix kernels |
| Native `f16`, `bf16`, 4-bit and 8-bit planes, dot and outer-product operations | quantised matmul |
| Types to schema, grammar and parser at compile time | tools, structured output, scene data |
| `Untrusted` bytes and origin-tagged text | file parsers, chat templates |
| Contracts (`requires`, `ensures`) with optional proof | parsers, `*_bound` functions, handles, page allocator |
| Lending iterators (a view valid until the next step) | token streams, window events |
| Units in literals: `mm`, `deg`, `s`, `GiB` | agent-written code, fewer scale errors |
| Objective-C sends and block literals in the FFI | Metal, AppKit, network |

Where a proof pays off first **[D]**: model file parsers, GLB accessor validation, KV page allocator (no page has two writers), handle generations, BVH stack bound, ring-buffer indices of the sliding window. Kernels are better served by the equality tests of sections 3.14 and 4.16.

---

## 6. Rust baselines (crates.io, read 2026-12-22)

| Area | Crate and version (date) |
|---|---|
| Maths | glam 0.34.4 (2026-12-21) |
| ECS, transforms | bevy_ecs and bevy_transform 0.20.1 (2026-10-28), hecs 0.11.4 (2026-12-14) |
| Mesh processing | meshopt 0.7.0 (2026-10-17) |
| BVH, queries, bodies | obvhs 0.4.0 (2026-10-05), parry3d 0.31.1 (2026-09-18), rapier3d 0.36.1 (2026-10-10) |
| SDF, meshing | fidget 0.6.0 (2026-12-19), fast-surface-nets 0.2.1 (2025-01-03) |
| Files, images | gltf 1.4.1 (2024-05-10), tobj 4.0.5 (2026-08-02), png 0.18.1 (2026-02-14), zune-jpeg 0.5.17 (2026-12-16) |
| GPU layer | wgpu 31.0.1 (2026-12-05) |
| Tokenizer, grammar, templates | tokenizers 1.0.0 (2026-12-15), llguidance 1.11.0 (2026-12-17), minijinja 3.1.0 (2026-11-07) |
| Inference, training | uzu 0.7.16 (repository), candle-core 0.11.1 (2026-10-31), burn 0.22.1 (2026-12-21) |
| Model files | safetensors 0.8.0 (2026-06-09) |

Two of these (meshopt, parts of the GPU stack) wrap C++ or the vendor driver. Beating "Rust" there means beating the C++ code underneath.

---

## 7. What to leave out for now

- **Reject**: a scene graph of heap objects; run-time shader graphs; an own TLS stack; mesh booleans before SDF booleans; a full regex engine for tokenizers; quantised KV by default; efficiency cores inside barriers; cascaded shadow maps as the first shadow method; per-model source files.
- **Postpone**: OpenUSD, Draco encode, Basis encoding, KHR_interactivity, soft bodies, neural textures, tensor parallelism over several machines, diffusion drafts.
- **Watch**: glTF 2.1 ratification; Metal tensor operations on M5 and later; `tokenizers` 1.0 speed; block-draft speculation in uzu.

---

## 8. Not confirmed

1. Exact ratification date of KHR_gaussian_splatting (3 Sep 2026 in one secondary source).
2. OpenPBR 1.2: no release found.
3. The CPU behind the tinybvh chart, and the hardware behind the Godot physics table.
4. Speed of `tokenizers` 1.0.0 and any M4 Max training speed.
5. 12-thread NEON peak on an idle machine: today's 5,087 GOPS is a lower bound (12 x 459 would be 5,500).
6. Rays per second in textured, instanced scenes; I measured one closed mesh.
7. The uzu, Mirai, BaseRT, gigatoken, SkyECS and Rapier figures come from their authors.
8. TurboQuant quality: contradictory reports in one thread; no merged default in llama.cpp seen.
9. OpenAI's own page for the chat completion stream was not fetched.
10. Nothing was run on an NVIDIA card. All CUDA statements come from papers and posts.
11. Image-based light, TAA and shadow practice in 3.6 and 3.7 are standard knowledge, not checked against 2026 sources.

---

## 9. Local probes

Directory: `<work>/lab/wdomain-probe/`. Compiled with `clang -O2` or `-O3 -mcpu=apple-m4`; every binary links only `libSystem`.

| File | What it shows |
|---|---|
| `int8c.c` | int8 throughput with a common time window for all threads, best of 40 to 60 windows of 1 to 1.5 ms |
| `mtl.c`, `mtl2.c` | Metal through `dlopen` and `objc_msgSend`: run-time MSL, procedural mesh, BVH, rays, lit render, PNG without a window (`probe.png`) |
| `soft2.c` | CPU visibility-buffer rasteriser on the same mesh and camera (`soft2.png`); `soft.c` is the version with the reversed winding |
| `xf.c` | transform hierarchy, full and dirty update |
| `disp.c` | Metal round trip, encode and dispatch cost |
| `ak.c`, `dl.c` | AppKit start-up without showing a window; load times of system libraries |

Census scripts: `<work>/lab/wdomain-tools/gallery.py` and `cover.py`. Downloaded sources: `<work>/web/domain/`.

Raw output of the main runs:

```
best of three runs
NEON SDOT   GOPS:  1T 459   2T 918   3T 1372  12T 5087
NEON SMMLA  GOPS:  1T 459   2T 909   3T 1350  12T 5079
SME SMOPA   GOPS:  1T 3899  2T 7832  3T 8061  12T 8356
mixed 2 SMOPA + 10 SMMLA: 11877 (sme 7777, neon 4100)

soft2, 1048576 tris: mesh 3.99 ms ; 1 thread 13.89 ms (transform 0.22, bin 2.24, raster+shade 11.43) ; 8 threads 4.25 ms (bin still serial, 2.17)

dlopen objc+Metal 1.58..1.84 ms, device 40..57 ms
MSL source->library 48.9 ms first, 0.5 ms cached ; compute pipeline 27.4 / 0.6 ms ; render pipeline 10.0 / 0.2 ms
BVH build best 8.13 ms GPU (129 Mtri/s), 95.2 MiB
inside, all hit: 0 bounces 33.2 Mrays 3.78 ms GPU, 3.94 wall ; 1 bounce 66.4 Mrays 16.27, 16.48 ; 4 bounces 165.9 Mrays 106.61, 108.65
raster 1080p 1048576 tris best 0.21 ms GPU ; readback 1.8..2.5 ms ; PNG (stored) 38 ms ; whole process 164..275 ms

127515 nodes full update 461 us (3.61 ns/node) ; dirty subtree of 1555 nodes 7.4 us
1 / 10 / 100 / 500 serial dispatches: encode 2.5 / 3.5 / 10.2 / 41.5 us, GPU span 3.1 / 19.2 / 167 / 846 us, commit to done 92 / 114 / 276 / 991 us
```

---

## 10. Sources

| Source | Date | URL |
|---|---|---|
| glTF extension registry | read 2026-12-22 | https://github.com/KhronosGroup/glTF/blob/main/extensions/README.md |
| glTF 2.1 introduction | 2026-06-11 | https://www.khronos.org/blog/introducing-gltf-2.1-with-complex-scenes |
| glTF session, SIGGRAPH Asia | 2026-12-01 | https://www.khronos.org/developers/linkto/gltf-bof-sigg-asia-2026 |
| Splats session, SIGGRAPH | 2026 | https://www.khronos.org/developers/linkto/from-splats-to-worlds-slides-sigg26 |
| Vulkan on Apple | 2026-11-25 | https://www.khronos.org/blog/from-portability-to-conformance-a-new-chapter-for-layered-vulkan-on-apple |
| Metal feature set tables | 2026-10-23 | https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf |
| WWDC26 Metal guide | 2026-06 | https://developer.apple.com/wwdc26/guides/metal/ |
| meshoptimizer releases | 2025-12 to 2026-09 | https://github.com/zeux/meshoptimizer/releases |
| tinybvh | read 2026-12-22 | https://github.com/jbikker/tinybvh |
| CuRast | 2026 | https://www.cg.tuwien.ac.at/research/publications/2026/SCHUETZ-2026-CURAST/ |
| Fox CPU rasteriser | 2026-12-03 | https://contra.com/p/LAENWmqq-fox-cpu-rasterizer |
| Arm learning path, Gemma 4 on macOS | autumn 2026 | https://learn.arm.com/learning-paths/laptops-and-desktops/macos-hermes-gemma4-llamacpp/3_benchmark_gemma4/ |
| Bevy 0.16, 0.19, 0.20 | 2025-04-24, 2026-06-19, 2026-10-08 | https://bevy.org/news/ |
| SkyECS | 2026-08-02 | https://github.com/jz315/SkyECS |
| Box3D, SIMD for collision | 2026-06-30, 2026-07-18 | https://github.com/erincatto/box3d , https://box2d.org/posts/2026/07/simd-for-collision/ |
| Physics comparison in Godot | 2026-08-08 | https://godot.rapier.rs/blog/v0-35-0 |
| Fidget, Prospero challenge | 2026-12-19, 2025 | https://github.com/mkeeter/fidget , https://www.mattkeeter.com/projects/prospero/ |
| Slug to public domain | 2026-03-17 | https://terathon.com/blog/decade-slug.html |
| fpng | read 2026-12-22 | https://github.com/richgel999/fpng |
| Splat training on Metal (msplat, about 350 fps on M4 Max) | read 2026-12-22 | https://github.com/rayanht/msplat |
| 3DCodeBench | 2026-05-31 | https://arxiv.org/html/2606.01057v1 |
| CADSmith | 2026-03-27 | https://arxiv.org/html/2603.26512v1 |
| CAD with simulation feedback | 2026-05-27 | https://arxiv.org/pdf/2605.17448 |
| VIGA | 2026-01-16 | https://arxiv.org/pdf/2601.11109v1 |
| Architecture gallery | 2026-12-19 | https://sebastianraschka.com/llm-architecture-gallery/ |
| uzu | 2026-12-06 (chart) | https://github.com/trymirai/uzu |
| Mirai quantisation | 2026-06-03 | https://trymirai.com/blog/quantization |
| BaseRT | 2026-07-01 | https://arxiv.org/pdf/2607.00501 |
| llama.cpp 1.0, server README, templates | 2026-11-13, read 2026-12-22 | https://huggingface.co/blog/ggml-org/llama-cpp-v1 , https://github.com/ggml-org/llama.cpp |
| Qwen4 on a Mac | 2026-12-05 | https://dev.to/aiexplore369zoho/qwen4-35b-a3b-on-a-mac-a-35-gb-local-llm-that-keeps-24-gb-in-ram-and-runs-at-65-to-72-tokens-a-40j6 |
| vllm-metal | 2026-09-22 | https://vllm.ai/blog/2026-09-22-vllm-metal-v0-28-0 |
| KV quantisation thread | 2026-03 to 2026-12 | https://github.com/ggml-org/llama.cpp/discussions/20969 |
| MpGEMM | 2025-12-25 | https://arxiv.org/abs/2512.21473 |
| SMEPilot | 2026-06-15 | https://arxiv.org/abs/2606.16332 |
| SME microbenchmarks | read 2026-12-22 | https://scalable.uni-jena.de/opt/sme/micro.html |
| gigatoken | 2026-07-30 (article) | https://github.com/marcelroed/gigatoken , https://blog.doubleword.ai/inside-gigatoken |
| GRID, XGrammar-2, llguidance | 2026-12-20, 2026-03-26, 2026-12-17 | https://arxiv.org/pdf/2607.11951 , https://arxiv.org/abs/2601.04426 , https://github.com/guidance-ai/llguidance |
| MLX releases | 2026-12-18 | https://github.com/ml-explore/mlx/releases |
| Claude API: streaming, schema rules, later models, stop reasons | read 2026-12-22 | https://platform.claude.com/docs/en/build-with-claude/streaming |
| Open Responses | 2026-04-24 | https://openresponses.org/specification |
